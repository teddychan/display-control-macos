import CoreGraphics

/// A display's identity that survives reconnects and reboots, unlike `CGDirectDisplayID`.
struct DisplayKey: Hashable, Codable, Sendable {
    var vendor: UInt32
    var model: UInt32
    var serial: UInt32
}

/// A display macOS reports as connected, as the display layer sees it.
struct ConnectedDisplay: Equatable, Sendable {
    var key: DisplayKey
    /// This session's id, used for the hardware calls. It can change on reconnect.
    var displayID: CGDirectDisplayID
    var name: String
    /// DisplayServices can set this display's brightness. Virtual displays, and displays whose
    /// brightness the Mac can't control, can't.
    var canSetBrightness: Bool
}

/// A display's gamma table, one channel per array.
struct GammaTable: Equatable, Codable, Sendable {
    var red: [Float]
    var green: [Float]
    var blue: [Float]

    /// The same size as this table with every entry 0: true black.
    var zeroed: GammaTable {
        GammaTable(
            red: Array(repeating: 0, count: red.count),
            green: Array(repeating: 0, count: green.count),
            blue: Array(repeating: 0, count: blue.count)
        )
    }
}

/// Everything Dark changes, so Light can put it back exactly.
struct DisplayState: Equatable, Codable, Sendable {
    /// `nil` when the display has no auto-brightness setting.
    var autoBrightness: Bool?
    var brightness: Float
    var gamma: GammaTable
}

/// The pre-dark state of the display that went Dark, saved so Light, Quit, and the next launch
/// after a crash can restore it.
struct SavedDarkState: Equatable, Codable, Sendable {
    var display: DisplayKey
    var name: String
    var state: DisplayState
}

enum DisplayList {
    /// The displays the app may touch: those whose brightness it can set.
    static func controllable(_ displays: [ConnectedDisplay]) -> [ConnectedDisplay] {
        displays.filter(\.canSetBrightness)
    }

    /// An Apple Studio Display when one is controllable, otherwise the first controllable display.
    static func defaultDisplay(_ displays: [ConnectedDisplay]) -> ConnectedDisplay? {
        let candidates = controllable(displays)
        return candidates.first(where: { $0.name.hasPrefix("Studio Display") }) ?? candidates.first
    }
}
