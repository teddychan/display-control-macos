import AppKit
import DragonKit
import OSLog
import Security
import ServiceManagement

@MainActor
enum CrashRecovery {
    nonisolated static let agentArgument = "--crash-recovery-agent"

    private static let log = Logger(subsystem: AppIdentity.bundleID, category: "crash-recovery")
    private static let service = SMAppService.agent(plistName: "\(AppIdentity.bundleID).recovery.plist")
    private static let quitRecord = CleanQuitRecord(
        url: FileManager.default.temporaryDirectory.appending(path: "\(AppIdentity.bundleID).clean-quit"),
        session: sessionIdentifier()
    )
    private static var opening = false

    static func setEnabled(_ enabled: Bool) {
        if enabled && quitRecord.session == nil {
            log.error("Could not identify the current login session. Using the standard login item.")
            LoginItem.setEnabled(true)
            return
        }
        // Migrate the registration used by 1.0.0. Only the agent should launch this build at login.
        LoginItem.setEnabled(false)
        do {
            switch (enabled, service.status) {
            case (true, .notRegistered):
                try service.register()
            case (false, .enabled), (false, .requiresApproval):
                try service.unregister()
            default:
                break
            }
        } catch {
            log.error("Could not change recovery agent registration: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func appStarted() {
        updateQuitRecord { try quitRecord.clear() }
    }

    static func appQuit() {
        updateQuitRecord { try quitRecord.write() }
    }

    static func runAgent() {
        guard quitRecord.session != nil else {
            log.error("Could not identify the current login session.")
            return
        }
        // The agent is a separate process, so disabling it leaves the foreground app running.
        // Open through Launch Services so manual launches and recovery use the same app identity.
        let bundleURL = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard FileManager.default.fileExists(atPath: bundleURL.path) else {
                    exit(EXIT_SUCCESS)
                }
                guard !opening, !NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID)
                    .contains(where: {
                        !$0.isTerminated && $0.processIdentifier != getpid()
                            && $0.bundleURL?.resolvingSymlinksInPath() == bundleURL
                    }), !quitRecord.wasWrittenInThisSession else { return }
                guard service.status == .enabled else { exit(EXIT_SUCCESS) }
                opening = true
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, error in
                    Task { @MainActor in
                        opening = false
                        if let error {
                            log.error("Could not reopen the app: \(error.localizedDescription, privacy: .public)")
                        }
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.run()
    }

    private static func updateQuitRecord(_ update: () throws -> Void) {
        do {
            try update()
        } catch {
            log.error("Could not update the clean quit record: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func sessionIdentifier() -> String? {
        var sessionID: SecuritySessionId = 0
        guard SessionGetInfo(callerSecuritySession, &sessionID, nil) == errSecSuccess else { return nil }
        var bootUUID = [CChar](repeating: 0, count: 64)
        var size = bootUUID.count
        guard sysctlbyname("kern.bootsessionuuid", &bootUUID, &size, nil, 0) == 0 else { return nil }
        let uuid = String(decoding: bootUUID.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
        return "\(uuid):\(sessionID)"
    }
}

/// Both processes see this record. A clean Quit suppresses reopening only until the app is
/// manually opened again or the user starts a new login session.
struct CleanQuitRecord {
    let url: URL
    let session: String?

    var wasWrittenInThisSession: Bool {
        guard let session else { return false }
        return (try? Data(contentsOf: url)) == Data(session.utf8)
    }

    func write() throws {
        if let session { try Data(session.utf8).write(to: url, options: .atomic) }
    }

    func clear() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // There is no earlier clean Quit to clear.
        }
    }
}
