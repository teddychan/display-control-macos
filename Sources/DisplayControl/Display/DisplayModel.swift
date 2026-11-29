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
    /// A Mac's own panel. The app is for an external display and never darkens this one.
    var isBuiltIn: Bool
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

    /// Already true black, for example because another copy of the app went Dark.
    var isZeroed: Bool {
        !red.isEmpty && (red + green + blue).allSatisfy { $0 == 0 }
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
    /// The displays the app may touch: external displays whose brightness it can set, and whose
    /// identity is unique. Two panels reporting the same vendor, model and serial (no serial at
    /// all, say) can't be told apart, so saved state could land on the wrong one: neither is
    /// listed.
    ///
    /// Panels with no serial are still listed. A serial-less panel swapped for an identical one
    /// gets that model's pre-dark values restored, which is harmless; refusing serial-less
    /// displays would lock out valid panels.
    static func controllable(_ displays: [ConnectedDisplay]) -> [ConnectedDisplay] {
        let candidates = displays.filter { $0.canSetBrightness && !$0.isBuiltIn }
        let counts = Dictionary(candidates.map { ($0.key, 1) }, uniquingKeysWith: +)
        return candidates.filter { counts[$0.key] == 1 }
    }

    /// An Apple Studio Display when one is controllable, otherwise the first controllable display.
    static func defaultDisplay(_ displays: [ConnectedDisplay]) -> ConnectedDisplay? {
        let candidates = controllable(displays)
        return candidates.first(where: { $0.name.hasPrefix("Studio Display") }) ?? candidates.first
    }

    /// The display Dark Now and auto-dim act on: the chosen one, or the default without a choice.
    /// A chosen display that is missing gives `nil`, never another display.
    static func target(_ displays: [ConnectedDisplay], chosen: DisplayKey?) -> ConnectedDisplay? {
        guard let chosen else { return defaultDisplay(displays) }
        return controllable(displays).first { $0.key == chosen }
    }
}

/// The display the user picked in Settings, with its name kept so the popup can still show it
/// while it is unplugged.
struct ChosenDisplay: Equatable, Codable, Sendable {
    var key: DisplayKey
    var name: String

    init(_ display: ConnectedDisplay) {
        key = display.key
        name = display.name
    }
}

/// One entry in Settings' Display popup.
struct DisplayChoice: Equatable, Identifiable, Sendable {
    var key: DisplayKey
    var name: String
    /// `false` for the chosen display while it is unplugged: shown, not swapped for another.
    var isAvailable: Bool

    var id: DisplayKey { key }
}

/// What Settings' Display popup lists and selects: the controllable displays, plus the chosen
/// one marked unavailable while it is missing. Without a choice, the default display is
/// selected. Displays that share a name are numbered in list order, as System Settings does.
struct DisplayChoices: Equatable, Sendable {
    var choices: [DisplayChoice]
    var selected: DisplayKey?

    init(connected: [ConnectedDisplay], chosen: ChosenDisplay?) {
        let displays = DisplayList.controllable(connected)
        let counts = Dictionary(displays.map { ($0.name, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        choices = displays.map { display in
            guard counts[display.name, default: 0] > 1 else {
                return DisplayChoice(key: display.key, name: display.name, isAvailable: true)
            }
            let number = seen[display.name, default: 0] + 1
            seen[display.name] = number
            return DisplayChoice(key: display.key, name: "\(display.name) (\(number))", isAvailable: true)
        }
        guard let chosen else {
            selected = DisplayList.defaultDisplay(connected)?.key
            return
        }
        if !choices.contains(where: { $0.key == chosen.key }) {
            choices.append(DisplayChoice(key: chosen.key, name: chosen.name, isAvailable: false))
        }
        selected = chosen.key
    }
}
