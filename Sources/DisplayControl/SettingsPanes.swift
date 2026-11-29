import DragonKit
import DragonKitUpdates

/// The Settings sidebar, in canon order (CONFORMANCE §R9, which reads the pane order from this
/// file, so parameter labels here avoid the pane names):
/// General → Permissions → Backup & Restore → What's New → Updates → About → Uninstall.
@MainActor
enum SettingsPanes {
    static func make(
        generalPane: GeneralPane,
        backupConfig: BackupConfig,
        updater: DragonUpdater,
        aboutContent: AboutContent,
        uninstallConfig: UninstallConfig,
        onUninstallCancel: @escaping () -> Void
    ) -> [AnySettingsPane] {
        [
            AnySettingsPane(generalPane),
            // Input Monitoring is added here by a later change; it is the only permission the
            // app will ever ask for.
            AnySettingsPane(PermissionsSettingsPane(permissions: [])),
            AnySettingsPane(BackupSettingsPane(config: backupConfig)),
            AnySettingsPane(WhatsNewSettingsPane(content: WhatsNewConfig.content)),
            AnySettingsPane(UpdatesSettingsPane(updater: updater)),
            AnySettingsPane(AboutSettingsPane(content: aboutContent)),
            AnySettingsPane(UninstallSettingsPane(config: uninstallConfig, onCancel: onUninstallCancel)),
        ]
    }
}
