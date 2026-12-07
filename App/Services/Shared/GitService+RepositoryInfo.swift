import Foundation
import libgit2

struct ProjectRepositoryInfo: Sendable {
    let worktreeRoot: String
    let origin: String?

    nonisolated static func displayOrigin(_ raw: String) -> String {
        // Only HTTP authorities carry these credentials. SCP-style SSH remotes keep their user.
        raw.replacingOccurrences(of: #"(?i)^(https?://)[^/?#]*@"#, with: "$1", options: .regularExpression)
    }
}

extension GitService {
    // Discovery includes nested packages and linked worktrees. A missing origin is valid.
    @concurrent func repositoryInfo(at path: String) async throws -> ProjectRepositoryInfo? {
        func check(_ result: Int32) throws {
            guard result < 0 else { return }
            let message = git_error_last()?.pointee.message.map { String(cString: $0) }
            throw NSError(domain: "libgit2", code: Int(result),
                          userInfo: message.map { [NSLocalizedDescriptionKey: $0] })
        }

        try check(git_libgit2_init())
        defer { git_libgit2_shutdown() }
        var repository: OpaquePointer?
        let opened = git_repository_open_ext(&repository, path, 0, nil)
        if opened == GIT_ENOTFOUND.rawValue { return nil }
        try check(opened)
        defer { git_repository_free(repository) }

        guard let workdir = git_repository_workdir(repository) else { return nil }
        let root = URL(fileURLWithPath: String(cString: workdir), isDirectory: true).standardizedFileURL.path
        var remote: OpaquePointer?
        let found = git_remote_lookup(&remote, repository, "origin")
        if found == GIT_ENOTFOUND.rawValue { return ProjectRepositoryInfo(worktreeRoot: root, origin: nil) }
        try check(found)
        defer { git_remote_free(remote) }
        let origin = git_remote_url(remote).map { ProjectRepositoryInfo.displayOrigin(String(cString: $0)) }
        return ProjectRepositoryInfo(worktreeRoot: root, origin: origin)
    }
}
