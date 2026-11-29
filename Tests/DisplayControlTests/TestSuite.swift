import Foundation

/// A throwaway settings suite for one test. Named by an absolute path in the temporary
/// directory, which CFPreferences stores at that path, so tests never write to
/// ~/Library/Preferences.
struct TestSuite {
    let name = FileManager.default.temporaryDirectory
        .appending(path: "display-control-tests-\(UUID().uuidString)").path

    func remove() {
        UserDefaults().removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(atPath: name + ".plist")
    }
}
