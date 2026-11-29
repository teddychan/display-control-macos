import SwiftUI
import DragonKit

struct GeneralPane: SettingsPane {
    let id = "general"
    let title = "app.pane.general"
    let systemImage = "gearshape"
    let model: SettingsModel

    var paneBody: some View { GeneralPaneView(model: model) }
}

private struct GeneralPaneView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        DragonForm {
            DragonSection(LocalizedStringKey(L("app.general.startup"))) {
                Toggle(L("app.general.launchAtLogin"), isOn: $model.launchAtLogin)
                    .dragonAnnotation(LocalizedStringKey(L("app.general.launchAtLoginHint")))
            }
            DragonSection(LocalizedStringKey(L("app.general.menuBar"))) {
                Toggle(L("app.general.showInMenuBar"), isOn: $model.showInMenuBar)
                    .dragonAnnotation(LocalizedStringKey(L("app.general.showInMenuBarHint")))
            }
            DragonSection(LocalizedStringKey(L("app.general.languageSection"))) {
                LanguagePicker()
                    .dragonAnnotation(LocalizedStringKey(L("app.general.languageHint")))
            }
            // The Display and Auto-dim sections go here, below Language.
        }
    }
}
