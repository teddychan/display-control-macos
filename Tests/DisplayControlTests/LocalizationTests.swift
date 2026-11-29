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
}
