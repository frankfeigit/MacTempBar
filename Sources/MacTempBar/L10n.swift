import Foundation

/// All UI strings (T2.5): two tables (zh/en) with identical keys, selected by
/// AppSettings — no `.lproj`, so language switches take effect immediately.
/// Profile sensor labels ("CPU (P + E cores)", "SMC PSTR · system") and the
/// menu-bar C/G/W/F prefixes are deliberately not translated.
enum L10n {
    enum Language: String, CaseIterable {
        case zh
        case en
    }

    enum Key: String, CaseIterable {
        case power
        case fan
        case stopped
        case minWord
        case maxWord
        case allSensors
        case noDataSampling
        case settingsButton
        case exportDiagnostics
        case quit
        case settingsTitle
        case languageLabel
        case followSystem
        case languageZh
        case languageEn
        case unitLabel
        case unitCelsius
        case unitFahrenheit
        case intervalLabel
        case menuBarLabel
        case itemCPU
        case itemGPU
        case itemPower
        case itemFan
        case cpuAggLabel
        case aggAverage
        case aggMaximum
        case launchAtLogin
        case launchAtLoginFailed
        case launchAtLoginApproval
    }

    static func string(_ key: Key, language: Language) -> String {
        tables[language]![key.rawValue] ?? key.rawValue
    }

    /// "跟随系统": a `zh`-preferring locale gets Chinese, everything else English.
    static func resolveLanguage(followsSystem: Bool, choice: Language?,
                                preferredLanguages: [String]) -> Language {
        guard followsSystem else { return choice ?? .en }
        return preferredLanguages.first?.hasPrefix("zh") == true ? .zh : .en
    }

    /// Both tables must contain exactly all `Key` raw values (test-enforced).
    static let tables: [Language: [String: String]] = [
        .zh: [
            Key.power.rawValue: "功耗",
            Key.fan.rawValue: "风扇",
            Key.stopped.rawValue: "停转",
            Key.minWord.rawValue: "最低",
            Key.maxWord.rawValue: "最高",
            Key.allSensors.rawValue: "全部传感器",
            Key.noDataSampling.rawValue: "无数据（采样中…）",
            Key.settingsButton.rawValue: "设置…",
            Key.exportDiagnostics.rawValue: "导出诊断信息…",
            Key.quit.rawValue: "退出",
            Key.settingsTitle.rawValue: "设置",
            Key.languageLabel.rawValue: "界面语言",
            Key.followSystem.rawValue: "跟随系统",
            Key.languageZh.rawValue: "中文",
            Key.languageEn.rawValue: "English",
            Key.unitLabel.rawValue: "温度单位",
            Key.unitCelsius.rawValue: "°C",
            Key.unitFahrenheit.rawValue: "°F",
            Key.intervalLabel.rawValue: "刷新间隔",
            Key.menuBarLabel.rawValue: "菜单栏显示",
            Key.itemCPU.rawValue: "CPU",
            Key.itemGPU.rawValue: "GPU",
            Key.itemPower.rawValue: "功耗",
            Key.itemFan.rawValue: "风扇",
            Key.cpuAggLabel.rawValue: "CPU 温度",
            Key.aggAverage.rawValue: "平均值",
            Key.aggMaximum.rawValue: "最大值",
            Key.launchAtLogin.rawValue: "开机启动",
            Key.launchAtLoginFailed.rawValue: "注册失败：",
            Key.launchAtLoginApproval.rawValue: "请在「系统设置 → 通用 → 登录项」中允许。",
        ],
        .en: [
            Key.power.rawValue: "Power",
            Key.fan.rawValue: "Fan",
            Key.stopped.rawValue: "Stopped",
            Key.minWord.rawValue: "min",
            Key.maxWord.rawValue: "max",
            Key.allSensors.rawValue: "All sensors",
            Key.noDataSampling.rawValue: "No data (sampling…)",
            Key.settingsButton.rawValue: "Settings…",
            Key.exportDiagnostics.rawValue: "Export Diagnostics…",
            Key.quit.rawValue: "Quit",
            Key.settingsTitle.rawValue: "Settings",
            Key.languageLabel.rawValue: "Language",
            Key.followSystem.rawValue: "Follow system",
            Key.languageZh.rawValue: "中文",
            Key.languageEn.rawValue: "English",
            Key.unitLabel.rawValue: "Temperature unit",
            Key.unitCelsius.rawValue: "°C",
            Key.unitFahrenheit.rawValue: "°F",
            Key.intervalLabel.rawValue: "Refresh interval",
            Key.menuBarLabel.rawValue: "Menu bar items",
            Key.itemCPU.rawValue: "CPU",
            Key.itemGPU.rawValue: "GPU",
            Key.itemPower.rawValue: "Power",
            Key.itemFan.rawValue: "Fan",
            Key.cpuAggLabel.rawValue: "CPU temperature",
            Key.aggAverage.rawValue: "Average",
            Key.aggMaximum.rawValue: "Maximum",
            Key.launchAtLogin.rawValue: "Launch at login",
            Key.launchAtLoginFailed.rawValue: "Failed to register: ",
            Key.launchAtLoginApproval.rawValue: "Allow it in System Settings → General → Login Items.",
        ],
    ]
}
