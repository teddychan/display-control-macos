import Foundation
import Testing
@testable import DisplayControl

struct LocalizationTests {
    private let languages = ["en", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant"]

    private func keys(_ language: String) -> Set<String>? {
        guard let url = AppResources.stringsBundle.url(
            forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language
        ), let table = NSDictionary(contentsOf: url) as? [String: String] else { return nil }
        return Set(table.keys)
    }

    @Test func everyLanguageDefinesTheSameKeys() throws {
        let english = try #require(keys("en"))
        #expect(english.contains("app.menu.darkNow"))
        for language in languages.dropFirst() {
            #expect(keys(language) == english, "\(language)")
        }
    }

    /// A plural string from one language's stringsdict, formatted with that language's rules.
    private func plural(_ key: String, _ count: Int, in language: String) -> String? {
        guard let path = AppResources.stringsBundle.path(
            forResource: "Localizable", ofType: "stringsdict", inDirectory: nil, forLocalization: language
        ), let bundle = Bundle(path: (path as NSString).deletingLastPathComponent) else { return nil }
        let format = bundle.localizedString(forKey: key, value: "\u{0}", table: nil)
        guard format != "\u{0}" else { return nil }
        return String(format: format, locale: Locale(identifier: language), count)
    }

    /// Every language's minute strings, for 1 and for many (Russian also for 2 to 4).
    private static let minutes: [String: [Int: (choice: String, idle: String)]] = [
        "en": [1: ("1 Minute", "Goes dark after 1 minute idle"), 5: ("5 Minutes", "Goes dark after 5 minutes idle")],
        "es": [1: ("1 minuto", "Se oscurece tras 1 minuto de inactividad"),
               5: ("5 minutos", "Se oscurece tras 5 minutos de inactividad")],
        "fr": [1: ("1 minute", "S'assombrit après 1 minute d'inactivité"),
               5: ("5 minutes", "S'assombrit après 5 minutes d'inactivité")],
        "ja": [1: ("1分", "1分間操作がないと暗くなります"), 5: ("5分", "5分間操作がないと暗くなります")],
        "ko": [1: ("1분", "1분 동안 입력이 없으면 어두워집니다"), 5: ("5분", "5분 동안 입력이 없으면 어두워집니다")],
        "ru": [1: ("1 минуту", "Погаснет после 1 минуты бездействия"),
               2: ("2 минуты", "Погаснет после 2 минут бездействия"),
               5: ("5 минут", "Погаснет после 5 минут бездействия"),
               60: ("60 минут", "Погаснет после 60 минут бездействия")],
        "zh-Hans": [1: ("1 分钟", "闲置 1 分钟后变暗"), 5: ("5 分钟", "闲置 5 分钟后变暗")],
        "zh-Hant": [1: ("1 分鐘", "閒置 1 分鐘後變暗"), 5: ("5 分鐘", "閒置 5 分鐘後變暗")],
    ]

    /// Settings' Go dark after choices, for 1 and for many (Russian also for 2 to 4).
    private static let idleChoices: [String: [Int: String]] = [
        "en": [1: "1 minute idle", 5: "5 minutes idle"],
        "es": [1: "1 minuto de inactividad", 5: "5 minutos de inactividad"],
        "fr": [1: "1 minute d'inactivité", 5: "5 minutes d'inactivité"],
        "ja": [1: "1分間操作なし", 5: "5分間操作なし"],
        "ko": [1: "1분 동안 입력 없음", 5: "5분 동안 입력 없음"],
        "ru": [1: "1 минута бездействия", 2: "2 минуты бездействия", 5: "5 минут бездействия",
               60: "60 минут бездействия"],
        "zh-Hans": [1: "闲置 1 分钟", 5: "闲置 5 分钟"],
        "zh-Hant": [1: "閒置 1 分鐘", 5: "閒置 5 分鐘"],
    ]

    @Test func goDarkAfterChoicesUseEachLanguagesPlurals() {
        #expect(Set(Self.idleChoices.keys) == Set(languages))
        for (language, cases) in Self.idleChoices {
            for (count, expected) in cases {
                #expect(plural("app.general.goDarkAfter.minutes", count, in: language) == expected, "\(language) \(count)")
            }
        }
    }

    @Test func minuteStringsUseEachLanguagesPlurals() {
        #expect(Set(Self.minutes.keys) == Set(languages))
        for (language, cases) in Self.minutes {
            for (count, expected) in cases {
                #expect(plural("app.menu.dimAfter.minutes", count, in: language) == expected.choice, "\(language) \(count)")
                #expect(plural("app.menu.state.lightDetail", count, in: language) == expected.idle, "\(language) \(count)")
            }
        }
    }
}
