// sensorprobe live — Sampler summary lines, one per interval (T1.6 acceptance).
import Foundation

import SensorCore

func runLive(_ args: [String]) {
    let debug = args.contains("--debug")
    let seconds = args.first(where: { Int($0) != nil }).flatMap(Int.init)
    setbuf(stdout, nil) // flush each line when piped
    let info = MachineInfo.current
    print("profile: \(ProfileStore.profile(for: info).map(\.id) ?? "heuristic")")
    if debug { runLiveDebug(seconds: seconds); return }
    let started = Date()
    let sampler = Sampler()
    Task {
        await sampler.start()
        for await snapshot in sampler.snapshots {
            print(liveLine(snapshot))
            if let seconds, Date().timeIntervalSince(started) >= TimeInterval(seconds) {
                await sampler.stop()
                exit(0)
            }
        }
    }
    dispatchMain()
}

/// `--debug`: drive an Aggregator directly (same profile metrics as Sampler)
/// and append per-source GPU diagnostics to every line.
private func runLiveDebug(seconds: Int?) {
    guard let smc = SMCClient(), let profile = ProfileStore.profile(for: MachineInfo.current) else {
        print("SMC/profile unavailable")
        exit(1)
    }
    let tempKeys = (profile.cpuTemp.sources + profile.gpuTemp.sources).flatMap { $0.keys ?? [] }
    let aggregator = Aggregator()
    let started = Date()
    while true {
        let date = Date()
        let readings = tempKeys.compactMap { key -> SensorReading? in
            guard let value = smc.read(key) else { return nil }
            return SensorReading(key: key, bytes: value.bytes, value: value.value)
        }
        let hid = HIDThermalSource.read().map { (name: $0.name, celsius: $0.celsius) }
        let temps = aggregator.sample(cpu: profile.cpuTemp, gpu: profile.gpuTemp,
                                      smc: readings, hid: hid, at: date)
        print(debugLine(temps: temps, smc: smc))
        if let seconds, date.timeIntervalSince(started) >= TimeInterval(seconds) { exit(0) }
        Thread.sleep(forTimeInterval: 2)
    }
}

private func debugLine(temps: (cpu: Aggregator.TemperatureResult?, gpu: Aggregator.TemperatureResult?),
                       smc: SMCClient) -> String {
    func celsius(_ result: Aggregator.TemperatureResult?) -> String {
        guard let result else { return "--" }
        return String(format: "%.1f°[\(result.label)]", result.valueC)
    }
    var line = "CPU \(celsius(temps.cpu)) GPU \(celsius(temps.gpu))"
    if let debug = temps.gpu?.debug {
        line += String(format: " {valid=%d raw=%@ hold=%d sinceValid=%@ ema=%@}",
                       debug.validCount,
                       debug.rawAggregate.map { String(format: "%.2f", $0) } ?? "--",
                       debug.holding ? 1 : 0,
                       debug.secondsSinceValid.map { String(format: "%.1f", $0) } ?? "--",
                       debug.ema.map { String(format: "%.2f", $0) } ?? "--")
    }
    var fans: [String] = []
    if let count = smc.read("FNum")?.value.map({ Int($0.rounded()) }) {
        for index in 0 ..< count {
            if let rpm = smc.read("F\(index)Ac")?.value {
                fans.append("Fan\(index) \(Int(rpm.rounded()))rpm")
            }
        }
    }
    line += " " + (fans.isEmpty ? "Fan --" : fans.joined(separator: " "))
    return line
}

/// e.g. `CPU 53.1°[CPU (P + E cores)] GPU 47.0°[GPU] 18.3W(system: SMC PSTR) Fan0 0rpm`
private func liveLine(_ snapshot: Snapshot) -> String {
    func celsius(_ value: Double?, _ label: String?) -> String {
        guard let value else { return "--" }
        let degrees = String(format: "%.1f°", value)
        return label.map { "\(degrees)[\($0)]" } ?? degrees
    }
    var line = "CPU \(celsius(snapshot.cpuTemp, snapshot.cpuSource)) "
    line += "GPU \(celsius(snapshot.gpuTemp, snapshot.gpuSource)) "
    if let watts = snapshot.systemPowerW, let source = snapshot.powerSource {
        line += String(format: "%.1fW", watts)
        line += "(\(source.scope): \(source.kind.rawValue.uppercased()) \(source.detail)) "
    } else {
        line += "-- "
    }
    line += snapshot.fans.isEmpty
        ? "Fan --"
        : snapshot.fans.map { "Fan\($0.index) \(Int($0.rpm.rounded()))rpm" }.joined(separator: " ")
    return line
}
