import Foundation
#if canImport(Twig)
import Twig
import TwigWeights
#endif

/// Shared, lazy inference off the main actor. Git access stays in Repository.
public actor CommitDrafter {
    public static let shared = CommitDrafter()
    public nonisolated static var isLinked: Bool {
        #if canImport(Twig)
        true
        #else
        false
        #endif
    }

    private let modelURL: URL?
    #if canImport(Twig)
    private var model: TwigModel?
    #endif

    /// Uses the model in the app unless given another one.
    public init(modelURL: URL? = nil) {
        #if canImport(Twig)
        self.modelURL = modelURL ?? TwigWeights.url
        #else
        self.modelURL = modelURL
        #endif
    }

    public func suggest(in repo: Repository, files: [ChangedFile], git: Git) async throws -> String {
        try Task.checkCancellation()
        guard !files.isEmpty else { throw DraftError.empty }
        #if canImport(Twig)
        if model == nil {
            guard let modelURL else { throw DraftError.unavailable }
            do { model = try TwigModel(modelURL: modelURL) }
            catch { throw DraftError.unavailable }
        }
        let patch = try await repo.commitPatch(files, git)
        guard let subject = model?.suggest(patch) else { throw DraftError.unsupported }
        try Task.checkCancellation()
        // A file's contents can change without changing its porcelain status.
        let latest = try await repo.commitPatch(files, git)
        guard latest.utf8.elementsEqual(patch.utf8) else { throw DraftError.changed }
        return subject
        #else
        throw DraftError.unavailable
        #endif
    }
}

/// Only a request for the current blank editor can insert text. Typing takes ownership.
public struct CommitDraft: Equatable {
    public private(set) var message = ""
    public private(set) var request: UUID?
    public private(set) var notice: String?
    public private(set) var canUndo = false

    public init() {}

    public mutating func edit(_ text: String) {
        cancel()
        canUndo = false
        message = text
    }

    public mutating func start() {
        guard message.isEmpty, request == nil else { return }
        notice = nil
        request = UUID()
    }

    public mutating func cancel() {
        request = nil
        notice = nil
    }

    public mutating func selectionChanged() {
        cancel()
        if canUndo { edit("") }
    }

    public mutating func finish(_ id: UUID, result: Result<String, Error>) {
        guard request == id, message.isEmpty else { return }
        request = nil
        switch result {
        case .success(let subject):
            message = subject
            canUndo = true
        case .failure(let error):
            if !(error is CancellationError) {
                notice = (error as? DraftError)?.errorDescription ?? "Couldn’t read these changes. Try again."
            }
        }
    }
}
