import AppKit
import CoreGraphics
import DragonKit

/// The real display layer: brightness and auto-brightness through DisplayServices (a private
/// framework, loaded at runtime), gamma through CoreGraphics transfer tables.
///
/// These are the only calls it makes. Brightness 0 alone stops at the backlight floor, which is
/// why gamma is zeroed too. Gamma set here lasts only while this process lives; macOS resets it
/// when the app quits or dies.
@MainActor
final class SystemDisplayHardware: DisplayHardware {
    private typealias GetFloat = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFloat = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias GetBool = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
    private typealias SetBool = @convention(c) (CGDirectDisplayID, Bool) -> Int32
    private typealias Query = @convention(c) (CGDirectDisplayID) -> Bool

    private struct Functions {
        let getBrightness: GetFloat
        let setBrightness: SetFloat
        let canChangeBrightness: Query
        let hasAutoBrightness: Query
        let autoBrightnessEnabled: GetBool
        let setAutoBrightness: SetBool
    }

    private let functions: Functions?

    init() {
        functions = Self.loadFunctions()
    }

    private static func loadFunctions() -> Functions? {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, as _: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let getBrightness = symbol("DisplayServicesGetBrightness", as: GetFloat.self),
              let setBrightness = symbol("DisplayServicesSetBrightness", as: SetFloat.self),
              let canChange = symbol("DisplayServicesCanChangeBrightness", as: Query.self),
              let hasAuto = symbol("DisplayServicesHasAmbientLightCompensation", as: Query.self),
              let autoEnabled = symbol("DisplayServicesAmbientLightCompensationEnabled", as: GetBool.self),
              let setAuto = symbol("DisplayServicesEnableAmbientLightCompensation", as: SetBool.self)
        else { return nil }
        return Functions(
            getBrightness: getBrightness, setBrightness: setBrightness,
            canChangeBrightness: canChange, hasAutoBrightness: hasAuto,
            autoBrightnessEnabled: autoEnabled, setAutoBrightness: setAuto
        )
    }

    func connectedDisplays() -> [ConnectedDisplay] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        let names = Dictionary(
            NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, String)? in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                else { return nil }
                return (number.uint32Value, screen.localizedName)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return ids.prefix(Int(count)).map { id in
            ConnectedDisplay(
                key: DisplayKey(
                    vendor: CGDisplayVendorNumber(id),
                    model: CGDisplayModelNumber(id),
                    serial: CGDisplaySerialNumber(id)
                ),
                displayID: id,
                name: names[id] ?? L("app.display.unnamed"),
                canSetBrightness: canSetBrightness(id),
                isBuiltIn: CGDisplayIsBuiltin(id) != 0
            )
        }
    }

    /// A virtual display, or one whose backlight the Mac can't drive, fails here.
    private func canSetBrightness(_ id: CGDirectDisplayID) -> Bool {
        guard let functions, functions.canChangeBrightness(id) else { return false }
        var value: Float = 0
        return functions.getBrightness(id, &value) == 0
    }

    func readState(of display: ConnectedDisplay) -> DisplayState? {
        guard let functions else { return nil }
        let id = display.displayID
        var brightness: Float = 0
        guard functions.getBrightness(id, &brightness) == 0 else { return nil }

        var autoBrightness: Bool?
        if functions.hasAutoBrightness(id) {
            var enabled = false
            guard functions.autoBrightnessEnabled(id, &enabled) == 0 else { return nil }
            autoBrightness = enabled
        }

        guard let gamma = readGamma(of: display) else { return nil }
        return DisplayState(autoBrightness: autoBrightness, brightness: brightness, gamma: gamma)
    }

    func readGamma(of display: ConnectedDisplay) -> GammaTable? {
        let id = display.displayID
        let capacity = Int(CGDisplayGammaTableCapacity(id))
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = [CGGammaValue](repeating: 0, count: capacity)
        var blue = [CGGammaValue](repeating: 0, count: capacity)
        var sampleCount: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, UInt32(capacity), &red, &green, &blue, &sampleCount) == .success,
              sampleCount > 0 else { return nil }
        let samples = Int(sampleCount)
        return GammaTable(
            red: Array(red.prefix(samples)),
            green: Array(green.prefix(samples)),
            blue: Array(blue.prefix(samples))
        )
    }

    func setAutoBrightness(_ on: Bool, on display: ConnectedDisplay) -> Bool {
        functions?.setAutoBrightness(display.displayID, on) == 0
    }

    func setBrightness(_ value: Float, on display: ConnectedDisplay) -> Bool {
        functions?.setBrightness(display.displayID, value) == 0
    }

    func setGamma(_ table: GammaTable, on display: ConnectedDisplay) -> Bool {
        let count = min(table.red.count, table.green.count, table.blue.count)
        guard count > 0 else { return false }
        return CGSetDisplayTransferByTable(display.displayID, UInt32(count), table.red, table.green, table.blue) == .success
    }
}
