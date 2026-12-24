//
//  TreesApp.swift
//  Trees
//
//  Created by Victor Noagbodji on 12/23/26.
//

import SwiftUI
import TreesCore

@main
struct TreesApp: App {
    @State private var model = AppModel()
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        Window("Trees", id: "main") {
            MainView().environment(model)
        }
        .defaultSize(width: 1136, height: 720)
        .commands {
            TextSizeCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Repositories…") { model.chooseFolders() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(!model.canRefresh)
            }
            CommandGroup(replacing: .textEditing) { SearchCommand() }
            CommandMenu("Repository") { RepositoryCommands(model: model) }
        }

        Settings {
            SettingsView(updater: updater).environment(model)
        }
    }
}

private struct SearchCommand: View {
    @FocusedValue(\.search) private var search

    var body: some View {
        Button("Search") { search?.wrappedValue = true }
            .keyboardShortcut("f")
            .disabled(search == nil)
    }
}

/// Acts on the card or icon that was clicked last.
private struct RepositoryCommands: View {
    let model: AppModel

    var body: some View {
        let item = model.selected
        let status = item?.activity == nil ? item?.status : nil
        let canBranch = item != nil && status != nil && item?.error == nil
        Button("Commit…") { item.map { model.panel = Panel(id: $0.id, kind: .commit) } }
            .keyboardShortcut("k")
            .disabled(status.map { $0.files.isEmpty || $0.needsResolution } ?? true)
        Button("Pull") { item.map { model.pull($0) } }
            .keyboardShortcut(.downArrow)
            // Diverged branches need a choice, which the card offers.
            .disabled(status.map { $0.behind == 0 || $0.isDiverged || $0.needsResolution } ?? true)
        Button(status?.isUnpublished == true ? "Publish" : "Push") { item.map { model.push($0) } }
            .keyboardShortcut(.upArrow)
            .disabled(status.map { !$0.canPush || $0.needsResolution } ?? true)
        Button("Cancel") { item.map(model.cancel) }
            .keyboardShortcut(".")
            .disabled(item?.activity == nil || item?.isCanceling == true)
        Divider()
        Button("Switch Branch…") { item.map { model.panel = Panel(id: $0.id, kind: .branches) } }
            .keyboardShortcut("b")
            .disabled(!canBranch)
        Button("New Branch…") { item.map { model.panel = Panel(id: $0.id, kind: .newBranch) } }
            .keyboardShortcut("n")
            .disabled(!canBranch || status?.needsResolution == true)
        Divider()
        Button("Open in \(model.editorName)") { item.map(model.openInEditor) }
            .keyboardShortcut("o")
            .disabled(item == nil)
        Button("Open in Terminal") { item.map(model.openInTerminal) }.disabled(item == nil)
        Button("Show in Finder") { item.map(model.reveal) }.disabled(item == nil)
        Button("Open Web Page") { item.map(model.openWebPage) }.disabled(status?.hasRemote != true)
    }
}
