import Darwin
import Foundation

nonisolated struct GitDiffReview: Equatable, Sendable {
    let head: String?
    let index: Data
    let entries: [GitEntryIdentity?]
}

nonisolated struct GitEntryIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let mode: mode_t
    let size: off_t
    let modified: timespec
    let changed: timespec

    var isRegular: Bool { mode & S_IFMT == S_IFREG }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        mode = info.st_mode
        size = info.st_size
        modified = info.st_mtimespec
        changed = info.st_ctimespec
    }

    func matchesMovedEntry(_ other: Self) -> Bool {
        // A rename can update ctime while preserving file contents and identity.
        device == other.device && inode == other.inode && mode == other.mode && size == other.size &&
            modified.tv_sec == other.modified.tv_sec && modified.tv_nsec == other.modified.tv_nsec
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.matchesMovedEntry(rhs) && lhs.changed.tv_sec == rhs.changed.tv_sec && lhs.changed.tv_nsec == rhs.changed.tv_nsec
    }

    static func read(at url: URL) throws -> Self? {
        var info = stat()
        if lstat(url.path, &info) == 0 { return Self(info) }
        if errno == ENOENT { return nil }
        throw POSIXError(.init(rawValue: errno) ?? .EIO)
    }
}

// Keep both descriptors alive until Trash accepts the verified item or rollback restores it.
nonisolated final class GitTrashEntry {
    private let parent: FileHandle
    private let entry: FileHandle
    private let url: URL
    private let expected: GitEntryIdentity

    init(root: URL, path: String, expected: GitEntryIdentity) throws {
        url = try GitDiffPaths.url(path, inside: root)
        self.expected = expected
        parent = try FileHandle(fileDescriptor: GitDiffPaths.openParent(of: path, in: root), closeOnDealloc: true)
        let fd = openat(parent.fileDescriptor, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw GitDiffError.changed }
        entry = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, expected.isRegular, GitEntryIdentity(info) == expected else {
            throw GitDiffError.changed
        }
    }

    func moveToTrash(using trash: (URL) throws -> Void) throws {
        defer { withExtendedLifetime(entry) {} }
        let name = url.lastPathComponent
        // Foundation allocates a private replacement directory on the item's volume.
        let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: url, create: true)
        defer { rmdir(stage.path) } // Only an empty directory may be removed after a failed rollback.
        let fd = open(stage.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var info = stat()
        guard fstatat(parent.fileDescriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              GitEntryIdentity(info) == expected else { throw GitDiffError.changed }
        guard renameatx_np(parent.fileDescriptor, name, fd, name, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        let staged = stage.appendingPathComponent(name)
        do {
            // Verify the entry actually moved, closing the final lookup race before Trash.
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  expected.matchesMovedEntry(GitEntryIdentity(info)) else { throw GitDiffError.changed }
            try trash(staged)
        } catch {
            guard renameatx_np(fd, name, parent.fileDescriptor, name, UInt32(RENAME_EXCL)) == 0 else {
                throw GitDiffError.command(AppLocalizedFormat("diff.recover_staged_file", staged.path, error.localizedDescription))
            }
            throw error
        }
    }
}
