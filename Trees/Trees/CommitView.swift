import SwiftUI
import TreesCore

struct CommitView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    let item: RepoItem
    @Binding var isPresented: Bool
    @State private var draft = CommitDraft()
    private var message: String { draft.message }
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
            TextField("Commit to \(item.branch)", text: Binding(get: { message }, set: { draft.edit($0) }), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .focused($isWriting)
                .padding(EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 11))
                .background(.background, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
                .accessibilityLabel("Commit message")

            if CommitDrafter.isLinked && !isCommitting {
                HStack(spacing: 8) {
                    if draft.request != nil {
                        Text("Drafting…").foregroundStyle(.secondary)
                        Button("Cancel draft") { draft.cancel() }
                    } else if draft.canUndo {
                        Button("Undo draft", systemImage: "arrow.uturn.backward") {
                            draft.edit("")
                            isWriting = true
                        }
                    } else {
                        Button("Draft with Twig", systemImage: "pencil.line") { draft.start() }
                            .disabled(chosen.isEmpty || !message.isEmpty)
                            .help(message.isEmpty ? "Draft from the selected changes on this Mac" : "Clear the message to draft with Twig")
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(.link)
                .appFont(.detail)
                if let notice = draft.notice {
                    Text(notice).appFont(.detail).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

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
            draft.edit(model.draft(for: item))
            // When something is staged already, start from that choice.
            if files.contains(where: \.isStaged) { excluded = Set(files.filter { !$0.isStaged }.map(\.path)) }
            isWriting = true
        }
        .task(id: draft.request) { [request = draft.request] in
            guard let request else { return }
            let selection = chosen
            let result: Result<String, Error>
            do {
                let subject = try await CommitDrafter.shared.suggest(in: item.repo, files: selection, git: model.git)
                result = .success(subject)
            } catch { result = .failure(error) }
            guard !Task.isCancelled, isPresented, model.selectedID == item.id,
                  draft.request == request, selection == chosen else { return }
            draft.finish(request, result: result)
            isWriting = true
        }
        .onChange(of: files) { if !isCommitting { draft.selectionChanged() } }
        .onChange(of: item.status?.commit) { if !isCommitting { draft.selectionChanged() } }
        .onChange(of: item.branch) { if !isCommitting { draft.selectionChanged() } }
        .onChange(of: model.selectedID) { draft.cancel() }
        .onDisappear { draft.cancel() }
        .onChange(of: message) { model.setDraft(message, for: item) }
        .onChange(of: files.isEmpty) { if files.isEmpty { isPresented = false } }
    }

    private func row(_ file: ChangedFile) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding { !excluded.contains(file.path) } set: {
                draft.selectionChanged()
                if $0 { excluded.remove(file.path) } else { excluded.insert(file.path) }
            }) {}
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
        draft.cancel()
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
