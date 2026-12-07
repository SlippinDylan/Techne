import Foundation
import CoreServices
import libgit2

@MainActor
final class GitWorkspaceMonitor {
    private let events: Events
    private var stream: FSEventStreamRef?

    init(location: Location, onNotify: @escaping @Sendable () -> Void) {
        events = Events(location: location, onNotify: onNotify)
    }

    func start() -> Bool {
        guard stream == nil else { return true }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(events).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault, Self.callback, &context, events.watchedPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, FSEventStreamCreateFlags(flags)
        ) else { return false }
        FSEventStreamSetDispatchQueue(newStream, events.queue)
        if FSEventStreamStart(newStream) {
            stream = newStream
            return true
        } else {
            FSEventStreamInvalidate(newStream)
            events.drain()
            FSEventStreamRelease(newStream)
            return false
        }
    }

    private nonisolated static let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
        guard let info else { return }
        let events = Unmanaged<Events>.fromOpaque(info).takeUnretainedValue()
        let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue()
        if let paths = array as? [String] { events.receive(paths) }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        events.drain()
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    nonisolated struct Location: Hashable {
        let root: String
        let externalGitDirectory: String?

        init(for projectPath: String) {
            let fallback = ProjectPath.canonical(projectPath)
            guard git_libgit2_init() >= 0 else {
                root = fallback
                externalGitDirectory = nil
                return
            }
            defer { git_libgit2_shutdown() }
            var repo: OpaquePointer?
            defer { git_repository_free(repo) }
            guard git_repository_open_ext(&repo, projectPath, 0, nil) == 0,
                  let workdir = git_repository_workdir(repo), let metadata = git_repository_path(repo) else {
                root = fallback
                externalGitDirectory = nil
                return
            }
            root = ProjectPath.canonical(String(cString: workdir))
            let directory = ProjectPath.canonical(String(cString: metadata))
            // A linked worktree keeps its index and HEAD outside the files shown in Diff.
            externalGitDirectory = directory.hasPrefix(root + "/") ? nil : directory
        }
    }

    private nonisolated static let rootArtifacts: Set<Substring> = [
        "dist", ".next", ".vite", ".turbo", ".nuxt", "build", "target", ".cache", ".output"
    ]

    nonisolated static func shouldNotify(path: String, root: String) -> Bool {
        shouldNotify(paths: [path], root: root)
    }

    nonisolated static func shouldNotify(paths: [String], root: String) -> Bool {
        var candidates = Set<String>()
        for path in paths {
            let relative = path.dropFirst(root.count).split(separator: "/")
            if relative.contains("node_modules") || relative.last == ".DS_Store" { continue }
            if let git = relative.firstIndex(of: ".git") {
                let metadata = relative.dropFirst(git + 1)
                if metadata.isEmpty || metadata.elementsEqual(["HEAD"]) || metadata.elementsEqual(["index"]) { return true }
                continue
            }
            guard let first = relative.first, rootArtifacts.contains(first) else { return true }
            candidates.insert(relative.joined(separator: "/"))
        }
        guard !candidates.isEmpty else { return false }

        // Read the index once per event batch. An ignored directory can contain force-added files.
        guard git_libgit2_init() >= 0 else { return true }
        defer { git_libgit2_shutdown() }
        var repo: OpaquePointer?
        guard git_repository_open_ext(&repo, root, 0, nil) == 0 else { return true }
        defer { git_repository_free(repo) }
        var index: OpaquePointer?
        guard git_repository_index(&index, repo) == 0 else { return true }
        defer { git_index_free(index) }
        guard let workdir = git_repository_workdir(repo) else { return true }
        let repoRoot = ProjectPath.canonical(String(cString: workdir))
        let projectRoot = ProjectPath.canonical(root)
        let base = repoRoot.hasSuffix("/") ? repoRoot : repoRoot + "/"
        let prefix = projectRoot == repoRoot ? "" : String(projectRoot.dropFirst(base.count)) + "/"
        return candidates.contains { candidate in
            let path = prefix + candidate
            var ignored: Int32 = 0
            guard git_ignore_path_is_ignored(&ignored, repo, path) == 0, ignored != 0 else { return true }
            return git_index_find(nil, index, path) == 0 || git_index_find_prefix(nil, index, path + "/") == 0
        }
    }

    isolated deinit { stop() }

    // Only the stream queue accesses the pending notification. The monitor owns this
    // context until invalidation and the queue barrier have completed.
    private nonisolated final class Events {
        let queue = DispatchQueue(label: "Techne.GitWorkspaceMonitor", qos: .utility)
        let onNotify: @Sendable () -> Void
        let excludedPath: String
        var pending: DispatchWorkItem?

        let root: String
        let externalGitDirectory: String?
        var watchedPaths: [String] { [root] + (externalGitDirectory.map { [$0] } ?? []) }

        init(location: Location, onNotify: @escaping @Sendable () -> Void) {
            root = location.root
            externalGitDirectory = location.externalGitDirectory
            self.onNotify = onNotify
            let bundle = Bundle.main.bundleIdentifier ?? "studio.slippindylan.Techne"
            excludedPath = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?.appendingPathComponent(bundle).path ?? ""
        }

        func receive(_ paths: [String]) {
            let relevant = excludedPath.isEmpty ? paths : paths.filter { !$0.hasPrefix(excludedPath) }
            let indexChanged = externalGitDirectory.map { directory in
                relevant.contains(directory + "/index") || relevant.contains(directory + "/HEAD")
            } ?? false
            let projectEvents = externalGitDirectory.map { directory in
                relevant.filter { $0 != directory && !$0.hasPrefix(directory + "/") }
            } ?? relevant
            guard indexChanged || GitWorkspaceMonitor.shouldNotify(paths: projectEvents, root: root) else { return }
            pending?.cancel()
            let item = DispatchWorkItem(block: onNotify)
            pending = item
            queue.asyncAfter(deadline: .now() + 1, execute: item)
        }

        func drain() {
            queue.sync {
                pending?.cancel()
                pending = nil
            }
        }
    }
}
