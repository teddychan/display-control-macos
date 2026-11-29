import Foundation
import Testing
@testable import DisplayControl

struct FileDarkStateStoreTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "display-control-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func savedStateSurvivesARelaunch() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)

        try FileDarkStateStore(folder: folder).save(saved)

        #expect(try FileDarkStateStore(folder: folder).load() == saved)
    }

    @Test func clearRemovesTheFileAndItsEmptyFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileDarkStateStore(folder: folder)
        try store.save(SavedDarkState(display: Fixtures.dell.key, name: "DELL", state: Fixtures.dellState))

        try store.clear()

        #expect(try store.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func nothingSavedLoadsNil() throws {
        #expect(try FileDarkStateStore(folder: folder).load() == nil)
    }

    @Test func aSavedStateThatCannotBeReadThrowsRatherThanLoadingNil() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileDarkStateStore(folder: folder)
        try store.save(SavedDarkState(display: Fixtures.dell.key, name: "DELL", state: Fixtures.dellState))
        let file = folder.appending(path: "dark-state.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }

        #expect(throws: (any Error).self) { try store.load() }
    }

    @Test func uninstallRemovesTheFolderWhenNothingIsSaved() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Left beside the state, so Light's clear() kept the folder.
        FileManager.default.createFile(atPath: folder.appending(path: ".DS_Store").path, contents: Data())

        FileDarkStateStore(folder: folder).removeFolderIfNothingSaved()

        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func uninstallKeepsASavedStateItCouldNotRestore() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = SavedDarkState(display: Fixtures.dell.key, name: "DELL", state: Fixtures.dellState)
        try FileDarkStateStore(folder: folder).save(saved)

        FileDarkStateStore(folder: folder).removeFolderIfNothingSaved()

        #expect(try FileDarkStateStore(folder: folder).load() == saved)
    }

    @Test func uninstallKeepsASavedStateItCannotRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "dark-state.json")
        try Data("{\"display\":".utf8).write(to: file)

        FileDarkStateStore(folder: folder).removeFolderIfNothingSaved()

        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func uninstallLeavesAnyStateEntryUnreadAndKeepsTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A link reads as nothing saved through load(); the cleanup must not look through it.
        try FileManager.default.createSymbolicLink(
            atPath: folder.appending(path: "dark-state.json").path, withDestinationPath: "/nonexistent"
        )
        let stray = folder.appending(path: ".DS_Store")
        FileManager.default.createFile(atPath: stray.path, contents: Data())

        FileDarkStateStore(folder: folder).removeFolderIfNothingSaved()

        #expect(FileManager.default.fileExists(atPath: stray.path))
    }

    @Test func uninstallKeepsTheFolderWhenItHoldsMoreThanPlainFiles() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appending(path: "stray-link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/nonexistent")
        let stray = folder.appending(path: ".DS_Store")
        FileManager.default.createFile(atPath: stray.path, contents: Data())

        FileDarkStateStore(folder: folder).removeFolderIfNothingSaved()

        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "/nonexistent")
        #expect(!FileManager.default.fileExists(atPath: stray.path))
    }

    @Test func eachBuildRemovesOnlyItsOwnFolder() throws {
        let support = folder
        defer { try? FileManager.default.removeItem(at: support) }
        let release = FileDarkStateStore.folder(in: support, bundleID: "com.dragonapp.display-control")
        let debug = FileDarkStateStore.folder(in: support, bundleID: "com.dragonapp.display-control.debug")
        #expect(release != debug)
        try FileManager.default.createDirectory(at: release, withIntermediateDirectories: true)
        let debugState = SavedDarkState(display: Fixtures.dell.key, name: "DELL", state: Fixtures.dellState)
        try FileDarkStateStore(folder: debug).save(debugState)
        FileManager.default.createFile(atPath: debug.appending(path: ".DS_Store").path, contents: Data())
        try FileDarkStateStore(folder: debug).clear()

        FileDarkStateStore(folder: release).removeFolderIfNothingSaved()

        #expect(!FileManager.default.fileExists(atPath: release.path))
        #expect(FileManager.default.fileExists(atPath: debug.path))
    }

    @Test func uninstallNeverFollowsASymlinkedFolder() throws {
        let elsewhere = folder.appending(path: "elsewhere", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let unrelated = elsewhere.appending(path: "unrelated")
        FileManager.default.createFile(atPath: unrelated.path, contents: Data())
        let link = folder.appending(path: "state", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)

        FileDarkStateStore(folder: link).removeFolderIfNothingSaved()

        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test func aSavedStateThatCannotBeDecodedThrowsRatherThanLoadingNil() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"display\":".utf8).write(to: folder.appending(path: "dark-state.json"))

        #expect(throws: (any Error).self) { try FileDarkStateStore(folder: folder).load() }
    }
}

// Uninstall quits: the display is restored from the saved state first, and only then does the
// state's folder go (#50).
@MainActor
struct UninstallDarkStateTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "display-control-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func theFolderGoesOnlyAfterTheRestore() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let store = FileDarkStateStore(folder: folder)
        let controller = DisplayController(hardware: hardware, store: store, lock: FakeDisplayLock(), watch: FakeDarkWatch())
        controller.darkNow()
        #expect(controller.isDark)

        // Still Dark: the state stays, whatever order the cleanup runs in.
        store.removeFolderIfNothingSaved()
        #expect(FileManager.default.fileExists(atPath: folder.path))

        controller.lightNow()
        store.removeFolderIfNothingSaved()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aRestoreThatFailsKeepsTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let store = FileDarkStateStore(folder: folder)
        let controller = DisplayController(hardware: hardware, store: store, lock: FakeDisplayLock(), watch: FakeDarkWatch())
        controller.darkNow()
        hardware.failingWrite = "brightness"

        controller.lightNow()
        store.removeFolderIfNothingSaved()

        #expect(controller.isDark)
        #expect(try store.load()?.state == Fixtures.studioState)
    }
}
