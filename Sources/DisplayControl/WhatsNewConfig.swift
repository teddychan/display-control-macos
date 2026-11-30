import Foundation
import DragonKit

enum WhatsNewConfig {
    /// No `version:` argument: the heading follows CFBundleShortVersionString, which the release
    /// tag is asserted against. Entries are L() keys translated in all eight languages.
    @MainActor
    static var content: WhatsNewContent {
        WhatsNewContent(
            date: "2026-11-30",
            summary: L("app.whatsNew.summary"),
            sections: [
                ChangeSection(kind: .added, entries: [
                    L("app.whatsNew.added1"),
                ]),
                ChangeSection(kind: .fixed, entries: [
                    L("app.whatsNew.fixed1"),
                    L("app.whatsNew.fixed2"),
                ]),
            ]
        )
    }
}
