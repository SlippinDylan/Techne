import Darwin
import Foundation

nonisolated enum GitDiffPaths {
    static func url(_ path: String, inside root: URL) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git" }),
              !path.utf8.contains(0) else { throw GitDiffError.unsafePath }
        // Foundation may leave a path unresolved when its last component is missing.
        // Git paths never traverse directory symlinks, including paths for deleted files.
        var ancestor = root
        for part in parts.dropLast() {
            ancestor.appendPathComponent(String(part), isDirectory: true)
            var info = stat()
            if lstat(ancestor.path, &info) != 0 {
                if errno == ENOENT { break }
                throw GitDiffError.unsafePath
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw GitDiffError.unsafePath }
        }
        let url = root.appendingPathComponent(path, isDirectory: false)
        var entry = stat()
        if lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFLNK,
           !FileManager.default.fileExists(atPath: url.path) { throw GitDiffError.unsafePath }
        guard contains(url, in: root) else { throw GitDiffError.unsafePath }
        return url
    }

    static func contains(_ url: URL, in directory: URL) -> Bool {
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let target = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let logical = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent(url.lastPathComponent).pathComponents
        return [logical, target].allSatisfy { $0.count > base.count && $0.starts(with: base) }
    }

    enum Untracked {
        case data(Data), binary, oversized(Int)

        var addedCount: Int {
            if case let .data(data) = self {
                return data.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } + (data.isEmpty || data.last == 10 ? 0 : 1)
            }
            return 0
        }

        var content: DiffFileContent {
            switch self {
            case .data(let data): GitDiffParser.untracked(data)
            case .binary: .binary
            case .oversized(let size): .oversized(byteCount: size, lineCount: nil)
            }
        }
    }

    static func readUntracked(_ path: String, root: URL) throws -> Untracked {
        let url = try url(path, inside: root)
        let properties = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        if properties.isSymbolicLink == true {
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
            return .data(Data(target.utf8))
        }
        // Open each component without following links so an ancestor swap cannot redirect the read.
        let directory = try openParent(of: path, in: root)
        defer { close(directory) }
        let fd = openat(directory, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw GitDiffError.unsupportedFile }
        let prefix = try handle.read(upToCount: 8192) ?? Data()
        if prefix.contains(0) { return .binary }
        if info.st_size > GitDiffParser.byteLimit { return .oversized(Int(info.st_size)) }
        var bytes = prefix
        bytes.append(try handle.read(upToCount: GitDiffParser.byteLimit + 1 - prefix.count) ?? Data())
        return bytes.count > GitDiffParser.byteLimit ? .oversized(bytes.count) : .data(bytes)
    }

    static func openParent(of path: String, in root: URL) throws -> Int32 {
        var directory = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let parts = path.components(separatedBy: "/")
        for part in parts.dropLast() {
            let next = openat(directory, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else {
                close(directory)
                throw GitDiffError.unsafePath
            }
            close(directory)
            directory = next
        }
        return directory
    }
}
