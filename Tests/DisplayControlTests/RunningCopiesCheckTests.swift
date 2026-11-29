import Foundation
import Testing

/// `scripts/check-no-running-copies.sh`, which `scripts/hardware-check.sh` runs before it darkens
/// anything: it lets the check go on only when the lookup says for certain that no copy is
/// running (#32). Each test runs the script itself, with a fake lookup.
struct RunningCopiesCheckTests {
    private static let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scripts/check-no-running-copies.sh")

    private func run(lookup: String) throws -> (status: Int32, error: String) {
        let process = Process()
        process.executableURL = Self.script
        process.environment = ProcessInfo.processInfo.environment
            .merging(["DISPLAY_CONTROL_FAKE_LOOKUP": lookup]) { $1 }
        let error = Pipe()
        process.standardError = error
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, text)
    }

    @Test func noCopyRunningLetsTheCheckGoOn() throws {
        let result = try run(lookup: "none")
        #expect(result.status == 0)
        #expect(result.error.isEmpty)
    }

    @Test func aRunningCopyStopsTheCheck() throws {
        let result = try run(lookup: "com.dragonapp.display-control.debug")
        #expect(result.status == 1)
        #expect(result.error.contains("quit every copy of Display Control"))
        #expect(result.error.contains("com.dragonapp.display-control.debug"))
    }

    @Test func aLookupThatFailsStopsTheCheck() throws {
        let result = try run(lookup: "error")
        #expect(result.status == 1)
        #expect(result.error.contains("can't tell whether Display Control is running"))
    }
}
