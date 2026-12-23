import AppKit

struct Editor: Identifiable, Hashable {
    let name: String
    let id: String

    static let known = [
        Editor(name: "Xcode", id: "com.apple.dt.Xcode"),
        Editor(name: "Visual Studio Code", id: "com.microsoft.VSCode"),
        Editor(name: "Cursor", id: "com.todesktop.230313mzl4w4u92"),
        Editor(name: "Zed", id: "dev.zed.Zed"),
        Editor(name: "Sublime Text", id: "com.sublimetext.4"),
        Editor(name: "BBEdit", id: "com.barebones.bbedit"),
        Editor(name: "Nova", id: "com.panic.Nova"),
        Editor(name: "TextMate", id: "com.macromates.TextMate"),
    ]

    static var installed: [Editor] { known.filter { $0.url != nil } }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    func open(_ urls: [URL]) {
        guard let url else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Xcode opens projects rather than folders.
    func open(repository: URL) {
        guard id == "com.apple.dt.Xcode" else { return open([repository]) }
        let files = FileManager.default
        let folders = [repository] + ((try? files.contentsOfDirectory(at: repository, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
        let entries = folders.flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
        let project = entries.first { $0.pathExtension == "xcworkspace" && !$0.path.contains(".xcodeproj/") } ?? entries.first { $0.pathExtension == "xcodeproj" }
        open([project ?? repository])
    }
}
