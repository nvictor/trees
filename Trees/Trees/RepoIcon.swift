import AppKit
import SwiftUI
import TreesCore

/// The app icon found in a repository, or a small tree drawn from its name.
struct RepoIcon: View {
    let repo: Repository
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? IconFinder.cached(repo) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                // App icons carry a margin around their shape. Trees get the same one.
                TreeArt(name: repo.name).padding(size * 0.05)
            }
        }
        .frame(width: size, height: size)
        .task(id: repo.id) { image = await IconFinder.find(repo) }
        .accessibilityHidden(true)
    }
}

@MainActor
enum IconFinder {
    private static var cache: [String: NSImage?] = [:]

    static func cached(_ repo: Repository) -> NSImage? { cache[repo.id] ?? nil }

    static func find(_ repo: Repository) async -> NSImage? {
        if let known = cache[repo.id] { return known }
        let file = await Task.detached(priority: .utility) { search(repo.url) }.value
        var image: NSImage?
        switch file {
        case .image(let url):
            image = NSImage(contentsOf: url).map(trimmed)
        case .app(let name):
            // An Icon Composer file cannot be drawn directly, so the installed app stands in for it.
            let app = "/Applications/\(name).app"
            if FileManager.default.fileExists(atPath: app) { image = trimmed(NSWorkspace.shared.icon(forFile: app)) }
        case nil: break
        }
        cache[repo.id] = .some(image)
        return image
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

/// The same name always grows the same tree.
struct TreeArt: View {
    let name: String

    private struct Palette { let sky, wood, light, shade, ground: UInt32 }
    private static let palettes = [
        Palette(sky: 0xCFE3D4, wood: 0x7A5A44, light: 0x4F9D69, shade: 0x2F7A54, ground: 0x8FC19A),
        Palette(sky: 0xF7DDBD, wood: 0x7D4B32, light: 0xE98A3C, shade: 0xC4622A, ground: 0xE3B27C),
        Palette(sky: 0x2F3F5C, wood: 0xC9D3E6, light: 0x8FB3E0, shade: 0x5F86BD, ground: 0x46597D),
        Palette(sky: 0xF6D6DC, wood: 0x80505A, light: 0xEA8BA0, shade: 0xCB6680, ground: 0xE2AAB6),
        Palette(sky: 0x24483F, wood: 0xD9C9A0, light: 0xB7D977, shade: 0x84B152, ground: 0x3A6A58),
        Palette(sky: 0xD9D5EE, wood: 0x5D4F78, light: 0x8F7CC8, shade: 0x6B58A6, ground: 0xB3A8DA),
        Palette(sky: 0xF5E6A8, wood: 0x77592F, light: 0xD6A51F, shade: 0xAD7F12, ground: 0xDCC56E),
    ]

    /// Part of a crown. Its right half is in the shade.
    private struct Crown { let path: Path; let middle: CGFloat }
    private static func round(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Crown {
        Crown(path: Path(ellipseIn: CGRect(x: x - a, y: y - b, width: 2 * a, height: 2 * b)), middle: x)
    }
    private static func polygon(_ middle: CGFloat, _ points: [(CGFloat, CGFloat)]) -> Crown {
        Crown(path: Path { $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); $0.closeSubpath() }, middle: middle)
    }
    private static func lines(_ draw: (inout Path) -> Void) -> Path { Path(draw) }
    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Wood and crowns, in a square of 64 points.
    private static let species: [(Path, [Crown])] = [
        (lines { $0.move(to: point(32, 54)); $0.addLine(to: point(32, 20)) },
            [polygon(32, [(32, 7), (47, 27), (40, 27), (51, 43), (13, 43), (24, 27), (17, 27)])]),
        (lines { $0.move(to: point(32, 54)); $0.addLine(to: point(32, 24)) }, [round(32, 24, 17, 16)]),
        (lines { $0.move(to: point(32, 54)); $0.addLine(to: point(32, 26)) }, [round(32, 26, 10, 20)]),
        (lines {
            $0.move(to: point(32, 54)); $0.addLine(to: point(32, 22))
            $0.move(to: point(32, 50)); $0.addCurve(to: point(20, 28), control1: point(32, 40), control2: point(20, 38))
            $0.move(to: point(32, 44)); $0.addCurve(to: point(45, 28), control1: point(33, 36), control2: point(44, 36))
        }, [round(20, 27, 9, 8), round(46, 25, 8, 7), round(32, 17, 11, 10)]),
        (lines {
            $0.move(to: point(31, 54)); $0.addCurve(to: point(22, 28), control1: point(31, 40), control2: point(24, 36))
            $0.move(to: point(31, 52)); $0.addCurve(to: point(43, 28), control1: point(32, 40), control2: point(40, 38))
        }, [Crown(path: Path { $0.move(to: point(8, 30)); $0.addCurve(to: point(32, 11), control1: point(10, 15), control2: point(24, 11)); $0.addCurve(to: point(56, 30), control1: point(40, 11), control2: point(54, 15)); $0.closeSubpath() }, middle: 32)]),
        (lines {
            $0.move(to: point(22, 54)); $0.addLine(to: point(22, 28))
            $0.move(to: point(43, 54)); $0.addLine(to: point(43, 36))
        }, [polygon(22, [(22, 9), (34, 43), (10, 43)]), round(43, 32, 10, 11)]),
    ]

    private static func color(_ hex: UInt32) -> GraphicsContext.Shading {
        .color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    var body: some View {
        // FNV-1a. Swift's own hash changes on every launch.
        let seed = name.utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        let palette = Self.palettes[Int((seed >> 32) % UInt64(Self.palettes.count))]
        let (wood, crowns) = Self.species[Int((seed >> 8) % UInt64(Self.species.count))]
        Canvas { context, size in
            context.scaleBy(x: size.width / 64, y: size.height / 64)
            let frame = CGRect(x: 0, y: 0, width: 64, height: 64)
            context.fill(Path(frame), with: Self.color(palette.sky))
            context.stroke(wood, with: Self.color(palette.wood), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            for crown in crowns {
                context.fill(crown.path, with: Self.color(palette.light))
                var shade = context
                shade.clip(to: Path(CGRect(x: crown.middle, y: 0, width: 64, height: 64)))
                shade.fill(crown.path, with: Self.color(palette.shade))
            }
            context.fill(Path {
                $0.move(to: Self.point(0, 53)); $0.addQuadCurve(to: Self.point(34, 51), control: Self.point(18, 47))
                $0.addQuadCurve(to: Self.point(64, 48), control: Self.point(50, 55)); $0.addLine(to: Self.point(64, 64)); $0.addLine(to: Self.point(0, 64)); $0.closeSubpath()
            }, with: Self.color(palette.ground))
        }
        .clipShape(IconShape())
    }
}

private struct IconShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: rect.width * 0.225, style: .continuous) }
}
