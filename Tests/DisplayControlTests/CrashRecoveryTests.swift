import Foundation
import ServiceManagement
import Testing
@testable import DisplayControl

struct CrashRecoveryTests {
    @Test func refreshingRegistrationRespectsTheUsersApproval() {
        #expect(RecoveryRegistration.action(status: .notRegistered, recordedBuild: nil, installedBuild: "current") == .register)
        #expect(RecoveryRegistration.action(status: .enabled, recordedBuild: "old", installedBuild: "current") == .refresh)
        #expect(RecoveryRegistration.action(status: .enabled, recordedBuild: "current", installedBuild: "current") == .keep)
        #expect(RecoveryRegistration.action(status: .requiresApproval, recordedBuild: "old", installedBuild: "current") == .keep)
    }

    @Test func missingRegistrationAttemptsToRegisterTheBundledAgent() {
        #expect(RecoveryRegistration.action(status: .notFound, recordedBuild: nil, installedBuild: "current") == .register)
    }

    @Test func reportsApprovalSeparatelyFromRegistrationFailure() {
        #expect(RecoveryAvailability.Issue(status: .requiresApproval) == .approvalRequired)
        #expect(RecoveryAvailability.Issue(status: .notFound) == .unavailable)
        #expect(RecoveryAvailability.Issue(status: .notRegistered) == .unavailable)
        #expect(RecoveryAvailability.Issue(status: .enabled) == nil)
    }

    @MainActor
    @Test(arguments: [".Trash", ".Trashes"])
    func anAgentCannotReopenATrashedBundle(trash: String) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let app = root.appending(path: "Display Control.app")
        let trashed = root.appending(path: "\(trash)/Display Control.app")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)

        #expect(CrashRecovery.canOpenBundle(at: app))
        #expect(!CrashRecovery.canOpenBundle(at: trashed))
    }

    @Test func cleanQuitSuppressesReopeningUntilTheNextManualLaunch() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let record = CleanQuitRecord(url: url, session: "boot:login")
        defer { try? record.clear() }

        try record.clear()
        #expect(!record.wasWrittenInThisSession)
        try record.write()
        #expect(record.wasWrittenInThisSession)
        try record.clear()
        #expect(!record.wasWrittenInThisSession)
    }

    @Test(arguments: ["boot:another-login", "another-boot:login"])
    func staleQuitAllowsLaunchAtLogin(newSession: String) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let oldRecord = CleanQuitRecord(url: url, session: "boot:login")
        defer { try? oldRecord.clear() }
        try oldRecord.write()

        let record = CleanQuitRecord(url: url, session: newSession)
        #expect(!record.wasWrittenInThisSession)
    }

    @Test(arguments: [
        ["LaunchAgents", "com.dragonapp.display-control", "DisplayControl"],
        ["LaunchAgentsDebug", "com.dragonapp.display-control.debug", "Display Control Debug"],
    ])
    func bundledAgentTargetsOnlyItsOwnExecutable(_ identity: [String]) throws {
        let file = URL(filePath: #filePath)
        let root = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let label = "\(identity[1]).recovery"
        let url = root.appending(path: "App/\(identity[0])/\(label).plist")
        let contents = try Data(contentsOf: url)
        let values = try #require(
            PropertyListSerialization.propertyList(from: contents, format: nil) as? [String: Any]
        )

        #expect(values["Label"] as? String == label)
        #expect(values["BundleProgram"] as? String == "Contents/MacOS/\(identity[2])")
        #expect(values["ProgramArguments"] as? [String] == [label, CrashRecovery.agentArgument])
        #expect(values["RunAtLoad"] as? Bool == true)
        #expect(values["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
    }
}
