import SwiftUI
import TreesCore

/// Finds, switches and creates branches in one field.
struct BranchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    let item: RepoItem
    var createsOnly = false
    /// Icons have no card, so their popover also says what they are and opens them.
    var showsRepository = false
    @Binding var isPresented: Bool
    @State private var text = ""
    @State private var branches: [Branch] = []
    @State private var hasLoaded = false
    @FocusState private var isTyping: Bool

    private var rowHeight: CGFloat { 32 * appFont.layoutScale }
    /// Spaces are not allowed in branch names.
    private var name: String { text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-") }
    private var exact: Branch? { branches.first { $0.name == name } }
    private var canCreate: Bool { hasLoaded && !name.isEmpty && exact == nil && item.status?.needsResolution != true }
    private var shown: [Branch] { name.isEmpty ? branches : branches.filter { $0.name.localizedCaseInsensitiveContains(name) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsRepository {
                HStack(spacing: 8) {
                    Text(item.name).appFont(.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("Open in \(model.editorName)") {
                        isPresented = false
                        model.openInEditor(item)
                    }
                    .buttonStyle(PillStyle(fill: .clear, ink: .primary, isWide: false))
                    .help("Open \(item.name) in \(model.editorName) (⌘O)")
                }
                .padding(EdgeInsets(top: 0, leading: 10, bottom: 2, trailing: 0))
            }
            HStack(spacing: 8) {
                TextField(createsOnly ? "New branch name" : "Find or create a branch", text: $text)
                    .textFieldStyle(.plain)
                    .focused($isTyping)
                    .onSubmit(submit)
                    .padding(.horizontal, 12)
                    .frame(height: 34 * appFont.layoutScale)
                    .background(.background, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
                if canCreate {
                    Button("Create", action: submit).buttonStyle(PillStyle(fill: .accentColor, ink: .onAccent, isWide: false)).help("Create \(name) and switch to it (↩)")
                }
            }
            if !createsOnly, !shown.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(shown) { row($0) } }
                }
                .frame(height: min(CGFloat(shown.count) * rowHeight, rowHeight * 8))
                .scrollBounceBehavior(.basedOnSize)
            }
            Text(footer).appFont(.detail).foregroundStyle(.secondary).padding(EdgeInsets(top: 0, leading: 10, bottom: 2, trailing: 10))
        }
        .padding(10)
        .frame(width: 320 * appFont.layoutScale)
        .appFont(.body)
        .onAppear { isTyping = true }
        .task {
            do {
                branches = try await item.repo.branches(model.git)
                hasLoaded = true
            } catch {
                isPresented = false
                model.failure = Failure(title: "The branches of \(item.name) could not be read", detail: error.localizedDescription)
            }
        }
    }

    private var footer: String {
        if canCreate { return "Return creates \(name) from \(item.branch)" }
        if createsOnly { return exact == nil ? "Starts from \(item.branch)" : "\(name) already exists" }
        return "Type a new name to create a branch"
    }

    private func row(_ branch: Branch) -> some View {
        let isCurrent = branch.name == item.status?.branch && !branch.isRemote
        return Button { choose(branch) } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 12)).opacity(isCurrent ? 1 : 0)
                Text(branch.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if branch.isRemote { Text("Remote").appFont(.detail).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10)
            .frame(height: rowHeight)
        }
        .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 9)))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func submit() {
        if canCreate {
            isPresented = false
            model.createBranch(item, name: name)
        } else if let exact, !createsOnly {
            choose(exact)
        }
    }

    private func choose(_ branch: Branch) {
        isPresented = false
        if branch.name != item.status?.branch { model.switchBranch(item, to: branch) }
    }
}
