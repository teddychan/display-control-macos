import Foundation
import DragonKit

/// The Permissions pane's Input Monitoring row, and the menu's Allow Input Monitoring… action.
@MainActor
enum InputMonitoringPermission {
    /// System Settings › Privacy & Security › Input Monitoring: the macOS 13+ URL first, then
    /// the older one.
    static let settingsURLs = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
    ].compactMap(URL.init(string:))

    static func make(access: InputMonitoringAccess) -> DragonPermission {
        DragonPermission(
            id: "inputMonitoring",
            title: "app.permission.inputMonitoring.title",
            details: ["app.permission.inputMonitoring.detail"],
            isRequired: true,
            settingsURLs: settingsURLs,
            check: { access.isGranted },
            request: { access.request() }
        )
    }
}
