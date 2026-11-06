import CSensors

/// IOHID temperature sensors (Apple Silicon only; empty on Intel).
public struct HIDThermalSource {
    /// Reads every thermal sensor once.
    /// Returns an empty array on Intel machines or when the read fails.
    public static func read() -> [(name: String, celsius: Double)] {
        var buffer = [CHIDTemp](repeating: CHIDTemp(), count: 256)
        let count = buffer.withUnsafeMutableBufferPointer {
            chid_read_temps($0.baseAddress, Int32($0.count))
        }
        guard count > 0 else { return [] }
        return buffer.prefix(Int(count)).map { (name: cString(of: $0.name), celsius: $0.value) }
    }

    /// Reads a fixed-length C char array (imported as a tuple) up to its NUL.
    private static func cString<T>(of tuple: T) -> String {
        var copy = tuple
        return withUnsafeBytes(of: &copy) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
