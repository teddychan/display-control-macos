import AppKit
import CryptoKit
import DragonKit
import OSLog
import Security
import ServiceManagement

@MainActor
enum CrashRecovery {
    nonisolated static let agentArgument = "--crash-recovery-agent"

    private static let log = Logger(subsystem: AppIdentity.bundleID, category: "crash-recovery")
    private static let plistName = "\(AppIdentity.bundleID).recovery.plist"
    private static let service = SMAppService.agent(plistName: plistName)
    private static let registeredBuildKey = "crashRecoveryRegisteredBuild"
    private static let installedBuild: String? = {
        let plist = Bundle.main.bundleURL.appending(path: "Contents/Library/LaunchAgents/\(plistName)")
        guard let executable = Bundle.main.executableURL,
              let program = try? Data(contentsOf: executable, options: .mappedIfSafe),
              let configuration = try? Data(contentsOf: plist) else { return nil }
        return "\(SHA256.hash(data: program)) \(SHA256.hash(data: configuration))"
    }()
    private static let quitRecord = CleanQuitRecord(
        url: FileManager.default.temporaryDirectory.appending(path: "\(AppIdentity.bundleID).clean-quit"),
        session: sessionIdentifier()
    )
    private static var opening = false
    private static var shouldEnable = false
    private static var unregistering = false

    static func setEnabled(_ enabled: Bool) {
        shouldEnable = enabled
        if !enabled {
            LoginItem.setEnabled(false)
            UserDefaults.standard.removeObject(forKey: registeredBuildKey)
            if service.status == .enabled || service.status == .requiresApproval { unregister() }
            return
        }
        guard !unregistering else { return }
        guard let installedBuild, quitRecord.session != nil else {
            log.error("The recovery agent is unavailable. Using the standard login item.")
            LoginItem.setEnabled(true)
            return
        }

        let recordedBuild = UserDefaults.standard.string(forKey: registeredBuildKey)
        switch RecoveryRegistration.action(status: service.status, recordedBuild: recordedBuild, installedBuild: installedBuild) {
        case .register:
            register(installedBuild)
        case .refresh:
            // Keep a login entry if the app exits before it can register the replacement.
            LoginItem.setEnabled(true)
            unregister()
        case .fallback:
            log.error("Service Management could not find the recovery agent.")
            LoginItem.setEnabled(true)
        case .keep:
            // Migrate the registration used by 1.0.0, including when the agent awaits approval.
            LoginItem.setEnabled(false)
        }
    }

    static func uninstall() {
        shouldEnable = false
        LoginItem.setEnabled(false)
        if !unregistering && service.status != .notRegistered {
            do { try service.unregister() } catch { logRegistrationError(error) }
        }
    }

    private static func unregister() {
        guard !unregistering else { return }
        unregistering = true
        service.unregister { error in
            Task { @MainActor in
                unregistering = false
                if let error { logRegistrationError(error) }
                else if shouldEnable, let installedBuild { register(installedBuild) }
            }
        }
    }

    private static func register(_ build: String) {
        do {
            try service.register()
            UserDefaults.standard.set(build, forKey: registeredBuildKey)
        } catch {
            logRegistrationError(error)
        }
        if service.status == .enabled || service.status == .requiresApproval { LoginItem.setEnabled(false) }
    }

    private static func logRegistrationError(_ error: any Error) {
        log.error("Could not change recovery agent registration: \(error.localizedDescription, privacy: .public)")
    }

    static func appStarted() {
        updateQuitRecord { try quitRecord.clear() }
    }

    static func appQuit() {
        updateQuitRecord { try quitRecord.write() }
    }

    static func canOpenBundle(at url: URL) -> Bool {
        let components = url.pathComponents
        return !components.contains(".Trash") && !components.contains(".Trashes")
            && FileManager.default.fileExists(atPath: url.path)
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
                guard canOpenBundle(at: bundleURL), !opening,
                    !NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID)
                    .contains(where: {
                        !$0.isTerminated && $0.processIdentifier != getpid()
                    }), !quitRecord.wasWrittenInThisSession else { return }
                guard service.status == .enabled else { return }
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

enum RecoveryRegistration {
    case register, refresh, fallback, keep

    static func action(status: SMAppService.Status, recordedBuild: String?, installedBuild: String) -> Self {
        switch status {
        case .notRegistered: .register
        case .enabled where recordedBuild != installedBuild: .refresh
        case .notFound: .fallback
        default: .keep
        }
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
