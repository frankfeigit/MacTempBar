import XCTest

@testable import SensorCore

/// T2.8: the dump format moved from sensorprobe into SensorCore unchanged —
/// pre-T2.8 fixture dumps must still decode, and the three new fields must
/// always be encoded (explicit `null` when absent).
final class DiagnosticsTests: XCTestCase {
    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/SensorCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("Fixtures/m4pro-mbp/\(name)")
    }

    func testPreT28FixtureDumpStillDecodes() throws {
        let data = try Data(contentsOf: fixture("m4pro-mbp-cpuload-1.json"))
        let dump = try JSONDecoder().decode(ProbeDump.self, from: data)
        XCTAssertFalse(dump.machine.hwModel.isEmpty)
        XCTAssertFalse(dump.smc.isEmpty)
        XCTAssertFalse(dump.hid.isEmpty)
        XCTAssertNotNil(dump.battery)
        XCTAssertNil(dump.appVersion)          // absent in old dumps
        XCTAssertNil(dump.matchedProfileId)
        XCTAssertNil(dump.recentSnapshots)
    }

    func testNewFieldsEncodeAsExplicitNull() throws {
        let dump = ProbeDump(timestamp: "2026-11-06T00:00:00Z", machine: .current,
                             smc: [], hid: [], ioreport: nil, battery: nil,
                             appVersion: nil, matchedProfileId: nil, recentSnapshots: nil)
        let json = String(data: try Diagnostics.encodeJSON(dump), encoding: .utf8)!
        XCTAssertTrue(json.contains(#""appVersion" : null"#))
        XCTAssertTrue(json.contains(#""matchedProfileId" : null"#))
        XCTAssertTrue(json.contains(#""recentSnapshots" : null"#))
        XCTAssertNoThrow(try JSONDecoder().decode(ProbeDump.self, from: Data(json.utf8)))
    }

    /// Snapshots survive the dump round trip (app export path).
    func testRecentSnapshotsRoundTrip() throws {
        let snapshot = Snapshot(date: Date(timeIntervalSince1970: 1_700_000_000),
                                cpuTemp: 55, cpuSource: "CPU", gpuTemp: nil, gpuSource: nil,
                                systemPowerW: 8.5, powerSource: nil,
                                fans: [FanReading(index: 0, rpm: 2000, min: nil, max: nil)],
                                details: [])
        let dump = ProbeDump(timestamp: "t", machine: .current, smc: [], hid: [],
                             ioreport: nil, battery: nil, appVersion: "1.0",
                             matchedProfileId: nil, recentSnapshots: [snapshot])
        let decoded = try JSONDecoder().decode(ProbeDump.self, from: try Diagnostics.encodeJSON(dump))
        XCTAssertEqual(decoded.recentSnapshots?.count, 1)
        XCTAssertEqual(decoded.recentSnapshots?.first?.cpuTemp, 55)
        XCTAssertEqual(decoded.recentSnapshots?.first?.fans.first?.rpm, 2000)
        XCTAssertEqual(decoded.appVersion, "1.0")
    }

    func testDefaultFileName() {
        let date = Date(timeIntervalSince1970: 0)
        let name = Diagnostics.defaultFileName(machine: .current, date: date)
        let model = MachineInfo.current.hwModel
        XCTAssertTrue(name.hasPrefix("MacTempBar-diagnostics-\(model)-"), name)
        XCTAssertTrue(name.hasSuffix(".json"), name)
        // yyyyMMdd-HHmmss in the machine's local timezone: 8 digits, dash, 6.
        let stamp = name.dropFirst("MacTempBar-diagnostics-\(model)-".count).dropLast(5)
        XCTAssertNotNil(stamp.range(of: #"^\d{8}-\d{6}$"#, options: .regularExpression), name)
    }
}
