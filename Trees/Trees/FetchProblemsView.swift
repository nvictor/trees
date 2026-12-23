import SwiftUI
import TreesCore

/// The repositories that could not be fetched, grouped by reason.
struct FetchProblemsView: View {
    let model: AppModel
    let appFont: AppFont
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(model.fetchProblems, id: \.problem) { problem, items in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.title)
                            if let hint = problem.hint { Text(hint).appFont(.detail).foregroundStyle(.secondary) }
                            VStack(spacing: 0) { ForEach(items) { row($0) } }.padding(.top, 4)
                            if let host = problem.signInHost {
                                Button("Sign In…") {
                                    isPresented = false
                                    model.askToSignIn(to: host, for: items)
                                }
                                .buttonStyle(PillStyle(fill: .accentColor, ink: .onAccent))
                                .help("Sign in to \(host) once for all of these")
                                .padding(.top, 6)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize)
            Button("Try Again") {
                isPresented = false
                model.refresh()
            }
            .buttonStyle(PillStyle(fill: .clear, ink: .primary))
            .help("Fetch every repository again (⌘R)")
            .disabled(model.isFetching)
        }
        .padding(14)
        .frame(width: 320 * appFont.layoutScale)
        .appFont(.body)
        .environment(\.appFont, appFont)
    }

    private func row(_ item: RepoItem) -> some View {
        Button { model.openInTerminal(item) } label: {
            HStack(spacing: 8) {
                RepoIcon(repo: item.repo, size: 20)
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "terminal").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .frame(height: 28 * appFont.layoutScale)
        }
        .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 7)))
        .padding(.horizontal, -6)
        .help("Open \(item.name) in Terminal\n\(item.fetchError ?? "")")
        .accessibilityLabel("Open \(item.name) in Terminal")
    }
}
