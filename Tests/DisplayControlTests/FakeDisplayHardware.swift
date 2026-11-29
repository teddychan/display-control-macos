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

    init(_ displays: [(ConnectedDisplay, DisplayState)]) {
        self.displays = displays.map(\.0)
        self.states = Dictionary(uniqueKeysWithValues: displays.map { ($0.0.key, $0.1) })
    }

    func connectedDisplays() -> [ConnectedDisplay] { displays }

    func readState(of display: ConnectedDisplay) -> DisplayState? {
        guard displays.contains(display) else { return nil }
        return states[display.key]
    }

    func setAutoBrightness(_ on: Bool, on display: ConnectedDisplay) {
        calls.append(.setAutoBrightness(display.key, on))
        states[display.key]?.autoBrightness = on
    }

    func setBrightness(_ value: Float, on display: ConnectedDisplay) {
        calls.append(.setBrightness(display.key, value))
        states[display.key]?.brightness = value
    }

    func setGamma(_ table: GammaTable, on display: ConnectedDisplay) {
        calls.append(.setGamma(display.key, table))
        states[display.key]?.gamma = table
    }

    func clearCalls() { calls = [] }
}

/// Saved state kept in memory, standing in for the file on disk.
final class MemoryDarkStateStore: DarkStateStore {
    var saved: SavedDarkState?
    var failSaves = false

    init(_ saved: SavedDarkState? = nil) { self.saved = saved }

    func load() -> SavedDarkState? { saved }

    func save(_ state: SavedDarkState) throws {
        if failSaves { throw CocoaError(.fileWriteNoPermission) }
        saved = state
    }

    func clear() { saved = nil }
}

enum Fixtures {
    static let studio = ConnectedDisplay(
        key: DisplayKey(vendor: 0x610, model: 0xAE3A, serial: 1),
        displayID: 3, name: "Studio Display", canSetBrightness: true
    )
    static let dell = ConnectedDisplay(
        key: DisplayKey(vendor: 0x10AC, model: 0x4321, serial: 7),
        displayID: 4, name: "DELL U2723QE", canSetBrightness: true
    )
    static let virtual = ConnectedDisplay(
        key: DisplayKey(vendor: 0x896, model: 0x50C1, serial: 9),
        displayID: 6, name: "Virtual Display", canSetBrightness: false
    )

    static let ramp = GammaTable(
        red: [0, 0.5, 1], green: [0, 0.4, 0.9], blue: [0.1, 0.5, 1]
    )

    static let studioState = DisplayState(autoBrightness: true, brightness: 0.421, gamma: ramp)
    static let dellState = DisplayState(autoBrightness: nil, brightness: 0.7, gamma: ramp)
}
