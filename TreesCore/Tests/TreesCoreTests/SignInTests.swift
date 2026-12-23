import Foundation
import Testing

@testable import TreesCore

/// Serves the remote of a sandbox to user `me` with password `right`, and saves sign-ins in a file.
private final class LockedServer {
    let box: Sandbox
    let store: URL
    let address: String
    private let server = Process()

    init() async throws {
        box = try await Sandbox()
        store = box.root.appending(path: "saved")
        try await box.git.run(["update-server-info"], in: box.root.appending(path: "remote.git"))
        let script = """
            import base64, http.server
            class Handler(http.server.SimpleHTTPRequestHandler):
                def do_GET(self):
                    if self.headers.get("Authorization") == "Basic " + base64.b64encode(b"me:right").decode(): return super().do_GET()
                    self.send_response(401); self.send_header("WWW-Authenticate", 'Basic realm="x"'); self.send_header("Content-Length", "0"); self.end_headers()
                def log_message(self, *args): pass
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
            print(server.server_port, flush=True)
            server.serve_forever()
            """
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-c", script]
        server.currentDirectoryURL = box.root
        server.standardOutput = output
        try server.run()
        let port = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        address = "127.0.0.1:\(port)/remote.git"
        try await use("http://\(address)", in: box.repo)
        try await use("http://\(address)", in: box.other)
    }

    deinit { server.terminate() }

    func use(_ url: String, in repo: Repository) async throws { try await box.git.run(["remote", "set-url", "origin", url], in: repo.url) }
    func git(fallback: String? = nil, saves: Bool = true) -> Git {
        // Xcode's Git always reads a setting of its own that uses the keychain. The empty helper turns it off,
        // so these tests never touch the user's keychain.
        Git(fallbackHelper: fallback, extraEnvironment: [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
            "GIT_CONFIG_COUNT": saves ? "2" : "1",
            "GIT_CONFIG_KEY_0": "credential.helper", "GIT_CONFIG_VALUE_0": "",
            "GIT_CONFIG_KEY_1": "credential.helper", "GIT_CONFIG_VALUE_1": "store --file '\(store.path)'",
        ])
    }
    var saved: String { (try? String(contentsOf: store, encoding: .utf8)) ?? "" }
}

private let answers = "!f() { test \"$1\" = get && printf 'username=me\\npassword=right\\n'; }; f"

@Suite struct SignInTests {
    @Test func oneSignInCoversEveryRepository() async throws {
        let server = try await LockedServer()
        let git = server.git()
        await #expect(throws: GitError.self) { try await server.box.repo.fetch(git) }
        // One address carries the user name, the other does not.
        try await server.use("http://me@\(server.address)", in: server.box.other)
        #expect(await server.box.other.remoteUser(git) == "me")
        let failures = try await SignIn.run([server.box.repo, server.box.other], username: "me", password: "right", git)
        #expect(failures.isEmpty)
        try await server.box.repo.fetch(git)
        try await server.box.other.fetch(git)
    }

    @Test func wrongPasswordIsNotKept() async throws {
        let server = try await LockedServer()
        await #expect(throws: GitError.self) { try await SignIn.run([server.box.repo], username: "me", password: "wrong", server.git()) }
        #expect(!server.saved.contains("wrong"))
    }

    @Test func missingRepositoryDoesNotUndoTheSignIn() async throws {
        let server = try await LockedServer()
        try await server.use("http://\(server.address)-gone", in: server.box.other)
        let failures = try await SignIn.run([server.box.other, server.box.repo], username: "me", password: "right", server.git())
        #expect(Array(failures.keys) == [server.box.other.id])
        #expect(server.saved.contains("right"))
    }

    @Test func saysWhenGitCannotSave() async throws {
        let server = try await LockedServer()
        await #expect { try await SignIn.run([server.box.repo], username: "me", password: "right", server.git(saves: false)) } throws: {
            $0.localizedDescription.contains("credential.helper osxkeychain")
        }
    }

    @Test func lineBreaksAreRefused() async throws {
        let server = try await LockedServer()
        await #expect(throws: GitError.self) { try await SignIn.run([server.box.repo], username: "me", password: "right\nhost=evil", server.git()) }
        #expect(server.saved.isEmpty)
    }

    @Test func fallsBackWithoutCopyingTheSignIn() async throws {
        let server = try await LockedServer()
        try await server.box.repo.fetch(server.git(fallback: answers))
        #expect(server.saved.isEmpty)
    }

    @Test func keepsTheFirstMessageWhenTheFallbackHasNoAnswer() async throws {
        let server = try await LockedServer()
        await #expect { try await server.box.repo.fetch(server.git(fallback: "!false")) } throws: { FetchProblem($0.localizedDescription).isSignIn }
    }
}
