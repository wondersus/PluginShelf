import Foundation

public enum InstallerKind: String, Sendable {
    case diskImage, package, folder, application, pluginBundle, compressed, other
}

public enum MatchReason: Equatable, Sendable {
    case fileExtension
    case containsInstaller(String, needsReview: Bool)
    case reviewArchive, reviewPluginBundle
    case existingArchiveItem

    public var needsReview: Bool {
        switch self {
        case .containsInstaller(_, let needsReview): return needsReview
        case .reviewArchive, .reviewPluginBundle: return true
        default: return false
        }
    }
}

public struct ShelfLocations: Sendable {
    public enum ArchiveNamespace: Sendable {
        case original, independent

        var directoryName: String {
            switch self {
            case .original: return ShelfLocations.archiveName
            case .independent:
                // The upstream scanner skips dot directories when both versions share a managed folder.
                return "." + ShelfLocations.archiveName + "（PluginShelf）"
            }
        }
    }

    public static let archiveName = "安装包归档"

    public let downloads: URL
    public let stateDirectory: URL
    let archiveNamespace: ArchiveNamespace
    var expectedFolderID: String?
    var archiveDirectoryName: String { archiveNamespace.directoryName }
    public var archive: URL { downloads.appendingPathComponent(archiveDirectoryName, isDirectory: true) }

    public init(downloads: URL, stateDirectory: URL, archiveNamespace: ArchiveNamespace = .original) {
        self.downloads = downloads
        self.stateDirectory = stateDirectory
        self.archiveNamespace = archiveNamespace
    }

    public static var standard: Self {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Downloads", isDirectory: true)
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return Self(downloads: downloads, stateDirectory: support.appendingPathComponent("InstallerShelf", isDirectory: true))
    }
}

public struct FileIdentity: Codable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int
}

public struct InstallerItem: Identifiable, Sendable {
    public let name: String
    public let kind: InstallerKind
    public let reason: MatchReason
    public let isRetained: Bool
    public let origin: ArchiveOrigin?
    let disk: DiskInfo

    public var id: String { name }
    public var identity: FileIdentity { disk.identity }
    public var bytes: Int64? { disk.isRegular ? disk.size : nil }
    public var modified: Date { disk.modified }
    public var needsReview: Bool { reason.needsReview }
    public let format: String

    /// Also detects edits that restore the file's modification date.
    public func matchesAudioRevision(_ previous: InstallerItem) -> Bool {
        name == previous.name && kind == previous.kind && reason == previous.reason &&
            disk.matchesIncludingChangeTime(previous.disk)
    }

    public struct Revision: Sendable {
        let disk: DiskInfo
        fileprivate let image: Bool
        fileprivate let reason: MatchReason

        public func matches(_ item: InstallerItem) -> Bool {
            // A change inside a nested folder may leave the top-level directory date intact.
            reason == item.reason && matches(item.disk)
        }

        func matches(_ current: DiskInfo) -> Bool {
            // A read-only mount can change image metadata. Directories retain their existing move checks.
            if image || disk.isDirectory { return disk == current }
            return disk.matchesIncludingChangeTime(current)
        }

        func afterRename(_ renamed: DiskInfo?) -> Self {
            guard let renamed, renamed == disk else { return self }
            return Self(disk: renamed, image: image, reason: reason)
        }
    }

    public var revision: Revision { Revision(disk: disk, image: isDiskImage, reason: reason) }

    init(name: String, kind: InstallerKind, reason: MatchReason, isRetained: Bool, origin: ArchiveOrigin?, disk: DiskInfo) {
        self.name = name
        self.kind = kind
        self.reason = reason
        self.isRetained = isRetained
        self.origin = origin
        self.disk = disk
        let suffix = (name as NSString).pathExtension
        if kind == .folder { format = "文件夹" }
        else if suffix.lowercased() == "7z" { format = "7z" }
        else { format = suffix.isEmpty ? "文件" : suffix.uppercased() }
    }
}

public struct ArchiveOrigin: Sendable {
    public let batchID: UUID
    public let entryID: UUID
    public let originalName: String
    public let date: Date
}

public struct ArchiveBatch: Identifiable, Codable, Sendable {
    public let id: UUID
    public let date: Date
    public internal(set) var entries: [ArchiveEntry]
}

public enum InstallerTrashSource: Sendable {
    case downloads, archive
}

public struct ArchiveEntry: Identifiable, Codable, Sendable {
    public let id: UUID
    public let originalName: String
    public let archivedName: String
    var identity: FileIdentity
    var status: Status
    var trashOrigin: TrashOrigin? = nil

    public var isRestored: Bool { status == .restored }
    public var isTrashed: Bool { status == .trashed }
    public var isTrashing: Bool { status == .trashing }

    enum Status: String, Codable, Sendable {
        case filing, archived, restoring, restored, trashing, trashed
    }

    enum TrashOrigin: String, Codable, Sendable {
        case downloads, archived, untrackedArchive
    }
}

public enum ArchiveAvailability: Sendable {
    case absent, available, unavailable(String)
}

public struct ShelfSnapshot: Sendable {
    public let downloads: [InstallerItem]
    public let archived: [InstallerItem]
    public let history: [ArchiveBatch]
    public let pendingDownloads: Int
    public let availability: ArchiveAvailability
    public let archiveDirectory: URL?
    public let journalWarning: String?
    private let restorableEntryIDs: Set<UUID>

    init(downloads: [InstallerItem], archived: [InstallerItem], history: [ArchiveBatch],
         pendingDownloads: Int, availability: ArchiveAvailability, archiveDirectory: URL?, journalWarning: String?) {
        self.downloads = downloads
        self.archived = archived
        self.history = history
        self.pendingDownloads = pendingDownloads
        self.availability = availability
        self.archiveDirectory = archiveDirectory
        self.journalWarning = journalWarning
        restorableEntryIDs = Set(archived.lazy.compactMap { $0.origin?.entryID })
    }

    public func canRestore(_ entry: ArchiveEntry) -> Bool {
        !entry.isRestored && restorableEntryIDs.contains(entry.id)
    }
}

public struct OperationIssue: Identifiable, Sendable {
    public let id = UUID()
    public let item: String
    public let message: String

    public init(item: String, message: String) {
        self.item = item
        self.message = message
    }
}

public struct OperationReport: Sendable {
    public internal(set) var count = 0
    public internal(set) var batchID: UUID?
    public internal(set) var issues: [OperationIssue] = []
}

enum ShelfError: LocalizedError {
    case unsafeDirectory
    case ambiguousArchive
    case mixedArchive
    case replacedFolder
    case invalidName
    case differentVolume
    case changed
    case occupied
    case journal(Error)

    var errorDescription: String? {
        switch self {
        case .unsafeDirectory: return "「安装包归档」需要是普通文件夹。请在 Finder 中检查该位置。"
        case .ambiguousArchive: return "多个归档文件夹与整理记录相符。请检查这些文件夹后再试。"
        case .mixedArchive: return "原归档包含未记录的文件。请先恢复其中有记录的项目，再归档新项目。"
        case .replacedFolder: return "此路径现在指向另一个文件夹。请重新选择要管理的目录。"
        case .invalidName: return "项目名称无法使用，请刷新后重试。"
        case .differentVolume: return "归档位置与管理目录位于不同的宗卷。"
        case .changed: return "项目已变化或移走，请刷新后重试。"
        case .occupied: return "目标位置已有同名项目。"
        case .journal(let error): return "无法读取或保存整理记录。\(error.localizedDescription)"
        }
    }
}
