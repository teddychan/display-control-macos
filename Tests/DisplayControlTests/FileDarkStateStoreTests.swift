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

        #expect(FileDarkStateStore(folder: folder).load() == saved)
    }

    @Test func clearRemovesTheFileAndItsEmptyFolder() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileDarkStateStore(folder: folder)
        try store.save(SavedDarkState(display: Fixtures.dell.key, name: "DELL", state: Fixtures.dellState))

        try store.clear()

        #expect(store.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func nothingSavedLoadsNil() {
        #expect(FileDarkStateStore(folder: folder).load() == nil)
    }
}
