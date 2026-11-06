import Foundation

/// One entry of a system-power fallback chain (docs/HARDWARE.md §3).
public struct PowerCandidate: Hashable {
    public let kind: SourceKind
    /// SMC key or battery/ioreport field name, e.g. "PSTR", "vi", "systemLoad".
    public let detail: String
    /// "system" / "SoC" / "CPU only".
    public let scope: String

    public init(kind: SourceKind, detail: String, scope: String) {
        self.kind = kind
        self.detail = detail
        self.scope = scope
    }

    /// Wraps a profile `systemPower` entry; `nil` when it names no key/field.
    public init?(_ source: MachineProfile.PowerSource) {
        guard let detail = source.key ?? source.field else { return nil }
        self.init(kind: source.kind, detail: detail, scope: source.scope)
    }

    var isSystemLoad: Bool { kind == .battery && detail == "systemLoad" }
    var isVoltageTimesCurrent: Bool { kind == .battery && detail == "vi" }
}

/// Picks and holds the system-power source (docs/HARDWARE.md §3).
///
/// Selection: try candidates in profile order; the first one with 3
/// consecutive plausible readings wins. While selected, 10 consecutive
/// read failures trigger re-selection from the top of the chain.
/// §3 gating: V×I only while discharging on battery power; SystemLoad is
/// Intel-forbidden and dropped once detected as low-refresh-rate.
/// Temperature metrics get their source selection from the Aggregator (T1.5).
public final class MetricResolver {
    static let goodReadsNeeded = 3
    static let maxConsecutiveFailures = 10
    /// Identical SystemLoad samples that, with a moving reference, mean
    /// the value is just a slow refresh (docs/HARDWARE.md §3).
    static let staleSampleLimit = 5

    public struct Resolution {
        public let value: Double
        public let source: SourceLabel
    }

    private let candidates: [PowerCandidate]
    private let isAppleSilicon: Bool

    private var nextIndex = 0
    private var goodStreak = 0
    private var selected: Int?
    private var failStreak = 0

    // SystemLoad low-refresh detection (permanent once detected).
    private var staleValue: Double?
    private var staleCount = 0
    private var referenceChangedDuringStale = false
    private var lastReference: Double?
    private var systemLoadLowRefresh = false

    /// - Parameter candidates: fallback chain in priority order (never empty).
    public init(candidates: [PowerCandidate], isAppleSilicon: Bool) {
        precondition(!candidates.isEmpty)
        self.candidates = candidates
        self.isAppleSilicon = isAppleSilicon
    }

    /// The chain from a profile's `systemPower` array.
    public convenience init(profile: MachineProfile, isAppleSilicon: Bool) {
        self.init(candidates: profile.systemPower.compactMap(PowerCandidate.init),
                  isAppleSilicon: isAppleSilicon)
    }

    /// Feed one sampling tick.
    /// - Parameters:
    ///   - battery: current battery telemetry, `nil` when no service.
    ///   - reference: current PSTR or IOReport reading, used only for the
    ///     SystemLoad staleness check; `nil` when neither is available.
    ///   - read: returns the candidate's wattage, `nil` on failure.
    /// - Returns: the resolved wattage and its source, or `nil` while no
    ///   source is selected (still probing, or the selected one failed).
    public func sample(battery: BatteryTelemetry?, reference: Double?,
                       read: (PowerCandidate, BatteryTelemetry?) -> Double?) -> Resolution? {
        if let index = selected {
            return sampleSelected(index, battery: battery, reference: reference, read: read)
        }
        return probe(battery: battery, reference: reference, read: read)
    }

    // MARK: - Selected source

    private func sampleSelected(_ index: Int, battery: BatteryTelemetry?, reference: Double?,
                                read: (PowerCandidate, BatteryTelemetry?) -> Double?) -> Resolution? {
        let candidate = candidates[index]
        // Gating can flip while selected (charger plugged in, staleness found):
        // the value is invalid now, re-select immediately.
        guard isAvailable(candidate, battery: battery) else {
            resetToTrial()
            return nil
        }
        guard let value = read(candidate, battery), isPlausible(value) else {
            failStreak += 1
            if failStreak >= Self.maxConsecutiveFailures { resetToTrial() }
            return nil
        }
        failStreak = 0
        trackStaleness(of: candidate, value: value, reference: reference)
        if candidate.isSystemLoad, systemLoadLowRefresh {
            resetToTrial()
            return nil
        }
        return Resolution(value: value, source: label(for: candidate))
    }

    // MARK: - Probing

    private func probe(battery: BatteryTelemetry?, reference: Double?,
                       read: (PowerCandidate, BatteryTelemetry?) -> Double?) -> Resolution? {
        guard let index = nextAvailableIndex(battery: battery) else { return nil }
        let candidate = candidates[index]
        guard let value = read(candidate, battery), isPlausible(value) else {
            advanceTrial(from: index)
            return nil
        }
        trackStaleness(of: candidate, value: value, reference: reference)
        if candidate.isSystemLoad, systemLoadLowRefresh {
            advanceTrial(from: index)
            return nil
        }
        goodStreak += 1
        guard goodStreak >= Self.goodReadsNeeded else { return nil }
        selected = index
        failStreak = 0
        return Resolution(value: value, source: label(for: candidate))
    }

    /// First available candidate at or after `nextIndex` (wrapping); gated
    /// candidates are skipped without counting as failures.
    private func nextAvailableIndex(battery: BatteryTelemetry?) -> Int? {
        for offset in 0 ..< candidates.count {
            let index = (nextIndex + offset) % candidates.count
            if isAvailable(candidates[index], battery: battery) { return index }
        }
        return nil
    }

    private func advanceTrial(from index: Int) {
        nextIndex = (index + 1) % candidates.count
        goodStreak = 0
    }

    private func resetToTrial() {
        selected = nil
        goodStreak = 0
        failStreak = 0
        nextIndex = 0
    }

    // MARK: - Rules (docs/HARDWARE.md §3)

    private func isAvailable(_ candidate: PowerCandidate, battery: BatteryTelemetry?) -> Bool {
        switch candidate.kind {
        case .smc, .ioreport: return true
        case .hid: return false
        case .battery:
            if candidate.isSystemLoad {
                // Intel never uses SystemLoad; drop it once seen as low refresh.
                return isAppleSilicon && !systemLoadLowRefresh
            }
            if candidate.isVoltageTimesCurrent {
                // Only while truly discharging on a physical battery: current
                // can be slightly negative even when plugged in.
                guard let battery, battery.batteryInstalled else { return false }
                return battery.chargeState == .discharging && !battery.externalConnected
            }
            return false
        }
    }

    private func isPlausible(_ value: Double) -> Bool {
        value.isFinite && value > 0 && value < 1000
    }

    /// Count consecutive identical SystemLoad samples; 5 of them while the
    /// reference (PSTR / IOReport) moved ⇒ permanently low refresh rate.
    private func trackStaleness(of candidate: PowerCandidate, value: Double, reference: Double?) {
        defer { lastReference = reference }
        guard candidate.isSystemLoad, !systemLoadLowRefresh else { return }
        if value == staleValue {
            staleCount += 1
            if reference != lastReference { referenceChangedDuringStale = true }
        } else {
            staleValue = value
            staleCount = 1
            referenceChangedDuringStale = false
        }
        if staleCount >= Self.staleSampleLimit, referenceChangedDuringStale {
            systemLoadLowRefresh = true
        }
    }

    private func label(for candidate: PowerCandidate) -> SourceLabel {
        SourceLabel(kind: candidate.kind, detail: candidate.detail, scope: candidate.scope)
    }
}
