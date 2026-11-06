// sensorprobe live — Sampler summary lines, one per interval (T1.6 acceptance).
import Foundation

import SensorCore

func runLive(_ args: [String]) {
    let seconds = args.first.flatMap(Int.init)
    let started = Date()
    setbuf(stdout, nil) // flush each line when piped
    let info = MachineInfo.current
    print("profile: \(ProfileStore.profile(for: info).map(\.id) ?? "heuristic")")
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
