import Foundation

/// Locates the app's own SwiftPM resource bundle (its `.lproj` strings). In a packaged `.app`
/// the bundle sits in `Contents/Resources`, which SwiftPM's `.module` accessor misses and traps
/// on, so look there first and fall back to `.module` for `swift build` / `swift test`.
enum AppResources {
    static let stringsBundle: Bundle = {
        let bundleName = "DisplayControl_DisplayControl.bundle"
        final class Anchor {}
        let candidates = [
            Bundle.main.resourceURL,
            Bundle(for: Anchor.self).resourceURL,
            Bundle(for: Anchor.self).bundleURL,
        ]
        for base in candidates {
            if let url = base?.appendingPathComponent(bundleName),
               let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return .module
    }()
}
