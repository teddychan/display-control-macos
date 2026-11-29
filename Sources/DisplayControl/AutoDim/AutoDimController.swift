import Foundation

/// A one-shot timer the auto-dim controller sets for the moment Idle reaches Dim after.
@MainActor
protocol AutoDimTimer: AnyObject {
    /// Replaces any pending fire with one `seconds` from now.
    func schedule(after seconds: TimeInterval, _ fire: @escaping @MainActor () -> Void)
    func cancel()
}

/// What the menu and Settings show. One value, so every surface reads the same thing.
struct AutoDimStatus: Equatable {
    var isDark: Bool
    /// The chosen display's name, or `nil` when no controllable display is connected.
    var displayName: String?
    var autoDim: Bool
    var dimAfterMinutes: Int
    /// Input Monitoring is missing, so auto-dim is paused.
    var needsInputMonitoring: Bool
    /// Light, with a controllable display connected.
    var canGoDark: Bool
    /// The input monitor is open. Granted Input Monitoring with a monitor that failed to open
    /// still pauses auto-dim, since nothing could light the display.
    var isWatching = true
    /// Light, but Idle already reached Dim after since the last Local input (Light Now through
    /// Screen Sharing, a display restored on reconnect, a Dark that failed): no countdown runs
    /// until the next Local input.
    var waitsForLocalInput = false
    /// An inbound Remote session is connected. It changes nothing on its own: Remote input never
    /// reaches the state machine, so Dark stays Dark through the session and after it, and Idle
    /// keeps counting from the last Local input.
    var remoteSession = false

    /// Light here, and another running copy (Release and Debug, say) has the chosen display
    /// Dark: Dark Now and auto-dim leave it alone (#32).
    var heldElsewhere = false

    /// This copy's own saved state exists but can't be read, so auto-dim and Dark Now are paused
    /// until a read, retried every few seconds, succeeds (#48). The Auto-dim toggle stays
    /// enabled, so auto-dim can be turned off before a read that succeeds lets it dim.
    var savedStateUnreadable = false

    /// Auto-dim can't run until something outside the app changes: the menu says why and the
    /// icon shows "!".
    var isBlocked: Bool { needsInputMonitoring || savedStateUnreadable }
    var autoDimEnabled: Bool { !needsInputMonitoring }
    var darkNowEnabled: Bool { canGoDark && !needsInputMonitoring && !heldElsewhere }
    var lightNowEnabled: Bool { isDark && !needsInputMonitoring }
}

/// The auto-dim state machine: the one place that decides when the display goes Dark on its
/// own.
///
/// Idle is the time since the last Local input, which only `LocalInputController` reports: no
/// other input source exists here, so Injected and Remote input can never reset Idle. The remote
/// session detector only reports whether a Remote session is connected. When Idle
/// reaches Dim after, with Auto-dim on and Input Monitoring granted, the display goes Dark;
/// `LocalInputController` lights it again on the next Local input.
///
/// Times come from `now`, a monotonic clock in seconds, so setting the wall clock never moves
/// the deadline.
@MainActor
@Observable
final class AutoDimController {
    @ObservationIgnored private let display: DisplayController
    @ObservationIgnored private let input: LocalInputController
    @ObservationIgnored private let settings: SettingsModel
    @ObservationIgnored private let timer: AutoDimTimer
    @ObservationIgnored private let remote: RemoteSessionDetecting?
    @ObservationIgnored private let now: () -> TimeInterval
    /// When the last Local input arrived (or the moment watching began).
    @ObservationIgnored private var lastInput: TimeInterval
    /// Nothing goes Dark on its own until the next Local input: Idle already reached Dim after
    /// since `lastInput`, or the display went Light without Local input (Light Now through
    /// Screen Sharing, a restore when the Dark display comes back).
    @ObservationIgnored private var reachedSinceInput = false
    /// Local input arrived while Dark, so the Light that follows is the user coming back.
    @ObservationIgnored private var lightingFromInput = false
    /// What the menu last found when it asked `refreshHeldElsewhere`.
    @ObservationIgnored private var heldElsewhere = false
    /// Quitting: nothing goes Dark again, even when the restore reports a change.
    @ObservationIgnored private var stopped = false

    private(set) var status: AutoDimStatus
    /// Settings' Display popup. Follows display changes, like `status`.
    private(set) var displayChoices: DisplayChoices

    /// Called after `status` changes, for the AppKit menu and icon.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Called for every Local input event, before acting on it.
    @ObservationIgnored var onInput: ((LocalInputEvent) -> Void)?

    init(
        display: DisplayController,
        input: LocalInputController,
        settings: SettingsModel,
        timer: AutoDimTimer,
        remote: RemoteSessionDetecting? = nil,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.display = display
        self.input = input
        self.settings = settings
        self.timer = timer
        self.remote = remote
        self.now = now
        self.lastInput = now()
        self.status = AutoDimStatus(
            isDark: false, displayName: nil, autoDim: false, dimAfterMinutes: 0,
            needsInputMonitoring: false, canGoDark: false
        )
        self.displayChoices = DisplayChoices(connected: [], chosen: nil)
        self.status = makeStatus()
        display.chosenDisplay = { [settings] in settings.chosenDisplay?.key }
        display.onChange = { [weak self] in self?.displayChanged() }
        input.onChange = { [weak self] in self?.watchingChanged() }
        // A connect or disconnect is not input: it only updates the status.
        remote?.onChange = { [weak self] in self?.publishStatus() }
        input.onInput = { [weak self] event in self?.localInput(event) }
        input.wake = { [weak self, display] in
            if let self { self.wakeFromInput() } else { display.lightNow() }
        }
        update()
    }

    var autoDim: Bool {
        get { status.autoDim }
        set {
            guard newValue != settings.autoDim else { return }
            settings.autoDim = newValue
            // Turning it on counts from the last Local input, so give that one more chance.
            reachedSinceInput = false
            update()
        }
    }

    /// Asks whether another running copy holds the chosen display. Only when the menu opens, not
    /// on every update: asking takes that display's lock for a moment.
    func refreshHeldElsewhere() {
        heldElsewhere = display.isHeldElsewhere
        update()
    }

    var dimAfterMinutes: Int {
        get { status.dimAfterMinutes }
        set {
            guard DimAfter.valid(newValue) != settings.dimAfterMinutes else { return }
            settings.dimAfterMinutes = newValue
            // Counts from the last Local input, not from now.
            reachedSinceInput = false
            update()
        }
    }

    /// Makes Dark Now and auto-dim act on `key`, a display the popup lists as available. A Dark
    /// display that isn't `key` goes Light first; then the new display follows the usual rules.
    /// While the Dark display can't be restored (unplugged, a write failing), the choice stays as
    /// it was. Choosing the display already selected changes nothing, so a picker writing its
    /// current value back has no effect.
    func chooseDisplay(_ key: DisplayKey) {
        guard key != displayChoices.selected,
              let chosen = DisplayList.controllable(display.connectedDisplays).first(where: { $0.key == key })
        else { return }
        if display.isDark && display.darkDisplay != key {
            display.lightNow()
            guard !display.isDark else { return }
        }
        settings.chosenDisplay = ChosenDisplay(chosen)
        update()
    }

    /// A Dark Now that did nothing may have found the display held by another copy since the
    /// menu last asked, so ask again.
    func darkNow() {
        input.darkNow()
        if !display.isDark { refreshHeldElsewhere() }
    }

    /// Stays Light until the next Local input (see `displayChanged`).
    func lightNow() { display.lightNow() }

    /// Quit goes Light, and stays Light until the app exits.
    func quit() {
        stopped = true
        timer.cancel()
        display.lightNow()
    }

    private func localInput(_ event: LocalInputEvent) {
        onInput?(event)
        lastInput = now()
        let wasWaiting = reachedSinceInput
        reachedSinceInput = false
        // Nothing the status shows changes on input alone: only move the deadline. A Dark display
        // is lit next, by `wakeFromInput`, and reports its own change.
        if wasWaiting { update() } else { reschedule() }
    }

    /// `LocalInputController`'s one restore attempt for a Local input while Dark. The flag is
    /// set only for this call, so a wake that fails (the display unplugged, a write failing)
    /// never makes a later restore look like the user coming back.
    private func wakeFromInput() {
        lightingFromInput = true
        display.lightNow()
        lightingFromInput = false
    }

    /// A Light that didn't follow Local input (Light Now through Screen Sharing, a restore when
    /// the Dark display comes back) stays Light until the next Local input, even when Idle has
    /// already reached Dim after.
    private func displayChanged() {
        if status.isDark && !display.isDark && !lightingFromInput { reachedSinceInput = true }
        update()
    }

    private func watchingChanged() {
        // Without the monitor no input was seen, so Idle starts over when watching begins,
        // rather than going Dark the moment the user grants Input Monitoring.
        if input.isWatching {
            lastInput = now()
            reachedSinceInput = false
        }
        update()
    }

    /// Re-reads everything, publishes the status, and sets or clears the timer.
    private func update() {
        keepDefaultAsChoice()
        publishStatus()
        reschedule()
    }

    /// Leaves the timer alone, so going Dark stays the idle timer's job.
    private func publishStatus() {
        let next = makeStatus()
        if next != status { status = next }
        let choices = DisplayChoices(connected: display.connectedDisplays, chosen: settings.chosenDisplay)
        if choices != displayChoices { displayChoices = choices }
        onChange?()
    }

    /// The first time a controllable display is seen, the default display becomes the choice, so
    /// Dark Now and auto-dim never move to another display on their own when it is unplugged.
    private func keepDefaultAsChoice() {
        guard settings.chosenDisplay == nil,
              let display = DisplayList.defaultDisplay(display.connectedDisplays) else { return }
        settings.chosenDisplay = ChosenDisplay(display)
    }

    private var armed: Bool {
        !stopped && status.autoDim && input.isWatching && status.canGoDark && !reachedSinceInput
    }

    private func reschedule() {
        guard armed else {
            timer.cancel()
            return
        }
        // Input the monitor coalesced away still counts: Idle is from the very latest one.
        let last = max(lastInput, input.lastActivity ?? lastInput)
        let remaining = last + TimeInterval(status.dimAfterMinutes * 60) - now()
        if remaining <= 0 {
            timer.cancel()
            idleReached()
        } else {
            timer.schedule(after: remaining) { [weak self] in self?.reschedule() }
        }
    }

    private func idleReached() {
        reachedSinceInput = true
        // Input Monitoring may have been revoked since it was last read: without it nothing
        // could light the display again.
        input.refreshPermission()
        guard input.isWatching else { return }
        display.darkNow()
        // A Dark that failed leaves nothing to report; a Dark that worked already updated.
        if !display.isDark { update() }
    }

    private func makeStatus() -> AutoDimStatus {
        AutoDimStatus(
            isDark: display.isDark,
            displayName: display.displayName,
            autoDim: settings.autoDim,
            dimAfterMinutes: settings.dimAfterMinutes,
            needsInputMonitoring: !input.hasInputMonitoring,
            canGoDark: display.canGoDark && input.isWatching,
            isWatching: input.isWatching,
            waitsForLocalInput: reachedSinceInput && !display.isDark,
            remoteSession: remote?.isConnected ?? false,
            heldElsewhere: heldElsewhere && !display.isDark,
            savedStateUnreadable: display.savedStateUnread
        )
    }
}

/// The real timer: a one-shot `Timer` on the main run loop in common modes, so it fires while
/// the menu is open.
@MainActor
final class RunLoopAutoDimTimer: AutoDimTimer {
    private var timer: Timer?

    func schedule(after seconds: TimeInterval, _ fire: @escaping @MainActor () -> Void) {
        cancel()
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { fire() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}
