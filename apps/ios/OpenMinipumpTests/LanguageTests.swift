// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import OpenMinipump

final class LanguageTests: XCTestCase {
    override func tearDown() { Prefs.defaults.removeObject(forKey: Prefs.languageKey) }

    func testDeviceLanguageIsMatchedInOrder() {
        XCTAssertEqual(AppLanguage.resolve(["ru-DE", "de-DE"]), .ru)
        XCTAssertEqual(AppLanguage.resolve(["fr-FR", "it-CH", "en-US"]), .it)
        XCTAssertEqual(AppLanguage.resolve(["es-419"]), .es)
        XCTAssertEqual(AppLanguage.resolve(["nl_BE"]), .nl)
        XCTAssertEqual(AppLanguage.resolve(["de-AT", "en-US"]), .de)
    }

    func testUnknownLanguageFallsBackToEnglish() {
        XCTAssertEqual(AppLanguage.resolve(["ja-JP"]), .en)
        XCTAssertEqual(AppLanguage.resolve(["system"]), .en)
        XCTAssertEqual(AppLanguage.resolve([]), .en)
    }

    func testEveryLanguageIsInTheAppBundle() {
        let expected: [AppLanguage: String] = [
            .de: "Dringend niedrig", .en: "Urgent low", .es: "Muy baja (urgente)",
            .it: "Molto bassa (urgente)", .nl: "Dringend laag", .ru: "Критически низкая глюкоза",
        ]
        for language in AppLanguage.allCases where language != .system {
            Prefs.defaults.set(language.rawValue, forKey: Prefs.languageKey)
            XCTAssertEqual(L10n.tr("Dringend niedrig"), expected[language])
        }
    }

    /// "jue, 6" could be read as a date.
    func testHourIsAlwaysRecognisableAsTime() {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 6, minute: 40))!
        for language in [AppLanguage.es, .it, .nl, .ru] {
            Prefs.defaults.set(language.rawValue, forKey: Prefs.languageKey)
            XCTAssertTrue(SupplyFormat.day(date).hasSuffix("6:00"), SupplyFormat.day(date))
        }
        Prefs.defaults.set("de", forKey: Prefs.languageKey)
        XCTAssertTrue(SupplyFormat.day(date).hasSuffix("Uhr"), SupplyFormat.day(date))
    }

    /// Russian puts the arguments in another order (numbered placeholders).
    func testReorderedArguments() {
        Prefs.defaults.set("ru", forKey: Prefs.languageKey)
        XCTAssertEqual(L10n.tr("%@ an %d von %d Tagen unter %@", "Ночью", 3, 14, "70"), "Ночью: ниже 70 в 3 из 14 дней")
    }
}
