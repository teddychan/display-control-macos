/// The only code that reads or writes brightness, auto-brightness and gamma. It never uses
/// display sleep, never disconnects a display and never changes the main display or the
/// arrangement (AGENTS.md, Display rules 2 and 3).
@MainActor
protocol DisplayHardware: AnyObject {
    /// Every display macOS reports as connected, controllable or not.
    func connectedDisplays() -> [ConnectedDisplay]
    /// `nil` when the display can't be read, for example because it was just unplugged.
    func readState(of display: ConnectedDisplay) -> DisplayState?
    /// The gamma part of `readState`, cheap enough to call several times a second while Dark.
    func readGamma(of display: ConnectedDisplay) -> GammaTable?
    /// Each write returns whether it took effect.
    func setAutoBrightness(_ on: Bool, on display: ConnectedDisplay) -> Bool
    func setBrightness(_ value: Float, on display: ConnectedDisplay) -> Bool
    func setGamma(_ table: GammaTable, on display: ConnectedDisplay) -> Bool
}

/// Wakes the controller while Dark, so it can put the zero gamma table back when something else
/// has written over it.
///
/// WindowServer puts a display's ColorSync table back about a quarter second after any process
/// that set gamma quits, overwriting every other app's table and sending no event, so a periodic
/// check is the only sure way to see it.
@MainActor
protocol DarkWatch: AnyObject {
    func start(_ check: @escaping @MainActor () -> Void)
    func stop()
}

/// Where the pre-dark state lives between launches.
protocol DarkStateStore: AnyObject {
    func load() -> SavedDarkState?
    func save(_ state: SavedDarkState) throws
    func clear() throws
}
