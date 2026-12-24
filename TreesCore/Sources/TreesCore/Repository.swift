import Foundation

public struct Branch: Identifiable, Hashable, Sendable {
    public var name: String
    /// Exists only on the remote so far.
    public var isRemote: Bool
    public var id: String { name }
}

public enum PullMode: Sendable { case fastForward, merge, rebase }

/// One working tree on disk and everything Trees does to it.
public struct Repository: Identifiable, Hashable, Sendable {
    public let url: URL
    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    public init(url: URL) { self.url = url }

    // MARK: Finding repositories

    /// Looks for repositories up to `depth` folders below `folder`. Does not look inside a repository.
    public static func discover(in folder: URL, depth: Int = 3) -> [Repository] {
        let files = FileManager.default
        // `.git` is a file in linked worktrees.
        if files.fileExists(atPath: folder.appending(path: ".git").path) { return [Repository(url: folder)] }
        guard depth > 0,
            let children = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        return children.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true && values?.isPackage != true && $0.lastPathComponent != "node_modules"
        }
        .flatMap { discover(in: $0, depth: depth - 1) }
    }

    // MARK: Reading

    public func status(_ git: Git) async throws -> RepoStatus {
        async let output = git.run(["status", "--porcelain=v2", "--branch", "--untracked-files=all", "-z"], in: url)
        async let remotes = git.text(["remote"], in: url)
        var status = RepoStatus.parse(try await output)
        status.hasRemote = try await !remotes.isEmpty

        let gitDirectory = gitDirectory
        status.operation = Self.operation(in: gitDirectory)
        if status.operation == .rebase, status.branch == nil {
            // Git detaches HEAD while rebasing. Show the branch being rebased.
            for folder in ["rebase-merge", "rebase-apply"] {
                if let name = try? String(contentsOf: gitDirectory.appending(path: "\(folder)/head-name"), encoding: .utf8) {
                    status.branch = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "refs/heads/", with: "")
                }
            }
        }
        status.unresolved = status.files.filter { $0.kind == .conflicted && !isResolved($0) }.map(\.path)

        if status.hasRemote, status.upstream == nil, status.branch != nil, status.commit != nil, status.operation == nil {
            status.isUnpublished = true
            status.ahead = Int(try await git.text(["rev-list", "--count", "HEAD", "--not", "--remotes"], in: url)) ?? 0
        }
        if status.behind > 0 { status.incoming = await subjects(["HEAD..@{upstream}"], git) }
        if status.ahead > 0 { status.outgoing = await subjects(status.isUnpublished ? ["HEAD", "--not", "--remotes"] : ["@{upstream}..HEAD"], git) }
        return status
    }

    /// The first lines of the newest commit messages in a range.
    private func subjects(_ range: [String], _ git: Git) async -> [String] {
        let lines = try? await git.text(["log", "--max-count=5", "--format=%s"] + range + ["--"], in: url)
        return lines?.split(separator: "\n").map(String.init) ?? []
    }

    /// Local branches first, most recent commit first, then remote branches with no local copy.
    public func branches(_ git: Git) async throws -> [Branch] {
        let format = "--format=%(refname)%00%(symref)"
        let lines = try await git.text(["for-each-ref", "--sort=-committerdate", format, "refs/heads", "refs/remotes"], in: url).split(separator: "\n")
        let remotes = try await git.text(["remote"], in: url).split(separator: "\n").map(String.init)
        var local: [String] = [], remote: [String] = []
        for line in lines {
            let parts = line.split(separator: "\0", omittingEmptySubsequences: false)
            // origin/HEAD only points at another branch.
            guard parts.count == 2, parts[1].isEmpty else { continue }
            if parts[0].hasPrefix("refs/heads/") {
                local.append(String(parts[0].dropFirst("refs/heads/".count)))
            } else {
                let name = String(parts[0].dropFirst("refs/remotes/".count))
                guard let owner = remotes.first(where: { name.hasPrefix($0 + "/") }) else { continue }
                remote.append(String(name.dropFirst(owner.count + 1)))
            }
        }
        var seen = Set(local)
        return local.map { Branch(name: $0, isRemote: false) } + remote.filter { seen.insert($0).inserted }.map { Branch(name: $0, isRemote: true) }
    }

    /// The page of the repository on GitHub, Bitbucket, or another host.
    public func webURL(_ git: Git) async -> URL? {
        guard let remote = try? await remoteName(git), let address = try? await git.text(["remote", "get-url", remote], in: url) else { return nil }
        return Self.webURL(remote: address)
    }

    public static func webURL(remote address: String) -> URL? {
        var host: String?, path = ""
        if let parsed = URLComponents(string: address), let scheme = parsed.scheme, ["http", "https", "ssh", "git"].contains(scheme) {
            (host, path) = (parsed.host, parsed.path)
        } else if !address.hasPrefix("/"), let colon = address.firstIndex(of: ":") {
            // git@github.com:owner/name.git
            host = address[..<colon].split(separator: "@").last.map(String.init)
            path = "/" + address[address.index(after: colon)...]
        }
        guard let host, !host.isEmpty else { return nil }
        var result = URLComponents()
        result.scheme = "https"
        result.host = host
        result.path = path.hasSuffix(".git") ? String(path.dropLast(4)) : path
        return result.url
    }

    // MARK: Changing

    public func fetch(_ git: Git) async throws {
        try await git.runOnline(["fetch", "--quiet"], in: url, timeout: 60)
    }

    public func pull(_ git: Git, mode: PullMode = .fastForward) async throws {
        let flags: [String] =
            switch mode {
            case .fastForward: ["--ff-only"]
            case .merge: ["--no-rebase", "--ff", "--no-edit"]
            case .rebase: ["--rebase"]
            }
        // Longer than a fetch, because a pull also updates the files.
        try await git.runOnline(["pull", "--quiet"] + flags, in: url, timeout: 300)
    }

    /// Pushes the current branch, and only that branch. Publishes it when it has no remote branch. Never forces.
    public func push(_ git: Git) async throws {
        let status = try await status(git)
        guard let branch = status.branch else { throw GitError("Switch to a branch before pushing.") }
        if status.upstream != nil {
            let remote = try await git.text(["config", "branch.\(branch).remote"], in: url)
            let target = try await git.text(["config", "branch.\(branch).merge"], in: url)
            try await git.runOnline(["push", "--quiet", remote, "HEAD:\(target)"], in: url)
        } else {
            try await git.runOnline(["push", "--quiet", "--set-upstream", try await remoteName(git), "HEAD:refs/heads/\(branch)"], in: url)
        }
    }

    /// Commits the chosen files. What is staged in other files stays staged and is left out.
    public func commit(_ files: [ChangedFile], message: String, _ git: Git) async throws {
        guard !files.isEmpty else { throw GitError("Choose at least one file to commit.") }
        let staged = Set(try await status(git).files.filter(\.isStaged).map(\.path))
        let messageFlags = ["commit", "--quiet", "--cleanup=whitespace", "-m", message]
        if Set(files.map(\.path)) == staged {
            // Exactly what is staged: commit the index, so a partly staged file stays partly staged.
            try await git.run(messageFlags, in: url)
            return
        }
        let new = Self.pathList(files.filter(\.isUntracked).map(\.path))
        if !new.isEmpty { try await git.run(["add"] + Self.fromInput, in: url, input: new) }
        do {
            let paths = Self.pathList(files.flatMap { [$0.path] + ($0.originalPath.map { [$0] } ?? []) })
            try await git.run(messageFlags + ["--only"] + Self.fromInput, in: url, input: paths)
        } catch {
            // A hook refused, for example, or the commit was canceled. Put new files back the way they were.
            // Detached, or a canceled commit would cancel this too.
            if !new.isEmpty { await Task.detached { _ = try? await git.run(["reset", "--quiet"] + Self.fromInput, in: url, input: new) }.value }
            throw error
        }
    }

    public func switchBranch(to branch: Branch, _ git: Git) async throws {
        try await git.run(["switch", "--quiet", branch.name], in: url)
    }

    public func createBranch(_ name: String, _ git: Git) async throws {
        do {
            try await git.run(["check-ref-format", "--branch", name], in: url)
        } catch {
            throw GitError("\"\(name)\" is not a valid branch name.")
        }
        try await git.run(["switch", "--quiet", "-c", name], in: url)
    }

    /// Marks resolved files as done and finishes the merge, rebase, cherry-pick or revert.
    public func continueOperation(_ git: Git) async throws {
        let status = try await status(git)
        guard status.unresolved.isEmpty else { throw GitError("Some files still have conflicts.") }
        guard let operation = status.operation else { throw GitError("There is nothing to continue.") }
        let resolved = Self.pathList(status.files.filter { $0.kind == .conflicted }.map(\.path))
        if !resolved.isEmpty { try await git.run(["add"] + Self.fromInput, in: url, input: resolved) }
        try await git.run([operation.rawValue, "--continue"], in: url)
    }

    public func abortOperation(_ git: Git) async throws {
        guard let operation = Self.operation(in: gitDirectory) else { throw GitError("There is nothing to abort.") }
        try await git.run([operation.rawValue, "--abort"], in: url)
    }

    // MARK: Helpers

    private static let fromInput = ["--pathspec-from-file=-", "--pathspec-file-nul"]
    private static func pathList(_ paths: [String]) -> Data { Data(paths.joined(separator: "\0").utf8) }

    private func remoteName(_ git: Git) async throws -> String {
        let remotes = try await git.text(["remote"], in: url).split(separator: "\n").map(String.init)
        guard let first = remotes.first else { throw GitError("This repository has no remote.") }
        return remotes.contains("origin") ? "origin" : first
    }

    private var gitDirectory: URL {
        let link = url.appending(path: ".git")
        guard let text = try? String(contentsOf: link, encoding: .utf8), text.hasPrefix("gitdir: ") else { return link }
        let path = text.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : url.appending(path: path).standardizedFileURL
    }

    private static func operation(in gitDirectory: URL) -> Operation? {
        func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: gitDirectory.appending(path: name).path) }
        // A rebase can also leave CHERRY_PICK_HEAD behind, so it is checked first.
        if has("rebase-merge") || has("rebase-apply") { return .rebase }
        if has("MERGE_HEAD") { return .merge }
        if has("CHERRY_PICK_HEAD") { return .cherryPick }
        if has("REVERT_HEAD") { return .revert }
        return nil
    }

    /// Git writes a line starting with seven `<` for each conflict in a text file. Once an editor has removed them all, the file counts as resolved.
    /// Binary files and files deleted on one side have no markers to check, so they stay unresolved until `git add` or `git rm`.
    private func isResolved(_ file: ChangedFile) -> Bool {
        guard !file.isOneSidedConflict, let data = try? Data(contentsOf: url.appending(path: file.path), options: .mappedIfSafe), !data.prefix(8000).contains(0) else { return false }
        let marker = Data("<<<<<<< ".utf8)
        return !data.starts(with: marker) && data.range(of: Data("\n".utf8) + marker) == nil
    }
}
