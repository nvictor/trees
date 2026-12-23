import Foundation

public struct ChangedFile: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case modified, added, deleted, renamed, conflicted }
    public var path: String
    /// The old path of a rename.
    public var originalPath: String?
    public var kind: Kind
    public var isStaged: Bool
    /// The working copy differs from what is staged.
    public var isUnstaged: Bool
    public var isUntracked: Bool
    /// One side deleted the file, or only one side added it.
    public var isOneSidedConflict = false
    public var id: String { path }

    public init(path: String, originalPath: String? = nil, kind: Kind, isStaged: Bool = false, isUnstaged: Bool = false, isUntracked: Bool = false) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.isStaged = isStaged
        self.isUnstaged = isUnstaged
        self.isUntracked = isUntracked
    }
}

/// Something Git started and is waiting to finish.
public enum Operation: String, Sendable {
    case merge, rebase, cherryPick = "cherry-pick", revert
    public var title: String {
        switch self {
        case .merge: "Merge"
        case .rebase: "Rebase"
        case .cherryPick: "Cherry-Pick"
        case .revert: "Revert"
        }
    }
}

public struct RepoStatus: Equatable, Sendable {
    /// Nil when no branch is checked out.
    public var branch: String?
    public var commit: String?
    public var upstream: String?
    /// Commits to push.
    public var ahead = 0
    /// Commits to pull, as of the last fetch.
    public var behind = 0
    /// The newest commit messages to pull and to push, at most five each.
    public var incoming: [String] = []
    public var outgoing: [String] = []
    public var files: [ChangedFile] = []
    public var operation: Operation?
    /// Conflicted files that still need work in an editor.
    public var unresolved: [String] = []
    public var hasRemote = false
    /// The branch exists only on this Mac, or its remote branch is gone.
    public var isUnpublished = false

    public init() {}

    public var isDiverged: Bool { ahead > 0 && behind > 0 }
    public var canPush: Bool { ahead > 0 || isUnpublished }
    public var needsResolution: Bool { operation != nil || files.contains { $0.kind == .conflicted } }
    /// Work on this Mac that has not reached the remote.
    public var hasLocalWork: Bool { !files.isEmpty || canPush || operation != nil }
    public var needsAttention: Bool { hasLocalWork || behind > 0 }
    public var branchTitle: String { branch ?? commit.map { "at \($0.prefix(7))" } ?? "no branch" }

    /// Reads `git status --porcelain=v2 --branch -z`.
    public static func parse(_ data: Data) -> RepoStatus {
        var status = RepoStatus()
        var hasCounts = false
        var records = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }[...]
        while let record = records.popFirst() {
            if record.hasPrefix("# ") {
                let parts = record.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3 else { continue }
                switch parts[1] {
                case "branch.oid": status.commit = parts[2] == "(initial)" ? nil : parts[2]
                case "branch.head": status.branch = parts[2] == "(detached)" ? nil : parts[2]
                case "branch.upstream": status.upstream = parts[2]
                case "branch.ab":
                    let counts = parts[2].split(separator: " ").compactMap { Int($0.dropFirst()) }
                    if counts.count == 2 { (status.ahead, status.behind, hasCounts) = (counts[0], counts[1], true) }
                default: break
                }
                continue
            }
            // Number of space-separated fields before the path, which may itself contain spaces.
            let fields: Int
            switch record.first {
            case "1": fields = 8
            case "2": fields = 9
            case "u": fields = 10
            case "?":
                status.files.append(ChangedFile(path: String(record.dropFirst(2)), kind: .added, isUnstaged: true, isUntracked: true))
                continue
            default: continue
            }
            let parts = record.split(separator: " ", maxSplits: fields, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == fields + 1, parts[1].count == 2, let x = parts[1].first, let y = parts[1].last else { continue }
            let path = parts[fields]
            if record.hasPrefix("u") {
                var file = ChangedFile(path: path, kind: .conflicted, isUnstaged: true)
                file.isOneSidedConflict = !["UU", "AA"].contains(parts[1])
                status.files.append(file)
                continue
            }
            let original = record.hasPrefix("2") ? records.popFirst() : nil
            let kind: ChangedFile.Kind =
                if y == "D" || (x == "D" && y == ".") { .deleted } else if x == "R" || y == "R" { .renamed } else if x == "A" || x == "C" || y == "A" { .added } else { .modified }
            status.files.append(ChangedFile(path: path, originalPath: x == "C" ? nil : original, kind: kind, isStaged: x != ".", isUnstaged: y != "."))
        }
        // An upstream without counts is a remote branch that was deleted.
        if !hasCounts { status.upstream = nil }
        return status
    }
}
