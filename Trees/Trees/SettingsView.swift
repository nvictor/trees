import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @ObservedObject var updater: AppUpdater

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { general }
            Tab("Appearance", systemImage: "textformat") { AppearanceSettings() }
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var general: some View {
        @Bindable var model = model
        return Form {
            Section {
                ForEach(model.folders, id: \.self) { folder in
                    HStack {
                        Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") { model.folders.removeAll { $0 == folder } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Stop showing repositories in this folder. Nothing is deleted.")
                    }
                }
                Button("Add Folder…") { model.chooseFolders() }
            } header: { Text("Folders").fontWeight(.regular) }
            Section {
                Picker("Editor", selection: $model.editorID) {
                    ForEach(Editor.installed) { Text($0.name).tag($0.id) }
                }
                Picker("Fetch", selection: $model.fetchMinutes) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 10 minutes").tag(10)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Text("Only when I ask").tag(0)
                }
            }
            Section {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates).disabled(!updater.isConfigured)
            }
        }
        .formStyle(.grouped)
    }
}
