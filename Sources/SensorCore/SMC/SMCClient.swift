import CSensors

/// Swift wrapper around the C SMC reader (`csmc_*`).
///
/// The C layer keeps a single global connection, so instances are not
/// thread-safe: use one client from Sampler's serial context only.
public final class SMCClient {
    private var cachedKeys: [String]?

    /// Opens the SMC connection. Returns `nil` when unavailable.
    public init?() {
        guard csmc_open() == 0 else { return nil }
    }

    deinit { csmc_close() }

    /// Reads one 4-character key.
    /// - Returns: the type FourCC (trailing spaces kept), raw bytes, and the
    ///   decoded value (`nil` for types `SMCDecoding` does not support).
    public func read(_ key: String) -> (type: String, bytes: [UInt8], value: Double?)? {
        var raw = CSMCValue()
        guard key.utf8.count == 4, csmc_read(key, &raw) == 0 else { return nil }
        let type = cString(in: raw.type)
        let bytes = cBytes(in: raw.bytes, count: Int(raw.size))
        return (type, bytes, SMCDecoding.decode(type: type, bytes: bytes))
    }

    /// All key names, enumerated once and then cached.
    public func allKeys() -> [String] {
        if let cachedKeys { return cachedKeys }
        var count: UInt32 = 0
        guard csmc_key_count(&count) == 0 else { return [] }

        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for index in 0 ..< count {
            var name: (CChar, CChar, CChar, CChar, CChar) = (0, 0, 0, 0, 0)
            let ok = withUnsafeMutableBytes(of: &name) { buffer in
                csmc_key_at_index(index, buffer.bindMemory(to: CChar.self).baseAddress)
            }
            guard ok == 0 else { continue }
            keys.append(cString(in: name))
        }
        cachedKeys = keys
        return keys
    }
}

private extension SMCClient {
    /// Reads a fixed-length C char array (imported as a tuple) up to its NUL.
    func cString<T>(in tuple: T) -> String {
        var copy = tuple
        return withUnsafeBytes(of: &copy) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    func cBytes<T>(in tuple: T, count: Int) -> [UInt8] {
        var copy = tuple
        return withUnsafeBytes(of: &copy) { Array($0.prefix(count)) }
    }
}
