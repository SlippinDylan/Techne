import Foundation
import CoreServices

@MainActor
final class GitWorkspaceMonitor {
    private let workspacePath: String
    private let events: Events
    private var stream: FSEventStreamRef?

    init(path: String, onNotify: @escaping @Sendable () -> Void) {
        workspacePath = path
        events = Events(onNotify: onNotify)
    }

    func start() {
        guard stream == nil else { return }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(events).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault, Self.callback, &context, [workspacePath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, FSEventStreamCreateFlags(flags)
        ) else { return }
        FSEventStreamSetDispatchQueue(newStream, events.queue)
        if FSEventStreamStart(newStream) {
            stream = newStream
        } else {
            FSEventStreamInvalidate(newStream)
            events.drain()
            FSEventStreamRelease(newStream)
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

    isolated deinit { stop() }

    // Only the stream queue accesses the pending notification. The monitor owns this
    // context until invalidation and the queue barrier have completed.
    private nonisolated final class Events {
        let queue = DispatchQueue(label: "Techne.GitWorkspaceMonitor", qos: .utility)
        let onNotify: @Sendable () -> Void
        let excludedPath: String
        var pending: DispatchWorkItem?

        init(onNotify: @escaping @Sendable () -> Void) {
            self.onNotify = onNotify
            let bundle = Bundle.main.bundleIdentifier ?? "studio.slippindylan.Techne"
            excludedPath = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?.appendingPathComponent(bundle).path ?? ""
        }

        func receive(_ paths: [String]) {
            let ignored = ["/node_modules/", "/dist/", "/.DS_Store", "/.git/objects/", "/.git/hooks/"]
            guard paths.contains(where: { path in
                (excludedPath.isEmpty || !path.hasPrefix(excludedPath)) &&
                    !ignored.contains(where: path.contains) &&
                    (path.hasSuffix(".git/HEAD") || path.hasSuffix(".git/index") || !path.contains("/.git/"))
            }) else { return }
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
