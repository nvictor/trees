import SwiftUI
import TreesCore

struct RepoCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    let item: RepoItem
    let icons: Namespace.ID
    @State private var isReconciling = false
    @State private var isAborting = false

    private var status: RepoStatus { item.status ?? RepoStatus() }
    private var isBusy: Bool { item.activity != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Group {
                if let error = item.error {
                    Text(error).appFont(.detail).foregroundStyle(Color.conflict).lineLimit(2).help(error)
                } else if status.needsResolution {
                    resolution
                } else {
                    actions
                }
            }
            .frame(minHeight: 38 * appFont.layoutScale, alignment: .leading)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.card)
                .strokeBorder(model.selectedID == item.id ? Color.accentColor : .primary.opacity(0.1), lineWidth: model.selectedID == item.id ? 2 : 0.5)
                .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                .onTapGesture { model.selectedID = item.id }
        }
        .contextMenu { RepoMenu(item: item) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
    }

    private var header: some View {
        HStack(spacing: 11) {
            Button { model.openInEditor(item) } label: {
                RepoIcon(repo: item.repo, size: 60).matchedGeometryEffect(id: item.id, in: icons)
            }
            .buttonStyle(PressStyle())
            .help("Open \(item.name) in \(model.editorName) (⌘O)")
            .accessibilityLabel("Open \(item.name) in \(model.editorName)")

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).appFont(.name).lineLimit(1).truncationMode(.middle).help(item.repo.url.path)
                Button { model.panel = Panel(id: item.id, kind: .branches) } label: {
                    Label { Text(item.branch).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "arrow.triangle.branch").imageScale(.small) }
                        .labelStyle(TightLabel())
                        .appFont(.body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 24 * appFont.layoutScale)
                }
                .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 7)))
                .padding(.leading, -6)
                .disabled(isBusy || item.error != nil)
                .help("Switch branch (⌘B)")
                .popover(isPresented: model.isShowing(.branches, for: item), arrowEdge: .bottom) { BranchView(item: item, isPresented: model.isShowing(.branches, for: item)) }
            }
            Spacer(minLength: 0)
            Button { model.panel = Panel(id: item.id, kind: .newBranch) } label: {
                Image(systemName: "plus").font(.system(size: 15)).frame(width: 32, height: 32)
            }
            .buttonStyle(HoverStyle(shape: .circle))
            .disabled(isBusy || item.error != nil || status.needsResolution)
            .help("New branch from \(item.branch) (⌘N)")
            .accessibilityLabel("New branch in \(item.name)")
            .popover(isPresented: model.isShowing(.newBranch, for: item), arrowEdge: .bottom) { BranchView(item: item, createsOnly: true, isPresented: model.isShowing(.newBranch, for: item)) }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: 4) {
            ActionButton(symbol: "arrow.down", count: status.behind, isOn: status.behind > 0, isLocal: false, isBusy: isBusy, help: pullHelp) {
                if status.isDiverged { isReconciling = true } else { model.pull(item) }
            }
            .confirmationDialog("\(item.name) has changed here and on the remote", isPresented: $isReconciling) {
                Button("Merge") { model.pull(item, mode: .merge) }
                Button("Rebase") { model.pull(item, mode: .rebase) }
            } message: {
                Text("Merge joins \(counted(status.behind, "remote commit")) with your \(counted(status.ahead, "local commit")). Rebase replays yours on top of the remote ones.")
            }
            ActionButton(symbol: "plus", count: status.files.count, isOn: !status.files.isEmpty, isLocal: true, isBusy: isBusy, help: status.files.isEmpty ? "No changes to commit" : "Commit \(counted(status.files.count, "changed file")) (⌘K)") {
                model.panel = Panel(id: item.id, kind: .commit)
            }
            .popover(isPresented: model.isShowing(.commit, for: item), arrowEdge: .bottom) { CommitView(item: item, isPresented: model.isShowing(.commit, for: item)) }
            ActionButton(symbol: "arrow.up", count: status.ahead, isOn: status.canPush, isLocal: true, isBusy: isBusy, help: pushHelp) { model.push(item) }
            if let activity = item.activity {
                ProgressView().controlSize(.small).padding(.leading, 6)
                Text(activity).appFont(.detail).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, -3)
    }

    private var pullHelp: String {
        if let error = item.fetchError { return "The last fetch failed, so this may be out of date. \(error)" }
        return status.behind > 0 ? "Pull \(counted(status.behind, "commit")) (⌘↓)" : "Nothing to pull"
    }

    private var pushHelp: String {
        if status.isUnpublished { return "Publish \(item.branch)" + (status.ahead > 0 ? " with \(counted(status.ahead, "commit"))" : "") + " (⌘↑)" }
        if status.ahead > 0 { return "Push \(counted(status.ahead, "commit")) (⌘↑)" }
        return status.hasRemote ? "Nothing to push" : "This repository has no remote"
    }

    private var resolution: some View {
        let title = status.operation?.title ?? "Merge"
        return HStack(spacing: 8) {
            if status.unresolved.isEmpty {
                Button("Continue \(title)") { model.continueOperation(item) }
                    .buttonStyle(PillStyle(fill: .accentColor, ink: .onAccent))
                    .help("The conflicts are resolved. Finish the \(title.lowercased())")
            } else {
                Button("Open \(counted(status.unresolved.count, "Conflict"))") { model.open(status.unresolved, of: item) }
                    .buttonStyle(PillStyle(fill: .conflict.opacity(0.18), ink: .conflict))
                    .help("Open in \(model.editorName): \(status.unresolved.joined(separator: ", "))")
            }
            if status.operation != nil {
                Button("Abort") { isAborting = true }
                    .buttonStyle(PillStyle(fill: .clear, ink: .primary, isWide: false))
                    .help("Go back to before the \(title.lowercased())")
                    .confirmationDialog("Abort the \(title.lowercased()) in \(item.name)?", isPresented: $isAborting) {
                        Button("Abort \(title)", role: .destructive) { model.abortOperation(item) }
                    } message: {
                        Text("Conflicts you have already resolved will be lost.")
                    }
            }
        }
        .disabled(isBusy)
    }
}

/// A repository with nothing to do.
struct RepoTile: View {
    @Environment(AppModel.self) private var model
    let item: RepoItem
    let icons: Namespace.ID
    private var isOpen: Bool { model.panel?.id == item.id }

    var body: some View {
        Button {
            model.panel = Panel(id: item.id, kind: .branches)
        } label: {
            VStack(spacing: 4) {
                RepoIcon(repo: item.repo, size: 46).matchedGeometryEffect(id: item.id, in: icons)
                Text(item.name).appFont(.detail).lineLimit(1).truncationMode(.tail)
            }
            .padding(EdgeInsets(top: 8, leading: 4, bottom: 7, trailing: 4))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 13), isActive: isOpen))
        .help(item.status == nil ? item.name : "\(item.name), on \(item.branch)" + (item.fetchError.map { "\nThe last fetch failed: \($0)" } ?? ""))
        .popover(isPresented: model.isShowing(.branches, for: item), arrowEdge: .bottom) { BranchView(item: item, isPresented: model.isShowing(.branches, for: item)) }
        .popover(isPresented: model.isShowing(.newBranch, for: item), arrowEdge: .bottom) { BranchView(item: item, createsOnly: true, isPresented: model.isShowing(.newBranch, for: item)) }
        .contextMenu { RepoMenu(item: item) }
    }
}

/// Everything that does not deserve a place on the card.
struct RepoMenu: View {
    @Environment(AppModel.self) private var model
    let item: RepoItem

    var body: some View {
        Button("Open in \(model.editorName)") { model.openInEditor(item) }
        Button("Open in Terminal") { model.openInTerminal(item) }
        Button("Show in Finder") { model.reveal(item) }
        if item.status?.hasRemote == true { Button("Open Web Page") { model.openWebPage(item) } }
        Divider()
        Button("Copy Path") { model.copy(item.repo.url.path) }
        if let branch = item.status?.branch { Button("Copy Branch Name") { model.copy(branch) } }
    }
}

// MARK: Controls

/// The count next to a button is the status, and the button clears it.
private struct ActionButton: View {
    let symbol: String
    let count: Int
    let isOn: Bool
    /// Local work uses the accent color. Commits to pull stay neutral.
    let isLocal: Bool
    let isBusy: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isOn ? (isLocal ? Color.onAccent : .white) : .primary.opacity(0.28))
                    .frame(width: 28, height: 28)
                    .background { Circle().fill(isOn ? (isLocal ? Color.accentColor : Color.neutral) : .clear) }
                    .overlay { if !isOn { Circle().strokeBorder(.primary.opacity(0.28), lineWidth: 1.5) } }
                    .padding(1)
                if count > 0 {
                    Text(count, format: .number)
                        .appFont(.name)
                        .monospacedDigit()
                        .foregroundStyle(isLocal ? Color.accentColor : .primary)
                        .contentTransition(.numericText())
                }
            }
            .padding(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: count > 0 ? 7 : 4))
        }
        .buttonStyle(HoverStyle(shape: .capsule, isEnabled: isOn))
        .disabled(!isOn || isBusy)
        .background { Color.clear.contentShape(.rect) }
        .help(help)
        .accessibilityLabel(help.replacing(/\ \(⌘.\)/, with: ""))
    }
}

struct HoverStyle<S: Shape>: ButtonStyle {
    let shape: S
    var isActive = false
    var isEnabled = true

    func makeBody(configuration: Configuration) -> some View { Content(style: self, configuration: configuration) }

    private struct Content: View {
        let style: HoverStyle
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .background(.primary.opacity((isHovering && style.isEnabled) || style.isActive ? 0.09 : 0), in: style.shape)
                .contentShape(style.shape)
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .onHover { isHovering = $0 }
        }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1) }
}

struct PillStyle: ButtonStyle {
    let fill: Color
    let ink: Color
    var isWide = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appFont) private var appFont

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .appFont(.body)
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 15)
            .frame(maxWidth: isWide ? .infinity : nil)
            .frame(height: 34 * appFont.layoutScale)
            .background(fill, in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(fill == .clear ? 0.14 : 0)) }
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}

extension Color {
    static let window = Color(light: 0xF1F1F4, dark: 0x1D1E21)
    static let card = Color(light: 0xFFFFFF, dark: 0x292A2E)
    static let neutral = Color(light: 0x63656E, dark: 0x54565E)
    static let conflict = Color(light: 0xC9241B, dark: 0xFF6961)

    private init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }

    /// White, or black on accents too light for white, such as yellow.
    static var onAccent: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var result = NSColor.white
            appearance.performAsCurrentDrawingAppearance {
                guard let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
                func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
                let light = 0.2126 * linear(accent.redComponent) + 0.7152 * linear(accent.greenComponent) + 0.0722 * linear(accent.blueComponent)
                if light > 0.36 { result = .black }
            }
            return result
        })
    }
}
