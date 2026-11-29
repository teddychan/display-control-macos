/// Dark and Light for the default display.
///
/// Dark saves the pre-dark state first, then turns auto-brightness off, brightness to 0 and the
/// gamma table to zero. Light restores auto-brightness first, then brightness, then gamma, then
/// clears the saved state. Restoring brightness before auto-brightness makes the panel recompute
/// its level (AGENTS.md, Display rule 4).
@MainActor
final class DisplayController {
    private let hardware: DisplayHardware
    private let store: DarkStateStore
    private var saved: SavedDarkState?
    /// Whether the Dark display was connected at the last look, so a reconnect can be told
    /// apart from any other display change.
    private var darkDisplayConnected = true

    /// Called after every change of `isDark`, and after a display change that may rename the
    /// state line.
    var onChange: (() -> Void)?

    init(hardware: DisplayHardware, store: DarkStateStore) {
        self.hardware = hardware
        self.store = store
        self.saved = store.load()
    }

    /// Dark from the app's point of view: a pre-dark state is saved and not yet restored. Stays
    /// true while the Dark display is unplugged.
    var isDark: Bool { saved != nil }

    /// The display the state line names: the Dark one while Dark, else the default display.
    var displayName: String? {
        saved?.name ?? DisplayList.defaultDisplay(hardware.connectedDisplays())?.name
    }

    /// Dark Now applies: Light, with a controllable display connected.
    var canGoDark: Bool {
        !isDark && DisplayList.defaultDisplay(hardware.connectedDisplays()) != nil
    }

    func darkNow() {
        // Never overwrite the saved state with dark values.
        guard saved == nil,
              let display = DisplayList.defaultDisplay(hardware.connectedDisplays()),
              let state = hardware.readState(of: display) else { return }
        let record = SavedDarkState(display: display.key, name: display.name, state: state)
        // Without a saved copy a crash could leave the display dark, so don't go Dark.
        do { try store.save(record) } catch { return }
        saved = record
        darkDisplayConnected = true

        if state.autoBrightness != nil {
            hardware.setAutoBrightness(false, on: display)
        }
        hardware.setBrightness(0, on: display)
        hardware.setGamma(state.gamma.zeroed, on: display)
        onChange?()
    }

    /// Light Now, Quit, launch after a crash, and a reconnect of the Dark display all restore
    /// through here. With nothing saved it does nothing. The saved state is only ever applied to
    /// the display it came from; while that display is unplugged it is kept.
    func lightNow() {
        guard let saved else { return }
        guard let display = connectedDisplay(for: saved) else {
            darkDisplayConnected = false
            return
        }
        let state = saved.state
        if let auto = state.autoBrightness {
            hardware.setAutoBrightness(auto, on: display)
        }
        hardware.setBrightness(state.brightness, on: display)
        hardware.setGamma(state.gamma, on: display)
        store.clear()
        self.saved = nil
        onChange?()
    }

    /// After macOS reports a display change. Restores the Dark display only when it has just
    /// come back; any other change leaves it Dark.
    func displaysChanged() {
        if let saved {
            let connected = connectedDisplay(for: saved) != nil
            let returned = connected && !darkDisplayConnected
            darkDisplayConnected = connected
            if returned {
                lightNow()
                return
            }
        }
        onChange?()
    }

    private func connectedDisplay(for saved: SavedDarkState) -> ConnectedDisplay? {
        DisplayList.controllable(hardware.connectedDisplays()).first { $0.key == saved.display }
    }
}
