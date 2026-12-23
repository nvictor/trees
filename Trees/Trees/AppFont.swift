import SwiftUI

/// One weight for all text. Size, not boldness, carries the hierarchy.
enum TextWeight: String, CaseIterable {
    case thin = "Thin", light = "Light", regular = "Regular", medium = "Medium", semibold = "Semibold"
    var fontWeight: Font.Weight {
        switch self { case .thin: .thin; case .light: .light; case .regular: .regular; case .medium: .medium; case .semibold: .semibold }
    }
    var value: NSFont.Weight {
        switch self { case .thin: .thin; case .light: .light; case .regular: .regular; case .medium: .medium; case .semibold: .semibold }
    }
}

/// Text roles with their point size at the default text size.
enum TextRole: CGFloat, CaseIterable {
    case title = 20, name = 17, body = 13, detail = 12
}

/// The typeface, weight and body size chosen in Settings. Other text styles scale with the body size.
struct AppFont: Equatable {
    static let defaultSize = 13.0, sizes = 11.0...18.0
    static let familyKey = "fontFamily", sizeKey = "fontSize", weightKey = "fontWeight"
    /// Empty means the system font.
    var family = ""
    var size = defaultSize
    var weight = TextWeight.regular

    var scale: CGFloat { min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound) / Self.defaultSize }
    /// Rows, cards and buttons grow with large text but never shrink below their normal size.
    var layoutScale: CGFloat { max(scale, 1) }

    func pointSize(_ role: TextRole) -> CGFloat { role.rawValue * scale }

    /// Nil when the family is the system font or is no longer installed.
    func customFont(_ role: TextRole) -> NSFont? {
        guard !family.isEmpty else { return nil }
        let descriptor = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.value.rawValue]])
        guard let font = NSFont(descriptor: descriptor, size: pointSize(role)), font.familyName == family else { return nil }
        return font
    }

    func font(_ role: TextRole) -> Font {
        Font((customFont(role) ?? .systemFont(ofSize: pointSize(role), weight: weight.value)) as CTFont)
    }
}

extension EnvironmentValues {
    @Entry var appFont = AppFont()
}

private struct AppFontModifier: ViewModifier {
    @Environment(\.appFont) private var appFont
    let role: TextRole
    func body(content: Content) -> some View { content.font(appFont.font(role)) }
}

extension View {
    func appFont(_ role: TextRole) -> some View { modifier(AppFontModifier(role: role)) }
}

struct AppearanceSettings: View {
    @AppStorage(AppFont.familyKey) private var family = ""
    @AppStorage(AppFont.sizeKey) private var size = AppFont.defaultSize
    @AppStorage(AppFont.weightKey) private var weight = TextWeight.regular
    private let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        Form {
            Section {
                Picker("Font", selection: $family) {
                    Text("System").tag("")
                    Divider()
                    if !family.isEmpty, !families.contains(family) { Text("\(family) (not installed)").tag(family) }
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                Picker("Weight", selection: $weight) {
                    ForEach(TextWeight.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                LabeledContent("Text size") {
                    HStack {
                        Slider(value: $size, in: AppFont.sizes, step: 1).labelsHidden().accessibilityLabel("Text size")
                        Text("\(Int(size)) pt").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trees").appFont(.name)
                    Label("main", systemImage: "arrow.triangle.branch").appFont(.body).foregroundStyle(.secondary)
                    Text("Up to date").appFont(.detail).foregroundStyle(.secondary)
                }
                .environment(\.appFont, AppFont(family: family, size: size, weight: weight))
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            } header: { Text("Preview").fontWeight(.regular) }
            Button("Use Defaults") { family = ""; size = AppFont.defaultSize; weight = .regular }
                .disabled(family.isEmpty && size == AppFont.defaultSize && weight == .regular)
        }
        .formStyle(.grouped)
    }
}

/// Standard text size shortcuts in the View menu.
struct TextSizeCommands: Commands {
    @AppStorage(AppFont.sizeKey) private var size = AppFont.defaultSize
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Make Text Bigger") { size = min(size + 1, AppFont.sizes.upperBound) }
                .keyboardShortcut("+").disabled(size >= AppFont.sizes.upperBound)
            Button("Make Text Smaller") { size = max(size - 1, AppFont.sizes.lowerBound) }
                .keyboardShortcut("-").disabled(size <= AppFont.sizes.lowerBound)
            Button("Actual Size") { size = AppFont.defaultSize }
                .keyboardShortcut("0").disabled(size == AppFont.defaultSize)
            Divider()
        }
    }
}
