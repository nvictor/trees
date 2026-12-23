import Testing
@testable import TreesCore

@Suite struct FetchProblemTests {
    @Test(arguments: [
        ("fatal: could not read Username for 'https://bitbucket.org': terminal prompts disabled", "Sign-in needed for bitbucket.org"),
        ("fatal: could not read Password for 'https://me@bitbucket.org': terminal prompts disabled", "Sign-in needed for bitbucket.org"),
        ("remote: Invalid credentials\nfatal: Authentication failed for 'https://git.example.com:8443/a/b.git/'", "Sign-in needed for git.example.com"),
        ("fatal: unable to access 'https://github.com/a/b.git/': Could not resolve host: github.com", "Could not reach github.com"),
        ("ssh: Could not resolve hostname git.work.com: nodename nor servname provided\nfatal: Could not read from remote repository.", "Could not reach git.work.com"),
        ("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.", "SSH key not accepted"),
        ("remote: Repository not found.\nfatal: repository 'https://github.com/a/b.git/' not found", "Remote repository not found"),
        ("fatal: unable to access 'https://bitbucket.org/a/b.git/': The requested URL returned error: 403", "Access denied by bitbucket.org"),
        ("warning: something\nfatal: bad object HEAD", "bad object HEAD"),
        ("Git took too long to answer.", "Git took too long to answer."),
    ])
    func explains(message: String, title: String) {
        #expect(FetchProblem(message).title == title)
    }

    @Test func signsInOnlyOverEncryptedConnections() {
        #expect(FetchProblem("fatal: could not read Username for 'https://bitbucket.org': x").signInHost == "bitbucket.org")
        #expect(FetchProblem("fatal: could not read Username for 'http://bitbucket.org': x").signInHost == nil)
        #expect(FetchProblem("git@github.com: Permission denied (publickey).").signInHost == nil)
    }

    @Test func sameCauseIsOneProblem() {
        #expect(FetchProblem("fatal: could not read Username for 'https://bitbucket.org': x") == FetchProblem("fatal: could not read Password for 'https://me@bitbucket.org': x"))
    }
}
