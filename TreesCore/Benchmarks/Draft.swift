import Foundation
import TreesCore

/// Run against a disposable, local repository. No commits or network access needed.
@main
struct DraftBenchmark {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let git = Git(extraEnvironment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"])
        let repo = Repository(url: root)
        try await git.run(["init", "--quiet"], in: root)
        let view = root.appending(path: "View.swift")
        try Data("Button(\"Retry\") {}\n".utf8).write(to: view)
        let drafter = CommitDrafter.shared
        for staged in [false, true] {
            if staged {
                try await git.run(["add", "View.swift"], in: root)
                try Data("Button(\"Cancel\") {}\n".utf8).write(to: view)
            }
            let selection = try await repo.status(git).files
            var times = [Double]()
            for _ in 0...30 {
                let start = DispatchTime.now().uptimeNanoseconds
                let text = try await drafter.suggest(in: repo, files: selection, git: git)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                guard text == "feat: add the Retry button" else { throw DraftError.unsupported }
            }
            print(staged ? "partial" : "untracked", "first ms", times[0], "warm p95 ms", times.dropFirst().sorted()[28])
        }
    }
}
