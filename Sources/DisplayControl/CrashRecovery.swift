import AppKit
import CryptoKit
import DragonKit
import Observation
import OSLog
import Security
import ServiceManagement

@MainActor
enum CrashRecovery {
    nonisolated static let agentArgument = "--crash-recovery-agent"
    static let availability = RecoveryAvailability()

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
            availability.issue = nil
            LoginItem.setEnabled(false)
            UserDefaults.standard.removeObject(forKey: registeredBuildKey)
            if service.status == .enabled || service.status == .requiresApproval { unregister() }
            return
        }
        guard !unregistering else { return }
        guard let installedBuild, quitRecord.session != nil else {
            log.error("The recovery agent is unavailable. Using the standard login item.")
            availability.issue = .unavailable
            LoginItem.setEnabled(true)
            return
        }

        let recordedBuild = UserDefaults.standard.string(forKey: registeredBuildKey)
        let status = service.status
        switch RecoveryRegistration.action(status: status, recordedBuild: recordedBuild, installedBuild: installedBuild) {
        case .register:
            register(installedBuild)
        case .refresh:
            // Keep a login entry if the app exits before it can register the replacement.
            LoginItem.setEnabled(true)
            unregister()
        case .keep:
            applyRegistrationStatus(status)
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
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
                if let error {
                    logRegistrationError(error)
                    if shouldEnable { applyRegistrationStatus(service.status) }
                } else if shouldEnable, let installedBuild {
                    register(installedBuild)
                }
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
        let status = service.status
        log.info("Recovery agent status after registration attempt: \(status.rawValue, privacy: .public)")
        applyRegistrationStatus(status)
    }

    private static func applyRegistrationStatus(_ status: SMAppService.Status) {
        let issue = RecoveryAvailability.Issue(status: status)
        availability.issue = issue
        // Keep ordinary launch at login when registration failed. An agent awaiting approval
        // already has a registration, so do not create a second entry around that choice.
        LoginItem.setEnabled(issue == .unavailable)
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
    case register, refresh, keep

    static func action(status: SMAppService.Status, recordedBuild: String?, installedBuild: String) -> Self {
        switch status {
        // Background Task Management can report a missing record as .notFound even when
        // the agent is bundled. The caller has already checked the plist and executable.
        case .notRegistered, .notFound: .register
        case .enabled where recordedBuild != installedBuild: .refresh
        default: .keep
        }
    }
}

@MainActor
@Observable
final class RecoveryAvailability {
    enum Issue: Equatable {
        case approvalRequired, unavailable

        init?(status: SMAppService.Status) {
            switch status {
            case .enabled: return nil
            case .requiresApproval: self = .approvalRequired
            default: self = .unavailable
            }
        }
    }

    fileprivate(set) var issue: Issue?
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
