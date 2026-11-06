import XCTest

@testable import SensorCore

/// Power source selection and fallback (T1.4), mock-driven per docs/HARDWARE.md §3.
final class MetricResolverTests: XCTestCase {
    /// Fixed wattage per candidate detail; `dead` details fail the read.
    private final class MockPower {
        var fixed: [String: Double]
        var dead: Set<String>
        private(set) var calls: [String: Int] = [:]

        init(_ fixed: [String: Double], dead: Set<String> = []) {
            self.fixed = fixed
            self.dead = dead
        }

        func read(_ candidate: PowerCandidate, battery: BatteryTelemetry?) -> Double? {
            calls[candidate.detail, default: 0] += 1
            guard !dead.contains(candidate.detail), let value = fixed[candidate.detail] else { return nil }
            return value
        }
    }

    private func battery(installed: Bool = true, connected: Bool = false,
                         amperage: Double = -1.0) -> BatteryTelemetry {
        BatteryTelemetry(hasTelemetry: true, systemLoadW: 10, systemPowerInW: 30,
                         voltageV: 12, amperageA: amperage,
                         externalConnected: connected, batteryInstalled: installed)
    }

    private static let pstr = PowerCandidate(kind: .smc, detail: "PSTR", scope: "system")
    private static let pdtr = PowerCandidate(kind: .smc, detail: "PDTR", scope: "system")
    private static let pcpt = PowerCandidate(kind: .smc, detail: "PCPT", scope: "CPU only")
    private static let vi = PowerCandidate(kind: .battery, detail: "vi", scope: "system")
    private static let systemLoad = PowerCandidate(kind: .battery, detail: "systemLoad", scope: "system")
    private static let soc = PowerCandidate(kind: .ioreport, detail: "soc", scope: "SoC")

    // MARK: - Acceptance: fallback and total failure

    func testFallsBackWhenPreferredSourceFails() {
        let mock = MockPower(["PSTR": 40, "PDTR": 30], dead: ["PSTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.pdtr], isAppleSilicon: false)

        // Tick 1 fails on PSTR and moves on; selection on the 3rd good PDTR read.
        for _ in 1 ..< 4 { XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read)) }
        let result = resolver.sample(battery: nil, reference: nil, read: mock.read)
        XCTAssertEqual(result?.value, 30)
        XCTAssertEqual(result?.source.detail, "PDTR")
    }

    func testReturnsNilWhenAllSourcesFail() {
        let mock = MockPower(["PSTR": 40, "PDTR": 30], dead: ["PSTR", "PDTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.pdtr], isAppleSilicon: false)
        for _ in 0 ..< 30 {
            XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read))
        }
    }

    func testReselectsAfterTenConsecutiveFailures() {
        let mock = MockPower(["PSTR": 40, "PDTR": 25])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.pdtr], isAppleSilicon: false)

        // PSTR selected on tick 3, keeps resolving through tick 5.
        for _ in 1 ..< 3 { XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read)) }
        XCTAssertEqual(resolver.sample(battery: nil, reference: nil, read: mock.read)?.value, 40)
        mock.dead = ["PSTR"]
        for _ in 0 ..< 10 { XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read)) }
        // Re-probe: PSTR fails once, then PDTR needs 3 good reads.
        XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read))
        for _ in 1 ..< 3 { XCTAssertNil(resolver.sample(battery: nil, reference: nil, read: mock.read)) }
        let result = resolver.sample(battery: nil, reference: nil, read: mock.read)
        XCTAssertEqual(result?.value, 25)
        XCTAssertEqual(result?.source.detail, "PDTR")
    }

    // MARK: - §3 gating: SystemLoad and V×I

    func testIntelNeverUsesSystemLoad() {
        let mock = MockPower(["PSTR": 40, "systemLoad": 50, "PCPT": 25], dead: ["PSTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.systemLoad, Self.pcpt],
                                      isAppleSilicon: false)
        var labels: [String] = []
        for _ in 0 ..< 30 {
            if let result = resolver.sample(battery: battery(), reference: nil, read: mock.read) {
                labels.append(result.source.detail)
            }
        }
        XCTAssertFalse(labels.contains("systemLoad"), "Intel must never select SystemLoad")
        XCTAssertEqual(labels.last, "PCPT")
        XCTAssertEqual(mock.calls["systemLoad"] ?? 0, 0, "gated sources must not even be read")
    }

    func testVoltageTimesCurrentNeverUsedWithoutPhysicalBattery() {
        let mock = MockPower(["PSTR": 40, "vi": 20, "soc": 15], dead: ["PSTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.vi, Self.soc], isAppleSilicon: true)
        var labels: [String] = []
        for _ in 0 ..< 30 {
            // Mac mini: service present, negative-ish current, but no battery.
            if let result = resolver.sample(battery: battery(installed: false, amperage: -2),
                                            reference: nil, read: mock.read) {
                labels.append(result.source.detail)
            }
        }
        XCTAssertFalse(labels.contains("vi"), "no physical battery ⇒ V×I unavailable")
        XCTAssertEqual(labels.last, "soc")
    }

    func testVoltageTimesCurrentNeverUsedWhilePluggedIn() {
        let mock = MockPower(["PSTR": 40, "vi": 20, "soc": 15], dead: ["PSTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.vi, Self.soc], isAppleSilicon: true)
        var labels: [String] = []
        for _ in 0 ..< 30 {
            // Plugged in with a negative current (-0.11 A quirk, §3).
            if let result = resolver.sample(battery: battery(connected: true, amperage: -2),
                                            reference: nil, read: mock.read) {
                labels.append(result.source.detail)
            }
        }
        XCTAssertFalse(labels.contains("vi"), "plugged in ⇒ V×I unavailable even with negative current")
        XCTAssertEqual(labels.last, "soc")
    }

    func testVoltageTimesCurrentUsedWhenDischargingOnBattery() {
        let mock = MockPower(["vi": 18, "soc": 15])
        let resolver = MetricResolver(candidates: [Self.vi, Self.soc], isAppleSilicon: true)
        for _ in 1 ..< 3 {
            XCTAssertNil(resolver.sample(battery: battery(connected: false, amperage: -2),
                                         reference: nil, read: mock.read))
        }
        let result = resolver.sample(battery: battery(connected: false, amperage: -2),
                                     reference: nil, read: mock.read)
        XCTAssertEqual(result?.value, 18)
        XCTAssertEqual(result?.source.detail, "vi")
    }

    // MARK: - §3 SystemLoad low-refresh detection

    func testSystemLoadWithFiveIdenticalSamplesAgainstMovingReferenceIsRejected() {
        let mock = MockPower(["systemLoad": 42, "soc": 12])
        let resolver = MetricResolver(candidates: [Self.systemLoad, Self.soc], isAppleSilicon: true)

        // Ticks 1–3: SystemLoad selected; ticks 3–4 resolve 42 W.
        XCTAssertNil(resolver.sample(battery: battery(), reference: 1, read: mock.read))
        XCTAssertNil(resolver.sample(battery: battery(), reference: 2, read: mock.read))
        XCTAssertEqual(resolver.sample(battery: battery(), reference: 3, read: mock.read)?.value, 42)
        XCTAssertEqual(resolver.sample(battery: battery(), reference: 4, read: mock.read)?.value, 42)
        // Tick 5: 5th identical sample while the reference moved ⇒ low refresh.
        XCTAssertNil(resolver.sample(battery: battery(), reference: 5, read: mock.read))

        // Re-probe skips SystemLoad permanently; IOReport SoC takes over.
        for _ in 1 ..< 3 {
            XCTAssertNil(resolver.sample(battery: battery(), reference: 6, read: mock.read))
        }
        let result = resolver.sample(battery: battery(), reference: 7, read: mock.read)
        XCTAssertEqual(result?.value, 12)
        XCTAssertEqual(result?.source.detail, "soc")
        for _ in 0 ..< 20 {
            let later = resolver.sample(battery: battery(), reference: 8, read: mock.read)
            XCTAssertEqual(later?.source.detail, "soc", "SystemLoad must never be re-selected")
        }
    }

    func testSystemLoadStaysSelectedWhenReferenceIsStatic() {
        let mock = MockPower(["PSTR": 40, "systemLoad": 50], dead: ["PSTR"])
        let resolver = MetricResolver(candidates: [Self.pstr, Self.systemLoad], isAppleSilicon: true)
        var values: [Double] = []
        for _ in 0 ..< 30 {
            // No PSTR/IOReport signal (reference nil): identical values are fine.
            if let result = resolver.sample(battery: battery(), reference: nil, read: mock.read) {
                values.append(result.value)
            }
        }
        XCTAssertEqual(Set(values), [50])
        XCTAssertFalse(values.isEmpty)
    }

    // MARK: - Profile wiring

    func testProfileChainMatchesHardwareDocOrder() throws {
        let intel = try XCTUnwrap(ProfileStore.all.first { $0.id == "intel-mbp13" })
        let chain = MetricResolver(profile: intel, isAppleSilicon: false)
        _ = chain // compiles; chain contents asserted via the Intel gating test above
        XCTAssertEqual(intel.systemPower.compactMap(PowerCandidate.init).map(\.detail),
                       ["PSTR", "PDTR", "vi", "PCPT"])
        let m4pro = try XCTUnwrap(ProfileStore.all.first { $0.id == "m4pro-mbp" })
        XCTAssertEqual(m4pro.systemPower.compactMap(PowerCandidate.init).map(\.detail),
                       ["PSTR", "systemLoad", "soc"])
    }
}
