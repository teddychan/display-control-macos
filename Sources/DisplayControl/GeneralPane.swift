import SwiftUI
import DragonKit

struct GeneralPane: SettingsPane {
    let id = "general"
    let title = "app.pane.general"
    let systemImage = "gearshape"
    let model: SettingsModel
    /// The same controller the menu uses, so Settings and the menu always show the same values.
    let autoDim: AutoDimController
    let openPermissions: () -> Void

    var paneBody: some View {
        GeneralPaneView(model: model, autoDim: autoDim, openPermissions: openPermissions)
    }
}

private struct GeneralPaneView: View {
    @Bindable var model: SettingsModel
    @Bindable var autoDim: AutoDimController
    let openPermissions: () -> Void

    var body: some View {
        DragonForm {
            DragonSection(LocalizedStringKey(L("app.general.startup"))) {
                Toggle(L("app.general.launchAtLogin"), isOn: $model.launchAtLogin)
                    .dragonAnnotation(LocalizedStringKey(L("app.general.launchAtLoginHint")))
                if let issue = CrashRecovery.availability.issue {
                    if issue == .approvalRequired {
                        Text(String(format: L("app.general.recoveryApproval"), AppIdentity.displayName))
                        Button(L("app.general.recoveryOpenLoginItems"), action: CrashRecovery.openLoginItemsSettings)
                            .buttonStyle(.link)
                    } else {
                        Text(L("app.general.recoveryUnavailable"))
                    }
                }
            }
            DragonSection(LocalizedStringKey(L("app.general.menuBar"))) {
                Toggle(L("app.general.showInMenuBar"), isOn: $model.showInMenuBar)
                    .dragonAnnotation(LocalizedStringKey(L("app.general.showInMenuBarHint")))
            }
            DragonSection(LocalizedStringKey(L("app.general.languageSection"))) {
                LanguagePicker()
                    .dragonAnnotation(LocalizedStringKey(L("app.general.languageHint")))
            }
            DragonSection(LocalizedStringKey(L("app.general.displaySection"))) {
                displayPicker
                    .dragonAnnotation(LocalizedStringKey(L("app.general.displayHint")))
            }
            DragonSection(LocalizedStringKey(L("app.general.autoDimSection"))) {
                if autoDim.status.isBlocked || !autoDim.status.isWatching { paused }
                Toggle(L("app.general.autoDim"), isOn: $autoDim.autoDim)
                    .disabled(!autoDim.status.autoDimEnabled)
                    .dragonAnnotation(LocalizedStringKey(L("app.general.autoDimHint")))
                Picker(L("app.general.goDarkAfter"), selection: $autoDim.dimAfterMinutes) {
                    ForEach(DimAfter.choices, id: \.self) { minutes in
                        Text(LCount("app.general.goDarkAfter.minutes", minutes)).tag(minutes)
                    }
                }
            }
        }
    }

    /// Lists the controllable displays. The chosen display stays selected, marked unavailable,
    /// while it is unplugged.
    private var displayPicker: some View {
        let choices = autoDim.displayChoices
        return Picker(
            L("app.general.displayToDim"),
            selection: Binding(
                get: { choices.selected },
                set: { key in if let key { autoDim.chooseDisplay(key) } }
            )
        ) {
            if choices.choices.isEmpty {
                Text(L("app.menu.state.noDisplay")).tag(DisplayKey?.none)
            }
            ForEach(choices.choices) { choice in
                Text(choice.isAvailable ? choice.name : String(format: L("app.general.displayUnavailable"), choice.name))
                    .tag(Optional(choice.key))
                    .selectionDisabled(!choice.isAvailable)
            }
        }
    }

    /// Dark When Away is paused, as the menu says, with a link to grant Input Monitoring in Permissions
    /// when that is the reason.
    private var paused: some View {
        let needsPermission = autoDim.status.needsInputMonitoring
        let detail = StatusMenu.pausedDetail(autoDim.status, appName: AppIdentity.displayName)
        return LabeledContent {
            if needsPermission {
                Button(L("app.general.openPermissions"), action: openPermissions)
                    .buttonStyle(.link)
            }
        } label: {
            Label(L("app.menu.state.paused"), systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        }
        .dragonAnnotation(LocalizedStringKey(detail))
    }
}
