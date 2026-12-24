import Foundation
import Testing

@testable import TreesCore

/// A clone with a bare remote, in a temporary folder. The user's Git configuration is not read.
final class Sandbox {
    let root: URL
    let git: Git
    let repo: Repository
    let other: Repository

    init() async throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appending(path: "trees-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        git = Git(extraEnvironment: [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
        ])
        repo = Repository(url: root.appending(path: "work"))
        other = Repository(url: root.appending(path: "other"))
        try await git.run(["init", "--quiet", "--bare", "-b", "main", "remote.git"], in: root)
        try await git.run(["clone", "--quiet", "remote.git", "work"], in: root)
        try await git.run(["checkout", "--quiet", "-B", "main"], in: repo.url)
        try write("a.txt", "one\n")
        try write("b.txt", "one\n")
        try await git.run(["add", "."], in: repo.url)
        try await git.run(["commit", "--quiet", "-m", "first"], in: repo.url)
        try await git.run(["push", "--quiet", "-u", "origin", "main"], in: repo.url)
        try await git.run(["clone", "--quiet", "remote.git", "other"], in: root)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ path: String, _ text: String, in target: Repository? = nil) throws {
        let url = (target ?? repo).url.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Someone else pushes a change to a.txt.
    func remoteChange(_ text: String = "remote\n") async throws {
        try write("a.txt", text, in: other)
        try await git.run(["commit", "--quiet", "-am", "remote"], in: other.url)
        try await git.run(["push", "--quiet"], in: other.url)
    }

    func commitAll(_ message: String) async throws { try await repo.commit(try await status().files, message: message, git) }
    func status() async throws -> RepoStatus { try await repo.status(git) }
    func log(_ format: String = "%s") async throws -> String { try await git.text(["log", "-1", "--format=\(format)"], in: repo.url) }
    func committed() async throws -> Set<String> {
        Set(try await git.text(["show", "--name-only", "--no-renames", "--format=", "HEAD"], in: repo.url).split(separator: "\n").map(String.init))
    }
}

@Suite struct StatusTests {
    @Test func namesTheCommitsWaitingToMove() async throws {
        let box = try await Sandbox()
        try box.write("b.txt", "mine\n")
        try await box.commitAll("Mine: first")
        try await box.remoteChange()
        try await box.repo.fetch(box.git)
        let status = try await box.status()
        #expect(status.outgoing == ["Mine: first"])
        #expect(status.incoming == ["remote"])
        try await box.git.run(["switch", "--quiet", "-c", "new"], in: box.repo.url)
        #expect(try await box.status().outgoing == ["Mine: first"])
        #expect(try await box.status().incoming.isEmpty)
    }

    @Test func cleanRepositoryNeedsNothing() async throws {
        let status = try await Sandbox().status()
        #expect(status.branch == "main")
        #expect(status.upstream == "origin/main")
        #expect(!status.needsAttention)
    }

    @Test func seesEveryKindOfChange() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "two\n")
        try FileManager.default.removeItem(at: box.repo.url.appending(path: "b.txt"))
        try box.write("new folder/ünï code.txt", "x")
        let files = try await box.status().files
        #expect(files.first { $0.path == "a.txt" }?.kind == .modified)
        #expect(files.first { $0.path == "b.txt" }?.kind == .deleted)
        #expect(files.first { $0.path == "new folder/ünï code.txt" }?.isUntracked == true)
        #expect(files.count == 3)
    }

    @Test func seesRenames() async throws {
        let box = try await Sandbox()
        try await box.git.run(["rm", "-q", "b.txt"], in: box.repo.url)
        try await box.git.run(["mv", "a.txt", "c d.txt"], in: box.repo.url)
        let renamed = try #require(try await box.status().files.first { $0.kind == .renamed })
        #expect(renamed.path == "c d.txt")
        #expect(renamed.originalPath != nil)
    }

    @Test func countsAheadAndBehind() async throws {
        let box = try await Sandbox()
        try box.write("b.txt", "mine\n")
        try await box.commitAll("mine")
        try await box.remoteChange()
        #expect(try await box.status().behind == 0)
        try await box.repo.fetch(box.git)
        let status = try await box.status()
        #expect(status.ahead == 1 && status.behind == 1 && status.isDiverged)
    }

    @Test func emptyAndDetachedRepositories() async throws {
        let box = try await Sandbox()
        try await box.git.run(["init", "--quiet", "-b", "main", "empty"], in: box.root)
        let empty = try await Repository(url: box.root.appending(path: "empty")).status(box.git)
        #expect(empty.branch == "main" && empty.commit == nil && !empty.needsAttention)
        try await box.git.run(["checkout", "--quiet", "--detach"], in: box.repo.url)
        let detached = try await box.status()
        #expect(detached.branch == nil && !detached.isUnpublished && detached.branchTitle.hasPrefix("at "))
    }

    @Test func reportsGitErrors() async throws {
        let box = try await Sandbox()
        await #expect(throws: GitError.self) { try await Repository(url: box.root).status(box.git) }
    }

    @Test func readsLargeOutput() async throws {
        let box = try await Sandbox()
        for i in 0..<3000 { try box.write("many/a-rather-long-file-name-to-fill-the-pipe-\(i).txt", "") }
        #expect(try await box.status().files.count == 3000)
    }
}

@Suite struct ChangeTests {
    @Test func commitsOnlyChosenFiles() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "two\n")
        try box.write("b.txt", "two\n")
        try box.write("*.txt", "a name that looks like a pattern")
        let files = try await box.status().files
        try await box.repo.commit(files.filter { $0.path == "*.txt" }, message: "Add pattern", box.git)
        #expect(try await box.committed() == ["*.txt"])
        #expect(try await box.status().files.map(\.path).sorted() == ["a.txt", "b.txt"])
        #expect(try await box.log() == "Add pattern")
    }

    @Test func leavesOtherStagedFilesStaged() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "two\n")
        try box.write("b.txt", "two\n")
        try await box.git.run(["add", "a.txt"], in: box.repo.url)
        try await box.repo.commit(try await box.status().files.filter { $0.path == "b.txt" }, message: "b", box.git)
        #expect(try await box.committed() == ["b.txt"])
        #expect(try await box.status().files.first?.isStaged == true)
    }

    @Test func keepsPartlyStagedFilesPartlyStaged() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "staged\n")
        try await box.git.run(["add", "a.txt"], in: box.repo.url)
        try box.write("a.txt", "staged\nnot staged\n")
        try await box.commitAll("part")
        #expect(try await box.git.text(["show", "HEAD:a.txt"], in: box.repo.url) == "staged")
        #expect(try await box.status().files.count == 1)
    }

    @Test func commitsDeletionsAndRenames() async throws {
        let box = try await Sandbox()
        try await box.git.run(["mv", "a.txt", "c.txt"], in: box.repo.url)
        try FileManager.default.removeItem(at: box.repo.url.appending(path: "b.txt"))
        try box.write("new.txt", "new\n")
        try await box.commitAll("all")
        #expect(try await box.committed() == ["a.txt", "b.txt", "c.txt", "new.txt"])
        #expect(try await box.status().files.isEmpty)
    }

    @Test func commitsStagedDeletionWithOtherFiles() async throws {
        let box = try await Sandbox()
        try await box.git.run(["rm", "-q", "b.txt"], in: box.repo.url)
        try box.write("a.txt", "two\n")
        try await box.commitAll("both")
        #expect(try await box.committed() == ["a.txt", "b.txt"])
    }

    @Test func firstCommit() async throws {
        let box = try await Sandbox()
        try await box.git.run(["init", "--quiet", "-b", "main", "empty"], in: box.root)
        let empty = Repository(url: box.root.appending(path: "empty"))
        try box.write("x.txt", "x", in: empty)
        try await empty.commit(try await empty.status(box.git).files, message: "first", box.git)
        #expect(try await empty.status(box.git).commit != nil)
    }

    @Test func refusedCommitLeavesFilesAsTheyWere() async throws {
        let box = try await Sandbox()
        try box.write(".git/hooks/pre-commit", "#!/bin/sh\necho 'lint failed' >&2\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box.repo.url.appending(path: ".git/hooks/pre-commit").path)
        try box.write("new.txt", "new")
        await #expect(throws: GitError("lint failed")) { try await box.commitAll("no") }
        #expect(try await box.status().files.first?.isUntracked == true)
    }

    @Test func pushesAndPulls() async throws {
        let box = try await Sandbox()
        try box.write("b.txt", "mine\n")
        try await box.commitAll("mine")
        #expect(try await box.status().ahead == 1)
        try await box.repo.push(box.git)
        #expect(try await !box.status().needsAttention)
        try await box.other.pull(box.git)
        #expect(try await box.other.status(box.git).behind == 0)
        #expect(try String(contentsOf: box.other.url.appending(path: "b.txt"), encoding: .utf8) == "mine\n")
    }

    @Test func createsAndPublishesBranch() async throws {
        let box = try await Sandbox()
        try await box.repo.createBranch("feature/one", box.git)
        #expect(try await box.status().isUnpublished)
        #expect(try await box.status().ahead == 0)
        try box.write("b.txt", "mine\n")
        try await box.commitAll("mine")
        #expect(try await box.status().ahead == 1)
        try await box.repo.push(box.git)
        #expect(try await box.status().upstream == "origin/feature/one")
        #expect(try await !box.status().needsAttention)
        await #expect(throws: GitError.self) { try await box.repo.createBranch("-bad name", box.git) }
    }

    @Test func listsAndSwitchesBranches() async throws {
        let box = try await Sandbox()
        try await box.other.createBranch("theirs", box.git)
        try await box.other.push(box.git)
        try await box.repo.fetch(box.git)
        let branches = try await box.repo.branches(box.git)
        #expect(branches == [Branch(name: "main", isRemote: false), Branch(name: "theirs", isRemote: true)])
        try await box.repo.switchBranch(to: branches[1], box.git)
        #expect(try await box.status().upstream == "origin/theirs")
    }

    @Test func divergedPullNeedsAChoice() async throws {
        let box = try await Sandbox()
        try box.write("b.txt", "mine\n")
        try await box.commitAll("mine")
        try await box.remoteChange()
        await #expect(throws: GitError.self) { try await box.repo.pull(box.git) }
        await #expect(throws: GitError.self) { try await box.repo.push(box.git) }
        try await box.repo.pull(box.git, mode: .rebase)
        let status = try await box.status()
        #expect(status.ahead == 1 && status.behind == 0)
    }

    @Test(arguments: [PullMode.merge, .rebase]) func resolvesConflicts(mode: PullMode) async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "mine\n")
        try await box.commitAll("mine")
        try await box.remoteChange()
        await #expect(throws: GitError.self) { try await box.repo.pull(box.git, mode: mode) }
        var status = try await box.status()
        #expect(status.unresolved == ["a.txt"])
        #expect(status.operation == (mode == .merge ? .merge : .rebase))
        #expect(status.branch == "main")
        await #expect(throws: GitError.self) { try await box.repo.continueOperation(box.git) }

        try box.write("a.txt", "both\n")
        #expect(try await box.status().unresolved.isEmpty)
        try await box.repo.continueOperation(box.git)
        status = try await box.status()
        #expect(status.operation == nil && status.files.isEmpty && status.behind == 0 && status.ahead > 0)
    }

    @Test func oneSidedConflictsStayUnresolved() async throws {
        let box = try await Sandbox()
        try FileManager.default.removeItem(at: box.repo.url.appending(path: "a.txt"))
        try await box.commitAll("delete")
        try await box.remoteChange()
        _ = try? await box.repo.pull(box.git, mode: .merge)
        #expect(try await box.status().unresolved == ["a.txt"])
    }

    @Test func abortsMerge() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "mine\n")
        try await box.commitAll("mine")
        try await box.remoteChange()
        _ = try? await box.repo.pull(box.git, mode: .merge)
        try await box.repo.abortOperation(box.git)
        let status = try await box.status()
        #expect(status.operation == nil && status.files.isEmpty && status.isDiverged)
    }
}

/// Hooks stand in for a slow server or a slow check. Each says when it has started.
@Suite struct CancelTests {
    private func cancel(_ box: Sandbox, hook: String, in folder: String, _ work: @escaping @Sendable () async throws -> Void) async throws {
        let started = box.root.appending(path: "started"), finished = box.root.appending(path: "finished")
        let url = box.root.appending(path: "\(folder)/hooks/\(hook)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\ntouch '\(started.path)'\nsleep 5\ntouch '\(finished.path)'\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let task = Task { try await work() }
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: started.path) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(FileManager.default.fileExists(atPath: started.path))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(!FileManager.default.fileExists(atPath: finished.path))
        try FileManager.default.removeItem(at: url)
    }

    @Test func canceledCommitLeavesFilesAsTheyWere() async throws {
        let box = try await Sandbox()
        try box.write("new.txt", "new")
        let files = try await box.status().files
        let (repo, git) = (box.repo, box.git)
        try await cancel(box, hook: "pre-commit", in: "work/.git") { try await repo.commit(files, message: "no", git) }
        #expect(try await box.status().files.first?.isUntracked == true)
        #expect(try await box.log() == "first")
        // Nothing is left locked.
        try await box.commitAll("yes")
        #expect(try await box.log() == "yes")
    }

    @Test func canceledPushCanBePushedAgain() async throws {
        let box = try await Sandbox()
        try box.write("b.txt", "mine\n")
        try await box.commitAll("mine")
        let (repo, git) = (box.repo, box.git)
        try await cancel(box, hook: "pre-push", in: "work/.git") { try await repo.push(git) }
        #expect(try await box.status().ahead == 1)
        try await box.repo.push(box.git)
        #expect(try await box.status().ahead == 0)
    }

    @Test func canceledPullCanBePulledAgain() async throws {
        let box = try await Sandbox()
        try await box.remoteChange()
        let (repo, git) = (box.repo, box.git)
        // Runs while the pull is still downloading.
        try await cancel(box, hook: "reference-transaction", in: "work/.git") { try await repo.pull(git) }
        try await box.repo.pull(box.git)
        #expect(try await !box.status().needsAttention)
    }
}

@Suite struct DiscoveryTests {
    @Test func findsRepositoriesAndWorktrees() async throws {
        let box = try await Sandbox()
        try await box.git.run(["worktree", "add", "--quiet", "-b", "side", "../nested/side"], in: box.repo.url)
        let names = Repository.discover(in: box.root).map(\.name).sorted()
        #expect(names == ["other", "side", "work"])
        #expect(try await Repository(url: box.root.appending(path: "nested/side")).status(box.git).branch == "side")
    }

    @Test(arguments: [
        ("git@github.com:nvictor/trees.git", "https://github.com/nvictor/trees"),
        ("https://user:secret@github.com/nvictor/trees.git", "https://github.com/nvictor/trees"),
        ("ssh://git@bitbucket.org:7999/team/app.git", "https://bitbucket.org/team/app"),
    ]) func webAddress(remote: String, page: String) {
        #expect(Repository.webURL(remote: remote)?.absoluteString == page)
    }

    @Test func localRemotesHaveNoPage() { #expect(Repository.webURL(remote: "/tmp/remote.git") == nil) }

    @Test func stopsSlowCommands() async throws {
        let sleep = Git(executable: URL(fileURLWithPath: "/bin/sleep"))
        await #expect(throws: GitError("Git took too long to answer.")) { try await sleep.run(["20"], in: URL(fileURLWithPath: "/"), timeout: 0.3) }
    }

    /// SSH connection sharing, for example, leaves a process behind that keeps Git's output open.
    @Test func pullDoesNotWaitForWhatGitLeavesRunning() async throws {
        let box = try await Sandbox()
        try await box.remoteChange()
        let hook = box.repo.url.appending(path: ".git/hooks/post-merge")
        try box.write(".git/hooks/post-merge", "#!/bin/sh\nsleep 8 &\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let start = ContinuousClock.now
        try await box.repo.pull(box.git)
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(try await box.status().behind == 0)
    }

    @Test func timeoutStopsWhatGitStarted() async throws {
        let shell = Git(executable: URL(fileURLWithPath: "/bin/sh"))
        let marker = FileManager.default.temporaryDirectory.appending(path: "trees-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let start = ContinuousClock.now
        await #expect(throws: GitError("Git took too long to answer.")) {
            try await shell.run(["-c", "(sleep 3; touch '\(marker.path)') & wait"], in: URL(fileURLWithPath: "/"), timeout: 0.3)
        }
        #expect(ContinuousClock.now - start < .seconds(2))
        try await Task.sleep(for: .seconds(4))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    /// Each command used to need a second thread to finish, so enough of them at once froze for good.
    @Test(.timeLimit(.minutes(1))) func manyCommandsAtOnceFinish() async throws {
        let shell = Git(executable: URL(fileURLWithPath: "/bin/sh"))
        let finished = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<200 {
                group.addTask { try await shell.run(["-c", "sleep 0.1; echo done"], in: URL(fileURLWithPath: "/"), timeout: 30).count }
            }
            return try await group.reduce(0) { $0 + ($1 == 5 ? 1 : 0) }
        }
        #expect(finished == 200)
    }

    @Test func passesLargeInputThrough() async throws {
        let cat = Git(executable: URL(fileURLWithPath: "/bin/cat"))
        let input = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0) })
        #expect(try await cat.run([], in: URL(fileURLWithPath: "/"), input: input) == input)
    }

    @Test func survivesACommandThatIgnoresItsInput() async throws {
        let shell = Git(executable: URL(fileURLWithPath: "/bin/sh"))
        let input = Data(count: 1_000_000)
        #expect(try await shell.run(["-c", "exec 0<&-; echo done"], in: URL(fileURLWithPath: "/"), input: input) == Data("done\n".utf8))
    }

    @Test func timeoutAppliesAfterOutputCloses() async throws {
        let shell = Git(executable: URL(fileURLWithPath: "/bin/sh"))
        await #expect(throws: GitError("Git took too long to answer.")) {
            try await shell.run(["-c", "exec >&- 2>&-; sleep 20"], in: URL(fileURLWithPath: "/"), timeout: 0.3)
        }
    }
}
