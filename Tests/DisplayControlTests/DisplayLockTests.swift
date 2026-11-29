import Foundation
import Testing
@testable import DisplayControl

/// Two running copies (Release and Debug) sharing one display (#32).
@MainActor
struct DisplayLockTests {
    private struct Copy {
        let controller: DisplayController
        let store: MemoryDarkStateStore
        let lock: FakeDisplayLock
    }

    private func copy(
        _ hardware: FakeDisplayHardware, _ locks: FakeDisplayLocks, saved: SavedDarkState? = nil
    ) -> Copy {
        let store = MemoryDarkStateStore(saved)
        let lock = FakeDisplayLock(locks)
        return Copy(
            controller: DisplayController(hardware: hardware, store: store, lock: lock, watch: FakeDarkWatch()),
            store: store, lock: lock
        )
    }

    @Test func aCopyDarkeningMidwayThroughAnotherCopysDarkNeverSavesBlack() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let release = copy(hardware, locks)
        let debug = copy(hardware, locks)
        // Both timers fire together: the second copy's Dark lands after the first set brightness
        // to 0 and before it zeroed the gamma.
        hardware.afterWrite = { call in
            if case .setBrightness(_, 0) = call { debug.controller.darkNow() }
        }

        release.controller.darkNow()
        hardware.afterWrite = nil

        #expect(release.controller.isDark)
        #expect(!debug.controller.isDark)
        #expect(debug.store.saved == nil)

        debug.controller.lightNow()
        release.controller.lightNow()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func darkHoldsTheDisplayUntilLightReleasesIt() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let release = copy(hardware, locks)
        let debug = copy(hardware, locks)

        release.controller.darkNow()
        debug.controller.darkNow()
        #expect(release.lock.held == [Fixtures.studio.key])
        #expect(!debug.controller.isDark)

        release.controller.lightNow()
        #expect(release.lock.held.isEmpty)

        debug.controller.darkNow()
        #expect(debug.controller.isDark)
        debug.controller.lightNow()
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aDarkThatStopsBeforeSavingLetsTheDisplayGo() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let release = copy(hardware, FakeDisplayLocks())
        release.store.failSaves = true

        release.controller.darkNow()

        #expect(!release.controller.isDark)
        #expect(release.lock.held.isEmpty)
    }

    @Test func aRestoreThatFailsKeepsHoldingTheDisplay() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let release = copy(hardware, FakeDisplayLocks())
        release.controller.darkNow()
        hardware.failingWrite = "brightness"

        release.controller.lightNow()

        #expect(release.controller.isDark)
        #expect(release.lock.held == [Fixtures.studio.key])
    }

    @Test func aLaunchRestoreWaitsWhileAnotherCopyHoldsTheDisplay() {
        // This copy crashed while Dark; the other copy has since taken the display.
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        locks.states[Fixtures.studio.key] = saved
        let other = FakeDisplayLock(locks)
        _ = other.acquire(Fixtures.studio.key)
        let relaunched = copy(hardware, locks, saved: saved)

        relaunched.controller.lightNow()
        relaunched.controller.displaysChanged()

        #expect(hardware.calls.isEmpty)
        #expect(relaunched.store.saved == saved)

        other.release(Fixtures.studio.key)
        relaunched.controller.lightNow()
        #expect(!relaunched.controller.isDark)
        #expect(relaunched.lock.held.isEmpty)
        #expect(locks.states.isEmpty)
    }

    private static let kept = SavedDarkState(
        display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState, keptWithLock: true)
    private static var crashedState: DisplayState {
        var state = Fixtures.studioState
        state.autoBrightness = false
        state.brightness = 0
        return state
    }

    @Test func aRunningCopyTakingOverFromOneThatCrashedWhileDarkSavesTheRealPreDarkState() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let debug = copy(hardware, locks)
        // Release went Dark and crashed: macOS put the gamma back, but brightness is still 0 and
        // auto-brightness off. Its own saved state sits in its own folder, out of Debug's sight.
        hardware.states[Fixtures.studio.key] = Self.crashedState
        locks.states[Fixtures.studio.key] = Self.kept

        debug.controller.darkNow()

        #expect(debug.store.saved == Self.kept)
        debug.controller.lightNow()
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(locks.states.isEmpty)

        // Release relaunches with its own saved state, which Debug already restored: it writes
        // nothing over what the user set since, and clears it.
        hardware.states[Fixtures.studio.key]?.brightness = 0.8
        hardware.clearCalls()
        let release = copy(hardware, locks, saved: Self.kept)
        release.controller.lightNow()

        #expect(hardware.calls.isEmpty)
        #expect(!release.controller.isDark)
        #expect(release.store.saved == nil)
    }

    @Test func aLaunchRestoresWhatACopyThatCrashedWhileDarkLeft() {
        // Release crashed while Dark; the user opens Debug, which never saved anything itself.
        let hardware = FakeDisplayHardware([(Fixtures.studio, Self.crashedState)])
        let locks = FakeDisplayLocks()
        locks.states[Fixtures.studio.key] = Self.kept
        let debug = copy(hardware, locks)
        #expect(debug.controller.isDark)

        debug.controller.lightNow()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(locks.states.isEmpty)
        #expect(!debug.controller.isDark)
        #expect(debug.lock.held.isEmpty)
    }

    @Test func aLaunchLeavesADisplayAnotherCopyHoldsAlone() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Self.crashedState)])
        let locks = FakeDisplayLocks()
        locks.states[Fixtures.studio.key] = Self.kept
        let other = FakeDisplayLock(locks)
        _ = other.acquire(Fixtures.studio.key)

        let debug = copy(hardware, locks)
        debug.controller.lightNow()
        withExtendedLifetime(other) {}

        #expect(!debug.controller.isDark)
        #expect(hardware.calls.isEmpty)
        #expect(locks.states[Fixtures.studio.key] == Self.kept)
    }

    @Test func aTakeoverKeepsTheInheritedStateAsItIs() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Self.crashedState)])
        let locks = FakeDisplayLocks()
        let debug = copy(hardware, locks)
        locks.states[Fixtures.studio.key] = Self.kept
        debug.store.failSaves = true

        debug.controller.darkNow()

        #expect(!debug.controller.isDark)
        #expect(locks.states[Fixtures.studio.key] == Self.kept)
        #expect(debug.lock.held.isEmpty)
    }

    @Test func aDarkThatCannotSaveItsOwnCopyLeavesNothingWithTheDisplay() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let debug = copy(hardware, locks)
        debug.store.failSaves = true

        debug.controller.darkNow()

        #expect(locks.states.isEmpty)
    }

    @Test func aRelaunchRestoresTheNewestStateKeptWithTheDisplay() {
        // Release crashed while Dark; Debug restored it, went Dark again at a new brightness and
        // crashed too. Release's own saved state is now the older one.
        let older = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        var newerState = Fixtures.studioState
        newerState.brightness = 0.8
        let newer = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: newerState)
        var dark = newerState
        dark.autoBrightness = false
        dark.brightness = 0
        let hardware = FakeDisplayHardware([(Fixtures.studio, dark)])
        let locks = FakeDisplayLocks()
        locks.states[Fixtures.studio.key] = newer
        let release = copy(hardware, locks, saved: older)

        release.controller.lightNow()

        #expect(hardware.states[Fixtures.studio.key] == newerState)
        #expect(locks.states.isEmpty)
        #expect(release.store.saved == nil)
    }

    @Test func aStateSavedBeforeTheLockExistedIsStillRestored() {
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        var dark = Fixtures.studioState
        dark.autoBrightness = false
        dark.brightness = 0
        let hardware = FakeDisplayHardware([(Fixtures.studio, dark)])
        let release = copy(hardware, FakeDisplayLocks(), saved: saved)

        release.controller.lightNow()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }
}

/// The real lock: `flock` on a file per display, shared by every copy of the app.
///
/// Serialized: a process being spawned holds a copy of every open file until it execs, so the
/// crash test's child could briefly hold another test's lock.
@Suite(.serialized)
struct FileDisplayLockTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "display-control-lock-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let key = Fixtures.studio.key

    @Test func onlyOneCopyHoldsADisplayAtATime() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = FileDisplayLock(folder: folder)
        let debug = FileDisplayLock(folder: folder)

        #expect(release.acquire(key))
        #expect(release.acquire(key))
        #expect(!debug.acquire(key))
        #expect(debug.acquire(Fixtures.dell.key))

        release.release(key)
        #expect(debug.acquire(key))
    }

    @Test func theSavedStateStaysWithTheDisplayUntilCleared() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = SavedDarkState(display: key, name: "Studio Display", state: Fixtures.studioState)
        var crashed: FileDisplayLock? = FileDisplayLock(folder: folder)
        #expect(crashed?.acquire(key) == true)
        try crashed?.save(saved)
        crashed = nil

        let next = FileDisplayLock(folder: folder)
        #expect(next.savedState(of: key) == nil)
        #expect(next.acquire(key))
        #expect(next.savedState(of: key) == saved)

        try next.clearSavedState(of: key)
        #expect(next.savedState(of: key) == nil)
        #expect(throws: (any Error).self) { try FileDisplayLock(folder: folder).save(saved) }
    }

    @Test func aCopyThatGoesAwayLetsTheDisplayGo() {
        defer { try? FileManager.default.removeItem(at: folder) }
        var release: FileDisplayLock? = FileDisplayLock(folder: folder)
        #expect(release?.acquire(key) == true)

        release = nil

        #expect(FileDisplayLock(folder: folder).acquire(key))
    }

    @Test func aCrashedOwnerInAnotherProcessNeverBlocks() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let holder = FileDisplayLock(folder: folder)
        #expect(holder.acquire(key))
        let path = holder.path(for: key)
        holder.release(key)

        // Another process takes the lock and is then killed, as a crash would.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        other.arguments = [
            "-e", #"use Fcntl ":flock"; open(F, ">>", $ARGV[0]) or die; flock(F, LOCK_EX) or die; $| = 1; print "held\n"; sleep 30"#,
            path,
        ]
        let out = Pipe()
        other.standardOutput = out
        try other.run()
        defer { if other.isRunning { other.terminate() } }
        let line = out.fileHandleForReading.availableData
        #expect(String(decoding: line, as: UTF8.self) == "held\n")

        let mine = FileDisplayLock(folder: folder)
        #expect(!mine.acquire(key))

        kill(other.processIdentifier, SIGKILL)
        other.waitUntilExit()

        #expect(mine.acquire(key))
    }
}
