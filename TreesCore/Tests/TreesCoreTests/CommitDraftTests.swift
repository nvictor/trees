import Foundation
import Testing
@testable import TreesCore

@Suite struct CommitDraftTests {
    @Test func emptyOrChangedSelection() async throws {
        let box = try await Sandbox()
        await #expect(throws: DraftError.empty) { try await box.repo.commitPatch([], box.git) }
        try box.write("a.txt", "before\n")
        let files = try await box.status().files
        try await box.git.run(["add", "a.txt"], in: box.repo.url)
        await #expect(throws: DraftError.changed) { try await box.repo.commitPatch(files, box.git) }
    }

    @Test func stagedHunksOnlyAndNoWrites() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "staged\n")
        try await box.git.run(["add", "a.txt"], in: box.repo.url)
        try box.write("a.txt", "unstaged\n")
        try box.write("b.txt", "unselected\n")
        let files = try await box.status().files.filter(\.isStaged)
        let index = box.repo.url.appending(path: ".git/index")
        let before = try Data(contentsOf: index)
        let head = try await box.log("%H")
        let patch = try await box.repo.commitPatch(files, box.git)
        #expect(patch.contains("+staged"))
        #expect(!patch.contains("unstaged") && !patch.contains("unselected"))
        #expect(try Data(contentsOf: index) == before)
        #expect(try await box.log("%H") == head)
        #expect(try String(contentsOf: box.repo.url.appending(path: "a.txt"), encoding: .utf8) == "unstaged\n")
    }

    @Test func differentSelectionUsesWorkingTreeAndUntrackedFiles() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "index content\n")
        try box.write("b.txt", "exclude me\n")
        try await box.git.run(["add", "."], in: box.repo.url)
        try box.write("a.txt", "working content\n")
        try box.write("-[new] file.swift", "let added = true\n")
        let status = try await box.status()
        let files = status.files.filter { $0.path != "b.txt" }
        let patch = try await box.repo.commitPatch(files, box.git)
        #expect(patch.contains("+working content") && patch.contains("+let added = true"))
        #expect(!patch.contains("index content") && !patch.contains("exclude me"))
        #expect(try await box.status() == status)
    }

    @Test func renameAndDeletion() async throws {
        let box = try await Sandbox()
        try await box.git.run(["mv", "a.txt", "c.txt"], in: box.repo.url)
        try await box.git.run(["rm", "--quiet", "b.txt"], in: box.repo.url)
        let files = try await box.status().files
        let rename = try await box.repo.commitPatch(files.filter { $0.path == "c.txt" }, box.git)
        #expect(rename.contains("rename from a.txt") && rename.contains("rename to c.txt"))
        #expect(!rename.contains("b.txt"))
        let deletion = try await box.repo.commitPatch(files.filter { $0.path == "b.txt" }, box.git)
        #expect(deletion.contains("deleted file mode") && !deletion.contains("c.txt"))
    }

    @Test func firstCommitSelection() async throws {
        let box = try await Sandbox()
        let initial = Repository(url: box.root.appending(path: "new"))
        try await box.git.run(["init", "--quiet", "new"], in: box.root)
        try box.write("One.swift", "let first = 1\n", in: initial)
        try box.write("Two.swift", "let second = 2\n", in: initial)
        try await box.git.run(["add", "."], in: initial.url)
        let selection = try await initial.status(box.git).files.filter { $0.path == "One.swift" }
        let patch = try await initial.commitPatch(selection, box.git)
        #expect(patch.contains("+let first") && !patch.contains("second"))
    }

    @Test func oversizedPatchIsNotTruncated() async throws {
        let box = try await Sandbox()
        try box.write("huge.txt", String(repeating: "words\n", count: 100000))
        let files = try await box.status().files
        await #expect(throws: DraftError.tooLarge) { try await box.repo.commitPatch(files, box.git) }
    }

    @Test func staleResultsAndUndo() throws {
        var draft = CommitDraft()
        draft.start()
        let first = try #require(draft.request)
        draft.edit("manual")
        draft.finish(first, result: .success("late"))
        draft.start()
        #expect(draft.message == "manual" && draft.request == nil)
        draft.edit("")
        draft.start()
        let second = try #require(draft.request)
        draft.selectionChanged()
        draft.start()
        let third = try #require(draft.request)
        draft.finish(second, result: .success("stale"))
        #expect(draft.request == third && draft.message.isEmpty)
        draft.cancel()
        draft.finish(third, result: .success("canceled"))
        #expect(draft.message.isEmpty)
        draft.start()
        draft.finish(try #require(draft.request), result: .success("new"))
        #expect(draft.canUndo && draft.message == "new")
        draft.edit("")
        #expect(!draft.canUndo && draft.message.isEmpty)
        draft.start()
        draft.finish(try #require(draft.request), result: .success("generated"))
        draft.edit("edited")
        draft.selectionChanged()
        #expect(draft.message == "edited" && !draft.canUndo)
    }

    @Test func missingAndDamagedModelsLeaveManualCommitAvailable() async throws {
        let box = try await Sandbox()
        try box.write("a.txt", "manual\n")
        let files = try await box.status().files
        let url = box.root.appending(path: "bad.twig")
        let drafter = CommitDrafter(modelURL: url)
        for _ in 0..<2 {
            await #expect(throws: DraftError.unavailable) {
                try await drafter.suggest(in: box.repo, files: files, git: box.git)
            }
            try Data("invalid".utf8).write(to: url)
        }
        try await box.repo.commit(files, message: "Manual message", box.git)
        #expect(try await box.log() == "Manual message")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TWIG_MODEL"] != nil))
    func nativeDraftMatchesSelectedChanges() async throws {
        let box = try await Sandbox()
        let path = try #require(ProcessInfo.processInfo.environment["TWIG_MODEL"])
        #expect(CommitDrafter.isLinked)
        let drafter = CommitDrafter(modelURL: URL(fileURLWithPath: path))
        try box.write("View.swift", "Button(\"Retry\") {}\n")
        try box.write("Other.swift", "Button(\"Cancel\") {}\n")
        var files = try await box.status().files.filter { $0.path == "View.swift" }
        let subject = try await drafter.suggest(in: box.repo, files: files, git: box.git)
        #expect(subject == "feat: add the Retry button")
        try await box.git.run(["add", "View.swift"], in: box.repo.url)
        try box.write("View.swift", "Button(\"Ignore\") {}\n")
        files = try await box.status().files.filter(\.isStaged)
        #expect(try await drafter.suggest(in: box.repo, files: files, git: box.git) == subject)
    }
}
