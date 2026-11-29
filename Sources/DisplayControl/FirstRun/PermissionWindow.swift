import AppKit
import SwiftUI
import DragonKit

/// The first-run window that explains Input Monitoring. An ordinary window, never modal, so the
/// menu keeps working while it is open.
@MainActor
final class PermissionWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let rootView: PermissionWindowView
    /// Called once the window closes, whether by Not Now, OK, the close button or `close()`.
    var onClose: (() -> Void)?

    init(rootView: PermissionWindowView) {
        self.rootView = rootView
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = rootView.text.title
        window.isReleasedWhenClosed = false
        super.init()
        window.delegate = self
    }

    func show() {
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.close()
    }

    /// The title bar is hidden, but assistive technologies still read the window's title. It
    /// follows the language and the state the window shows.
    func refreshTitle() {
        window.title = rootView.text.title
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

/// App icon, title, body, a picture of the Input Monitoring list, the note, then Not Now and
/// Open System Settings; or, when Input Monitoring is granted but the monitor can't open, Try
/// Again and OK. Content on the standard window background; the one prominent button is the only
/// tinted glass.
struct PermissionWindowView: View {
    @ObservedObject private var localization = LocalizationManager.shared
    let appName: String
    /// Observed, so the window follows the chosen display and the permission.
    let autoDim: AutoDimController
    /// Not Now, or OK when the monitor can't open.
    let onDismiss: () -> Void
    let onOpenSettings: () -> Void
    /// Opens the monitor again now.
    let onTryAgain: () -> Void

    var text: PermissionWindowText {
        PermissionWindowText(appName: appName, status: autoDim.status)
    }

    var body: some View {
        let text = text
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text(text.title)
                .font(.title2.weight(.semibold))
            Text(text.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            InputMonitoringPicture(appName: appName)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text.picture)
            Text(text.note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            GlassEffectContainer {
                HStack(spacing: 12) {
                    if text.monitorUnavailable {
                        Button(text.secondary, action: onTryAgain)
                            .buttonStyle(.glass)
                        Button(text.primary, action: onDismiss)
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button(text.secondary, action: onDismiss)
                            .buttonStyle(.glass)
                            .keyboardShortcut(.cancelAction)
                        Button(text.primary, action: onOpenSettings)
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .controlSize(.large)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 32)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(width: 440)
        .dragonLocalized()
    }
}

/// System Settings › Privacy & Security › Input Monitoring with the app switched on, drawn
/// rather than captured: it follows light and dark mode, carries no personal details, and has
/// no words but the app's name, so it reads the same in every language.
private struct InputMonitoringPicture: View {
    let appName: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SettingsIcon(symbol: "gearshape.fill", color: .gray)
                chevron
                SettingsIcon(symbol: "hand.raised.fill", color: .blue)
                chevron
                SettingsIcon(symbol: "keyboard.fill", color: .gray)
                Spacer()
            }
            .padding(10)
            Divider()
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                Text(appName)
                Spacer()
                // Drawn, not a Toggle: a real switch turns gray whenever this window isn't key,
                // which is exactly while the user is in System Settings.
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 32, height: 18)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).padding(2)
                    }
            }
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .allowsHitTesting(false)
        .focusable(false)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
    }
}

private struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(color.gradient, in: .rect(cornerRadius: 5))
    }
}
