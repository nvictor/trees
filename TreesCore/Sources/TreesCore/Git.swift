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
    private var environment: [String: String]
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
        try await execute(arguments, in: directory, input: input, timeout: timeout)
    }

    /// Restrict object lookups to this Mac throughout patch collection.
    var offline: Git {
        var local = self
        local.environment["GIT_NO_LAZY_FETCH"] = "1"
        return local
    }

    /// A no-index diff exits 1 for differences. Other commands must still exit 0.
    func patch(_ arguments: [String], in directory: URL, limit: Int) async throws -> Data {
        try await execute(arguments, in: directory, input: nil, timeout: 10,
                          limit: limit, difference: arguments.prefix(while: { $0 != "--" }).contains("--no-index"))
    }

    private func execute(_ arguments: [String], in directory: URL, input: Data?, timeout: TimeInterval?,
                         limit: Int? = nil, difference: Bool = false) async throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        let handle = ProcessHandle(process, limit: limit, difference: difference)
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

    private let limit: Int?
    private let difference: Bool

    init(_ process: Process, limit: Int?, difference: Bool) {
        self.process = process
        self.limit = limit
        self.difference = difference
    }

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
        let (data, errorData) = exchange(input: input, stdin: stdin, out: out, err: err, deadline: timeout.map { .now + .seconds($0) })
        process.waitUntilExit()
        let (wasStopped, wasTimedOut) = lock.withLock { (stopped, timedOut) }
        // Git may finish just before it is stopped. Then the work is done, and saying otherwise would be wrong.
        if wasStopped, process.terminationStatus != 0 { throw CancellationError() }
        if wasTimedOut { throw GitError("Git took too long to answer.") }
        if let limit, data.count > limit { throw DraftError.tooLarge }
        guard process.terminationStatus == 0 || (difference && process.terminationStatus == 1 && errorData.isEmpty) else {
            let parts = [errorData, data].map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            throw GitError(parts.first { !$0.isEmpty } ?? "Git stopped with code \(process.terminationStatus).")
        }
        return data
    }

    private func stopIfLate(_ deadline: ContinuousClock.Instant?) {
        guard let deadline, ContinuousClock.now >= deadline else { return }
        lock.withLock {
            guard !timedOut, process.isRunning else { return }
            timedOut = true
            process.terminate()
        }
    }

    /// Writes the input and reads both outputs until Git has exited and everything it wrote is read.
    /// Git can leave a process behind that keeps a pipe open, such as a shared SSH connection or a credential cache.
    ///
    /// All of it, the deadline too, happens on the calling thread. Waiting here for work on another thread
    /// freezes for good once enough commands run at once to use up every thread there is.
    private func exchange(input: Data?, stdin: Pipe?, out: Pipe, err: Pipe, deadline: ContinuousClock.Instant?) -> (out: Data, err: Data) {
        let outputs = [out, err].map(\.fileHandleForReading.fileDescriptor)
        var data = [Data(), Data()]
        // Poll skips negative descriptors, so a finished pipe is set to -1.
        var descriptors = outputs.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) } + [pollfd(fd: -1, events: Int16(POLLOUT), revents: 0)]
        var buffer = [UInt8](repeating: 0, count: 65536)
        let input = [UInt8](input ?? Data())
        var written = 0

        func closeInput() {
            descriptors[2].fd = -1
            try? stdin?.fileHandleForWriting.close()
        }
        if let descriptor = stdin?.fileHandleForWriting.fileDescriptor {
            // Writing must neither block nor end Trees when Git stops reading early.
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
            _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
            descriptors[2].fd = descriptor
            if input.isEmpty { closeInput() }
        }

        while true {
            // Checked before looking at the pipes, so nothing written just before the exit is missed.
            let hasExited = !process.isRunning
            if hasExited { closeInput() } else { stopIfLate(deadline) }
            let isDrained = descriptors[0].fd < 0 && descriptors[1].fd < 0
            let ready = poll(&descriptors, nfds_t(descriptors.count), hasExited ? 0 : isDrained ? 5 : 100)
            if ready < 0, errno == EINTR { continue }
            if ready <= 0 {
                if hasExited { break }
                continue
            }
            for index in outputs.indices where descriptors[index].fd >= 0 && descriptors[index].revents != 0 {
                let count = read(descriptors[index].fd, &buffer, buffer.count)
                if count > 0 {
                    if index == 0, let limit, data[0].count + count > limit {
                        data[0].append(contentsOf: buffer.prefix(limit + 1 - data[0].count))
                        try? out.fileHandleForReading.close()
                        try? err.fileHandleForReading.close()
                        if process.isRunning { process.terminate() }
                        return (data[0], data[1])
                    }
                    data[index].append(contentsOf: buffer[..<count])
                } else if count == 0 || errno != EINTR {
                    descriptors[index].fd = -1
                }
            }
            if descriptors[2].fd >= 0, descriptors[2].revents != 0 {
                let count = input[written...].withUnsafeBytes { write(descriptors[2].fd, $0.baseAddress, $0.count) }
                if count >= 0 { written += count }
                if written == input.count || (count < 0 && errno != EINTR && errno != EAGAIN) { closeInput() }
            }
        }
        return (data[0], data[1])
    }
}
