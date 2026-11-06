import CSensors

/// Charging direction derived from the battery current, with a ±0.05 A
/// deadband so sensor noise around zero is reported as `idle`.
public enum ChargeState: String {
    case charging
    case discharging
    case idle

    /// Classify `amperageA` (signed): `> 0.05` charging, `< -0.05` discharging,
    /// otherwise idle (the boundary values themselves are idle).
    public static func from(amperageA: Double) -> ChargeState {
        if amperageA > 0.05 { return .charging }
        if amperageA < -0.05 { return .discharging }
        return .idle
    }
}

/// One battery telemetry reading from the AppleSmartBattery registry entry.
/// Fields without a source property are zero; check `hasTelemetry` before
/// trusting the PowerTelemetryData values.
public struct BatteryTelemetry {
    public let hasTelemetry: Bool
    public let systemLoadW: Double        /* total system load, W */
    public let systemPowerInW: Double     /* adapter input, W */
    public let voltageV: Double
    public let amperageA: Double          /* signed; negative = discharging */
    public let externalConnected: Bool
    public let batteryInstalled: Bool     /* false = service but no physical battery (Mac mini) */

    /// Charging direction derived from `amperageA` (±0.05 A deadband);
    /// always `idle` when no physical battery is installed.
    public var chargeState: ChargeState {
        guard batteryInstalled else { return .idle }
        return ChargeState.from(amperageA: amperageA)
    }
}

/// Battery telemetry via AppleSmartBattery registry properties.
/// These properties are not public API; callers must have a fallback.
public struct BatteryTelemetrySource {
    /// Reads the properties once.
    /// - Returns: `nil` when there is no AppleSmartBattery service (e.g. Mac mini).
    public static func read() -> BatteryTelemetry? {
        var raw = CBattery()
        guard cbat_read(&raw) == 0 else { return nil }
        return BatteryTelemetry(
            hasTelemetry: raw.hasTelemetry != 0,
            systemLoadW: raw.systemLoadW,
            systemPowerInW: raw.systemPowerInW,
            voltageV: raw.voltageV,
            amperageA: raw.amperageA,
            externalConnected: raw.externalConnected != 0,
            batteryInstalled: raw.batteryInstalled != 0
        )
    }
}
