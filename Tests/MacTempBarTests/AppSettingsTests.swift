import XCTest

@testable import MacTempBar

/// °F conversion and menu-bar toggle invariants (T2.5 tests).
@MainActor
final class AppSettingsTests: XCTestCase {
    private func makeSettings() -> AppSettings {
        let name = "AppSettingsTests.\(#function)"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        return AppSettings(defaults: suite)
    }

    func testFahrenheitConversion() {
        XCTAssertEqual(AppSettings.fahrenheit(fromCelsius: 0), 32, accuracy: 0.0001)
        XCTAssertEqual(AppSettings.fahrenheit(fromCelsius: 100), 212, accuracy: 0.0001)
        XCTAssertEqual(AppSettings.fahrenheit(fromCelsius: -40), -40, accuracy: 0.0001)
    }

    func testDisplayTemperatureFollowsUnit() {
        let settings = makeSettings()
        XCTAssertEqual(settings.displayTemperature(50), 50) // celsius: unchanged
        settings.unit = .fahrenheit
        XCTAssertEqual(settings.displayTemperature(50)!, 122, accuracy: 0.0001)
        XCTAssertNil(settings.displayTemperature(nil))
        XCTAssertEqual(settings.temperatureUnitSymbol, "°F")
    }

    func testLastMenuBarItemCannotBeTurnedOff() {
        let settings = makeSettings()
        settings.setShows(false, for: .cpu)
        settings.setShows(false, for: .gpu)
        settings.setShows(false, for: .power)
        settings.setShows(false, for: .fan)
        XCTAssertTrue(settings.showsFan, "the last visible item must stay on")

        settings.setShows(true, for: .cpu)
        settings.setShows(false, for: .fan)
        XCTAssertTrue(settings.showsCPU)
        XCTAssertFalse(settings.showsFan)
    }

    func testSettingsPersistAcrossInstances() {
        let suiteName = "AppSettingsTests.persist"
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)

        let first = AppSettings(defaults: suite)
        first.unit = .fahrenheit
        first.refreshInterval = 5
        first.languageChoice = .en
        first.setShows(false, for: .power)

        let second = AppSettings(defaults: suite)
        XCTAssertEqual(second.unit, .fahrenheit)
        XCTAssertEqual(second.refreshInterval, 5)
        XCTAssertEqual(second.languageChoice, .en)
        XCTAssertFalse(second.showsPower)
        suite.removePersistentDomain(forName: suiteName)
    }

    func testInvalidStoredIntervalFallsBack() {
        let suite = UserDefaults(suiteName: "AppSettingsTests.badInterval")!
        suite.set(7, forKey: "mtb.interval")
        XCTAssertEqual(AppSettings(defaults: suite).refreshInterval, 2)
        suite.removePersistentDomain(forName: "AppSettingsTests.badInterval")
    }
}
