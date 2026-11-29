import Foundation
import DragonKit

/// Persisted settings. A plain Codable value stored in the standard Dragon settings suite, so
/// Backup & Restore can save and restore it and Uninstall clears it.
struct AppSettings: Codable, Sendable, Equatable {
    var launchAtLogin = true
    var showInMenuBar = true
}

extension Notification.Name {
    /// Posted with a `Bool` object when "Show in menu bar" changes.
    static let displayControlShowInMenuBarChanged = Notification.Name("displayControlShowInMenuBarChanged")
}

/// Bridge between the settings UI and persistence. Each setter saves and applies its side effect.
@MainActor
@Observable
final class SettingsModel {
    static let suiteName = DragonSettingsSuite.standardName(for: AppIdentity.bundleID)

    private let store: DragonSettingsStore<AppSettings>
    private let setLoginItem: (Bool) -> Void
    private var settings: AppSettings {
        didSet { store.save(settings) }
    }

    /// The parameters exist for tests; the app uses the defaults.
    init(suiteName: String = SettingsModel.suiteName, setLoginItem: @escaping (Bool) -> Void = LoginItem.setEnabled) {
        let store = DragonSettingsStore(suiteName: suiteName, defaultValue: AppSettings())
        self.store = store
        self.setLoginItem = setLoginItem
        self.settings = store.load()
        // Launch at login is on by default: on a fresh install this registers the login item,
        // and on later launches it reconciles the OS state with the saved preference.
        setLoginItem(settings.launchAtLogin)
    }

    var launchAtLogin: Bool {
        get { settings.launchAtLogin }
        set {
            settings.launchAtLogin = newValue
            setLoginItem(newValue)
        }
    }

    var showInMenuBar: Bool {
        get { settings.showInMenuBar }
        set {
            settings.showInMenuBar = newValue
            NotificationCenter.default.post(name: .displayControlShowInMenuBarChanged, object: newValue)
        }
    }
}
