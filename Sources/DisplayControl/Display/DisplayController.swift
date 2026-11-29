import Foundation

/// Dark and Light for the chosen display (the default display until the user picks one).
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
    /// A saved state exists but couldn't be read. It may hold the only record of a display left
    /// at brightness 0, so it is never taken as nothing to restore: Dark stays off (a new save
    /// would replace it) and every Dark Now, Light Now, Quit and display change reads it again.
    private(set) var savedStateUnread = false

    /// The display picked in Settings, or `nil` for the default display. Read on every Dark Now,
    /// so a new choice applies at once.
    var chosenDisplay: () -> DisplayKey? = { nil }

    /// Runs its closure a little later. A restore that finds the display held by another copy, or
    /// can't read this copy's saved state yet, tries again through it, so a display left at
    /// brightness 0 by a crash doesn't wait for the next input or display change.
    var scheduleRetry: (@escaping @MainActor () -> Void) -> Void = { fire in
        let timer = Timer(timeInterval: 2, repeats: false) { _ in MainActor.assumeIsolated { fire() } }
        RunLoop.main.add(timer, forMode: .common)
    }
    private var retryPending = false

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
        if adoptSavedState {
            readSavedState()
            // Nobody listens yet: the owner reads the state once it sets `onChange`.
            readUnpublished = false
        }
    }

    private func readSavedState() {
        do {
            saved = try store.load()
            savedStateUnread = false
        } catch {
            savedStateUnread = true
        }
        // The menu follows each read both ways: a state found is Dark until restored, one still
        // unreadable keeps Dark Now off. Neither lets auto-dim go Dark, so both are told at once,
        // and a restore that follows reads as Dark to Light, which keeps auto-dim waiting for
        // Local input. Nothing saved is told only once the Dark Now or Light Now that read it has
        // finished: told midway, auto-dim could go Dark inside a restore, and the restore would
        // then put back the state it just saved, a blink (#47).
        if saved != nil || savedStateUnread {
            onChange?()
        } else {
            readUnpublished = true
        }
    }

    /// A read found nothing saved, and the menu hasn't heard yet.
    private var readUnpublished = false

    private func publishRead() {
        guard readUnpublished else { return }
        readUnpublished = false
        onChange?()
    }

    /// Dark from the app's point of view: a pre-dark state is saved and not yet restored. Stays
    /// true while the Dark display is unplugged.
    var isDark: Bool { saved != nil }

    /// The display the state line names: the Dark one while Dark, else the chosen display while
    /// it is connected.
    var displayName: String? {
        saved?.name ?? target?.name
    }

    /// Every connected display, for Settings' Display popup.
    var connectedDisplays: [ConnectedDisplay] { hardware.connectedDisplays() }

    /// The display that is Dark, while Dark.
    var darkDisplay: DisplayKey? { saved?.display }

    private var target: ConnectedDisplay? {
        DisplayList.target(hardware.connectedDisplays(), chosen: chosenDisplay())
    }

    /// Dark Now applies: Light, with a controllable display connected.
    ///
    /// Not withheld when the Dark display is the only screen: key and trackpad wake (#14) ships
    /// before any release, and Dark Now is disabled while Input Monitoring is missing, so a local
    /// way back always exists in a shipped build.
    var canGoDark: Bool {
        !isDark && !savedStateUnread && target != nil
    }

    /// Light here, and another running copy has the chosen display Dark, so Dark Now and auto-dim
    /// leave it alone.
    var isHeldElsewhere: Bool {
        guard !isDark, let target else { return false }
        return lock.isHeldElsewhere(target.key)
    }

    func darkNow() {
        defer { publishRead() }
        if savedStateUnread {
            readSavedState()
            // Readable at last: a state from before a crash, so restore it rather than go Dark.
            if saved != nil {
                lightNow()
                onChange?()
                return
            }
        }
        // Never overwrite the saved state with dark values.
        guard saved == nil, !savedStateUnread,
              let display = target,
              // Another running copy may be halfway through its own Dark, brightness already 0
              // and gamma not yet zeroed. Only the copy holding the display reads it.
              lock.acquire(display.key) else { return }
        guard let state = hardware.readState(of: display),
              // Saving an already-black display as the pre-dark state would make Light restore
              // black, so leave it to whoever darkened it.
              !state.gamma.isZeroed else {
            lock.release(display.key)
            return
        }
        let record = SavedDarkState(display: display.key, name: display.name, state: state)
        // Without a saved copy a crash could leave the display dark, so don't go Dark.
        do { try store.save(record) } catch {
            lock.release(display.key)
            return
        }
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
        defer { publishRead() }
        if savedStateUnread {
            readSavedState()
            if savedStateUnread {
                retryRestore()
                return
            }
        }
        guard let saved else { return }
        needsRestore = true
        watch.stop()
        // This copy's own state from before a crash: another copy may have gone Dark on the
        // display since. Writing now would undo its Dark, so wait; Light Now, Quit or a display
        // change retries.
        guard let display = connectedDisplay(for: saved) else { return }
        guard lock.acquire(saved.display) else {
            retryRestore()
            return
        }
        // Stop at the first failed write and keep the saved state, so a retry, Quit or the next
        // launch can still restore. Going on would break the order.
        let state = saved.state
        if let auto = state.autoBrightness {
            guard hardware.setAutoBrightness(auto, on: display) else { return }
        }
        guard hardware.setBrightness(state.brightness, on: display),
              hardware.setGamma(state.gamma, on: display) else { return }
        // A file left behind would make the next launch reapply this state over whatever the
        // user set since, so the app stays Dark until the delete succeeds.
        do { try store.clear() } catch { return }
        lock.release(saved.display)
        self.saved = nil
        needsRestore = false
        onChange?()
    }

    private func retryRestore() {
        guard !retryPending else { return }
        retryPending = true
        scheduleRetry { [weak self] in
            guard let self else { return }
            retryPending = false
            if needsRestore || savedStateUnread { lightNow() }
        }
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
        if savedStateUnread { lightNow() }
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
