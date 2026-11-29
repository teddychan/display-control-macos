import Foundation

/// Runtime identity, read from the running bundle. `scripts/run.sh` builds a Debug copy named
/// "Display Control Debug" with the `.debug` bundle id, so names, settings and cleanup paths must
/// follow the bundle rather than release literals. Never fall back to the release identity: a
/// malformed bundle should stop rather than read or remove the installed app's state.
enum AppIdentity {
    /// The id Homebrew installs. The uninstall flow issues the cask token only for this id.
    static let releaseBundleID = "com.dragonapp.display-control"

    static let displayName = requiredString("CFBundleDisplayName")
    static let bundleID = requiredString("CFBundleIdentifier")

    private static let library = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library", directoryHint: .isDirectory)
    static let cachesDirectory = library
        .appending(path: "Caches/\(bundleID)", directoryHint: .isDirectory)
    static let logsDirectory = library
        .appending(path: "Logs/\(bundleID)", directoryHint: .isDirectory)
    static let httpStoragesDirectory = library
        .appending(path: "HTTPStorages/\(bundleID)", directoryHint: .isDirectory)

    private static func requiredString(_ key: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty else {
            preconditionFailure("Missing required bundle identity: \(key)")
        }
        return value
    }
}
