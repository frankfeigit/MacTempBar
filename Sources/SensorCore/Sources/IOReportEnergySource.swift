import CSensors

/// "Energy Model" power channels from the private libIOReport
/// (Apple Silicon only). These are **SoC** power numbers, not system power.
///
/// The C layer keeps one global subscription: use a single instance from
/// Sampler's serial context.
public final class IOReportEnergySource {
    public init?() {
        guard cior_open() == 0 else { return nil }
    }

    deinit { cior_close() }

    /// Watts per channel since the previous call, plus the CPU/GPU/ANE sums
    /// (channel names ending in `CPU Energy` / `GPU Energy`, starting `ANE`).
    /// - Returns: `nil` on failure; also `nil` on the first call, which only
    ///   establishes the baseline.
    public func sampleWatts() -> (cpu: Double?, gpu: Double?, ane: Double?,
                                  channels: [(group: String, name: String, unit: String, watts: Double)])? {
        var buffer = [CIOREnergy](repeating: CIOREnergy(), count: 256)
        var elapsed = 0.0
        let count = buffer.withUnsafeMutableBufferPointer {
            cior_sample($0.baseAddress, Int32($0.count), &elapsed)
        }
        guard count > 0, elapsed > 0 else { return nil }

        var channels: [(group: String, name: String, unit: String, watts: Double)] = []
        channels.reserveCapacity(Int(count))
        var cpu, gpu, ane: Double?
        for entry in buffer.prefix(Int(count)) {
            let name = cString(of: entry.channel)
            let watts = entry.joules / elapsed
            channels.append((cString(of: entry.group), name, cString(of: entry.unit), watts))
            if name.hasSuffix("CPU Energy") { cpu = (cpu ?? 0) + watts }
            if name.hasSuffix("GPU Energy") { gpu = (gpu ?? 0) + watts }
            if name.hasPrefix("ANE") { ane = (ane ?? 0) + watts }
        }
        return (cpu, gpu, ane, channels)
    }
}

private func cString<T>(of tuple: T) -> String {
    var copy = tuple
    return withUnsafeBytes(of: &copy) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
}
