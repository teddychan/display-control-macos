import Foundation
import DragonKit

/// Persisted settings. A plain Codable value stored in the standard Dragon settings suite, so
/// Backup & Restore can save and restore it and Uninstall clears it.
struct AppSettings: Codable, Sendable, Equatable {
    var launchAtLogin = true
    var showInMenuBar = true
    var autoDim = true
    var dimAfterMinutes = DimAfter.defaultMinutes
    /// `nil` until a controllable display is first seen; then the default display, until the user
    /// picks another.
    var chosenDisplay: ChosenDisplay?
}

/// The Dim after choices, in minutes.
enum DimAfter {
    static let choices = [1, 2, 5, 10, 15, 30, 60]
    static let defaultMinutes = 5

    /// A stored value that isn't one of the choices (a hand-edited or foreign backup) reads as
    /// the default.
    static func valid(_ minutes: Int) -> Int {
        choices.contains(minutes) ? minutes : defaultMinutes
    }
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
    private let setLoginItem: @MainActor (Bool) -> Void
    private var settings: AppSettings {
        didSet { store.save(settings) }
    }

    /// The parameters exist for tests; the app uses the defaults.
    init(
        suiteName: String = SettingsModel.suiteName,
        setLoginItem: @escaping @MainActor (Bool) -> Void = CrashRecovery.setEnabled
    ) {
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

    /// Auto-dim on or off. Read and changed through `AutoDimController`, which acts on it.
    var autoDim: Bool {
        get { settings.autoDim }
        set { settings.autoDim = newValue }
    }

    /// Minutes of Idle before Auto-dim goes Dark, always one of `DimAfter.choices`.
    var dimAfterMinutes: Int {
        get { DimAfter.valid(settings.dimAfterMinutes) }
        set { settings.dimAfterMinutes = DimAfter.valid(newValue) }
    }

    /// The display picked in Settings. Changed through `AutoDimController.chooseDisplay`, which
    /// lights the old display first when it is Dark.
    var chosenDisplay: ChosenDisplay? {
        get { settings.chosenDisplay }
        set { settings.chosenDisplay = newValue }
    }
}
