import XCTest

import SensorCore

@testable import MacTempBar

/// Time-based line breaking (T2.7 follow-up): a gap larger than 2.5 × the
/// sampling interval splits the sparkline, so sleep/lock/stalls are visible.
final class SparklineViewTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// `count` points every `step` seconds starting at `offset` seconds.
    private func run(count: Int, offset: TimeInterval = 0, step: TimeInterval = 2,
                     value: Double = 50) -> [SparkPoint] {
        (0 ..< count).map {
            SparkPoint(date: start.addingTimeInterval(offset + Double($0) * step), value: value)
        }
    }

    func testContinuousPointsFormOneSegment() {
        let segments = SparklineView.segments(from: run(count: 11), interval: 2)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments.first?.count, 11)
    }

    /// 5 points at 2 s, a 60 s jump, 5 more points ⇒ two lines.
    func testTimeGapSplitsIntoTwoSegments() {
        var points = run(count: 5, offset: 0)
        points += run(count: 5, offset: 60)
        let segments = SparklineView.segments(from: points, interval: 2)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments.map(\.count), [5, 5])
    }

    /// Gaps up to 2.5 × the interval are normal jitter and must not split.
    func testSmallGapStaysOneSegment() {
        var points = run(count: 5, offset: 0)
        points += run(count: 5, offset: 4.5) // 2.25 × interval
        XCTAssertEqual(SparklineView.segments(from: points, interval: 2).count, 1)
    }

    /// The nil-gap rule still applies on its own.
    func testNilValueStillSplits() {
        var points = run(count: 4, offset: 0)
        points.append(SparkPoint(date: start.addingTimeInterval(8), value: nil))
        points += run(count: 4, offset: 10)
        XCTAssertEqual(SparklineView.segments(from: points, interval: 2).count, 2)
    }

    /// A single point is its own (invisible) segment, not glued to the run
    /// before it.
    func testSingleTrailingPointIsItsOwnSegment() {
        var points = run(count: 3, offset: 0)
        points += run(count: 1, offset: 90)
        let segments = SparklineView.segments(from: points, interval: 2)
        XCTAssertEqual(segments.map(\.count), [3, 1])
    }
}

/// X-axis range: grows out from the first sample, capped at 10 minutes.
final class MetricSeriesXDomainTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func series(_ ages: [TimeInterval]) -> MetricSeries {
        MetricSeries(id: "cpuTemp", title: "CPU", unit: "°C",
                     points: ages.map { SparkPoint(date: now.addingTimeInterval(-$0), value: 50) },
                     minSpan: 2, interval: 2, now: now)
    }

    func testNoDataHasNoRange() {
        XCTAssertNil(series([]).xDomain)
    }

    /// 2 minutes of data: the left edge sits on the first sample.
    func testRangeStartsAtFirstSampleWhenYoung() {
        let domain = series([120, 118, 116]).xDomain
        XCTAssertEqual(domain?.lowerBound, now.addingTimeInterval(-120))
        XCTAssertEqual(domain?.upperBound, now)
    }

    /// 15 minutes of data: capped at "now − 10 minutes".
    func testRangeCapsAtTenMinutes() {
        let domain = series([900, 600, 120]).xDomain
        XCTAssertEqual(domain?.lowerBound, now.addingTimeInterval(-600))
        XCTAssertEqual(domain?.upperBound, now)
    }

    /// One point: widen to 1 minute so the width is never 0.
    func testSinglePointWidensToOneMinute() {
        let domain = series([30]).xDomain
        XCTAssertEqual(domain?.lowerBound, now.addingTimeInterval(-90)) // 30 + 60
        XCTAssertEqual(domain?.upperBound, now)
    }
}

/// Menu-bar title format: `CPU 54° GPU 51° 10W FAN 0`, prefixes never
/// localized, hidden items leave no stray spaces.
@MainActor
final class MenuBarTitleTests: XCTestCase {
    private func makeSettings() -> AppSettings {
        let name = "MenuBarTitleTests.\(#function)"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        return AppSettings(defaults: suite)
    }

    private func snapshot(cpu: Double?, gpu: Double?, power: Double?, fan: Double?) -> Snapshot {
        Snapshot(date: Date(), cpuTemp: cpu, cpuSource: nil, gpuTemp: gpu, gpuSource: nil,
                 systemPowerW: power, powerSource: nil,
                 fans: fan.map { [FanReading(index: 0, rpm: $0, min: nil, max: nil)] } ?? [],
                 details: [])
    }

    func testFullTitle() {
        let title = StatusItemController.title(
            for: snapshot(cpu: 54, gpu: 51, power: 10, fan: 2400), settings: makeSettings())
        XCTAssertEqual(title, "CPU 54° GPU 51° 10W FAN 2400")
    }

    func testUnreadableValuesShowDashes() {
        let title = StatusItemController.title(
            for: snapshot(cpu: nil, gpu: nil, power: nil, fan: nil), settings: makeSettings())
        XCTAssertEqual(title, "CPU -- GPU -- -- FAN --")
    }

    /// °F mode: the "CPU" prefix must not read like a Celsius unit.
    func testFahrenheitKeepsPrefixes() {
        let settings = makeSettings()
        settings.unit = .fahrenheit
        let title = StatusItemController.title(
            for: snapshot(cpu: 35, gpu: nil, power: nil, fan: nil), settings: settings)
        XCTAssertEqual(title, "CPU 95° GPU -- -- FAN --")
    }

    func testHiddenItemsLeaveNoStraySpaces() {
        let settings = makeSettings()
        settings.showsCPU = false
        settings.showsGPU = false
        settings.showsPower = false
        let title = StatusItemController.title(
            for: snapshot(cpu: 54, gpu: 51, power: 10, fan: 2400), settings: settings)
        XCTAssertEqual(title, "FAN 2400")
    }

    /// A parked fan (0 rpm) is a real reading, not `FAN --`.
    func testParkedFanIsZero() {
        let title = StatusItemController.title(
            for: snapshot(cpu: nil, gpu: nil, power: nil, fan: 0), settings: makeSettings())
        XCTAssertTrue(title.hasSuffix("FAN 0"))
    }
}
