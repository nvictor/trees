import Foundation

extension RepoStatus {
    func commitsIndex(_ selection: [ChangedFile]) -> Bool {
        Set(selection.map(\.path)) == Set(files.filter(\.isStaged).map(\.path))
    }
}

extension Array where Element == ChangedFile {
    var commitPaths: [String] {
        flatMap { [$0.path] + ($0.originalPath.map { [$0] } ?? []) }
    }
}

public enum DraftError: LocalizedError, Equatable {
    case empty, changed, tooLarge, unsupported, unavailable

    public var errorDescription: String? {
        switch self {
        case .empty: "Choose files with changes to draft a message."
        case .changed: "Changes updated. Try drafting again."
        case .tooLarge: "Twig can draft up to 64 KiB of changes. Choose fewer files."
        case .unsupported: "Twig couldn’t summarize these changes."
        case .unavailable: "Twig couldn’t load its local model. You can still write a message."
        }
    }
}

extension Repository {
    /// Mirror commit(_:message:_:) without staging, refreshing the index or invoking diff drivers.
    public func commitPatch(_ selection: [ChangedFile], _ git: Git) async throws -> String {
        guard !selection.isEmpty else { throw DraftError.empty }
        guard selection.count <= 16 else { throw DraftError.unsupported }
        try Task.checkCancellation()
        let git = git.offline
        let status = try await git.run(["status", "--porcelain=v2", "--branch", "--untracked-files=all", "-z"], in: url, timeout: 10)
        let current = RepoStatus.parse(status)
        guard !current.needsResolution, Set(selection).isSubset(of: Set(current.files)),
              !selection.commitPaths.contains(where: { $0.contains("\u{fffd}") }) else { throw DraftError.changed }

        let flags = ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--src-prefix=a/",
                     "--dst-prefix=b/", "--diff-algorithm=myers", "-U3"]
        let limit = 65536
        var data = Data()
        if current.commitsIndex(selection) {
            // Includes staged additions on an unborn branch and excludes unstaged hunks.
            data = try await git.patch(flags + ["--cached", "--find-renames", "--"] + selection.commitPaths, in: url, limit: limit)
        } else {
            let tracked = selection.filter { !$0.isUntracked }
            if !tracked.isEmpty {
                let base: String
                if let commit = current.commit { base = commit }
                else {
                    // Ask Git for its empty tree ID without writing an object.
                    base = try await git.text(["hash-object", "-t", "tree", "--stdin"], in: url)
                }
                data = try await git.patch(flags + ["--find-renames", base, "--"] + tracked.commitPaths, in: url, limit: limit)
            }
            for file in selection where file.isUntracked {
                try Task.checkCancellation()
                let diff = try await git.patch(flags + ["--no-index", "--", "/dev/null", file.path],
                                               in: url, limit: limit - data.count)
                data.append(diff)
            }
        }
        try Task.checkCancellation()
        guard !data.isEmpty else { throw DraftError.empty }
        guard let patch = String(data: data, encoding: .utf8) else { throw DraftError.unsupported }
        return patch
    }
}
