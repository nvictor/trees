import Foundation

/// Hands a user name and a password or token to Git, which keeps them wherever it is set up to, usually the keychain.
/// Trees keeps nothing itself.
public enum SignIn {
    /// Signs in and fetches each repository. Returns what went wrong, by repository, for those that still fail.
    /// Throws when nothing was accepted, and then leaves nothing behind.
    public static func run(_ repositories: [Repository], username: String, password: String, _ git: Git) async throws -> [String: String] {
        var failures: [String: String] = [:]
        var saved: [Data] = []
        var accepted = false
        for repository in repositories {
            guard let address = await repository.fetchAddress(git) else { continue }
            guard let helper = try? await git.text(["config", "--get-urlmatch", "credential.helper", address], in: repository.url), !helper.isEmpty else {
                throw GitError("Git is not set up to save sign-ins on this Mac. Run this in Terminal, then try again:\ngit config --global credential.helper osxkeychain")
            }
            // A user name in the address is the only one Git will look for.
            let name = URLComponents(string: address)?.user ?? username
            let fields = ["url=\(address)", "username=\(name)", "password=\(password)"]
            // Each field is one line. A line break would start another field.
            guard fields.allSatisfy({ !$0.contains(where: \.isNewline) && !$0.contains("\0") }) else { throw GitError("The user name or password contains a line break.") }
            let credential = Data((fields.joined(separator: "\n") + "\n\n").utf8)
            try await git.run(["credential", "approve"], in: repository.url, input: credential)
            saved.append(credential)
            do {
                try await git.run(["fetch", "--quiet"], in: repository.url, timeout: 60)
                accepted = true
            } catch {
                failures[repository.id] = error.localizedDescription
                // One refusal is enough. More tries with a wrong password can lock an account.
                if !accepted, error is CancellationError || FetchProblem(error.localizedDescription).isSignIn {
                    await forget(saved, in: repository, git)
                    throw error
                }
            }
        }
        if !accepted, let first = repositories.first {
            await forget(saved, in: first, git)
            throw GitError(failures[first.id] ?? failures.values.first ?? "These repositories have no remote.")
        }
        return failures
    }

    private static func forget(_ credentials: [Data], in repository: Repository, _ git: Git) async {
        // Not cancelled along with the sign-in, or a refused password would stay behind.
        await Task.detached {
            for credential in credentials { _ = try? await git.run(["credential", "reject"], in: repository.url, input: credential) }
        }.value
    }
}

extension Repository {
    /// Where `git fetch` goes.
    func fetchAddress(_ git: Git) async -> String? {
        guard let address = try? await git.text(["ls-remote", "--get-url"], in: url), address.contains("://") else { return nil }
        return address
    }

    /// The user name written in the remote address, if any.
    public func remoteUser(_ git: Git) async -> String? {
        guard let address = await fetchAddress(git) else { return nil }
        return URLComponents(string: address)?.user
    }
}
