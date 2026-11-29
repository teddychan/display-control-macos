import Foundation
import Testing
@testable import DisplayControl

/// Darkens the real default display. Skipped unless `scripts/hardware-check.sh` runs it: that
/// script warns first and restores the display on every exit path (AGENTS.md, Display rule 11).
///
/// Modes, from `DISPLAY_CONTROL_HARDWARE`:
/// - `dark`: Dark for at most 3 seconds, then Light; the end state must match the start.
/// - `overwrite`: Dark, then the pre-dark table is written over the zero one, as WindowServer
///   does when any app that set gamma quits (#26). The zero table must be back within half a second and stay for
///   two seconds, then Light; the end state must match the start. Dark for about 3 seconds.
/// - `hang`: Dark, then `kill -9` itself after a second, as a crash would.
/// - `autodim`: Auto-dim with Dim after 1 minute on a fake clock goes Dark on the real display,
///   then a fake key press lights it after at most 3 seconds; the end state must match the
///   start.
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
        let controller = DisplayController(hardware: hardware, store: store, lock: FileDisplayLock.shared())

        switch mode {
        case "dark", "overwrite", "hang", "autodim":
            let display = try #require(DisplayList.defaultDisplay(hardware.connectedDisplays()))
            let start = try #require(hardware.readState(of: display))
            log("display \(display.name), start \(describe(start))")

            // In `autodim` mode the state machine drives the same controller, with a fake clock
            // and a fake monitor, so only the display is real. Built only there: `hang` never
            // reaches the deferred cleanup.
            var autoDimRig: (suite: TestSuite, autoDim: AutoDimController, monitor: FakeInputMonitor)?
            defer { autoDimRig?.suite.remove() }
            if mode == "autodim" {
                let suite = TestSuite()
                let clock = FakeClock()
                let timer = FakeAutoDimTimer(clock: clock)
                let monitor = FakeInputMonitor()
                let input = LocalInputController(
                    display: controller, monitor: monitor, access: FakeInputMonitoringAccess(granted: true)
                )
                let settings = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
                settings.dimAfterMinutes = 1
                let autoDim = AutoDimController(
                    display: controller, input: input, settings: settings, timer: timer, now: { clock.now }
                )
                autoDimRig = (suite, autoDim, monitor)
                input.refreshPermission()
                timer.advance(by: 59)
                try #require(!controller.isDark, "went Dark before Idle reached Dim after")
                timer.advance(by: 1)
                try #require(autoDim.status.isDark)
            } else {
                controller.darkNow()
            }
            // Kept until readback confirms the restore: Light deletes the saved state as soon as
            // its writes report success, and the script needs a copy if readback disagrees.
            let backup = folder.appending(path: "backup", directoryHint: .isDirectory)
            if mode != "hang" {
                try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: folder.appending(path: "dark-state.json"), to: backup.appending(path: "dark-state.json"))
            }
            log("DARK at \(timestamp())")
            // The previous run's process quitting makes WindowServer put the ColorSync table back
            // a moment later (#26); give the watch time to undo that before reading.
            var dark = try #require(hardware.readState(of: display))
            let readUntil = ContinuousClock.now + .seconds(1)
            while !dark.gamma.isZeroed, ContinuousClock.now < readUntil {
                try await Task.sleep(for: .milliseconds(10))
                dark = try #require(hardware.readState(of: display))
            }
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

            if mode == "overwrite" {
                try await checkOverwriteIsUndone(on: display, with: start.gamma, hardware: hardware)
            } else {
                try await Task.sleep(for: .seconds(3))
            }
            if let autoDimRig {
                autoDimRig.monitor.send(.keyboard)
                try #require(!autoDimRig.autoDim.status.isDark)
            } else {
                controller.lightNow()
            }
            log("LIGHT at \(timestamp())")
            let end = try #require(hardware.readState(of: display))
            log("end \(describe(end))")
            if expectSame(end, start) { try FileManager.default.removeItem(at: backup) }

        case "restore":
            // The script runs this only after a Dark run left a saved state; none means that
            // run never went Dark, so crash recovery wasn't exercised.
            let saved = try #require(try store.load(), "no saved state to restore")
            controller.lightNow()
            // A running copy of the app may hold the display for a moment: wait for it rather
            // than exit with the restore still pending.
            for _ in 0..<20 where controller.isDark {
                try await Task.sleep(for: .milliseconds(500))
                controller.lightNow()
            }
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

    /// Writes `table` (the pre-dark one, which is what WindowServer puts back) over this display
    /// only, then times the watch. Expectations rather than requirements, so Light still runs when
    /// one fails.
    private func checkOverwriteIsUndone(
        on display: ConnectedDisplay, with table: GammaTable, hardware: SystemDisplayHardware
    ) async throws {
        // The previous run's process quitting resets gamma about a quarter second later; let
        // that land and be undone first, so it can't fall inside the two-second check below.
        try await Task.sleep(for: .milliseconds(700))
        #expect(hardware.setGamma(table, on: display))
        let overwrittenMax = hardware.readGamma(of: display)?.red.max() ?? -1
        log("OVERWRITTEN at \(timestamp()), gamma max \(overwrittenMax)")
        #expect(overwrittenMax > 0)
        let zeroedAfter = try await waitForBlack(display, hardware: hardware, within: .seconds(1))
        log("zero table back after \(zeroedAfter.map { "\($0)" } ?? "never")")
        #expect(zeroedAfter.map { $0 <= .milliseconds(500) } == true)

        var notBlack = 0
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(100))
            if hardware.readGamma(of: display)?.isZeroed != true { notBlack += 1 }
        }
        log("readbacks not black over the next 2 s: \(notBlack) of 20")
        #expect(notBlack == 0)
    }

    /// How long until the display's gamma reads back all zero, or `nil` if it doesn't within
    /// `limit`.
    private func waitForBlack(
        _ display: ConnectedDisplay, hardware: SystemDisplayHardware, within limit: Duration
    ) async throws -> Duration? {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < limit {
            if hardware.readGamma(of: display)?.isZeroed == true { return ContinuousClock.now - start }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    @discardableResult
    private func expectSame(_ end: DisplayState, _ start: DisplayState) -> Bool {
        let gammaDelta = zip(end.gamma.red + end.gamma.green + end.gamma.blue,
                             start.gamma.red + start.gamma.green + start.gamma.blue)
            .map { abs($0 - $1) }.max() ?? 0
        let checks = [
            end.autoBrightness == start.autoBrightness,
            abs(end.brightness - start.brightness) < 0.005,
            end.gamma.red.count == start.gamma.red.count,
            gammaDelta < 0.001,
        ]
        #expect(end.autoBrightness == start.autoBrightness)
        #expect(abs(end.brightness - start.brightness) < 0.005)
        #expect(end.gamma.red.count == start.gamma.red.count)
        #expect(gammaDelta < 0.001)
        return !checks.contains(false)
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
