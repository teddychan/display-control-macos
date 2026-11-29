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

    @Test func aCopyFindsTheDisplayHeldOnlyWhileAnotherCopyHasItDark() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let release = copy(hardware, locks)
        let debug = copy(hardware, locks)
        #expect(!debug.controller.isHeldElsewhere)

        release.controller.darkNow()
        #expect(debug.controller.isHeldElsewhere)
        #expect(!release.controller.isHeldElsewhere)

        release.controller.lightNow()
        #expect(!debug.controller.isHeldElsewhere)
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
        let other = FakeDisplayLock(locks)
        _ = other.acquire(Fixtures.studio.key)
        let relaunched = copy(hardware, locks, saved: saved)

        var retries: [@MainActor () -> Void] = []
        relaunched.controller.scheduleRetry = { retries.append($0) }

        relaunched.controller.lightNow()
        relaunched.controller.displaysChanged()

        #expect(hardware.calls.isEmpty)
        #expect(relaunched.store.saved == saved)
        #expect(retries.count == 1)

        // The retry tries again on its own and waits again while the display is still held.
        retries.removeFirst()()
        #expect(hardware.calls.isEmpty)
        #expect(retries.count == 1)

        other.release(Fixtures.studio.key)
        retries.removeFirst()()
        #expect(!relaunched.controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(relaunched.lock.held.isEmpty)
        #expect(retries.isEmpty)
    }
}

/// This copy's own saved state, unreadable for a while (#32).
@MainActor
struct UnreadableSavedStateTests {
    private let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
    private var darkState: DisplayState {
        var state = Fixtures.studioState
        state.autoBrightness = false
        state.brightness = 0
        return state
    }

    @Test func aReadFailureAtLaunchDoesNotSkipTheRestore() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, darkState)])
        let store = MemoryDarkStateStore(saved)
        store.failLoads = true
        let controller = DisplayController(hardware: hardware, store: store, lock: FakeDisplayLock(), watch: FakeDarkWatch())
        var retries: [@MainActor () -> Void] = []
        controller.scheduleRetry = { retries.append($0) }

        controller.lightNow()          // launch
        #expect(hardware.calls.isEmpty)
        #expect(store.saved == saved)
        #expect(retries.count == 1)

        // Still unreadable: keeps trying on its own.
        retries.removeFirst()()
        #expect(retries.count == 1)

        store.failLoads = false
        retries.removeFirst()()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(store.saved == nil)
        #expect(!controller.isDark)
    }

    @Test func anUnreadableStateKeepsDarkNowOffAndTellsTheMenuOnEachRead() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, darkState)])
        let store = MemoryDarkStateStore(saved)
        store.failLoads = true
        let controller = DisplayController(hardware: hardware, store: store, lock: FakeDisplayLock(), watch: FakeDarkWatch())
        var retries: [@MainActor () -> Void] = []
        controller.scheduleRetry = { retries.append($0) }
        var changes = 0
        controller.onChange = { changes += 1 }
        #expect(!controller.canGoDark)

        controller.lightNow()          // launch
        #expect(changes == 1)
        #expect(!controller.canGoDark)

        store.failLoads = false
        var isDarkWhenFound: Bool?
        controller.onChange = { isDarkWhenFound = isDarkWhenFound ?? controller.isDark }
        retries.removeFirst()()

        #expect(isDarkWhenFound == true)
        #expect(!controller.isDark)
        #expect(controller.canGoDark)
    }

    @Test func darkNeverReplacesASavedStateItCouldNotRead() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, darkState)])
        let store = MemoryDarkStateStore(saved)
        store.failLoads = true
        let controller = DisplayController(hardware: hardware, store: store, lock: FakeDisplayLock(), watch: FakeDarkWatch())

        controller.darkNow()

        #expect(hardware.calls.isEmpty)
        #expect(store.saved == saved)

        // Readable again: Dark Now finds the state and restores it instead of going Dark.
        store.failLoads = false
        controller.darkNow()
        #expect(!controller.isDark)
        #expect(store.saved == nil)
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

    @Test func askingWhetherAnotherCopyHoldsADisplayLeavesItFree() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = FileDisplayLock(folder: folder)
        let debug = FileDisplayLock(folder: folder)

        #expect(!debug.isHeldElsewhere(key))
        #expect(release.acquire(key))
        #expect(debug.isHeldElsewhere(key))
        #expect(!release.isHeldElsewhere(key))

        release.release(key)
        #expect(!debug.isHeldElsewhere(key))
        #expect(debug.acquire(key))
    }

    @Test func aCopyThatGoesAwayLetsTheDisplayGo() {
        defer { try? FileManager.default.removeItem(at: folder) }
        var release: FileDisplayLock? = FileDisplayLock(folder: folder)
        #expect(release?.acquire(key) == true)

        release = nil

        #expect(FileDisplayLock(folder: folder).acquire(key))
    }

    @Test func aReleaseLetsTheDisplayGoWhileAChildStillHasTheFileOpen() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = FileDisplayLock(folder: folder)
        #expect(release.acquire(key))
        // A process spawned meanwhile shares the open file until its exec closes it, as here for
        // as long as the child lives.
        let child = try spawnSharing(openFileAt: release.path(for: key))
        defer { kill(child, SIGKILL); waitpid(child, nil, 0) }

        release.release(key)

        #expect(FileDisplayLock(folder: folder).acquire(key))
    }

    @Test func aCopyThatGoesAwayLetsTheDisplayGoWhileAChildStillHasTheFileOpen() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var release: FileDisplayLock? = FileDisplayLock(folder: folder)
        #expect(release?.acquire(key) == true)
        let child = try spawnSharing(openFileAt: release!.path(for: key))
        defer { kill(child, SIGKILL); waitpid(child, nil, 0) }

        release = nil

        #expect(FileDisplayLock(folder: folder).acquire(key))
    }

    /// Starts `/bin/sleep` with this process's open file for `path` as its fd 99, so the child
    /// shares that open file, as every child does for a moment while it is being spawned. A
    /// `dup2` onto a different number drops close-on-exec, so the child keeps it past its exec.
    private func spawnSharing(openFileAt path: String) throws -> pid_t {
        var named = stat()
        try #require(stat(path, &named) == 0)
        let fd = try #require((0..<Int32(getdtablesize())).first { fd in
            var open = stat()
            return fstat(fd, &open) == 0 && open.st_dev == named.st_dev && open.st_ino == named.st_ino
        })
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, fd, 99)
        var pid: pid_t = 0
        let args: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { args.forEach { free($0) } }
        try #require(posix_spawn(&pid, "/bin/sleep", &actions, nil, args, environ) == 0)
        return pid
    }

    @Test func uninstallRemovesTheFolderWhenNoCopyHoldsADisplay() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = FileDisplayLock(folder: folder)
        #expect(release.acquire(key))
        #expect(release.acquire(Fixtures.dell.key))
        release.release(key)
        release.release(Fixtures.dell.key)

        FileDisplayLock(folder: folder).removeUnheldFiles()

        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func uninstallKeepsALockAnotherCopyHolds() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let debug = FileDisplayLock(folder: folder)
        #expect(debug.acquire(key))
        let release = FileDisplayLock(folder: folder)
        #expect(release.acquire(Fixtures.dell.key))
        release.release(Fixtures.dell.key)

        release.removeUnheldFiles()

        #expect(FileManager.default.fileExists(atPath: debug.path(for: key)))
        #expect(!FileManager.default.fileExists(atPath: debug.path(for: Fixtures.dell.key)))
        // The running copy still holds the display; a newcomer still finds it held.
        let newcomer = FileDisplayLock(folder: folder)
        #expect(newcomer.isHeldElsewhere(key))
        #expect(!newcomer.acquire(key))
        debug.release(key)
        #expect(newcomer.acquire(key))
    }

    @Test func aLockFileRemovedWhileACopyOpensItIsNeverHeldTwice() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let seed = FileDisplayLock(folder: folder)
        #expect(seed.acquire(key))
        seed.release(key)
        let debug = FileDisplayLock(folder: folder)
        // Uninstall removes the file after this copy opened it and before it locked it.
        debug.afterOpen = { [folder] in
            debug.afterOpen = nil
            FileDisplayLock(folder: folder).removeUnheldFiles()
        }

        #expect(debug.acquire(key))

        #expect(FileManager.default.fileExists(atPath: debug.path(for: key)))
        #expect(!FileDisplayLock(folder: folder).acquire(key))
    }

    @Test func aSymlinkedLockFileIsRefusedRatherThanRetriedForever() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let lock = FileDisplayLock(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: "elsewhere")
        FileManager.default.createFile(atPath: target.path, contents: nil)
        try FileManager.default.createSymbolicLink(atPath: lock.path(for: key), withDestinationPath: target.path)

        #expect(!lock.acquire(key))
    }

    @Test func uninstallNeverFollowsASymlinkedLocksFolder() throws {
        let elsewhere = folder.appending(path: "elsewhere", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let unrelated = elsewhere.appending(path: "unrelated.lock")
        FileManager.default.createFile(atPath: unrelated.path, contents: nil)
        let link = folder.appending(path: "locks", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)

        FileDisplayLock(folder: link).removeUnheldFiles()

        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: link.path))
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
        #expect(mine.isHeldElsewhere(key))
        #expect(!mine.acquire(key))

        kill(other.processIdentifier, SIGKILL)
        other.waitUntilExit()

        #expect(!mine.isHeldElsewhere(key))
        #expect(mine.acquire(key))
    }
}
