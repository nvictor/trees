import Foundation

/// Why a fetch failed, in words that say what to do. Repositories with the same problem share one value.
public struct FetchProblem: Hashable, Sendable {
    public let title: String
    public let hint: String?

    public init(_ message: String) {
        // Git names the address in quotes, and sometimes puts the user name before the host.
        let host = message.firstMatch(of: #/'https?://(?:[^@/']*@)?([^/':]+)/#)?.1 ?? message.firstMatch(of: #/(?i)resolve host(?:name)?:? ([^\s:]+)/#)?.1
        func has(_ texts: String...) -> Bool { texts.contains { message.localizedCaseInsensitiveContains($0) } }

        if has("could not read Username", "could not read Password", "Authentication failed") {
            title = host.map { "Sign-in needed for \($0)" } ?? "Sign-in needed"
            hint = "Open one in Terminal and run git fetch to sign in."
        } else if has("Could not resolve host", "Couldn't connect", "Failed to connect", "Network is unreachable", "Operation timed out") {
            title = host.map { "Could not reach \($0)" } ?? "Could not reach the server"
            hint = "Check your internet connection or VPN."
        } else if has("Permission denied (publickey") {
            title = "SSH key not accepted"
            hint = "Check that your key is loaded and added to your account."
        } else if has("Host key verification failed") {
            title = "SSH server not trusted yet"
            hint = "Open one in Terminal and run git fetch to confirm the server."
        } else if has("Repository not found", "does not appear to be a git repository") || message.contains(#/repository '.*' not found/#) {
            title = "Remote repository not found"
            hint = "It may have moved, been deleted, or need another account."
        } else {
            let line = message.split(separator: "\n").first { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") } ?? message.split(separator: "\n").first ?? "The fetch failed"
            title = String(line.trimmingPrefix(#/(fatal|error): /#))
            hint = nil
        }
    }
}
