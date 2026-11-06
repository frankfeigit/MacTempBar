import XCTest

@testable import SensorCore

/// Codable round-trip test for the data model (T1.1 acceptance).
final class SnapshotTests: XCTestCase {
    func testCodableRoundTrip() throws {
        let snapshot = Snapshot(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            cpuTemp: 52.25,
            cpuSource: "CPU (P + E cores)",
            gpuTemp: nil,
            gpuSource: nil,
            systemPowerW: 18.5,
            powerSource: SourceLabel(kind: .smc, detail: "PSTR", scope: "system"),
            fans: [
                FanReading(index: 0, rpm: 2150, min: 1200, max: 7200),
                FanReading(index: 1, rpm: 0, min: nil, max: nil),
            ],
            details: [
                DetailReading(label: "TC0P", value: 51.0, unit: "C"),
                DetailReading(label: "PSTR", value: 18.5, unit: "W"),
            ]
        )

        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(Snapshot.self, from: data)

        XCTAssertEqual(decoded.date, snapshot.date)
        XCTAssertEqual(decoded.cpuTemp, 52.25)
        XCTAssertEqual(decoded.cpuSource, "CPU (P + E cores)")
        XCTAssertNil(decoded.gpuTemp)
        XCTAssertNil(decoded.gpuSource)
        XCTAssertEqual(decoded.systemPowerW, 18.5)
        XCTAssertEqual(decoded.powerSource, SourceLabel(kind: .smc, detail: "PSTR", scope: "system"))
        XCTAssertEqual(decoded.fans.count, 2)
        XCTAssertEqual(decoded.fans[0].rpm, 2150)
        XCTAssertEqual(decoded.fans[0].max, 7200)
        XCTAssertNil(decoded.fans[1].min)
        XCTAssertEqual(decoded.details.first { $0.label == "TC0P" }?.value, 51.0)
        XCTAssertEqual(decoded.details.first { $0.label == "PSTR" }?.unit, "W")
    }

    func testEmptySnapshotRoundTrip() throws {
        let snapshot = Snapshot(date: Date(timeIntervalSince1970: 0), cpuTemp: nil, cpuSource: nil,
                                gpuTemp: nil, gpuSource: nil,
                                systemPowerW: nil, powerSource: nil, fans: [], details: [])
        let decoded = try JSONDecoder().decode(Snapshot.self, from: try JSONEncoder().encode(snapshot))
        XCTAssertNil(decoded.cpuTemp)
        XCTAssertNil(decoded.powerSource)
        XCTAssertTrue(decoded.fans.isEmpty)
        XCTAssertTrue(decoded.details.isEmpty)
    }
}
