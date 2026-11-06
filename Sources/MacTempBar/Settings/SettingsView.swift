import SwiftUI

/// Settings window content (T2.5): plain `Form`, fixed width; every change
/// writes through to `AppSettings` and takes effect immediately.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Picker(settings.string(.languageLabel), selection: $settings.languageChoice) {
                Text(settings.string(.followSystem)).tag(AppSettings.LanguageChoice.system)
                Text(settings.string(.languageZh)).tag(AppSettings.LanguageChoice.zh)
                Text(settings.string(.languageEn)).tag(AppSettings.LanguageChoice.en)
            }
            Picker(settings.string(.unitLabel), selection: $settings.unit) {
                Text(settings.string(.unitCelsius)).tag(AppSettings.TemperatureUnit.celsius)
                Text(settings.string(.unitFahrenheit)).tag(AppSettings.TemperatureUnit.fahrenheit)
            }
            Picker(settings.string(.intervalLabel), selection: $settings.refreshInterval) {
                ForEach(AppSettings.allowedIntervals, id: \.self) { seconds in
                    Text("\(seconds) s").tag(seconds)
                }
            }
            Section(header: Text(settings.string(.menuBarLabel))) {
                Toggle(settings.string(.itemCPU), isOn: menuBarItem(.cpu))
                Toggle(settings.string(.itemGPU), isOn: menuBarItem(.gpu))
                Toggle(settings.string(.itemPower), isOn: menuBarItem(.power))
                Toggle(settings.string(.itemFan), isOn: menuBarItem(.fan))
            }
            Picker(settings.string(.cpuAggLabel), selection: $settings.cpuAggregate) {
                Text(settings.string(.aggAverage)).tag(AppSettings.CPUAggregate.average)
                Text(settings.string(.aggMaximum)).tag(AppSettings.CPUAggregate.maximum)
            }
            launchAtLoginRow
        }
        .padding(20)
        .frame(width: 340)
    }

    /// Launch-at-login switch driven by `SMAppService.mainApp.status` (T2.6),
    /// with approval hint and registration error below it.
    @ViewBuilder
    private var launchAtLoginRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(settings.string(.launchAtLogin), isOn: Binding(
                get: { settings.launchAtLogin },
                set: { settings.setLaunchAtLogin($0) }))
            if settings.launchAtLoginStatus == .requiresApproval {
                Text(settings.string(.launchAtLoginApproval))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            if let error = settings.launchAtLoginError {
                Text(settings.string(.launchAtLoginFailed) + error)
                    .font(.system(size: 11))
                    .foregroundColor(.red)
            }
        }
    }

    /// Toggle binding that enforces "at least one menu-bar item stays on".
    private func menuBarItem(_ item: AppSettings.MenuItem) -> Binding<Bool> {
        Binding(get: { settings.shows(item) },
                set: { settings.setShows($0, for: item) })
    }
}
