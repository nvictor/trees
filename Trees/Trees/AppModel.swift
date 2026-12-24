import AppKit
import Observation
import SwiftUI
import TreesCore

struct RepoItem: Identifiable, Equatable {
    let repo: Repository
    var status: RepoStatus?
    /// Git could not read the repository.
    var error: String?
    /// The last fetch failed, so the number of commits to pull may be old.
    var fetchError: String?
    /// What Trees is doing to it right now.
    var activity: String?
    /// The activity was told to stop and has not stopped yet.
    var isCanceling = false

    var id: String { repo.id }
    var name: String { repo.name }
    var branch: String { status?.branchTitle ?? "" }
    var isCard: Bool { error != nil || activity != nil || status?.needsAttention == true }
    /// Listed under "Up to date", as far as the last fetch knows.
    var isUpToDate: Bool { !isCard && fetchError == nil }
}

/// A popover that belongs to one repository.
struct Panel: Equatable {
    enum Kind { case commit, branches, newBranch }
    let id: String
    let kind: Kind
}

struct Failure: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
}

@MainActor
@Observable
final class AppModel {
    // MARK: Settings (persisted)

    var folders: [String] {
        didSet {
            guard folders != oldValue else { return }
            defaults.set(folders, forKey: "folders")
            rescan()
        }
    }
    var editorID: String { didSet { defaults.set(editorID, forKey: "editor") } }
    /// Minutes between fetches. Zero turns automatic fetching off.
    var fetchMinutes: Int {
        didSet {
            defaults.set(fetchMinutes, forKey: "fetchMinutes")
            if fetchMinutes != oldValue { startFetching() }
        }
    }

    // MARK: State

    private(set) var items: [RepoItem] = []
    private(set) var hasScanned = false
    private(set) var isFetching = false
    private(set) var lastFetch: Date?
    /// The last thing that was done, shown in the title bar for a moment.
    private(set) var note: String?
    var failure: Failure?
    var signInRequest: SignInRequest?
    var query = ""
    /// The repository the menu shortcuts act on.
    var selectedID: String?
    var panel: Panel? { didSet { if let panel { selectedID = panel.id } } }

    let git = Git()
    private let defaults = UserDefaults.standard
    private var watcher: FolderWatcher?
    private var scan: Task<Void, Never>?
    private var fetchLoop: Task<Void, Never>?
    private var noteTimer: Task<Void, Never>?
    private var lastFinish = Date.distantPast
    private var reading: Set<String> = []
    private var readAgain: Set<String> = []
    /// The work behind each activity, by repository.
    private var running: [String: Task<Void, Error>] = [:]

    init() {
        folders = defaults.stringArray(forKey: "folders") ?? []
        editorID = defaults.string(forKey: "editor") ?? Editor.installed.first?.id ?? ""
        fetchMinutes = defaults.object(forKey: "fetchMinutes") == nil ? 10 : defaults.integer(forKey: "fetchMinutes")
        rescan()
    }

    // MARK: Derived

    var editor: Editor? { Editor.known.first { $0.id == editorID } ?? Editor.installed.first }
    var editorName: String { editor?.name ?? "Editor" }
    var selected: RepoItem? { items.first { $0.id == selectedID } }

    private var matches: [RepoItem] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.branch.localizedCaseInsensitiveContains(query) }
    }
    var cards: [RepoItem] { matches.filter(\.isCard) }
    var tiles: [RepoItem] { matches.filter { !$0.isCard } }
    var isReading: Bool { !hasScanned || items.contains { $0.status == nil && $0.error == nil } }

    func subtitle(now: Date) -> String {
        guard !folders.isEmpty else { return "" }
        let local = items.filter { $0.status?.hasLocalWork == true }.count
        let count = local > 0 ? "\(local) with local work" : counted(items.count, "repository", "repositories")
        return "\(count) · \(note ?? fetchText(now: now))"
    }

    private func fetchText(now: Date) -> String {
        if isFetching { return "Fetching…" }
        guard let lastFetch else { return "Not fetched yet" }
        let minutes = Int(now.timeIntervalSince(lastFetch) / 60)
        return minutes < 1 ? "Fetched just now" : minutes < 60 ? "Fetched \(minutes) min ago" : "Fetched at \(lastFetch.formatted(date: .omitted, time: .shortened))"
    }

    /// Repositories that could not be fetched, grouped by reason, the most common first.
    var fetchProblems: [(problem: FetchProblem, items: [RepoItem])] {
        Dictionary(grouping: items.filter { $0.fetchError != nil }) { FetchProblem($0.fetchError ?? "") }
            .map { (problem: $0.key, items: $0.value) }
            .sorted { ($1.items.count, $0.problem.title) < ($0.items.count, $1.problem.title) }
    }

    func isShowing(_ kind: Panel.Kind, for item: RepoItem) -> Binding<Bool> {
        let panel = Panel(id: item.id, kind: kind)
        return Binding { self.panel == panel } set: { if $0 { self.panel = panel } else if self.panel == panel { self.panel = nil } }
    }

    // MARK: Finding and reading

    /// Looks for repositories again, keeping what is already known about the ones still there.
    func rescan() {
        scan?.cancel()
        watcher?.stop()
        let roots = folders.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
        watcher = FolderWatcher(folders: roots) { [weak self] in self?.filesChanged($0) }
        scan = Task {
            let found = await Task.detached { roots.flatMap { Repository.discover(in: $0) } }.value
            guard !Task.isCancelled else { return }
            let known = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }
            var seen = Set<String>()
            items = found.filter { seen.insert($0.id).inserted }
                .map { known[$0.id] ?? RepoItem(repo: $0) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            hasScanned = true
            await forEach(items.map(\.id)) { await $0.read($1) }
            guard !Task.isCancelled else { return }
            startFetching()
        }
    }

    private func filesChanged(_ paths: [String]) {
        var changed = Set<String>()
        var needsScan = false
        for path in paths where !path.contains("/.git/objects/") && !path.contains("/.git/logs/") && !path.hasSuffix(".lock") {
            if let item = items.first(where: { path == $0.id || path.hasPrefix($0.id + "/") }) {
                changed.insert(item.id)
                // The repository itself was moved or deleted.
                if path == item.id || path == item.id + "/.git" { needsScan = needsScan || !FileManager.default.fileExists(atPath: item.id + "/.git") }
            } else if path.hasSuffix("/.git") || path.hasSuffix("/.git/HEAD") {
                needsScan = true
            }
        }
        if needsScan { return rescan() }
        Task { await forEach(Array(changed)) { await $0.read($1) } }
    }

    /// Reads one repository. Changes that arrive meanwhile cause one more read, not many.
    private func read(_ id: String) async {
        guard reading.insert(id).inserted else {
            readAgain.insert(id)
            return
        }
        defer { reading.remove(id) }
        repeat {
            readAgain.remove(id)
            guard let repo = items.first(where: { $0.id == id })?.repo else { return }
            let result = await Result { try await repo.status(git) }
            update(id) {
                switch result {
                case .success(let status): ($0.status, $0.error) = (status, nil)
                case .failure(let error): $0.error = error.localizedDescription
                }
            }
        } while readAgain.contains(id)
    }

    private func update(_ id: String, _ change: (inout RepoItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[index]
        change(&item)
        if item != items[index] { items[index] = item }
    }

    /// A few at a time, so a large folder does not start a hundred Git processes.
    private func forEach(_ ids: [String], _ work: @escaping @MainActor (AppModel, String) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            var rest = ids[...]
            for id in rest.prefix(6) { group.addTask { await work(self, id) } }
            rest = rest.dropFirst(6)
            while await group.next() != nil {
                guard !Task.isCancelled, let id = rest.popFirst() else { continue }
                group.addTask { await work(self, id) }
            }
        }
    }

    // MARK: Fetching

    private func startFetching() {
        fetchLoop?.cancel()
        guard fetchMinutes > 0, !items.isEmpty else { return }
        fetchLoop = Task {
            while !Task.isCancelled {
                await fetchAll()
                try? await Task.sleep(for: .seconds(fetchMinutes * 60))
            }
        }
    }

    /// Without automatic fetching, only Refresh can tell that a repository has fallen behind.
    private var refreshesAll: Bool { fetchMinutes == 0 }
    private var refreshable: [RepoItem] { refreshesAll ? items : items.filter { !$0.isUpToDate } }
    var canRefresh: Bool { !isFetching && !refreshable.isEmpty }
    var refreshHelp: String { refreshesAll ? "Fetch every repository (⌘R)" : "Fetch the repositories that are not up to date (⌘R)" }

    /// Reads and fetches the repositories that are not up to date.
    /// The others wait for the automatic fetch, because there can be hundreds of them.
    func refresh() {
        guard canRefresh else { return }
        let ids = refreshable.map(\.id), isFull = refreshesAll
        Task {
            await forEach(ids) { await $0.read($1) }
            guard await fetch(ids) else { return }
            if isFull { lastFetch = .now }
            say("Refreshed \(counted(ids.count, "repository", "repositories"))")
        }
    }

    private func fetchAll() async {
        if await fetch(items.map(\.id)) { lastFetch = .now }
    }

    /// Downloads what is new on the remotes. Never changes a working tree.
    /// Returns false when it was canceled or another fetch is running.
    private func fetch(_ ids: [String]) async -> Bool {
        guard !isFetching else { return false }
        isFetching = true
        defer { isFetching = false }
        let ids = Set(ids)
        await forEach(items.filter { ids.contains($0.id) && $0.status?.hasRemote == true }.map(\.id)) { model, id in
            guard let item = model.items.first(where: { $0.id == id }), item.activity == nil else { return }
            let result = await Result { try await item.repo.fetch(model.git) }
            if case .failure(let error) = result, error is CancellationError { return }
            model.update(id) {
                if case .failure(let error) = result { $0.fetchError = error.localizedDescription } else { $0.fetchError = nil }
            }
            await model.read(id)
        }
        return !Task.isCancelled
    }

    // MARK: Signing in

    func askToSignIn(to host: String, for items: [RepoItem]) {
        Task {
            var username: String?
            for item in items where username == nil { username = await item.repo.remoteUser(git) }
            signInRequest = SignInRequest(host: host, items: items, username: username ?? "")
        }
    }

    /// Returns what went wrong, or nil when the sign-in works.
    func signIn(_ request: SignInRequest, username: String, password: String) async -> String? {
        do {
            let failures = try await SignIn.run(request.items.map(\.repo), username: username, password: password, git)
            for item in request.items { update(item.id) { $0.fetchError = failures[item.id] } }
            say("Signed in to \(request.host)")
            await forEach(request.items.map(\.id)) { await $0.read($1) }
            return nil
        } catch {
            let problem = FetchProblem(error.localizedDescription)
            if problem.isSignIn { return "\(request.host) did not accept this user name and token." }
            return [problem.title, problem.hint].compactMap(\.self).joined(separator: ". ")
        }
    }

    // MARK: Actions

    /// Runs one change at a time per repository, then reads it again whatever happened.
    @discardableResult
    private func perform(_ item: RepoItem, _ activity: String, done: String, failed: String, _ work: @escaping (Repository, Git) async throws -> Void) async -> Bool {
        guard items.first(where: { $0.id == item.id })?.activity == nil else { return false }
        update(item.id) { $0.activity = activity }
        // A task of its own, so canceling the work does not cancel reading the result.
        let task = Task { try await work(item.repo, git) }
        running[item.id] = task
        let result = await Result { try await task.value }
        running[item.id] = nil
        await read(item.id)
        update(item.id) { ($0.activity, $0.isCanceling) = (nil, false) }
        lastFinish = .now
        switch result {
        case .success:
            say(done)
            return true
        case .failure(is CancellationError):
            say("Canceled \(activity.lowercased().dropLast()) \(item.name)")
            return false
        case .failure(let error):
            // A pull that stops on conflicts is explained by the card itself.
            if items.first(where: { $0.id == item.id })?.status?.operation == nil || item.status?.operation != nil {
                failure = Failure(title: failed, detail: error.localizedDescription)
            }
            return false
        }
    }

    /// Stops what Trees is doing to a repository. The card then shows whatever state Git left.
    func cancel(_ item: RepoItem) {
        guard let task = running[item.id] else { return }
        update(item.id) { $0.isCanceling = true }
        task.cancel()
    }

    /// A finished card leaves and the next one takes its place under the pointer.
    /// Ignores the second half of a double-click, which would act on the wrong repository.
    var isSettling: Bool { Date.now.timeIntervalSince(lastFinish) < 0.6 }

    private func say(_ text: String) {
        note = text
        noteTimer?.cancel()
        noteTimer = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { note = nil }
        }
    }

    func pull(_ item: RepoItem, mode: PullMode = .fastForward) {
        Task { await perform(item, "Pulling…", done: "Pulled \(item.name)", failed: "\(item.name) could not be pulled") { try await $0.pull($1, mode: mode) } }
    }

    func push(_ item: RepoItem) {
        let publishes = item.status?.isUnpublished == true
        Task {
            await perform(item, publishes ? "Publishing…" : "Pushing…", done: publishes ? "Published \(item.branch)" : "Pushed \(item.name)", failed: "\(item.name) could not be pushed") { try await $0.push($1) }
        }
    }

    /// Returns true when the commit was made, even if the push after it failed.
    func commit(_ item: RepoItem, files: [ChangedFile], message: String, push: Bool) async -> Bool {
        var wasCanceled = false
        let done = await perform(item, "Committing…", done: "Committed \(counted(files.count, "file")) in \(item.name)", failed: "\(item.name) could not be committed") {
            try await $0.commit(files, message: message, $1)
            // Canceled too late to stop the commit, but not the push.
            wasCanceled = Task.isCancelled
        }
        if done {
            setDraft("", for: item)
            if push, !wasCanceled, let fresh = items.first(where: { $0.id == item.id }) { self.push(fresh) }
        }
        return done
    }

    func switchBranch(_ item: RepoItem, to branch: Branch) {
        Task { await perform(item, "Switching…", done: "Switched \(item.name) to \(branch.name)", failed: "\(item.name) could not switch to \(branch.name)") { try await $0.switchBranch(to: branch, $1) } }
    }

    func createBranch(_ item: RepoItem, name: String) {
        Task { await perform(item, "Creating…", done: "Created \(name) in \(item.name)", failed: "\(name) could not be created in \(item.name)") { try await $0.createBranch(name, $1) } }
    }

    func continueOperation(_ item: RepoItem) {
        let title = item.status?.operation?.title ?? "Merge"
        Task { await perform(item, "Finishing…", done: "\(title) finished in \(item.name)", failed: "\(title) could not continue in \(item.name)") { try await $0.continueOperation($1) } }
    }

    func abortOperation(_ item: RepoItem) {
        let title = item.status?.operation?.title ?? "Merge"
        Task { await perform(item, "Aborting…", done: "\(title) aborted in \(item.name)", failed: "\(title) could not be aborted in \(item.name)") { try await $0.abortOperation($1) } }
    }

    // MARK: Other apps

    func openInEditor(_ item: RepoItem) { editor?.open(repository: item.repo.url) }
    func open(_ paths: [String], of item: RepoItem) {
        let urls = paths.map { item.repo.url.appending(path: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !urls.isEmpty { editor?.open(urls) }
    }
    func openInTerminal(_ item: RepoItem) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([item.repo.url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
    func reveal(_ item: RepoItem) { NSWorkspace.shared.activateFileViewerSelecting([item.repo.url]) }
    func openWebPage(_ item: RepoItem) {
        Task {
            if let url = await item.repo.webURL(git) { NSWorkspace.shared.open(url) } else { failure = Failure(title: "\(item.name) has no web page", detail: "Its remote is not a web address.") }
        }
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose a repository, or a folder that holds your repositories."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        let new = urls.filter(\.hasDirectoryPath).map(\.path).filter { !folders.contains($0) }
        if !new.isEmpty { folders += new }
    }

    // MARK: Drafts

    /// Unfinished commit messages, kept per repository.
    func draft(for item: RepoItem) -> String { (defaults.dictionary(forKey: "drafts") as? [String: String])?[item.id] ?? "" }
    func setDraft(_ text: String, for item: RepoItem) {
        var drafts = defaults.dictionary(forKey: "drafts") as? [String: String] ?? [:]
        drafts[item.id] = text.isEmpty ? nil : text
        defaults.set(drafts, forKey: "drafts")
    }
}

func counted(_ count: Int, _ one: String, _ many: String? = nil) -> String { "\(count) \(count == 1 ? one : many ?? one + "s")" }

extension Result where Failure == Error {
    init(_ work: () async throws -> Success) async {
        do { self = .success(try await work()) } catch { self = .failure(error) }
    }
}
