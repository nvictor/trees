import SwiftUI
import TreesCore

struct CommitView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    let item: RepoItem
    @Binding var isPresented: Bool
    @State private var message = ""
    /// Files left out of the commit. New changes that appear meanwhile are included.
    @State private var excluded: Set<String> = []
    @State private var isCommitting = false
    @FocusState private var isWriting: Bool

    private var rowHeight: CGFloat { 28 * appFont.layoutScale }
    private var files: [ChangedFile] { item.status?.files ?? [] }
    private var chosen: [ChangedFile] { files.filter { !excluded.contains($0.path) } }
    private var canCommit: Bool { !chosen.isEmpty && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isCommitting }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Commit to \(item.branch)", text: $message, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .focused($isWriting)
                .padding(EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 11))
                .background(.background, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
                .accessibilityLabel("Commit message")

            ScrollView {
                LazyVStack(spacing: 0) { ForEach(files) { row($0) } }
            }
            .frame(height: min(CGFloat(files.count) * rowHeight, rowHeight * 8))
            .scrollBounceBehavior(.basedOnSize)

            HStack(spacing: 8) {
                if isCommitting {
                    Button(item.isCanceling ? "Canceling…" : "Cancel") { model.cancel(item) }
                        .buttonStyle(PillStyle(fill: .clear, ink: .primary))
                        .help("Cancel the commit (⌘.)")
                        .disabled(item.isCanceling)
                } else {
                    Button("Commit and Push") { commit(push: true) }
                        .buttonStyle(PillStyle(fill: .clear, ink: .primary))
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .help("Commit and push (⇧⌘↩)")
                        .disabled(!canCommit || item.status?.hasRemote != true)
                    Button("Commit \(counted(chosen.count, "File"))") { commit(push: false) }
                        .buttonStyle(PillStyle(fill: .accentColor, ink: .onAccent))
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Commit (⌘↩)")
                        .disabled(!canCommit)
                }
            }
        }
        .padding(14)
        .frame(width: 350 * appFont.layoutScale)
        .appFont(.body)
        .onAppear {
            message = model.draft(for: item)
            // When something is staged already, start from that choice.
            if files.contains(where: \.isStaged) { excluded = Set(files.filter { !$0.isStaged }.map(\.path)) }
            isWriting = true
        }
        .onChange(of: message) { model.setDraft(message, for: item) }
        .onChange(of: files.isEmpty) { if files.isEmpty { isPresented = false } }
    }

    private func row(_ file: ChangedFile) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding { !excluded.contains(file.path) } set: { if $0 { excluded.remove(file.path) } else { excluded.insert(file.path) } }) {}
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Include \(file.path)")
            Button { model.open([file.path], of: item) } label: {
                HStack(spacing: 6) {
                    Text((file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    // The folder tells files with the same name apart.
                    Text((file.path as NSString).deletingLastPathComponent).appFont(.detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
                .padding(.horizontal, 5).frame(height: rowHeight - 4)
            }
            .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 6), isEnabled: file.kind != .deleted))
            .disabled(file.kind == .deleted)
            .help(file.path)
            Spacer(minLength: 8)
            Text(file.kind.title).appFont(.detail).foregroundStyle(.secondary)
        }
        .frame(height: rowHeight)
    }

    private func commit(push: Bool) {
        isCommitting = true
        Task {
            let done = await model.commit(item, files: chosen, message: message, push: push)
            isCommitting = false
            if done { isPresented = false }
        }
    }
}

private extension ChangedFile.Kind {
    var title: String {
        switch self {
        case .modified: ""
        case .added: "New"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .conflicted: "Conflict"
        }
    }
}
