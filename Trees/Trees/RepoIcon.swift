import AppKit
import SwiftUI
import TreesCore

/// The app icon found in a repository, or a gray tile with a folder when it has none.
struct RepoIcon: View {
    let repo: Repository
    let size: CGFloat
    @State private var icon: ProjectIcon?

    var body: some View {
        Group {
            switch icon ?? IconFinder.cache[repo.id] {
            case .app(let image): Image(nsImage: image).resizable().interpolation(.high)
            case .folder: FolderTile(side: size * 0.9)
            case nil: Color.clear
            }
        }
        .frame(width: size, height: size)
        .contentShape(.rect)
        .task(id: repo.id) { icon = await IconFinder.find(repo) }
        .accessibilityHidden(true)
    }
}

/// As large as the visible part of an app icon and shaped like one, so both line up.
private struct FolderTile: View {
    let side: CGFloat

    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: side * 0.42))
            .foregroundStyle(.primary.opacity(0.32))
            .frame(width: side, height: side)
            .background { RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).fill(.primary.opacity(0.09)).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
    }
}

enum ProjectIcon { case app(NSImage), folder }

@MainActor
enum IconFinder {
    private(set) static var cache: [String: ProjectIcon] = [:]

    static func find(_ repo: Repository) async -> ProjectIcon {
        if let known = cache[repo.id] { return known }
        let found = await Task.detached(priority: .utility) { search(repo.url) }.value
        var image: NSImage?
        switch found {
        case .image(let url):
            image = NSImage(contentsOf: url)
        case .app(let name):
            // An Icon Composer file cannot be drawn directly, so the installed app stands in for it.
            let app = "/Applications/\(name).app"
            if FileManager.default.fileExists(atPath: app) { image = NSWorkspace.shared.icon(forFile: app) }
        case nil: break
        }
        let icon = image.map { ProjectIcon.app(trimmed($0)) } ?? .folder
        cache[repo.id] = icon
        return icon
    }

    private enum Found { case image(URL), app(String) }

    nonisolated private static func search(_ root: URL) -> Found? {
        let skipped: Set<String> = ["build", "DerivedData", "node_modules", "Pods", "Carthage", "vendor"]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        var app: String?
        for case let url as URL in walker {
            if walker.level > 6 || skipped.contains(url.lastPathComponent) {
                walker.skipDescendants()
            } else if url.pathExtension == "xcodeproj" {
                app = app ?? url.deletingPathExtension().lastPathComponent
                walker.skipDescendants()
            } else if url.pathExtension == "appiconset" {
                walker.skipDescendants()
                if let icon = largestImage(in: url) { return .image(icon) }
            }
        }
        return app.map(Found.app)
    }

    nonisolated private static func largestImage(in folder: URL) -> URL? {
        let images = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]))?.filter { $0.pathExtension == "png" } ?? []
        // iOS icons are square and have no margin. They are used only when there is nothing else.
        let mac = images.filter { !$0.lastPathComponent.localizedCaseInsensitiveContains("ios") }
        func bytes(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return (mac.isEmpty ? images : mac).max { bytes($0) < bytes($1) }
    }

    /// Icons come with different margins. Draws the visible part at the same size in every icon.
    private static func trimmed(_ image: NSImage) -> NSImage {
        let side = 256
        var frame = NSRect(x: 0, y: 0, width: side, height: side)
        guard let source = image.cgImage(forProposedRect: &frame, context: nil, hints: nil),
            let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self), let scaled = context.makeImage() else { return image }
        var (left, right, top, bottom) = (side, -1, side, -1)
        for y in 0..<side {
            // Half opaque or more, so a soft shadow does not count.
            for x in 0..<side where pixels[(y * side + x) * 4 + 3] > 127 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right > left, bottom > top, let part = scaled.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)) else { return image }
        let size = NSSize(width: side, height: side)
        return NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: rect.width * 0.05, dy: rect.height * 0.05)
            let scale = min(inset.width / CGFloat(part.width), inset.height / CGFloat(part.height))
            let fitted = CGSize(width: CGFloat(part.width) * scale, height: CGFloat(part.height) * scale)
            NSImage(cgImage: part, size: fitted).draw(in: NSRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2, width: fitted.width, height: fitted.height))
            return true
        }
    }
}
