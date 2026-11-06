import Foundation

import ServiceManagement

import SensorCore

/// User settings (T2.5): persisted in `UserDefaults`, effective immediately.
///
/// Views bind to the `@Published` properties; StatusItemController observes
/// `objectWillChange` to re-render the menu bar and reconfigure the Sampler.
/// Temperature values stay in °C everywhere — `unit` only changes display.
@MainActor
final class AppSettings: ObservableObject {
    enum LanguageChoice: String, CaseIterable {
        case system, zh, en
    }

    enum TemperatureUnit: String, CaseIterable {
        case celsius, fahrenheit
    }

    enum CPUAggregate: String, CaseIterable {
        case average, maximum
    }

    /// The four menu-bar items, in display order.
    enum MenuItem: CaseIterable {
        case cpu, gpu, power, fan
    }

    static let allowedIntervals = [1, 2, 5]

    @Published var languageChoice: LanguageChoice { didSet { put(.language, languageChoice.rawValue) } }
    @Published var unit: TemperatureUnit { didSet { put(.unit, unit.rawValue) } }
    @Published var refreshInterval: Int { didSet { put(.interval, refreshInterval) } }
    @Published var showsCPU: Bool { didSet { put(.showsCPU, showsCPU) } }
    @Published var showsGPU: Bool { didSet { put(.showsGPU, showsGPU) } }
    @Published var showsPower: Bool { didSet { put(.showsPower, showsPower) } }
    @Published var showsFan: Bool { didSet { put(.showsFan, showsFan) } }
    /// Overrides the aggregate of the profile's first cpuTemp source.
    @Published var cpuAggregate: CPUAggregate { didSet { put(.cpuAggregate, cpuAggregate.rawValue) } }
    /// Launch-at-login state comes from `SMAppService`, not UserDefaults (T2.6).
    @Published private(set) var launchAtLoginStatus = SMAppService.mainApp.status
    /// Last register/unregister failure, shown under the switch; nil = none.
    @Published var launchAtLoginError: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        languageChoice = Self.enumValue(defaults, .language, LanguageChoice.self, .system)
        unit = Self.enumValue(defaults, .unit, TemperatureUnit.self, .celsius)
        let storedInterval = defaults.integer(forKey: Keys.interval.rawValue)
        refreshInterval = Self.allowedIntervals.contains(storedInterval) ? storedInterval : 2
        showsCPU = Self.boolValue(defaults, .showsCPU, fallback: true)
        showsGPU = Self.boolValue(defaults, .showsGPU, fallback: true)
        showsPower = Self.boolValue(defaults, .showsPower, fallback: true)
        showsFan = Self.boolValue(defaults, .showsFan, fallback: true)
        cpuAggregate = Self.enumValue(defaults, .cpuAggregate, CPUAggregate.self, .average)
    }

    // MARK: - Language & text

    /// Current UI language; "follow system" re-reads `Locale.preferredLanguages`.
    var language: L10n.Language {
        switch languageChoice {
        case .system:
            return L10n.resolveLanguage(followsSystem: true, choice: nil,
                                        preferredLanguages: Locale.preferredLanguages)
        case .zh: return .zh
        case .en: return .en
        }
    }

    /// One UI string in the current language.
    func string(_ key: L10n.Key) -> String {
        L10n.string(key, language: language)
    }

    // MARK: - Temperature display

    /// Display-only conversion; storage and computation always use °C.
    static func fahrenheit(fromCelsius celsius: Double) -> Double {
        celsius * 9 / 5 + 32
    }

    /// Converts a °C reading for display according to `unit` (nil stays nil).
    func displayTemperature(_ celsius: Double?) -> Double? {
        guard let celsius, unit == .fahrenheit else { return celsius }
        return Self.fahrenheit(fromCelsius: celsius)
    }

    var temperatureUnitSymbol: String { unit == .celsius ? "°C" : "°F" }

    // MARK: - Launch at login (T2.6)

    /// Switch state: registered (or waiting for the user's approval).
    var launchAtLogin: Bool {
        launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval
    }

    /// Re-reads the real service status; called when the settings window opens.
    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = SMAppService.mainApp.status
    }

    /// Registers/unregisters the app; failures surface under the switch.
    /// Ad-hoc signed builds may only work from `/Applications`.
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    // MARK: - Menu-bar toggles

    func shows(_ item: MenuItem) -> Bool {
        switch item {
        case .cpu: return showsCPU
        case .gpu: return showsGPU
        case .power: return showsPower
        case .fan: return showsFan
        }
    }

    /// Sets one toggle; the last visible item can never be switched off.
    func setShows(_ on: Bool, for item: MenuItem) {
        if !on, [showsCPU, showsGPU, showsPower, showsFan].filter({ $0 }).count <= 1 { return }
        switch item {
        case .cpu: showsCPU = on
        case .gpu: showsGPU = on
        case .power: showsPower = on
        case .fan: showsFan = on
        }
    }

    // MARK: - Persistence

    private enum Keys: String {
        case language = "mtb.language"
        case unit = "mtb.unit"
        case interval = "mtb.interval"
        case showsCPU = "mtb.showsCPU"
        case showsGPU = "mtb.showsGPU"
        case showsPower = "mtb.showsPower"
        case showsFan = "mtb.showsFan"
        case cpuAggregate = "mtb.cpuAggregate"
    }

    private func put(_ key: Keys, _ value: Any) {
        defaults.set(value, forKey: key.rawValue)
    }

    private static func enumValue<T: RawRepresentable>(_ defaults: UserDefaults, _ key: Keys,
                                                       _ type: T.Type, _ fallback: T) -> T
        where T.RawValue == String {
        guard let raw = defaults.string(forKey: key.rawValue), let value = T(rawValue: raw)
        else { return fallback }
        return value
    }

    /// Menu-bar items default to visible; the rest default to off.
    private static func boolValue(_ defaults: UserDefaults, _ key: Keys,
                                  fallback: Bool) -> Bool {
        defaults.object(forKey: key.rawValue) == nil ? fallback : defaults.bool(forKey: key.rawValue)
    }
}
