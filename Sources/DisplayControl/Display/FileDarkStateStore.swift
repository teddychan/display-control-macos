import Foundation

/// The pre-dark state as a JSON file in the app's Application Support folder. It lives outside
/// the settings suite on purpose: Backup & Restore must never carry a Dark display's state to
/// another Mac or another day.
///
/// macOS resets gamma when the app dies, but not brightness or auto-brightness, so this file is
/// what lets the next launch after a crash restore the display.
final class FileDarkStateStore: DarkStateStore {
    private let folder: URL
    private var file: URL { folder.appending(path: "dark-state.json") }

    init(folder: URL) {
        self.folder = folder
    }

    /// `~/Library/Application Support/<bundle id>`, so the Debug build keeps its own.
    static func appDefault() -> FileDarkStateStore {
        FileDarkStateStore(folder: URL.applicationSupportDirectory
            .appending(path: AppIdentity.bundleID, directoryHint: .isDirectory))
    }

    func load() -> SavedDarkState? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(SavedDarkState.self, from: data)
    }

    func save(_ state: SavedDarkState) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }

    /// Removes the file, and the folder when nothing else is in it, so a Light display leaves
    /// nothing behind on disk.
    func clear() throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: file.path) {
            try fileManager.removeItem(at: file)
        }
        if (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fileManager.removeItem(at: folder)
        }
    }
}
