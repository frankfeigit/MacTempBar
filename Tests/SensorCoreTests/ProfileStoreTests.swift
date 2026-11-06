import XCTest

@testable import SensorCore

/// Profile loading and matching (T1.3 acceptance).
final class ProfileStoreTests: XCTestCase {
    private static let machines = ["intel-mbp13", "m4-mini", "m4pro-mbp"]

    private struct FixtureMachine: Decodable {
        let machine: MachineInfo
    }

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func machineInfo(from machine: String) throws -> MachineInfo {
        let url = repoRoot.appendingPathComponent("Fixtures/\(machine)/\(machine)-idle-1.json")
        return try JSONDecoder().decode(FixtureMachine.self, from: try Data(contentsOf: url)).machine
    }

    // MARK: - Acceptance: each fixture machine matches its profile

    func testFixtureMachinesMatchTheirProfiles() throws {
        for name in Self.machines {
            let info = try machineInfo(from: name)
            let profile = try XCTUnwrap(ProfileStore.profile(for: info), "no profile matched \(name)")
            XCTAssertEqual(profile.id, name)
        }
    }

    func testUnknownModelReturnsNil() throws {
        let json = #"""
        {"hwModel":"Mac42,42","cpuBrand":"M99","isAppleSilicon":true,
         "ncpu":1,"perfCoreCount":null,"macosVersion":"99.0"}
        """#
        let info = try JSONDecoder().decode(MachineInfo.self, from: Data(json.utf8))
        XCTAssertNil(ProfileStore.profile(for: info))
    }

    // MARK: - Schema decoding

    func testAllThreeProfilesDecode() throws {
        XCTAssertEqual(ProfileStore.all.map(\.id), Self.machines.sorted())
        for profile in ProfileStore.all {
            XCTAssertFalse(profile.cpuTemp.sources.isEmpty)
            XCTAssertFalse(profile.gpuTemp.sources.isEmpty)
            XCTAssertFalse(profile.systemPower.isEmpty)
            XCTAssertEqual(profile.fans.kind, .smc)
            XCTAssertEqual(profile.systemPower.first?.key, "PSTR", "PSTR is first everywhere")
        }
    }

    func testIntelProfileFields() throws {
        let intel = try XCTUnwrap(ProfileStore.all.first { $0.id == "intel-mbp13" })
        XCTAssertEqual(intel.match.arch, "x86_64")
        XCTAssertEqual(intel.cpuTemp.sources.first?.keys, ["TCXC"])
        XCTAssertEqual(intel.cpuTemp.sources[1].aggregate, .avg)
        XCTAssertEqual(intel.gpuTemp.fallbackToCpu, true)
        XCTAssertEqual(intel.systemPower.count, 4)
        XCTAssertEqual(intel.systemPower.last?.scope, "CPU only")
        XCTAssertEqual(intel.systemPower[2].field, "vi")
        XCTAssertNotNil(intel.details)
        XCTAssertEqual(intel.details?.first?.unit, "W")
    }

    func testAppleSiliconProfileFields() throws {
        let m4pro = try XCTUnwrap(ProfileStore.all.first { $0.id == "m4pro-mbp" })
        XCTAssertEqual(m4pro.match.arch, "arm64")
        XCTAssertEqual(m4pro.cpuTemp.sources.count, 2)
        XCTAssertEqual(m4pro.cpuTemp.sources[1].kind, .hid)
        XCTAssertEqual(m4pro.cpuTemp.sources[1].namePattern, "tdie")
        XCTAssertEqual(m4pro.gpuTemp.fallbackToCpu, false)
        XCTAssertEqual(m4pro.gpuTemp.holdSeconds, 30, "GPU hold covers the 9 s Tg dropout")
        XCTAssertEqual(m4pro.cpuTemp.holdSeconds, 10)
        XCTAssertEqual(m4pro.systemPower.map(\.kind), [.smc, .battery, .ioreport])
        XCTAssertEqual(m4pro.systemPower[2].scope, "SoC")
        XCTAssertEqual(m4pro.details?.first?.field, "cpu")
        let hidDetail = try XCTUnwrap(m4pro.details?.first { $0.kind == .hid })
        XCTAssertEqual(hidDetail.aggregate, .max)   // details entry with aggregate
    }
}
