import Darwin
import Foundation

public actor ShelfStore {
    public nonisolated let locations: ShelfLocations
    private let journal: Journal
    private let accessesSelectedFolder: Bool

    public init(locations: ShelfLocations = .standard) {
        self.locations = locations
        accessesSelectedFolder = locations.expectedFolderID != nil && locations.downloads.startAccessingSecurityScopedResource()
        journal = Journal(directory: locations.stateDirectory, hasStableVolume: locations.expectedFolderID?.hasPrefix("volume-") == true)
    }

    deinit {
        if accessesSelectedFolder { locations.downloads.stopAccessingSecurityScopedResource() }
    }

    public func snapshot() throws -> ShelfSnapshot {
        try Task.checkCancellation()
        let root = try openRoot()
        let archive: DiskDirectory?
        var availability: ArchiveAvailability
        do {
            archive = try openArchive(in: root)
            availability = archive == nil ? .absent : .available
        } catch {
            archive = nil
            availability = .unavailable(error.localizedDescription)
        }

        var state = Journal.State()
        var warning: String?
        do {
            state = try journal.load(device: root.device)
            state.reconcile(downloads: root, archive: archive)
        } catch {
            warning = error.localizedDescription
        }
        let downloads = try InstallerScanner.downloads(root, kept: state.retained)
        let archived: [InstallerItem]
        do {
            archived = try archive.map { try InstallerScanner.archived($0, history: state.batches) } ?? []
        } catch {
            archived = []
            availability = .unavailable(error.localizedDescription)
        }
        try Task.checkCancellation()
        return ShelfSnapshot(downloads: downloads.items, archived: archived, history: state.batches,
                             pendingDownloads: downloads.pending, availability: availability, journalWarning: warning)
    }

    public func setRetained(_ retained: Bool, item: InstallerItem) throws {
        let root = try openRoot()
        try journal.edit(device: root.device) { state in
            guard let info = try root.info(item.name), info.identity == item.identity else { throw ShelfError.changed }
            state.reconcile(downloads: root, archive: try? openArchive(in: root))
            if retained { state.retained.insert(item.identity) }
            else { state.retained.remove(item.identity) }
            try journal.save(state)
        }
    }

    public func archive(_ requested: [InstallerItem]) throws -> OperationReport {
        guard !requested.isEmpty else { return OperationReport() }
        let root = try openRoot()
        return try journal.edit(device: root.device) { state in
            var report = OperationReport()
            let selectedNames = Set(requested.map(\.name))
            let fresh = try InstallerScanner.downloads(root, kept: state.retained, selectedNames: selectedNames)
            let current = Dictionary(uniqueKeysWithValues: fresh.items.map { ($0.name, $0) })
            var seen = Set<String>()
            let candidates = requested.filter { item in
                guard seen.insert(item.name).inserted else { return false }
                guard let found = current[item.name], found.disk == item.disk, found.reason == item.reason,
                      !found.isRetained else {
                    report.issues.append(OperationIssue(item: item.name, message: ShelfError.changed.localizedDescription))
                    return false
                }
                return true
            }
            guard !candidates.isEmpty else { return report }
            let archive = try openArchive(in: root) ?? root.makeChild(locations.archiveDirectoryName)
            state.reconcile(downloads: root, archive: archive)

            var reserved = Set<String>()
            let entries = try candidates.map { item in
                let storedName = try availableName(for: item, in: archive, reserved: &reserved)
                return ArchiveEntry(id: UUID(), originalName: item.name, archivedName: storedName,
                                    identity: item.identity, status: .filing)
            }
            let batch = ArchiveBatch(id: UUID(), date: Date(), entries: entries)
            state.batches.insert(batch, at: 0)
            try journal.save(state)

            var archived: [ArchiveEntry] = []
            for (item, var entry) in zip(candidates, entries) {
                do {
                    try root.move(entry.originalName, to: archive, as: entry.archivedName,
                                  identity: entry.identity, revision: item.disk)
                    entry.status = .archived
                    archived.append(entry)
                } catch {
                    report.issues.append(OperationIssue(item: item.name, message: error.localizedDescription))
                }
            }
            if archived.isEmpty { state.batches.removeFirst() }
            else {
                state.batches[0].entries = archived
                report.batchID = batch.id
                report.count = archived.count
            }
            finish(state, report: &report)
            return report
        }
    }

    public func restore(batchID: UUID, entries requested: Set<UUID>? = nil) throws -> OperationReport {
        let root = try openRoot()
        return try journal.edit(device: root.device) { state in
            var report = OperationReport()
            let archive = try openArchive(in: root)
            state.reconcile(downloads: root, archive: archive)
            guard let batchIndex = state.batches.firstIndex(where: { $0.id == batchID }) else { return report }
            let candidates = state.batches[batchIndex].entries.indices.filter { index in
                let entry = state.batches[batchIndex].entries[index]
                return entry.status == .archived && (requested?.contains(entry.id) ?? true)
            }
            guard !candidates.isEmpty else { return report }
            guard let archive else { throw ShelfError.changed }
            for index in candidates { state.batches[batchIndex].entries[index].status = .restoring }
            try journal.save(state)

            for index in candidates {
                var entry = state.batches[batchIndex].entries[index]
                do {
                    try archive.move(entry.archivedName, to: root, as: entry.originalName, identity: entry.identity)
                    entry.status = .restored
                    report.count += 1
                } catch {
                    entry.status = .archived
                    report.issues.append(OperationIssue(item: entry.originalName, message: error.localizedDescription))
                }
                state.batches[batchIndex].entries[index] = entry
            }
            finish(state, report: &report)
            return report
        }
    }

    private func openRoot() throws -> DiskDirectory {
        let root = try DiskDirectory(locations.downloads)
        if let expected = locations.expectedFolderID, root.journalIdentifier(at: locations.downloads) != expected {
            throw ShelfError.replacedFolder
        }
        return root
    }

    private func openArchive(in root: DiskDirectory) throws -> DiskDirectory? {
        guard let info = try root.info(locations.archiveDirectoryName) else { return nil }
        guard info.isDirectory else { throw ShelfError.unsafeDirectory }
        return try root.child(locations.archiveDirectoryName)
    }

    private func availableName(for item: InstallerItem, in archive: DiskDirectory,
                               reserved: inout Set<String>) throws -> String {
        let name = item.name as NSString
        let ext = item.disk.isDirectory && item.kind == .folder ? "" : name.pathExtension
        let stem = ext.isEmpty ? item.name : name.deletingPathExtension
        var candidate = item.name
        var index = 2
        while try archive.info(candidate) != nil || reserved.contains(candidate.lowercased()) {
            let tail = " (\(index))" + (ext.isEmpty ? "" : "." + ext)
            // Unicode scalars may take more than one byte in a filesystem name.
            var trimmed = stem
            while !trimmed.isEmpty && trimmed.utf8.count + tail.utf8.count > Int(NAME_MAX) {
                trimmed.removeLast()
            }
            candidate = trimmed + tail
            index += 1
        }
        reserved.insert(candidate.lowercased())
        return candidate
    }

    private func finish(_ state: Journal.State, report: inout OperationReport) {
        do { try journal.save(state) }
        catch { report.issues.append(OperationIssue(item: "整理记录", message: error.localizedDescription)) }
    }
}

private struct Journal: Sendable {
    struct State: Codable {
        var retained: Set<FileIdentity> = []
        var batches: [ArchiveBatch] = []

        // A quit between the intent and its final write leaves enough information to find each item.
        mutating func reconcile(downloads: DiskDirectory, archive: DiskDirectory?) {
            for index in batches.indices {
                batches[index].entries = batches[index].entries.compactMap { entry in
                    var entry = entry
                    switch entry.status {
                    case .filing:
                        guard let archive else { return entry }
                        guard (try? archive.info(entry.archivedName))?.identity == entry.identity else { return nil }
                        entry.status = .archived
                    case .restoring:
                        if (try? archive?.info(entry.archivedName))?.identity == entry.identity {
                            entry.status = .archived
                        } else if (try? downloads.info(entry.originalName))?.identity == entry.identity {
                            entry.status = .restored
                        }
                    case .archived, .restored: break
                    }
                    return entry
                }
            }
            batches.removeAll { $0.entries.isEmpty }
        }
    }

    let directory: URL
    let hasStableVolume: Bool
    private var file: URL { directory.appendingPathComponent("State.json") }

    func load(device: Int32) throws -> State {
        do {
            var state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            // openRoot verified the volume UUID and root identity. The transient device number may change on remount.
            if hasStableVolume {
                func onCurrentVolume(_ id: FileIdentity) -> FileIdentity {
                    FileIdentity(device: device, inode: id.inode, birthSeconds: id.birthSeconds, birthNanoseconds: id.birthNanoseconds)
                }
                state.retained = Set(state.retained.map(onCurrentVolume))
                for batch in state.batches.indices {
                    for index in state.batches[batch].entries.indices {
                        let id = state.batches[batch].entries[index].identity
                        state.batches[batch].entries[index].identity = onCurrentVolume(id)
                    }
                }
            }
            return state
        }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return State() }
        catch { throw ShelfError.journal(error) }
    }

    func save(_ state: State) throws {
        do { try JSONEncoder().encode(state).write(to: file, options: .atomic) }
        catch { throw ShelfError.journal(error) }
    }

    func edit<Result>(device: Int32, _ change: (inout State) throws -> Result) throws -> Result {
        let fd: Int32
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            fd = open(directory.appendingPathComponent("State.lock").path,
                      O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw diskError() }
        } catch { throw ShelfError.journal(error) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw ShelfError.journal(diskError()) }
        var state = try load(device: device)
        return try change(&state)
    }
}
