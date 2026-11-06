import Foundation

/// Hardware and OS identity read through sysctl.
/// Used for profile matching (T1.3) and for labelling probe dumps.
public struct MachineInfo: Codable {
    /// `hw.model`, e.g. "Mac16,8" — never hard-code model strings elsewhere.
    public let hwModel: String
    /// `machdep.cpu.brand_string`, e.g. "Apple M4 Pro".
    public let cpuBrand: String
    /// True when `hw.optional.arm64` exists and is 1; a missing key means Intel.
    public let isAppleSilicon: Bool
    /// `hw.ncpu`, total logical CPUs.
    public let ncpu: Int
    /// `hw.perflevel0.logicalcpu` (performance-core count), when present.
    public let perfCoreCount: Int?
    /// macOS version, e.g. "26.7.1".
    public let macosVersion: String

    public static let current = MachineInfo()

    init() {
        hwModel = Self.sysctlString("hw.model") ?? "unknown"
        cpuBrand = Self.sysctlString("machdep.cpu.brand_string") ?? "unknown"
        isAppleSilicon = (Self.sysctlInt("hw.optional.arm64") ?? 0) != 0
        ncpu = Self.sysctlInt("hw.ncpu") ?? 0
        perfCoreCount = Self.sysctlInt("hw.perflevel0.logicalcpu")
        let v = ProcessInfo.processInfo.operatingSystemVersion
        macosVersion = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: - sysctl readers

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0,
              size > 0, size <= MemoryLayout<Int64>.size
        else { return nil }
        var storage: Int64 = 0
        guard sysctlbyname(name, &storage, &size, nil, 0) == 0 else { return nil }
        return Int(storage)
    }
}
