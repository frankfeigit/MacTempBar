import XCTest

import SensorCore

@testable import MacTempBar

/// Sleep/screen-lock recording rules (T2.7): nothing is recorded while
/// paused, and resuming leaves an all-nil gap point so the sparklines break
/// instead of drawing a straight line across the sleep window.
@MainActor
final class HistoryStoreTests: XCTestCase {
    /// A 60 s wall-clock gap between two recorded snapshots must split the
    /// series into two segments (sleep gap visible in the sparkline).
    func testSixtySecondGapSplitsSeriesInTwo() {
        let store = HistoryStore()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        store.record(snapshot(power: 10, at: t))
        store.record(snapshot(power: 11, at: t.addingTimeInterval(60)))
        let power = store.series(AppSettings(), now: t.addingTimeInterval(60)).first { $0.id == "power" }!
        let segments = SparklineView.segments(from: power.points, interval: power.interval)
        XCTAssertEqual(segments.count, 2)
    }

    /// Value, all-nil gap marker (75 s later), value (2 s after that):
    /// the gap must stay nil and split the line into exactly 2 segments.
    func testGapMarkerSplitsIntoTwoSegments() {
        let store = HistoryStore()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        store.record(snapshot(power: 10, at: t))
        store.record(gap(at: t.addingTimeInterval(75)))
        store.record(snapshot(power: 11, at: t.addingTimeInterval(77)))

        let power = store.series(AppSettings(), now: t.addingTimeInterval(77)).first { $0.id == "power" }!
        XCTAssertEqual(power.points.count, 3)
        XCTAssertNil(power.points[1].value)
        let segments = SparklineView.segments(from: power.points, interval: power.interval)
        XCTAssertEqual(segments.count, 2)
    }

    /// Two gap markers in a row (resume + wake-gap guard) collapse into one.
    func testConsecutiveGapMarkersCollapse() {
        let store = HistoryStore()
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        store.record(snapshot(power: 10, at: t))
        store.record(gap(at: t.addingTimeInterval(75)))
        store.record(gap(at: t.addingTimeInterval(76)))
        XCTAssertEqual(store.snapshots.count, 2)
    }

    /// Snapshots older than the 10-minute sparkline window are excluded from
    /// both plotted points and the min–max range text.
    func testSeriesFiltersSnapshotsOlderThanWindow() {
        let store = HistoryStore()
        let now = Date(timeIntervalSince1970: 1_700_001_000)
        store.record(snapshot(power: 99, at: now.addingTimeInterval(-900)))
        store.record(snapshot(power: 88, at: now.addingTimeInterval(-601)))
        store.record(snapshot(power: 20, at: now.addingTimeInterval(-600)))
        store.record(snapshot(power: 25, at: now))

        let power = store.series(AppSettings(), now: now).first { $0.id == "power" }!
        XCTAssertEqual(power.points.count, 2)
        XCTAssertEqual(power.minValue, 20)
        XCTAssertEqual(power.maxValue, 25)
        XCTAssertEqual(power.rangeText, "20.0–25.0W")
    }

    private func gap(at date: Date) -> Snapshot {
        Snapshot(date: date, cpuTemp: nil, cpuSource: nil, gpuTemp: nil, gpuSource: nil,
                 systemPowerW: nil, powerSource: nil, fans: [], details: [])
    }

    private func snapshot(power: Double?, at date: Date = Date()) -> Snapshot {
        Snapshot(date: date, cpuTemp: 50, cpuSource: "CPU", gpuTemp: 48, gpuSource: "GPU",
                 systemPowerW: power, powerSource: nil, fans: [], details: [])
    }

    func testRecordsNormallyWhenNotPaused() {
        let store = HistoryStore()
        store.record(snapshot(power: 10))
        store.record(snapshot(power: 11))
        XCTAssertEqual(store.snapshots.count, 2)
    }

    func testPausedStoreDropsSnapshots() {
        let store = HistoryStore()
        store.setPaused(true)
        store.record(snapshot(power: 10))
        XCTAssertTrue(store.snapshots.isEmpty)
    }

    func testResumeInsertsOneGapPoint() {
        let store = HistoryStore()
        store.record(snapshot(power: 10))
        store.setPaused(true)
        store.record(snapshot(power: 99)) // slept through this one
        store.setPaused(false)
        store.setPaused(false) // repeated unlock must not add a second gap
        store.record(snapshot(power: 12))

        XCTAssertEqual(store.snapshots.count, 3)
        let gap = store.snapshots[1]
        XCTAssertNil(gap.cpuTemp)
        XCTAssertNil(gap.gpuTemp)
        XCTAssertNil(gap.systemPowerW)
        XCTAssertTrue(gap.fans.isEmpty)
        XCTAssertEqual(store.snapshots[2].systemPowerW, 12)
    }

    /// The gap must reach every series, including the fan ones.
    func testGapSplitsEverySeriesIncludingFans() {
        let store = HistoryStore()
        store.record(snapshotWithFan(rpm: 2000))
        store.setPaused(true)
        store.setPaused(false)
        store.record(snapshotWithFan(rpm: 2100))

        let series = store.series(AppSettings())
        XCTAssertEqual(series.count, 4) // cpu, gpu, power, fan 1
        for metric in series {
            XCTAssertEqual(metric.points.count, 3)
            XCTAssertNil(metric.points[1].value, "\(metric.id) has no gap")
        }
    }

    func testGapPointSurvivesWindowTrimming() {
        let store = HistoryStore()
        store.record(snapshot(power: 10))
        store.setPaused(true)
        store.setPaused(false)
        // Fill to exactly capacity: trimming drops the pre-sleep point,
        // the gap must survive at the front of the window.
        for index in 1 ..< HistoryStore.capacity {
            store.record(snapshot(power: Double(index)))
        }
        XCTAssertEqual(store.snapshots.count, HistoryStore.capacity)
        XCTAssertEqual(store.snapshots.filter { $0.systemPowerW == nil }.count, 1)
    }

    private func snapshotWithFan(rpm: Double) -> Snapshot {
        Snapshot(date: Date(), cpuTemp: 50, cpuSource: "CPU", gpuTemp: 48, gpuSource: "GPU",
                 systemPowerW: 10, powerSource: nil,
                 fans: [FanReading(index: 1, rpm: rpm, min: nil, max: nil)], details: [])
    }
}
