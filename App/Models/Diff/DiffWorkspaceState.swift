import Foundation

struct DiffWorkspaceState {
    struct Request: Equatable {
        let path: String
        let status: Int
        let refresh: Int
        let manual: Int
    }

    struct FileRequest: Equatable {
        let projectPath: String
        let file: String
        let generation: Int
    }

    private(set) var snapshot: GitDiffSnapshot?
    private(set) var lastSuccess: Request?
    private(set) var generation = 0
    private(set) var loading = true
    private(set) var error: String?
    private(set) var detail: DiffFileContent?
    private var review: GitDiffReview?
    private(set) var detailGeneration: Int?
    var detailError: String?
    var selection: String? {
        didSet {
            if selection != oldValue {
                detail = nil
                review = nil
                detailGeneration = nil
                detailError = nil
            }
        }
    }

    var fileRequest: FileRequest? {
        guard let lastSuccess, let selection else { return nil }
        return .init(projectPath: lastSuccess.path, file: selection, generation: generation)
    }

    func allowsDiscard(for request: Request) -> Bool {
        !loading && error == nil && lastSuccess == request
    }

    mutating func begin(_ request: Request) {
        if lastSuccess?.path != request.path { self = Self() }
        loading = true
    }

    mutating func succeed(_ result: GitDiffSnapshot?, for request: Request) {
        snapshot = result
        lastSuccess = request
        generation += 1
        loading = false
        error = nil
        if result?.files.contains(where: { $0.id == selection }) != true { selection = result?.files.first?.id }
    }

    mutating func fail(_ message: String) {
        loading = false
        error = message
    }

    func reviewedFile(for change: DiffFileChange) -> DiffFile? {
        guard selection == change.id, detailGeneration == generation, let detail, let review else { return nil }
        return DiffFile(change: change, content: detail, review: review)
    }

    mutating func display(_ file: DiffFile, for key: FileRequest) {
        guard fileRequest == key, file.id == key.file else { return }
        if detail != file.content { detail = file.content }
        review = file.review
        detailGeneration = key.generation
        detailError = nil
    }
}
