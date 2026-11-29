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

    @Test func aSavedStateThatCannotBeDecodedThrowsRatherThanLoadingNil() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"display\":".utf8).write(to: folder.appending(path: "dark-state.json"))

        #expect(throws: (any Error).self) { try FileDarkStateStore(folder: folder).load() }
    }
}
