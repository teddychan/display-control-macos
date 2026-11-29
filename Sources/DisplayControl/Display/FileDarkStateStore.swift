import Foundation

/// The pre-dark state as a JSON file in the app's Application Support folder. It lives outside
/// the settings suite on purpose: Backup & Restore must never carry a Dark display's state to
/// another Mac or another day.
///
/// macOS resets gamma when the app dies, but not brightness or auto-brightness, so this file is
/// what lets the next launch after a crash restore the display.
final class FileDarkStateStore: DarkStateStore {
    private let folder: URL
    private static let fileName = "dark-state.json"
    private var file: URL { folder.appending(path: Self.fileName) }

    init(folder: URL) {
        self.folder = folder
    }

    /// `~/Library/Application Support/<bundle id>`, so the Debug build keeps its own.
    static func appDefault() -> FileDarkStateStore {
        FileDarkStateStore(folder: folder(in: URL.applicationSupportDirectory, bundleID: AppIdentity.bundleID))
    }

    static func folder(in applicationSupport: URL, bundleID: String) -> URL {
        applicationSupport.appending(path: bundleID, directoryHint: .isDirectory)
    }

    /// Uninstall removes the folder, but only once nothing is saved in it: Quit restores the
    /// display first, and a state it could not restore, or can't read, stays for the next launch.
    /// Light's `clear()` already removes an empty folder; this also takes whatever else was left
    /// in it. Everything runs relative to the folder opened once without following a symlink,
    /// and anything but plain files (a subfolder) keeps the folder. The state file itself is
    /// never removed here, even when it appears after the check: a copy launched meanwhile may
    /// just have saved it, and then the folder stays.
    func removeFolderIfNothingSaved() {
        let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return }
        defer { close(dir) }
        // Nothing saved only when the entry is certainly absent. Anything there, readable or not,
        // keeps the folder, and is never opened: the check must not follow a link or block.
        var entry = stat()
        guard fstatat(dir, Self.fileName, &entry, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { return }
        for name in entryNames(ofDirectory: dir) where name != Self.fileName {
            var stray = stat()
            guard fstatat(dir, name, &stray, AT_SYMLINK_NOFOLLOW) == 0, stray.st_mode & S_IFMT == S_IFREG else { continue }
            unlinkat(dir, name, 0)
        }
        rmdir(folder.path)
    }

    func load() throws -> SavedDarkState? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            // Only a file that is certainly not there means nothing saved; a folder that can't be
            // read right now is not the same.
            return nil
        }
        return try JSONDecoder().decode(SavedDarkState.self, from: data)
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
