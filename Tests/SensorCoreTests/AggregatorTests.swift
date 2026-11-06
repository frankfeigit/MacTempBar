import XCTest

@testable import SensorCore

/// Aggregator rules (docs/HARDWARE.md §1) and the fixture replay required
/// by T1.5.
final class AggregatorTests: XCTestCase {
    // MARK: - Helpers

    private func reading(_ key: String, _ value: Double?, bytes: [UInt8] = []) -> SensorReading {
        SensorReading(key: key, bytes: bytes, value: value)
    }

    private func smcSource(_ keys: [String], _ mode: MachineProfile.Aggregate = .avg,
                           label: String = "S") -> MachineProfile.TempSource {
        MachineProfile.TempSource(kind: .smc, keys: keys, namePattern: nil, aggregate: mode, label: label)
    }

    private func hidSource(_ pattern: String, _ mode: MachineProfile.Aggregate = .avg,
                           label: String = "H") -> MachineProfile.TempSource {
        MachineProfile.TempSource(kind: .hid, keys: nil, namePattern: pattern, aggregate: mode, label: label)
    }

    private func metric(_ sources: [MachineProfile.TempSource],
                        fallback: Bool = false,
                        holdSeconds: Double? = nil) -> MachineProfile.TempMetric {
        MachineProfile.TempMetric(sources: sources, fallbackToCpu: fallback, holdSeconds: holdSeconds)
    }

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Filtering (acceptance)

    func testOutOfRangeAndPlaceholderReadingsAreDropped() {
        let aggregator = Aggregator(alpha: 1.0)
        let placeholder = [UInt8]([0x00, 0x00, 0x20, 0x42])
        let cpu = metric([smcSource(["K1", "K2", "K3", "K4", "K5"])])
        let result = aggregator.sample(
            cpu: cpu, gpu: metric([]),
            smc: [reading("K1", 40.0, bytes: placeholder),   // 40.0 placeholder ⇒ drop
                  reading("K2", 40.0, bytes: [0, 0, 0x20, 0x43]), // real 40.0 ⇒ keep
                  reading("K3", -4.5),                        // range ⇒ drop
                  reading("K4", 200),                         // range ⇒ drop
                  reading("K5", nil)],                        // unreadable ⇒ drop
            hid: [], at: t0
        )
        XCTAssertEqual(result.cpu?.valueC, 40.0)
    }

    func testPlausibilityRanges() {
        XCTAssertTrue(Aggregator.isPlausibleTemperature(5))
        XCTAssertFalse(Aggregator.isPlausibleTemperature(4.9))
        XCTAssertFalse(Aggregator.isPlausibleTemperature(125.1))
        XCTAssertTrue(Aggregator.isPlausiblePower(0))
        XCTAssertFalse(Aggregator.isPlausiblePower(300.1))
        XCTAssertTrue(Aggregator.isPlausibleFanRPM(0), "parked fan is valid")
        XCTAssertFalse(Aggregator.isPlausibleFanRPM(10_001))
    }

    // MARK: - avg / max (acceptance)

    func testAvgAndMaxAggregation() throws {
        XCTAssertEqual(Aggregator.aggregate([40, 60], mode: .avg), 50)
        XCTAssertEqual(Aggregator.aggregate([40, 60], mode: .max), 60)
        XCTAssertNil(Aggregator.aggregate([], mode: .avg))
        XCTAssertNil(Aggregator.aggregate([], mode: .max))

        let aggregator = Aggregator(alpha: 1.0)
        let readings = [reading("A", 40), reading("B", 60)]
        let avg = aggregator.sample(cpu: metric([smcSource(["A", "B"], .avg)]), gpu: metric([]),
                                    smc: readings, hid: [], at: t0).cpu
        let maxResult = aggregator.sample(cpu: metric([smcSource(["A", "B"], .max)]), gpu: metric([]),
                                    smc: readings, hid: [], at: t0.addingTimeInterval(1)).cpu
        XCTAssertEqual(avg?.valueC, 50)
        XCTAssertEqual(maxResult?.valueC, 60)
    }

    // MARK: - EMA (acceptance)

    func testEMASmoothing() {
        XCTAssertEqual(Aggregator.smooth(previous: nil, 50, alpha: 0.3), 50, "first sample seeds")
        XCTAssertEqual(Aggregator.smooth(previous: 50, 70, alpha: 0.3), 56, accuracy: 1e-9)
    }

    func testEMAAppliedAcrossSamples() throws {
        let aggregator = Aggregator()  // alpha 0.3
        let cpu = metric([smcSource(["A"])])
        _ = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("A", 50)], hid: [], at: t0)
        let second = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("A", 70)],
                                       hid: [], at: t0.addingTimeInterval(1))
        XCTAssertEqual(try XCTUnwrap(second.cpu).valueC, 56, accuracy: 1e-9)
    }

    // MARK: - Stale detection (acceptance)

    func testStuckKeyExcludedAfterSixtyIdenticalSamples() {
        let aggregator = Aggregator(alpha: 1.0)  // alpha 1 keeps values exact
        let cpu = metric([smcSource(["STUCK", "MOVING"])])
        var last: Double?
        for tick in 1 ... 61 {
            let moving = 60.0 + Double(tick % 7)
            // STUCK never changes; MOVING does ⇒ §1 stuck detection fires.
            last = aggregator.sample(cpu: cpu, gpu: metric([]),
                                     smc: [reading("STUCK", 50), reading("MOVING", moving)],
                                     hid: [], at: t0.addingTimeInterval(TimeInterval(tick))).cpu?.valueC
            if tick < 60 {
                XCTAssertEqual(last!, (50 + moving) / 2, accuracy: 1e-9, "tick \(tick): both keys count")
            }
        }
        let moving = 60.0 + Double(61 % 7)
        XCTAssertEqual(last!, moving, accuracy: 1e-9, "STUCK must be excluded from tick 60 on")
    }

    func testConstantKeyWithoutSiblingChangesIsNotStale() {
        let aggregator = Aggregator(alpha: 1.0)
        let cpu = metric([smcSource(["ONLY"])])
        var last: Double?
        for tick in 1 ... 120 {
            last = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("ONLY", 50)],
                                     hid: [], at: t0.addingTimeInterval(TimeInterval(tick))).cpu?.valueC
        }
        XCTAssertEqual(last, 50, "no sibling changed ⇒ a constant reading is real, not stuck")
    }

    // MARK: - Hold & per-sample source switching

    func testHoldsLastValidForTenSecondsThenNil() {
        let aggregator = Aggregator(alpha: 1.0)
        let cpu = metric([smcSource(["A"])])
        let dead = [reading("A", nil)]
        _ = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("A", 50)], hid: [], at: t0)
        let held = aggregator.sample(cpu: cpu, gpu: metric([]), smc: dead, hid: [],
                                     at: t0.addingTimeInterval(9.9))
        XCTAssertEqual(held.cpu?.valueC, 50)
        let expired = aggregator.sample(cpu: cpu, gpu: metric([]), smc: dead, hid: [],
                                        at: t0.addingTimeInterval(10.1))
        XCTAssertNil(expired.cpu)
    }

    func testTemperatureSourceChosenPerSampleNotSticky() {
        let aggregator = Aggregator(alpha: 1.0)
        let cpu = metric([smcSource(["A"], .avg, label: "CPU (P + E cores)"),
                          hidSource("tdie", .avg, label: "SoC die (HID)")])
        let hid = [(name: "PMU tdie1", celsius: 44.0)]

        // Sample 1: SMC key invalid ⇒ HID fallback, its label is reported.
        let first = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("A", nil)],
                                      hid: hid, at: t0).cpu
        XCTAssertEqual(first?.label, "SoC die (HID)")
        XCTAssertEqual(first?.valueC, 44)
        // Sample 2: SMC key valid again ⇒ back to the first source immediately.
        let second = aggregator.sample(cpu: cpu, gpu: metric([]), smc: [reading("A", 50)],
                                       hid: hid, at: t0.addingTimeInterval(1)).cpu
        XCTAssertEqual(second?.label, "CPU (P + E cores)")
        XCTAssertEqual(second?.valueC, 50)
    }

    func testHIDDuplicatesGroupedByMaxAndPatternFiltered() {
        let aggregator = Aggregator(alpha: 1.0)
        let cpu = metric([hidSource("tdie", .avg, label: "H")])
        let result = aggregator.sample(
            cpu: cpu, gpu: metric([]), smc: [],
            hid: [(name: "PMU tdie1", celsius: 40.0),
                  (name: "PMU tdie1", celsius: 48.0),  // same name ⇒ group max
                  (name: "PMU tdie2", celsius: 60.0),
                  (name: "PMU tcal1", celsius: 99.0)], // pattern mismatch ⇒ ignored
            at: t0
        ).cpu
        XCTAssertEqual(result?.valueC, 54, "avg(max(tdie1)=48, tdie2=60)")
    }

    // MARK: - §1 hold-before-fallback source switching (2026-11-05 revision)

    func testHoldsActiveSourceThenSwitchesAndSwitchesBack() {
        let aggregator = Aggregator(alpha: 1.0)  // exact values
        let gpu = metric([smcSource(["G1"], .avg, label: "GPU"),
                          smcSource(["G2"], .avg, label: "GPU (nearby sensor)")], holdSeconds: 30)
        func sampleG1(_ g1: Double?, _ g2: Double, at date: Date) -> Aggregator.TemperatureResult? {
            aggregator.sample(cpu: metric([]), gpu: gpu, smc: [reading("G1", g1), reading("G2", g2)],
                              hid: [], at: date).gpu
        }
        // t0: both valid ⇒ primary active.
        var result = sampleG1(60, 62, at: t0)
        XCTAssertEqual(result?.label, "GPU")
        XCTAssertEqual(result?.valueC, 60)
        // t0+20: primary invalid but within holdSeconds ⇒ old value + label,
        // no switch even though the secondary source is valid.
        result = sampleG1(nil, 62, at: t0.addingTimeInterval(20))
        XCTAssertEqual(result?.label, "GPU")
        XCTAssertEqual(result?.valueC, 60)
        // t0+31: beyond hold ⇒ switch to the nearby sensor.
        result = sampleG1(nil, 63, at: t0.addingTimeInterval(31))
        XCTAssertEqual(result?.label, "GPU (nearby sensor)")
        XCTAssertEqual(result?.valueC, 63)
        // Primary valid again ⇒ switch back immediately (§1 rule 3).
        result = sampleG1(61, 63, at: t0.addingTimeInterval(32))
        XCTAssertEqual(result?.label, "GPU")
        XCTAssertEqual(result?.valueC, 61)
    }

    func testGPUFallbackToCpuLabel() {
        let aggregator = Aggregator(alpha: 1.0)
        let cpu = metric([smcSource(["A"], .avg, label: "CPU")])
        let gpu = metric([smcSource(["G"], .avg, label: "GPU")], fallback: true)
        let result = aggregator.sample(cpu: cpu, gpu: gpu, smc: [reading("A", 55), reading("G", nil)],
                                       hid: [], at: t0)
        XCTAssertEqual(result.gpu?.valueC, 55)
        XCTAssertEqual(result.gpu?.label, "≈CPU")
    }

    // MARK: - Hold timer & EMA under intermittent validity

    /// Tg valid once (45.5) then always invalid; TVMR constant 50, hold 30 s.
    func testHoldExpiresByTimestampAndSwitchesToNearbySensor() {
        let aggregator = Aggregator()
        let gpu = metric([smcSource(["Tg04"], .avg, label: "GPU"),
                          smcSource(["TVMR"], .max, label: "GPU (nearby sensor)")], holdSeconds: 30)
        func sample(t: Double, tg: Double?) -> Aggregator.TemperatureResult? {
            aggregator.sample(cpu: metric([]), gpu: gpu,
                              smc: [reading("Tg04", tg), reading("TVMR", 50)],
                              hid: [], at: t0.addingTimeInterval(t)).gpu
        }
        XCTAssertEqual(sample(t: 0, tg: 45.5)?.valueC, 45.5)
        for t in stride(from: 2.0, through: 30.0, by: 2.0) {
            let result = sample(t: t, tg: nil)
            XCTAssertEqual(result?.valueC, 45.5, "t=\(t): must hold the last EMA value")
            XCTAssertEqual(result?.label, "GPU", "t=\(t): must not switch inside the hold window")
        }
        let switched = sample(t: 32, tg: nil)
        XCTAssertEqual(switched?.label, "GPU (nearby sensor)", "t=32: beyond holdSeconds ⇒ switch")
        XCTAssertEqual(switched?.valueC, 50)
    }

    /// EMA seeded at 50; Tg valid every 3rd sample at 45.5 ⇒ EMA must chase down.
    func testEMAChasesDuringIntermittentValidity() {
        let aggregator = Aggregator()  // alpha 0.3
        let gpu = metric([smcSource(["Tg04"], .avg, label: "GPU")])
        var last: Aggregator.TemperatureResult?
        for i in 0 ..< 20 {
            last = aggregator.sample(cpu: metric([]), gpu: gpu,
                                     smc: [reading("Tg04", i == 0 ? 50 : (i % 3 == 0 ? 45.5 : nil))],
                                     hid: [], at: t0.addingTimeInterval(Double(i) * 2)).gpu
        }
        XCTAssertLessThan(try! XCTUnwrap(last?.valueC), 47,
                          "EMA must move toward 45.5 across intermittent valid samples")
    }

    // MARK: - Fixture replay (T1.5 test requirement)

    private struct Dump: Decodable {
        struct SMC: Decodable { let key: String; let hex: String; let value: Double? }
        struct HID: Decodable { let name: String; let celsius: Double }
        let smc: [SMC]
        let hid: [HID]
    }

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Feed idle-1…5, cpuload-1…5, gpuload-1…5 (1 s apart) through one
    /// Aggregator configured from the machine's profile.
    private func replay(_ machine: String) throws -> [(name: String, cpu: Double?, gpu: Double?)] {
        let profile = try XCTUnwrap(ProfileStore.all.first { $0.id == machine })
        let aggregator = Aggregator()
        var results: [(String, Double?, Double?)] = []
        for (index, group) in ["idle", "cpuload", "gpuload"].enumerated() {
            for shot in 1 ... 5 {
                let name = "\(machine)-\(group)-\(shot)"
                let url = repoRoot.appendingPathComponent("Fixtures/\(machine)/\(name).json")
                let dump = try JSONDecoder().decode(Dump.self, from: try Data(contentsOf: url))
                let readings = dump.smc.map {
                    SensorReading(key: $0.key,
                                  bytes: $0.hex.split(separator: " ").compactMap { UInt8($0, radix: 16) },
                                  value: $0.value)
                }
                let hid = dump.hid.map { (name: $0.name, celsius: $0.celsius) }
                let result = aggregator.sample(cpu: profile.cpuTemp, gpu: profile.gpuTemp,
                                               smc: readings, hid: hid,
                                               at: t0.addingTimeInterval(TimeInterval(index * 5 + shot)))
                results.append((name, result.cpu?.valueC, result.gpu?.valueC))
            }
        }
        return results
    }

    func testM4ProFixturesAlwaysYieldCPUTemperature() throws {
        let results = try replay("m4pro-mbp")
        XCTAssertEqual(results.count, 15)
        for sample in results {
            XCTAssertNotNil(sample.cpu, "\(sample.name): CPU temperature missing")
            XCTAssertNotNil(sample.gpu, "\(sample.name): GPU temperature missing")
            assertSane(sample)
        }
    }

    func testM4MiniFixturesAlwaysYieldCPUTemperature() throws {
        let results = try replay("m4-mini")
        XCTAssertEqual(results.count, 15)
        for sample in results {
            XCTAssertNotNil(sample.cpu, "\(sample.name): CPU temperature missing")
            assertSane(sample)
        }
        // idle-1 is the first sample: GPU keys are all invalid there and no
        // previous value exists, so nil is allowed (per the task).
        // cpuload-1: GPU keys are all invalid again, but idle-5 had data ⇒
        // the held value must be reused, never nil.
        let cpuload1 = try XCTUnwrap(results.first { $0.name.contains("cpuload-1") })
        let idle5 = try XCTUnwrap(results.first { $0.name.contains("idle-5") })
        XCTAssertEqual(cpuload1.gpu, idle5.gpu, "cpuload-1 must reuse idle-5's held GPU value")
        XCTAssertNotNil(cpuload1.gpu)
    }

    private func assertSane(_ sample: (name: String, cpu: Double?, gpu: Double?)) {
        if let cpu = sample.cpu {
            XCTAssertTrue(cpu > 5 && cpu < 125, "\(sample.name): CPU \(cpu) out of range")
        }
        if let gpu = sample.gpu {
            XCTAssertTrue(gpu > 5 && gpu < 125, "\(sample.name): GPU \(gpu) out of range")
        }
    }
}
