import Foundation
import Testing
@testable import DisplayControl

/// Darkens the real default display. Skipped unless `scripts/hardware-check.sh` runs it: that
/// script warns first and restores the display on every exit path (AGENTS.md, Display rule 11).
///
/// Modes, from `DISPLAY_CONTROL_HARDWARE`:
/// - `dark`: Dark for at most 3 seconds, then Light; the end state must match the start.
/// - `hang`: Dark, then `kill -9` itself after a second, as a crash would.
/// - `restore`: what the next launch does: restore from the saved state, then check it.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DISPLAY_CONTROL_HARDWARE"] != nil))
struct HardwareCheckTests {
    private let environment = ProcessInfo.processInfo.environment

    @Test func hardwareCheck() async throws {
        let mode = try #require(environment["DISPLAY_CONTROL_HARDWARE"])
        let folder = URL(fileURLWithPath: try #require(environment["DISPLAY_CONTROL_STATE_DIR"]))
        let hardware = SystemDisplayHardware()
        let store = FileDarkStateStore(folder: folder)
        let controller = DisplayController(hardware: hardware, store: store)

        switch mode {
        case "dark", "hang":
            let display = try #require(DisplayList.defaultDisplay(hardware.connectedDisplays()))
            let start = try #require(hardware.readState(of: display))
            log("display \(display.name), start \(describe(start))")

            controller.darkNow()
            log("DARK at \(timestamp())")
            let dark = try #require(hardware.readState(of: display))
            log("dark state \(describe(dark))")
            try #require(dark.brightness < 0.01)
            try #require(dark.autoBrightness != true)
            try #require(dark.gamma.isZeroed)

            if mode == "hang" {
                // A crash while Dark: no Light, no Quit, just SIGKILL after a second. The marker
                // tells the script this run really reached Dark first.
                try "".write(to: folder.appending(path: "dark-verified"), atomically: true, encoding: .utf8)
                try await Task.sleep(for: .seconds(1))
                log("kill -9 at \(timestamp())")
                kill(getpid(), SIGKILL)
                return
            }

            try await Task.sleep(for: .seconds(3))
            controller.lightNow()
            log("LIGHT at \(timestamp())")
            let end = try #require(hardware.readState(of: display))
            log("end \(describe(end))")
            expectSame(end, start)

        case "restore":
            // The script runs this only after a Dark run left a saved state; none means that
            // run never went Dark, so crash recovery wasn't exercised.
            let saved = try #require(store.load(), "no saved state to restore")
            controller.lightNow()
            log("RESTORED at \(timestamp())")
            #expect(!controller.isDark)
            let display = try #require(hardware.connectedDisplays().first { $0.key == saved.display })
            let end = try #require(hardware.readState(of: display))
            log("saved \(describe(saved.state)), end \(describe(end))")
            expectSame(end, saved.state)

        default:
            Issue.record("unknown mode \(mode)")
        }
    }

    private func expectSame(_ end: DisplayState, _ start: DisplayState) {
        #expect(end.autoBrightness == start.autoBrightness)
        #expect(abs(end.brightness - start.brightness) < 0.005)
        #expect(end.gamma.red.count == start.gamma.red.count)
        let gammaDelta = zip(end.gamma.red + end.gamma.green + end.gamma.blue,
                             start.gamma.red + start.gamma.green + start.gamma.blue)
            .map { abs($0 - $1) }.max() ?? 0
        #expect(gammaDelta < 0.001)
    }

    private func describe(_ state: DisplayState) -> String {
        let auto = state.autoBrightness.map { $0 ? "on" : "off" } ?? "none"
        return "auto-brightness \(auto), brightness \(state.brightness), gamma max \(state.gamma.red.max() ?? -1)"
    }

    private func timestamp() -> String {
        Date().formatted(.iso8601.time(includingFractionalSeconds: true))
    }

    private func log(_ message: String) {
        print("hardware: \(message)")
    }
}
