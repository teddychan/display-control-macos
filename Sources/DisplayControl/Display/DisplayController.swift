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
    /// Held from reading the pre-dark state until Light clears it, so no other running copy reads
    /// or writes the display in between.
    private let lock: DisplayLock
    private let watch: DarkWatch
    private var saved: SavedDarkState?
    /// A restore was asked for (Light Now, Quit, launch, or the Dark display went away) but
    /// hasn't happened yet: the display was unplugged or a write failed. The next display change
    /// retries it. Without it, a display change leaves a Dark display Dark.
    private var needsRestore = false

    /// Called after every change of `isDark`, and after a display change that may rename the
    /// state line.
    var onChange: (() -> Void)?

    /// `adoptSavedState` is false when another running copy owns the saved state
    /// (`LaunchPolicy.adoptsSavedDisplayState`).
    init(
        hardware: DisplayHardware, store: DarkStateStore, lock: DisplayLock, adoptSavedState: Bool = true,
        watch: DarkWatch = SystemDarkWatch()
    ) {
        self.hardware = hardware
        self.store = store
        self.lock = lock
        self.watch = watch
        self.saved = adoptSavedState ? store.load() ?? adoptLeftState() : nil
    }

    /// The state a copy that died while Dark left with a connected display, maybe under the
    /// other bundle id, so launch restores it even though this copy never saved it. A display
    /// another running copy holds is left alone; the one adopted stays held.
    private func adoptLeftState() -> SavedDarkState? {
        for display in DisplayList.controllable(hardware.connectedDisplays()) where lock.acquire(display.key) {
            if let left = lock.savedState(of: display.key) { return left }
            lock.release(display.key)
        }
        return nil
    }

    /// Dark from the app's point of view: a pre-dark state is saved and not yet restored. Stays
    /// true while the Dark display is unplugged.
    var isDark: Bool { saved != nil }

    /// The display the state line names: the Dark one while Dark, else the default display.
    var displayName: String? {
        saved?.name ?? DisplayList.defaultDisplay(hardware.connectedDisplays())?.name
    }

    /// Dark Now applies: Light, with a controllable display connected.
    ///
    /// Not withheld when the Dark display is the only screen: key and trackpad wake (#14) ships
    /// before any release, and Dark Now is disabled while Input Monitoring is missing, so a local
    /// way back always exists in a shipped build.
    var canGoDark: Bool {
        !isDark && DisplayList.defaultDisplay(hardware.connectedDisplays()) != nil
    }

    func darkNow() {
        // Never overwrite the saved state with dark values.
        guard saved == nil,
              let display = DisplayList.defaultDisplay(hardware.connectedDisplays()),
              // Another running copy may be halfway through its own Dark, brightness already 0
              // and gamma not yet zeroed. Only the copy holding the display reads it.
              lock.acquire(display.key) else { return }
        // A copy died while Dark, maybe under the other bundle id: macOS put its gamma back, but
        // brightness and auto-brightness are still its dark values, so what it left is the real
        // pre-dark state. It stays as it is: rewriting it could lose it to a crash midway.
        let inherited = lock.savedState(of: display.key)
        let record: SavedDarkState
        if let inherited {
            record = inherited
        } else {
            guard let state = hardware.readState(of: display),
                  // Saving an already-black display as the pre-dark state would make Light
                  // restore black, so leave it to whoever darkened it.
                  !state.gamma.isZeroed else {
                lock.release(display.key)
                return
            }
            record = SavedDarkState(display: display.key, name: display.name, state: state, keptWithLock: true)
        }
        // Without a saved copy a crash could leave the display dark, so don't go Dark.
        do {
            if inherited == nil { try lock.save(record) }
            do { try store.save(record) } catch {
                // Not Dark after all: a snapshot left with the display would outlive any change
                // the user makes before the next Dark.
                if inherited == nil { try? lock.clearSavedState(of: display.key) }
                throw error
            }
        } catch {
            lock.release(display.key)
            return
        }
        let state = record.state
        saved = record
        needsRestore = false

        let autoOff = state.autoBrightness == nil || hardware.setAutoBrightness(false, on: display)
        guard autoOff,
              hardware.setBrightness(0, on: display),
              hardware.setGamma(state.gamma.zeroed, on: display) else {
            // Half Dark is neither: put back what changed. If that fails too, the saved state
            // stays and the app reports Dark, so Light Now, Quit or the next launch can retry.
            lightNow()
            onChange?()
            return
        }
        watch.start { [weak self] in self?.keepDark() }
        onChange?()
    }

    /// While Dark, puts the zero gamma table back if something else wrote over it. Writes nothing
    /// while the table is still black, so a check never flickers, and never touches the saved
    /// pre-dark state. Once a restore has been asked for, it leaves the display alone.
    private func keepDark() {
        guard let saved, !needsRestore, let display = connectedDisplay(for: saved),
              let gamma = hardware.readGamma(of: display), !gamma.isZeroed else { return }
        _ = hardware.setGamma(saved.state.gamma.zeroed, on: display)
    }

    /// Light Now, Quit, launch after a crash, and a reconnect of the Dark display all restore
    /// through here. With nothing saved it does nothing. The saved state is only ever applied to
    /// the display it came from; while that display is unplugged it is kept.
    func lightNow() {
        guard let saved else { return }
        needsRestore = true
        watch.stop()
        // A state adopted after a crash: another copy may have taken the display since. Writing
        // now would undo its Dark, so wait; Quit or a display change retries.
        guard let display = connectedDisplay(for: saved), lock.acquire(saved.display) else { return }
        // The state kept with the display is the newest: after a crash, another copy may have
        // restored this copy's state and gone Dark again since. When none is kept but this
        // copy's was, another copy took it over and restored it, and writing it again would undo
        // what the user set since. A state from before the lock was never kept, so it's restored.
        let shared = lock.savedState(of: saved.display)
        if shared != nil || saved.keptWithLock != true {
            let state = (shared ?? saved).state
            // Stop at the first failed write and keep the saved state, so a retry, Quit or the
            // next launch can still restore. Going on would break the order.
            if let auto = state.autoBrightness {
                guard hardware.setAutoBrightness(auto, on: display) else { return }
            }
            guard hardware.setBrightness(state.brightness, on: display),
                  hardware.setGamma(state.gamma, on: display) else { return }
        }
        // A state left behind would make the next owner or launch reapply it over whatever the
        // user set since, so the app stays Dark until both deletes succeed.
        do {
            try lock.clearSavedState(of: saved.display)
            try store.clear()
        } catch { return }
        lock.release(saved.display)
        self.saved = nil
        needsRestore = false
        onChange?()
    }

    /// As each display change arrives, before things settle: notes that the Dark display has
    /// gone, so a quick unplug and return still counts as a return.
    func noteDisplayChange() {
        if let saved, connectedDisplay(for: saved) == nil {
            needsRestore = true
            watch.stop()
        }
    }

    /// After macOS reports a display change and things settle. Restores the Dark display when it
    /// has come back, or retries a restore that failed; any other change leaves it Dark, with the
    /// zero gamma table put back if the change reset it.
    func displaysChanged() {
        noteDisplayChange()
        if needsRestore, let saved, connectedDisplay(for: saved) != nil {
            lightNow()
        }
        keepDark()
        onChange?()
    }

    private func connectedDisplay(for saved: SavedDarkState) -> ConnectedDisplay? {
        DisplayList.controllable(hardware.connectedDisplays()).first { $0.key == saved.display }
    }
}
