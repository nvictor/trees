import Foundation

public struct GitError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Runs the installed Git. Git uses the credential helpers and SSH keys already set up,
/// and is told to fail rather than ask, because there is no terminal to answer in.
public struct Git: Sendable {
    public let executable: URL
    private let environment: [String: String]
    /// Asked for a sign-in when Git has none. The GitHub CLI answers for the hosts it is signed in to.
    private let fallbackHelper: String?

    public init(executable: URL? = nil, fallbackHelper: String? = Git.gitHubHelper, extraEnvironment: [String: String] = [:]) {
        self.fallbackHelper = fallbackHelper
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        self.executable = executable ?? URL(fileURLWithPath: candidates.first(where: FileManager.default.isExecutableFile) ?? "/usr/bin/git")
        var environment = ProcessInfo.processInfo.environment
        // Apps started from the Dock get a short PATH. Credential helpers such as gh live in Homebrew.
        environment["PATH"] = [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin", "/opt/homebrew/bin", "/usr/local/bin"].joined(separator: ":")
        environment["LC_ALL"] = "C"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GCM_INTERACTIVE"] = "never"
        environment["SSH_ASKPASS_REQUIRE"] = "never"
        environment["GIT_EDITOR"] = "true"
        environment["GIT_LITERAL_PATHSPECS"] = "1"
        // Reading status must not write the index, or watching the folder would trigger itself.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        // Set when launched from a Git hook. They would point every command at one repository.
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"] { environment[key] = nil }
        environment.merge(extraEnvironment) { $1 }
        self.environment = environment
    }

    public static let gitHubHelper = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(where: FileManager.default.isExecutableFile).map { "!\($0) auth git-credential" }

    /// Runs a command that talks to a remote. Tries again with the fallback sign-in when Git's own is missing or refused.
    /// The other helpers are left out of that second try, so Git does not copy the fallback sign-in into them.
    public func runOnline(_ arguments: [String], in directory: URL, timeout: TimeInterval? = nil) async throws {
        do {
            try await run(arguments, in: directory, timeout: timeout)
        } catch let error as GitError {
            guard let fallbackHelper, FetchProblem(error.message).isSignIn else { throw error }
            do {
                try await run(["-c", "credential.helper=", "-c", "credential.helper=\(fallbackHelper)"] + arguments, in: directory, timeout: timeout)
            } catch let second as GitError {
                // Without a second sign-in the first message is the one that explains it.
                throw FetchProblem(second.message).isSignIn ? error : second
            }
        }
    }

    @discardableResult
    public func run(_ arguments: [String], in directory: URL, input: Data? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        let handle = ProcessHandle(process)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try handle.run(input: input, timeout: timeout) })
                }
            }
        } onCancel: {
            handle.terminate()
        }
    }

    public func text(_ arguments: [String], in directory: URL) async throws -> String {
        String(decoding: try await run(arguments, in: directory), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private final class ProcessHandle: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var stopped = false
    private var timedOut = false

    init(_ process: Process) { self.process = process }

    func terminate() {
        lock.withLock {
            stopped = true
            if process.isRunning { process.terminate() }
        }
    }

    func run(input: Data?, timeout: TimeInterval?) throws -> Data {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        try lock.withLock {
            if stopped { throw CancellationError() }
            try process.run()
        }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    guard self.process.isRunning else { return }
                    self.timedOut = true
                    self.process.terminate()
                }
            }
        }
        // Both pipes are drained at once. Reading one after the other can deadlock when the second fills up.
        let group = DispatchGroup()
        nonisolated(unsafe) var errorData = Data()
        DispatchQueue.global().async(group: group) { errorData = self.drain(err) }
        if let stdin, let input {
            DispatchQueue.global().async(group: group) {
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
        }
        let data = drain(out)
        group.wait()
        process.waitUntilExit()
        let (wasStopped, wasTimedOut) = lock.withLock { (stopped, timedOut) }
        // Git may finish just before it is stopped. Then the work is done, and saying otherwise would be wrong.
        if wasStopped, process.terminationStatus != 0 { throw CancellationError() }
        if wasTimedOut { throw GitError("Git took too long to answer.") }
        guard process.terminationStatus == 0 else {
            let parts = [errorData, data].map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            throw GitError(parts.first { !$0.isEmpty } ?? "Git stopped with code \(process.terminationStatus).")
        }
        return data
    }

    /// Reads until the pipe closes, or until Git has exited and everything it wrote is read.
    /// Git can leave a process behind that keeps the pipe open, such as a shared SSH connection or a credential cache.
    private func drain(_ pipe: Pipe) -> Data {
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            // Checked before looking at the pipe, so nothing written just before the exit is missed.
            let hasExited = !process.isRunning
            var descriptors = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptors, 1, hasExited ? 0 : 100)
            if ready < 0, errno == EINTR { continue }
            if ready < 0 { return data }
            if ready == 0 {
                if hasExited { return data }
                continue
            }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
        }
    }
}
