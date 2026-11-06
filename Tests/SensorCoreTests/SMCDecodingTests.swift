import XCTest

@testable import SensorCore

/// Unit tests for the pure SMC byte decoding.
final class SMCDecodingTests: XCTestCase {
    // MARK: - Required cases from PLAN.md T0.3

    func testSP78Positive() {
        XCTAssertEqual(SMCDecoding.decode(type: "sp78", bytes: [0x3C, 0x80]), 60.5)
    }

    func testSP78Negative() {
        XCTAssertEqual(SMCDecoding.decode(type: "sp78", bytes: [0xFF, 0x00]), -1.0)
    }

    func testFPE2() {
        XCTAssertEqual(SMCDecoding.decode(type: "fpe2", bytes: [0x1F, 0x40]), 2000)
    }

    func testFLTLittleEndian() {
        XCTAssertEqual(SMCDecoding.decode(type: "flt ", bytes: [0x00, 0x00, 0x36, 0x42]), 45.5)
    }

    func testUI8() {
        XCTAssertEqual(SMCDecoding.decode(type: "ui8 ", bytes: [0x02]), 2)
    }

    func testUI32() {
        XCTAssertEqual(SMCDecoding.decode(type: "ui32", bytes: [0x00, 0x00, 0x01, 0x2C]), 300)
    }

    func testUnknownTypeReturnsNil() {
        XCTAssertNil(SMCDecoding.decode(type: "xyz ", bytes: [0x01, 0x02]))
    }

    // MARK: - Remaining supported types

    func testUI16() {
        XCTAssertEqual(SMCDecoding.decode(type: "ui16", bytes: [0x01, 0x00]), 256)
    }

    func testSI8() {
        XCTAssertEqual(SMCDecoding.decode(type: "si8 ", bytes: [0xFE]), -2)
    }

    func testSI16() {
        XCTAssertEqual(SMCDecoding.decode(type: "si16", bytes: [0xFF, 0xF0]), -16)
    }

    func testFP88() {
        XCTAssertEqual(SMCDecoding.decode(type: "fp88", bytes: [0x17, 0x80]), 23.5)
    }

    // MARK: - Generic spXY / fpXY parsing (T0.3 addendum, Intel sp87)

    func testSP87() {
        XCTAssertEqual(SMCDecoding.decode(type: "sp87", bytes: [0x02, 0xD1]), 5.6328125)
        XCTAssertEqual(SMCDecoding.decode(type: "sp87", bytes: [0x00, 0xB6]), 1.421875)
    }

    func testSP96() {
        XCTAssertEqual(SMCDecoding.decode(type: "sp96", bytes: [0x00, 0x40]), 1.0)
    }

    func testFP4CHexFractionDigit() {
        // fp4c: Y = 0xC = 12 -> /4096; 0x1000 = 4096 -> 1.0
        XCTAssertEqual(SMCDecoding.decode(type: "fp4c", bytes: [0x10, 0x00]), 1.0)
    }

    // MARK: - Failure modes

    func testTooFewBytesReturnsNil() {
        XCTAssertNil(SMCDecoding.decode(type: "sp78", bytes: [0x3C]))
        XCTAssertNil(SMCDecoding.decode(type: "fpe2", bytes: []))
        XCTAssertNil(SMCDecoding.decode(type: "flt ", bytes: [0x00, 0x00, 0x36]))
        XCTAssertNil(SMCDecoding.decode(type: "ui32", bytes: [0x00, 0x00, 0x01]))
        XCTAssertNil(SMCDecoding.decode(type: "ui8 ", bytes: []))
    }

    /// Type strings are exact 4-char FourCCs; a missing trailing space is unknown.
    func testTypeMustMatchExactly() {
        XCTAssertNil(SMCDecoding.decode(type: "flt", bytes: [0x00, 0x00, 0x36, 0x42]))
        XCTAssertNil(SMCDecoding.decode(type: "ui8", bytes: [0x02]))
    }
}
