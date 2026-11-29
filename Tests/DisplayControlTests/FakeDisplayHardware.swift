import Foundation
@testable import DisplayControl

/// An in-memory display stack. It keeps each display's auto-brightness, brightness and gamma,
/// and records every write in order, so tests can check both end state and call order.
@MainActor
final class FakeDisplayHardware: DisplayHardware {
    enum Call: Equatable {
        case setAutoBrightness(DisplayKey, Bool)
        case setBrightness(DisplayKey, Float)
        case setGamma(DisplayKey, GammaTable)
    }

    var displays: [ConnectedDisplay]
    var states: [DisplayKey: DisplayState]
    private(set) var calls: [Call] = []
    /// Writes of this kind fail (and change nothing) while set.
    var failingWrite: String?
    /// Clears `failingWrite` after its first failure.
    var failOnce = false
    /// Runs after each write that took effect, so a test can step in between two writes, as
    /// another running copy could.
    var afterWrite: ((Call) -> Void)?

    init(_ displays: [(ConnectedDisplay, DisplayState)]) {
        self.displays = displays.map(\.0)
        self.states = Dictionary(uniqueKeysWithValues: displays.map { ($0.0.key, $0.1) })
    }

    func connectedDisplays() -> [ConnectedDisplay] { displays }

    func readState(of display: ConnectedDisplay) -> DisplayState? {
        guard displays.contains(display) else { return nil }
        return states[display.key]
    }

    func readGamma(of display: ConnectedDisplay) -> GammaTable? {
        readState(of: display)?.gamma
    }

    func setAutoBrightness(_ on: Bool, on display: ConnectedDisplay) -> Bool {
        calls.append(.setAutoBrightness(display.key, on))
        guard !fails("autoBrightness") else { return false }
        states[display.key]?.autoBrightness = on
        afterWrite?(.setAutoBrightness(display.key, on))
        return true
    }

    func setBrightness(_ value: Float, on display: ConnectedDisplay) -> Bool {
        calls.append(.setBrightness(display.key, value))
        guard !fails("brightness") else { return false }
        states[display.key]?.brightness = value
        afterWrite?(.setBrightness(display.key, value))
        return true
    }

    func setGamma(_ table: GammaTable, on display: ConnectedDisplay) -> Bool {
        calls.append(.setGamma(display.key, table))
        guard !fails("gamma") else { return false }
        states[display.key]?.gamma = table
        afterWrite?(.setGamma(display.key, table))
        return true
    }

    func clearCalls() { calls = [] }

    private func fails(_ kind: String) -> Bool {
        guard failingWrite == kind else { return false }
        if failOnce { failingWrite = nil }
        return true
    }
}

/// Stands in for the timer and notifications: a test calls `check()` where the real watch would
/// fire.
@MainActor
final class FakeDarkWatch: DarkWatch {
    /// What the controller asked to run on each check.
    private(set) var handler: (@MainActor () -> Void)?
    var isRunning: Bool { handler != nil }

    func start(_ check: @escaping @MainActor () -> Void) { handler = check }
    func stop() { handler = nil }
    func check() { handler?() }
}

/// The per-display locks of every running copy, kept in memory. Each copy gets its own
/// `FakeDisplayLock` from one shared `FakeDisplayLocks`.
final class FakeDisplayLocks {
    var owners: [DisplayKey: ObjectIdentifier] = [:]
    /// What each display's lock file holds, kept when its owner goes away.
    var states: [DisplayKey: SavedDarkState] = [:]
}

final class FakeDisplayLock: DisplayLock {
    let all: FakeDisplayLocks

    init(_ all: FakeDisplayLocks = FakeDisplayLocks()) { self.all = all }

    var held: Set<DisplayKey> { Set(all.owners.filter { $0.value == ObjectIdentifier(self) }.keys) }

    func acquire(_ display: DisplayKey) -> Bool {
        if let owner = all.owners[display], owner != ObjectIdentifier(self) { return false }
        all.owners[display] = ObjectIdentifier(self)
        return true
    }

    func release(_ display: DisplayKey) {
        if all.owners[display] == ObjectIdentifier(self) { all.owners[display] = nil }
    }

    func savedState(of display: DisplayKey) -> SavedDarkState? {
        held.contains(display) ? all.states[display] : nil
    }

    func save(_ state: SavedDarkState) throws {
        guard held.contains(state.display) else { throw POSIXError(.ENOLCK) }
        all.states[state.display] = state
    }

    func clearSavedState(of display: DisplayKey) throws {
        guard held.contains(display) else { throw POSIXError(.ENOLCK) }
        all.states[display] = nil
    }
}

/// Saved state kept in memory, standing in for the file on disk.
final class MemoryDarkStateStore: DarkStateStore {
    var saved: SavedDarkState?
    var failSaves = false
    var failClears = false

    init(_ saved: SavedDarkState? = nil) { self.saved = saved }

    func load() -> SavedDarkState? { saved }

    func save(_ state: SavedDarkState) throws {
        if failSaves { throw CocoaError(.fileWriteNoPermission) }
        saved = state
    }

    func clear() throws {
        if failClears { throw CocoaError(.fileWriteNoPermission) }
        saved = nil
    }
}

enum Fixtures {
    static let studio = ConnectedDisplay(
        key: DisplayKey(vendor: 0x610, model: 0xAE3A, serial: 1),
        displayID: 3, name: "Studio Display", canSetBrightness: true, isBuiltIn: false
    )
    static let dell = ConnectedDisplay(
        key: DisplayKey(vendor: 0x10AC, model: 0x4321, serial: 7),
        displayID: 4, name: "DELL U2723QE", canSetBrightness: true, isBuiltIn: false
    )
    static let virtual = ConnectedDisplay(
        key: DisplayKey(vendor: 0x896, model: 0x50C1, serial: 9),
        displayID: 6, name: "Virtual Display", canSetBrightness: false, isBuiltIn: false
    )
    static let builtIn = ConnectedDisplay(
        key: DisplayKey(vendor: 0x610, model: 0xA050, serial: 0),
        displayID: 1, name: "Built-in Retina Display", canSetBrightness: true, isBuiltIn: true
    )

    static let ramp = GammaTable(
        red: [0, 0.5, 1], green: [0, 0.4, 0.9], blue: [0.1, 0.5, 1]
    )

    static let studioState = DisplayState(autoBrightness: true, brightness: 0.421, gamma: ramp)
    static let dellState = DisplayState(autoBrightness: nil, brightness: 0.7, gamma: ramp)
}
