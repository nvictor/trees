import SwiftUI
import TreesCore

struct RepoCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    let item: RepoItem
    @State private var isHovering = false
    @State private var isReconciling = false
    @State private var isAborting = false

    private var status: RepoStatus { item.status ?? RepoStatus() }
    private var isBusy: Bool { item.activity != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            HStack(spacing: 4) {
                if let error = item.error {
                    Text(error).appFont(.detail).foregroundStyle(Color.conflict).lineLimit(2).help(error)
                } else if status.needsResolution {
                    resolution
                } else {
                    actions
                }
                if let activity = item.activity {
                    Spacer(minLength: 0)
                    cancelButton(activity)
                }
            }
            .frame(minHeight: 38 * appFont.layoutScale, alignment: .leading)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.card)
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(model.selectedID == item.id ? Color.accentColor : .primary.opacity(0.1), lineWidth: model.selectedID == item.id ? 2 : 0.5) }
                .shadow(color: .black.opacity(isHovering ? 0.16 : 0.08), radius: isHovering ? 8 : 1.5, y: isHovering ? 3 : 1)
                .onTapGesture(count: 2) { model.openInEditor(item) }
                .simultaneousGesture(TapGesture().onEnded { model.selectedID = item.id })
        }
        .onHover { isHovering = $0 }
        .contextMenu { RepoMenu(item: item) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
    }

    private var header: some View {
        HStack(spacing: 11) {
            Button { model.openInEditor(item) } label: {
                RepoIcon(repo: item.repo, size: 60)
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
                .help("Switch or create a branch (⌘B)")
                .popover(isPresented: model.isShowing(.newBranch, for: item), arrowEdge: .bottom) { BranchView(item: item, createsOnly: true, isPresented: model.isShowing(.newBranch, for: item)) }
                .popover(isPresented: model.isShowing(.branches, for: item), arrowEdge: .bottom) { BranchView(item: item, isPresented: model.isShowing(.branches, for: item)) }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cancelButton(_ activity: String) -> some View {
        Button { model.cancel(item) } label: {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 28, height: 28)
        }
        .buttonStyle(HoverStyle(shape: .circle))
        .disabled(item.isCanceling)
        .opacity(item.isCanceling ? 0.4 : 1)
        .help("Cancel \(activity.lowercased().dropLast()) (⌘.)")
        .accessibilityLabel("Cancel \(activity.lowercased().dropLast())")
    }

    /// Shows only what can be done, so a finished step makes room for the next one: commit, then push, then gone.
    private var actions: some View {
        HStack(spacing: 4) {
            if status.behind > 0 {
                ActionButton(symbol: "arrow.down", count: status.behind, isLocal: false, isBusy: isBusy, isRunning: item.activity == "Pulling…", help: pullHelp) {
                    if status.isDiverged { isReconciling = true } else { model.pull(item) }
                }
                .confirmationDialog("\(item.name) has changed here and on the remote", isPresented: $isReconciling) {
                    Button("Merge") { model.pull(item, mode: .merge) }
                    Button("Rebase") { model.pull(item, mode: .rebase) }
                } message: {
                    Text("Merge joins \(counted(status.behind, "remote commit")) with your \(counted(status.ahead, "local commit")). Rebase replays yours on top of the remote ones.")
                }
            }
            if !status.files.isEmpty {
                ActionButton(symbol: "plus", count: status.files.count, isLocal: true, isBusy: isBusy, isRunning: item.activity == "Committing…", help: commitHelp) {
                    model.panel = Panel(id: item.id, kind: .commit)
                }
                .popover(isPresented: model.isShowing(.commit, for: item), arrowEdge: .bottom) { CommitView(item: item, isPresented: model.isShowing(.commit, for: item)) }
            }
            if status.canPush {
                ActionButton(symbol: "arrow.up", count: status.ahead, isLocal: true, isBusy: isBusy, isRunning: item.activity == "Pushing…" || item.activity == "Publishing…", help: pushHelp) { model.push(item) }
            }
            Text(item.isCanceling ? "Canceling…" : item.activity ?? summary)
                .appFont(.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 4)
        }
        .padding(.leading, -3)
    }

    /// A reminder of the work: the files being changed, or else the latest commit waiting to move.
    private var summary: String {
        let files = status.files.prefix(4).map { ($0.path as NSString).lastPathComponent }
        return files.isEmpty ? status.outgoing.first ?? status.incoming.first ?? "" : files.joined(separator: ", ")
    }

    private var commitHelp: String { "Commit \(counted(status.files.count, "changed file")) (⌘K)" + list(status.files.map { ($0.path as NSString).lastPathComponent }, of: status.files.count) }

    /// What a button is about to move, below its description.
    private func list(_ lines: [String], of total: Int) -> String {
        guard !lines.isEmpty else { return "" }
        let shown = lines.prefix(5)
        return "\n\n" + shown.map { "• \($0)" }.joined(separator: "\n") + (total > shown.count ? "\nand \(total - shown.count) more" : "")
    }

    private var pullHelp: String {
        if let error = item.fetchError { return "The last fetch failed, so this may be out of date. \(error)" }
        return "Pull \(counted(status.behind, "commit"))" + (status.isDiverged ? "" : " (⌘↓)") + list(status.incoming, of: status.behind)
    }

    private var pushHelp: String {
        let commits = list(status.outgoing, of: status.ahead)
        if status.isUnpublished { return "Publish \(item.branch)" + (status.ahead > 0 ? " with \(counted(status.ahead, "commit"))" : "") + " (⌘↑)" + commits }
        return "Push \(counted(status.ahead, "commit")) (⌘↑)" + commits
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
    private var isOpen: Bool { model.panel?.id == item.id }

    var body: some View {
        Button {
            model.panel = Panel(id: item.id, kind: .branches)
        } label: {
            VStack(spacing: 4) {
                RepoIcon(repo: item.repo, size: 46)
                Text(item.name).appFont(.detail).lineLimit(1).truncationMode(.tail)
            }
            .padding(EdgeInsets(top: 8, leading: 4, bottom: 7, trailing: 4))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 13), isActive: isOpen || model.selectedID == item.id))
        .help(item.status == nil ? item.name : "\(item.name), on \(item.branch)" + (item.fetchError.map { "\nThe last fetch failed: \($0)" } ?? ""))
        .popover(isPresented: model.isShowing(.branches, for: item), arrowEdge: .bottom) { BranchView(item: item, showsRepository: true, isPresented: model.isShowing(.branches, for: item)) }
        .popover(isPresented: model.isShowing(.newBranch, for: item), arrowEdge: .bottom) { BranchView(item: item, createsOnly: true, isPresented: model.isShowing(.newBranch, for: item)) }
        .contextMenu { RepoMenu(item: item) }
    }
}

/// Everything that does not deserve a place on the card.
struct RepoMenu: View {
    @Environment(AppModel.self) private var model
    let item: RepoItem

    var body: some View {
        if item.activity != nil {
            Button("Cancel") { model.cancel(item) }.disabled(item.isCanceling)
            Divider()
        }
        Button("Open in \(model.editorName)") { model.openInEditor(item) }
        Button("Open in Terminal") { model.openInTerminal(item) }
        Button("Show in Finder") { model.reveal(item) }
        if item.status?.hasRemote == true { Button("Open Web Page") { model.openWebPage(item) } }
        Divider()
        Button("New Branch…") { model.panel = Panel(id: item.id, kind: .newBranch) }.disabled(item.status == nil || item.status?.needsResolution == true || item.activity != nil)
        Divider()
        Button("Copy Path") { model.copy(item.repo.url.path) }
        if let branch = item.status?.branch { Button("Copy Branch Name") { model.copy(branch) } }
    }
}

// MARK: Controls

/// The count next to a button is the status, and the button clears it.
private struct ActionButton: View {
    @Environment(AppModel.self) private var model
    let symbol: String
    let count: Int
    /// Local work uses the accent color. Commits to pull stay neutral.
    let isLocal: Bool
    let isBusy: Bool
    let isRunning: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button { if !model.isSettling { action() } } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().fill(isLocal ? Color.accentColor : Color.neutral).opacity(isRunning ? 0.25 : 1)
                    Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(isRunning ? .primary : isLocal ? Color.onAccent : .white)
                }
                .frame(width: 28, height: 28)
                .padding(1)
                if count > 0 {
                    Text(count, format: .number)
                        .appFont(.name)
                        .monospacedDigit()
                        .foregroundStyle(isLocal ? Color.accentColor : .primary)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: count > 0 ? 7 : 4))
        }
        .buttonStyle(HoverStyle(shape: .capsule))
        .disabled(isBusy)
        .opacity(isBusy && !isRunning ? 0.4 : 1)
        .help(help)
        .accessibilityLabel(help.prefix { $0 != "\n" }.replacing(/\ \(⌘.\)/, with: ""))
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
                .opacity(configuration.isPressed ? 0.7 : 1)
                .onHover { isHovering = $0 }
        }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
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
