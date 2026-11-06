import Foundation

/// Fan and detail readers for `Sampler` (split out of Sampler.swift for the
/// 300-line file limit; runs only in the Sampler's serial context).
extension Sampler {
    /// `FNum` + `F{n}Ac`/`F{n}Mn`/`F{n}Mx`; 0 rpm is a valid parked fan (§1).
    func readFans(smc client: SMCClient) -> [FanReading] {
        guard let count = client.read("FNum")?.value.map({ Int($0.rounded()) }), count > 0 else { return [] }
        var fans: [FanReading] = []
        for index in 0 ..< count {
            guard let rpm = client.read("F\(index)Ac")?.value,
                  Aggregator.isPlausibleFanRPM(rpm) else { continue }
            func limit(_ suffix: String) -> Double? {
                guard let value = client.read("F\(index)\(suffix)")?.value,
                      Aggregator.isPlausibleFanRPM(value) else { return nil }
                return value
            }
            fans.append(FanReading(index: index, rpm: rpm, min: limit("Mn"), max: limit("Mx")))
        }
        return fans
    }

    func readDetails(_ details: [MachineProfile.Detail],
                     hid: [(name: String, celsius: Double)]) -> [DetailReading] {
        var values: [DetailReading] = []
        for detail in details {
            guard let value = detailValue(detail, hid: hid), isPlausible(value, unit: detail.unit)
            else { continue }
            values.append(DetailReading(label: detail.label, value: value, unit: detail.unit))
        }
        return values
    }

    private func detailValue(_ detail: MachineProfile.Detail,
                             hid: [(name: String, celsius: Double)]) -> Double? {
        switch detail.kind {
        case .smc:
            guard let key = detail.key else { return nil }
            return smc?.read(key)?.value
        case .hid:
            guard let pattern = detail.namePattern else { return nil }
            let values = hid.filter { $0.name.contains(pattern) }
                .map(\.celsius).filter(Aggregator.isPlausibleTemperature)
            guard let mode = detail.aggregate else { return values.max() }
            return Aggregator.aggregate(values, mode: mode)
        case .ioreport:
            switch detail.field {
            case "cpu": return lastIOReport?.cpu
            case "gpu": return lastIOReport?.gpu
            case "ane": return lastIOReport?.ane
            default: return nil
            }
        case .battery:
            return nil // no profile defines a battery detail today
        }
    }

    private func isPlausible(_ value: Double, unit: String) -> Bool {
        switch unit {
        case "W": return Aggregator.isPlausiblePower(value)
        case "C": return Aggregator.isPlausibleTemperature(value)
        default: return value.isFinite
        }
    }
}
