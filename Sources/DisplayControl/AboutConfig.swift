import Foundation
import DragonKit

enum AboutConfig {
    /// Values only; DragonKit owns every row title, symbol and the order (`AboutContent`).
    /// The Website path equals the repository name in the Support row (CONFORMANCE §R15).
    @MainActor
    static var content: AboutContent {
        AboutContent(
            appName: AppIdentity.displayName,
            versionString: DragonAbout.versionString(),
            copyright: DragonAbout.copyright(years: "2026", holder: "Teddy Chan"),
            websiteURL: URL(string: "https://www.dragonapp.com/display-control-macos/")!,
            supportURL: URL(string: "https://github.com/teddychan/display-control-macos/issues")!,
            licensesURL: URL(string: "https://www.dragonapp.com/display-control-macos/licenses/")!,
            license: "MIT",
            // Sparkle.framework ships inside the app through DragonKitUpdates.
            attributions: [
                Attribution(name: "Sparkle", license: "MIT"),
            ]
        )
    }
}
