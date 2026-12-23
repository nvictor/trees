//
//  TreesApp.swift
//  Trees
//
//  Created by Victor Noagbodji on 12/23/26.
//

import SwiftUI

@main
struct TreesApp: App {
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        Window("Trees", id: "main") {
            ContentView()
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        }
    }
}
