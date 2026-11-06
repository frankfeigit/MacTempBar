import XCTest

@testable import SensorCore

/// Unit tests for the ±0.05 A deadband around zero current.
final class ChargeStateTests: XCTestCase {
    func testCharging() {
        XCTAssertEqual(ChargeState.from(amperageA: 1.2), .charging)
        XCTAssertEqual(ChargeState.from(amperageA: 0.06), .charging)
    }

    func testDischarging() {
        XCTAssertEqual(ChargeState.from(amperageA: -1.5), .discharging)
        XCTAssertEqual(ChargeState.from(amperageA: -0.06), .discharging)
    }

    func testIdleInsideDeadband() {
        XCTAssertEqual(ChargeState.from(amperageA: 0), .idle)
        XCTAssertEqual(ChargeState.from(amperageA: 0.04), .idle)
        XCTAssertEqual(ChargeState.from(amperageA: -0.04), .idle)
    }

    /// The boundary values themselves are idle (strict `>` / `<`).
    func testDeadbandBoundaries() {
        XCTAssertEqual(ChargeState.from(amperageA: 0.05), .idle)
        XCTAssertEqual(ChargeState.from(amperageA: -0.05), .idle)
    }

    func testTelemetryExposesChargeState() {
        let telemetry = BatteryTelemetry(
            hasTelemetry: false, systemLoadW: 0, systemPowerInW: 0,
            voltageV: 12, amperageA: -0.8, externalConnected: false, batteryInstalled: true
        )
        XCTAssertEqual(telemetry.chargeState, .discharging)
    }

    /// Mac mini: service present but no physical battery -> always idle,
    /// whatever the (bogus) current reads.
    func testNoBatteryInstalledIsAlwaysIdle() {
        let mini = BatteryTelemetry(
            hasTelemetry: true, systemLoadW: 4.51, systemPowerInW: 4.51,
            voltageV: 0, amperageA: -0.8, externalConnected: true, batteryInstalled: false
        )
        XCTAssertEqual(mini.chargeState, .idle)

        let charging = BatteryTelemetry(
            hasTelemetry: true, systemLoadW: 4.51, systemPowerInW: 4.51,
            voltageV: 0, amperageA: 2.0, externalConnected: true, batteryInstalled: false
        )
        XCTAssertEqual(charging.chargeState, .idle)
    }
}
