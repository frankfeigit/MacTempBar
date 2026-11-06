import XCTest

@testable import SensorCore

/// Heuristic classification tests, driven by the real Fixtures dumps
/// (docs/HARDWARE.md §2 rules).
final class HeuristicClassifierTests: XCTestCase {
    private struct FixtureDump: Decodable {
        struct Entry: Decodable { let key: String; let type: String }
        struct Sensor: Decodable { let name: String }
        struct Machine: Decodable { let isAppleSilicon: Bool }
        let smc: [Entry]
        let hid: [Sensor]
        let machine: Machine
    }

    private static let machines = ["intel-mbp13", "m4-mini", "m4pro-mbp"]

    /// Repo root derived from this file's path (Tests/SensorCoreTests/...).
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func loadFixture(_ machine: String) throws -> FixtureDump {
        let url = repoRoot.appendingPathComponent("Fixtures/\(machine)/\(machine)-idle-1.json")
        return try JSONDecoder().decode(FixtureDump.self, from: try Data(contentsOf: url))
    }

    private func classify(_ machine: String) throws -> HeuristicClassifier.Result {
        let fixture = try loadFixture(machine)
        return HeuristicClassifier.classify(
            smcKeys: fixture.smc.map { (key: $0.key, type: $0.type) },
            hidNames: fixture.hid.map(\.name),
            isAppleSilicon: fixture.machine.isAppleSilicon
        )
    }

    // MARK: - Fixture-driven (T1.2 acceptance)

    func testEveryMachineFindsAtLeastOneCPUTemperatureSource() throws {
        for machine in Self.machines {
            let result = try classify(machine)
            XCTAssertFalse(result.cpuTempKeys.isEmpty, "\(machine): no CPU temperature source found")
        }
    }

    func testIntelFixtureClassification() throws {
        let result = try classify("intel-mbp13")
        XCTAssertEqual(result.cpuTempKeys.first, "TCXC", "TCXC must be the first Intel candidate")
        XCTAssertFalse(result.cpuTempKeys.contains("TC0D"), "TC0D is absent on this machine")
        XCTAssertEqual(result.gpuTempKeys, ["TCGC"])
        XCTAssertEqual(Set(result.fanKeys), ["FNum", "F0Ac", "F0Mn", "F0Mx"])
        XCTAssertTrue(result.hidCPUSensorNames.isEmpty, "Intel has no HID sensors")
    }

    func testAppleSiliconFixtureClassification() throws {
        for machine in ["m4-mini", "m4pro-mbp"] {
            let result = try classify(machine)
            XCTAssertTrue(result.cpuTempKeys.allSatisfy { $0.hasPrefix("Tp") || $0.hasPrefix("Te") })
            XCTAssertTrue(result.gpuTempKeys.allSatisfy { $0.hasPrefix("Tg") })
            XCTAssertFalse(result.gpuTempKeys.isEmpty, "\(machine): SMC Tg* keys expected")
            XCTAssertTrue(result.fanKeys.contains("FNum"))
            XCTAssertTrue(result.fanKeys.contains("F0Ac"))
            XCTAssertFalse(result.fanKeys.contains("D1Ac"), "non-fan keys must not match")
            XCTAssertFalse(result.hidCPUSensorNames.isEmpty, "\(machine): tdie sensors expected")
        }
    }

    // MARK: - Unit rules

    func testHIDExclusionsAndDeduplication() {
        let result = HeuristicClassifier.classify(
            smcKeys: [],
            hidNames: ["PMU tdie1", "PMU tdie1", "PMU tdie2", "PMU tcal", "PMU tdev1",
                       "gas gauge battery", "NAND CH0 temp"],
            isAppleSilicon: true
        )
        XCTAssertEqual(result.hidCPUSensorNames, ["PMU tdie1", "PMU tdie2"])
    }

    func testFanKeyFiltering() {
        let result = HeuristicClassifier.classify(
            smcKeys: ["FNum", "F0Ac", "F1Mn", "F0Mx", "D1Ac", "f000", "FAN#", "TCXC"]
                .map { (key: $0, type: "flt ") },
            hidNames: [],
            isAppleSilicon: false
        )
        XCTAssertEqual(result.fanKeys, ["FNum", "F0Ac", "F1Mn", "F0Mx"])
    }

    /// §2 defines no heuristic power rules; the chain is §3 / T1.4.
    func testPowerKeysAreEmpty() throws {
        for machine in Self.machines {
            XCTAssertTrue(try classify(machine).powerKeys.isEmpty)
        }
    }
}
