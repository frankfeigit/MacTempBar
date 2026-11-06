import XCTest

@testable import MacTempBar

/// L10n table completeness and "跟随系统" resolution (T2.5 tests).
final class L10nTests: XCTestCase {
    func testBothLanguagesCoverExactlyAllKeys() {
        let keys = Set(L10n.Key.allCases.map(\.rawValue))
        for language in L10n.Language.allCases {
            let table = Set(L10n.tables[language]!.keys)
            XCTAssertEqual(table, keys, "\(language.rawValue): key set differs")
        }
    }

    func testNoEmptyStrings() {
        for language in L10n.Language.allCases {
            for (key, value) in L10n.tables[language]! {
                XCTAssertFalse(value.isEmpty, "\(language.rawValue)/\(key) is empty")
            }
        }
    }

    func testResolveLanguageFollowsSystem() {
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: true, choice: nil,
                                            preferredLanguages: ["zh-CN", "en"]), .zh)
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: true, choice: nil,
                                            preferredLanguages: ["zh-Hans-US"]), .zh)
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: true, choice: nil,
                                            preferredLanguages: ["en-US", "zh"]), .en)
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: true, choice: nil,
                                            preferredLanguages: []), .en)
    }

    func testResolveLanguageExplicitChoice() {
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: false, choice: .zh,
                                            preferredLanguages: ["en-US"]), .zh)
        XCTAssertEqual(L10n.resolveLanguage(followsSystem: false, choice: .en,
                                            preferredLanguages: ["zh-CN"]), .en)
    }

    func testLookupFallsBackToKeyRawValue() {
        // Sanity: every declared key resolves to its table entry, not the raw fallback.
        for key in L10n.Key.allCases {
            XCTAssertEqual(L10n.string(key, language: .en), L10n.tables[.en]![key.rawValue])
        }
    }
}
