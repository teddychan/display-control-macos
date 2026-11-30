import AppKit

@main
struct DisplayControlApp {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == CrashRecovery.agentArgument {
            CrashRecovery.runAgent()
            return
        }
        CrashRecovery.appStarted()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar app, no Dock icon
        app.run()
    }
}
