import SwiftUI
import TreesCore

/// Repositories on one host that wait for the same sign-in.
struct SignInRequest: Identifiable {
    let host: String
    let items: [RepoItem]
    let username: String
    var id: String { host }

    /// What the host accepts, and where to get it.
    var advice: (text: String, page: URL?) {
        switch host {
        case "bitbucket.org":
            ("Use your Bitbucket user name, not your email, and an API token with scopes to read and write repositories.", URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens"))
        case "github.com":
            ("GitHub needs a personal access token instead of your password.", URL(string: "https://github.com/settings/tokens"))
        default:
            ("Many servers need an access token instead of your password.", nil)
        }
    }
}

/// Asks for a user name and token once, and passes them to Git.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appFont) private var appFont
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let request: SignInRequest
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var work: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field { case username, password }
    private var user: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Pasted tokens often end with a line break.
    private var secret: String { password.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSignIn: Bool { !user.isEmpty && !secret.isEmpty && work == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sign in to \(request.host)").appFont(.title)
                Text("For \(request.items.map(\.name).formatted())").foregroundStyle(.secondary).lineLimit(3)
            }
            // Above the fields, because the system's password menu opens below them.
            VStack(alignment: .leading, spacing: 4) {
                Text(request.advice.text).foregroundStyle(.secondary)
                if let page = request.advice.page {
                    Button { openURL(page) } label: { Text("Create a Token…").underline() }.buttonStyle(.plain).help(page.absoluteString)
                }
            }
            .appFont(.detail)
            VStack(spacing: 8) {
                field { TextField("User name", text: $username).focused($focus, equals: .username).textContentType(.username) }
                field { SecureField("Token or password", text: $password).focused($focus, equals: .password).textContentType(.password) }
            }
            .onSubmit(signIn)
            .disabled(work != nil)
            if let error { Text(error).foregroundStyle(Color.conflict).textSelection(.enabled) }
            Text("Git saves the sign-in on this Mac, so it also works in Terminal.").appFont(.detail).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Cancel") {
                    work?.cancel()
                    dismiss()
                }
                .buttonStyle(PillStyle(fill: .clear, ink: .primary))
                .keyboardShortcut(.cancelAction)
                Button(work == nil ? "Sign In" : "Signing In…", action: signIn)
                    .buttonStyle(PillStyle(fill: .accentColor, ink: .onAccent))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSignIn)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 360 * appFont.layoutScale)
        .appFont(.body)
        .interactiveDismissDisabled(work != nil)
        .onAppear {
            username = request.username
            focus = username.isEmpty ? .username : .password
        }
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 34 * appFont.layoutScale)
            .background(.background, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
    }

    private func signIn() {
        guard canSignIn else { return }
        error = nil
        work = Task {
            let problem = await model.signIn(request, username: user, password: secret)
            work = nil
            if Task.isCancelled { return }
            if let problem {
                error = problem
                focus = .password
            } else {
                dismiss()
            }
        }
    }
}
