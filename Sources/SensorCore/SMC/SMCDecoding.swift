/// Pure byte-decoding for SMC value types (spXY, fpXY, flt, ...).
///
/// Type strings are the exact 4-character FourCCs from `keyInfo.dataType`
/// and may carry trailing spaces (e.g. `"flt "`, `"ui8 "`).
public enum SMCDecoding {
    /// Decode `bytes` according to `type`.
    /// Returns `nil` for unknown types or when there are not enough bytes.
    public static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ": return flt(bytes)
        case "ui8 ": return bytes.first.map(Double.init)
        case "ui16": return be16(bytes).map(Double.init)
        case "ui32": return be32(bytes).map(Double.init)
        case "si8 ": return bytes.first.map { Double(Int8(bitPattern: $0)) }
        case "si16": return be16(bytes).map { Double(Int16(bitPattern: $0)) }
        default: return fixedPoint(type, bytes)
        }
    }

    /// Generic fixed point, X and Y hexadecimal digits (AGENTS.md decode table):
    /// `spXY` = big-endian Int16 / 2^Y (sp78, sp87, sp96, ...),
    /// `fpXY` = big-endian UInt16 / 2^Y (fp88, fpe2, fp4c, ...).
    private static func fixedPoint(_ type: String, _ b: [UInt8]) -> Double? {
        let c = Array(type)
        guard c.count == 4, b.count >= 2 else { return nil }
        let signed: Bool
        switch String(c[0 ..< 2]) {
        case "sp": signed = true
        case "fp": signed = false
        default: return nil
        }
        guard c[2].isHexDigit, let fraction = c[3].hexDigitValue else { return nil }
        guard let bits = be16(b) else { return nil }
        let raw = signed ? Double(Int16(bitPattern: bits)) : Double(bits)
        return raw / Double(1 << fraction)
    }

    /// 32-bit IEEE float, little endian.
    private static func flt(_ b: [UInt8]) -> Double? {
        guard b.count >= 4 else { return nil }
        let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
        return Double(Float(bitPattern: bits))
    }

    // MARK: - Byte readers

    private static func be16(_ b: [UInt8]) -> UInt16? {
        guard b.count >= 2 else { return nil }
        return UInt16(b[0]) << 8 | UInt16(b[1])
    }

    private static func be32(_ b: [UInt8]) -> UInt32? {
        guard b.count >= 4 else { return nil }
        return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
    }
}
