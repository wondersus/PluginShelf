import Darwin
import Foundation

struct DiskInfo: Equatable, Sendable {
    let identity: FileIdentity
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let type: mode_t
    let hasHardLinks: Bool
    private let changeSeconds: Int
    private let changeNanoseconds: Int

    init(_ info: stat) {
        identity = FileIdentity(device: info.st_dev, inode: info.st_ino,
                                birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec)
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        type = info.st_mode & S_IFMT
        hasHardLinks = type == S_IFREG && info.st_nlink > 1
        changeSeconds = info.st_ctimespec.tv_sec
        changeNanoseconds = info.st_ctimespec.tv_nsec
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.size == rhs.size && lhs.type == rhs.type &&
            lhs.modifiedSeconds == rhs.modifiedSeconds && lhs.modifiedNanoseconds == rhs.modifiedNanoseconds
    }

    func matchesIncludingChangeTime(_ other: Self) -> Bool {
        self == other && changeSeconds == other.changeSeconds && changeNanoseconds == other.changeNanoseconds
    }

    var modified: Date { Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1e9) }
    var isDirectory: Bool { type == S_IFDIR }
    var isRegular: Bool { type == S_IFREG }
}

private let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

func diskError(_ code: Int32 = errno) -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
}

final class DiskDirectory {
    private let descriptor: Int32
    let identity: FileIdentity
    var device: Int32 { identity.device }

    convenience init(_ url: URL) throws {
        try self.init(url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return open(path, directoryFlags)
        })
    }

    private init(_ fd: Int32) throws {
        guard fd >= 0 else { throw diskError() }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            let error = diskError()
            close(fd)
            throw error
        }
        descriptor = fd
        identity = DiskInfo(info).identity
    }

    deinit { close(descriptor) }

    func child(_ name: String) throws -> DiskDirectory {
        try Self.validate(name)
        let directory = try DiskDirectory(openat(descriptor, name, directoryFlags))
        guard directory.device == device else { throw ShelfError.differentVolume }
        return directory
    }

    func makeChild(_ name: String) throws -> DiskDirectory {
        try Self.validate(name)
        if mkdirat(descriptor, name, 0o755) != 0, errno != EEXIST { throw diskError() }
        return try child(name)
    }

    func info(_ name: String) throws -> DiskInfo? {
        try Self.validate(name)
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return DiskInfo(info) }
        if errno == ENOENT { return nil }
        throw diskError()
    }

    func openRegularFile(_ name: String, matching expected: DiskInfo) throws -> FileHandle {
        try Self.validate(name)
        let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw diskError() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var stat = Darwin.stat()
        guard fstat(fd, &stat) == 0 else { throw diskError() }
        let actual = DiskInfo(stat)
        guard actual.isRegular, actual == expected else { throw ShelfError.changed }
        return handle
    }

    func names(limit: Int = .max, checkingCancellation: Bool = true, includeHidden: Bool = false) throws -> [String] {
        let fd = openat(descriptor, ".", directoryFlags)
        guard fd >= 0 else { throw diskError() }
        guard let stream = fdopendir(fd) else {
            let error = diskError()
            close(fd)
            throw error
        }
        defer { closedir(stream) }

        var names: [String] = []
        var entryCount = 0
        while names.count < limit {
            if checkingCancellation, entryCount.isMultiple(of: 256) { try Task.checkCancellation() }
            entryCount += 1
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw diskError() }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }
            guard let name, name != ".", name != ".." else { continue }
            if includeHidden || !name.hasPrefix(".") { names.append(name) }
        }
        return names
    }

    func move(_ name: String, to destination: DiskDirectory, as newName: String,
              identity: FileIdentity, revision: InstallerItem.Revision? = nil) throws {
        try Self.validate(newName)
        guard let current = try info(name), current.identity == identity,
              revision?.matches(current) ?? true else { throw ShelfError.changed }
        guard renameatx_np(descriptor, name, destination.descriptor, newName, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { throw ShelfError.occupied }
            throw diskError()
        }
    }

    // On APFS a rename updates ctime on every hard link. Advance only the siblings
    // in this batch, and only if the pinned file saw a pure rename and no writes.
    struct MoveBatch {
        private let source: DiskDirectory
        private var links: [FileIdentity: (remaining: Int, renamed: DiskInfo?)] = [:]

        init(_ items: [InstallerItem], in source: DiskDirectory) {
            self.source = source
            for item in items where item.disk.hasHardLinks {
                links[item.identity, default: (0, nil)].remaining += 1
            }
        }

        mutating func perform(_ item: InstallerItem, move: (InstallerItem.Revision) throws -> Void) throws {
            guard let pending = links[item.identity] else { return try move(item.revision) }
            let revision = item.revision.afterRename(pending.renamed)
            guard pending.remaining > 1 else { return try move(revision) }
            links[item.identity]?.remaining -= 1

            // If the volume cannot report vnode events, retain the original checks.
            try DiskDirectory.validate(item.name)
            let file = openat(source.descriptor, item.name, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
            guard file >= 0 else { return try move(revision) }
            defer { close(file) }
            let queue = kqueue()
            guard queue >= 0 else { return try move(revision) }
            defer { close(queue) }
            var event = kevent64_s()
            event.ident = UInt64(file)
            event.filter = Int16(EVFILT_VNODE)
            event.flags = UInt16(EV_ADD)
            let changes = NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB | NOTE_LINK | NOTE_DELETE | NOTE_REVOKE
            event.fflags = UInt32(NOTE_RENAME | changes)
            var info = stat()
            guard kevent64(queue, &event, 1, nil, 0, 0, nil) == 0,
                  fstat(file, &info) == 0, revision.disk.matchesIncludingChangeTime(DiskInfo(info))
            else { return try move(revision) }

            try move(revision)
            var timeout = timespec()
            guard fstat(file, &info) == 0,
                  kevent64(queue, nil, 0, &event, 1, 0, &timeout) == 1,
                  event.flags & UInt16(EV_ERROR) == 0, event.fflags == UInt32(NOTE_RENAME) else { return }
            let renamed = DiskInfo(info)
            if renamed == revision.disk { links[item.identity]?.renamed = renamed }
        }
    }

    private static func validate(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
            throw ShelfError.invalidName
        }
    }
}
