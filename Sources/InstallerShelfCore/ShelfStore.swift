import Darwin
import Foundation

public actor ShelfStore {
    public nonisolated let locations: ShelfLocations
    private let journal: Journal
    private let accessesSelectedFolder: Bool
    private let trashItem: @Sendable (URL) throws -> Void

    public init(locations: ShelfLocations = .standard) {
        self.init(locations: locations) { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    init(locations: ShelfLocations, trashItem: @escaping @Sendable (URL) throws -> Void) {
        self.locations = locations
        self.trashItem = trashItem
        accessesSelectedFolder = locations.expectedFolderID != nil && locations.downloads.startAccessingSecurityScopedResource()
        journal = Journal(directory: locations.stateDirectory, hasStableVolume: locations.expectedFolderID?.hasPrefix("volume-") == true)
    }

    deinit {
        if accessesSelectedFolder { locations.downloads.stopAccessingSecurityScopedResource() }
    }

    public func snapshot() throws -> ShelfSnapshot {
        try Task.checkCancellation()
        let root = try openRoot()
        var state = Journal.State()
        var warning: String?
        do { state = try journal.load(device: root.device) }
        catch { warning = error.localizedDescription }

        let archive: OpenArchive?
        var availability: ArchiveAvailability
        do {
            archive = try openArchive(in: root, state: state)
            availability = archive == nil ? .absent : .available
        } catch {
            archive = nil
            availability = .unavailable(error.localizedDescription)
        }

        state.reconcile(downloads: root, archive: archive?.directory)
        let downloads = try InstallerScanner.downloads(root, kept: state.retained)
        let archived: [InstallerItem]
        do {
            let items = try archive.map { try InstallerScanner.archived($0.directory, history: state.batches) } ?? []
            archived = archive?.name == locations.archiveDirectoryName ? items : items.filter { $0.origin != nil }
        } catch {
            archived = []
            availability = .unavailable(error.localizedDescription)
        }
        try Task.checkCancellation()
        let archiveDirectory = archive.map { locations.downloads.appendingPathComponent($0.name, isDirectory: true) }
        return ShelfSnapshot(downloads: downloads.items, archived: archived, history: state.batches,
                             pendingDownloads: downloads.pending, availability: availability,
                             archiveDirectory: archiveDirectory, journalWarning: warning)
    }

    public func setRetained(_ retained: Bool, item: InstallerItem) throws {
        let root = try openRoot()
        try journal.edit(device: root.device) { state in
            guard let info = try root.info(item.name), info.identity == item.identity else { throw ShelfError.changed }
            let archive = try? openArchive(in: root, state: state)
            state.reconcile(downloads: root, archive: archive?.directory)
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
            let candidates = currentCandidates(requested, found: fresh.items, report: &report)
            guard !candidates.isEmpty else { return report }
            let archive = try prepareArchive(in: root, state: state)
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
            var moves = DiskDirectory.MoveBatch(candidates, in: root)
            for (item, var entry) in zip(candidates, entries) {
                do {
                    try moves.perform(item) { revision in
                        try root.move(entry.originalName, to: archive, as: entry.archivedName,
                                      identity: entry.identity, revision: revision)
                    }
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

    public func trash(_ requested: [InstallerItem], source: InstallerTrashSource) throws -> OperationReport {
        guard !requested.isEmpty else { return OperationReport() }
        let root = try openRoot()
        return try journal.edit(device: root.device) { state in
            let archive: OpenArchive?
            switch source {
            case .downloads: archive = try? openArchive(in: root, state: state)
            case .archive: archive = try openArchive(in: root, state: state)
            }
            state.reconcile(downloads: root, archive: archive?.directory)

            let names = Set(requested.map(\.name))
            let fresh: [InstallerItem]
            let sourceArchive: OpenArchive?
            switch source {
            case .downloads:
                fresh = try InstallerScanner.downloads(root, kept: state.retained, selectedNames: names).items
                sourceArchive = nil
            case .archive:
                guard let archive else { throw ShelfError.changed }
                let items = try InstallerScanner.archived(archive.directory, history: state.batches, selectedNames: names)
                // A recovered directory may also contain files belonging to another application.
                fresh = archive.name == locations.archiveDirectoryName ? items : items.filter { $0.origin != nil }
                sourceArchive = archive
            }

            var report = OperationReport()
            let candidates = currentCandidates(requested, found: fresh, report: &report)
            let batchID = UUID()
            let date = Date()
            var moves = DiskDirectory.MoveBatch(candidates, in: sourceArchive?.directory ?? root)
            for item in candidates {
                guard !Task.isCancelled else {
                    report.issues.append(OperationIssue(item: item.name, message: "操作已取消。"))
                    break
                }
                let entryID = item.origin?.entryID ?? UUID()
                let targetBatchID = item.origin?.batchID ?? batchID
                if item.origin == nil {
                    let entry = ArchiveEntry(id: entryID, originalName: item.name, archivedName: item.name,
                                             identity: item.identity, status: .trashing,
                                             trashOrigin: sourceArchive == nil ? .downloads : .untrackedArchive)
                    if let index = state.batches.firstIndex(where: { $0.id == batchID }) {
                        state.batches[index].entries.append(entry)
                    } else {
                        state.batches.insert(ArchiveBatch(id: batchID, date: date, entries: [entry]), at: 0)
                    }
                }
                guard let batchIndex = state.batches.firstIndex(where: { $0.id == targetBatchID }),
                      let entryIndex = state.batches[batchIndex].entries.firstIndex(where: { $0.id == entryID }) else {
                    report.issues.append(OperationIssue(item: item.name, message: ShelfError.changed.localizedDescription))
                    continue
                }
                state.batches[batchIndex].entries[entryIndex].status = .trashing
                if item.origin != nil { state.batches[batchIndex].entries[entryIndex].trashOrigin = .archived }
                guard saveTrashCheckpoint(state, report: &report) else { break }

                var attemptedMove = false
                do {
                    try Task.checkCancellation()
                    try moves.perform(item) { revision in
                        let url = try verifiedTrashURL(for: item, revision: revision, root: root, archive: sourceArchive)
                        attemptedMove = true
                        try trashItem(url)
                    }
                    state.batches[batchIndex].entries[entryIndex].status = .trashed
                    report.batchID = report.batchID ?? targetBatchID
                    report.count += 1
                } catch {
                    report.issues.append(OperationIssue(item: item.name, message: error.localizedDescription))
                    if attemptedMove {
                        state.reconcile(downloads: root, archive: archive?.directory)
                    } else if item.origin != nil {
                        state.batches[batchIndex].entries[entryIndex].status = .archived
                        state.batches[batchIndex].entries[entryIndex].trashOrigin = nil
                    } else {
                        state.batches[batchIndex].entries.remove(at: entryIndex)
                        if state.batches[batchIndex].entries.isEmpty { state.batches.remove(at: batchIndex) }
                    }
                }
                guard saveTrashCheckpoint(state, report: &report) else { break }
            }
            return report
        }
    }

    private func currentCandidates(_ requested: [InstallerItem], found: [InstallerItem],
                                   report: inout OperationReport) -> [InstallerItem] {
        let current = Dictionary(uniqueKeysWithValues: found.map { ($0.name, $0) })
        var seen = Set<String>()
        return requested.compactMap { item in
            guard seen.insert(item.name).inserted else { return nil }
            guard let found = current[item.name], item.revision.matches(found), !found.isRetained else {
                report.issues.append(OperationIssue(item: item.name, message: ShelfError.changed.localizedDescription))
                return nil
            }
            return found
        }
    }

    private func verifiedTrashURL(for item: InstallerItem, revision: InstallerItem.Revision,
                                  root: DiskDirectory, archive: OpenArchive?) throws -> URL {
        // Foundation needs a path. Check that it still leads to the opened directory and selected revision.
        let currentRoot = try openRoot()
        guard currentRoot.identity == root.identity else { throw ShelfError.replacedFolder }
        let directory: DiskDirectory
        let parentURL: URL
        if let archive {
            directory = try currentRoot.child(archive.name)
            guard directory.identity == archive.directory.identity else { throw ShelfError.changed }
            parentURL = locations.downloads.appendingPathComponent(archive.name, isDirectory: true)
        } else {
            directory = currentRoot
            parentURL = locations.downloads
        }
        guard let current = try directory.info(item.name), revision.matches(current) else { throw ShelfError.changed }
        return parentURL.appendingPathComponent(item.name, isDirectory: item.disk.isDirectory)
    }

    private func saveTrashCheckpoint(_ state: Journal.State, report: inout OperationReport) -> Bool {
        do {
            try journal.save(state)
            return true
        } catch {
            report.issues.append(OperationIssue(item: "整理记录", message: error.localizedDescription))
            return false
        }
    }

    public func restore(batchID: UUID, entries requested: Set<UUID>? = nil) throws -> OperationReport {
        let root = try openRoot()
        return try journal.edit(device: root.device) { state in
            var report = OperationReport()
            let archive = try openArchive(in: root, state: state)?.directory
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

    private struct OpenArchive {
        let name: String
        let directory: DiskDirectory
    }

    private func openArchive(in root: DiskDirectory, state: Journal.State) throws -> OpenArchive? {
        let canonicalName = locations.archiveDirectoryName
        if let info = try root.info(canonicalName) {
            guard info.isDirectory else { throw ShelfError.unsafeDirectory }
            return OpenArchive(name: canonicalName, directory: try root.child(canonicalName))
        }
        guard case .independent = locations.archiveNamespace else { return nil }
        let identities = state.activeArchiveIdentities
        guard !identities.isEmpty else { return nil }

        let prefix = "." + ShelfLocations.archiveName + "（"
        var match: OpenArchive?
        for name in try root.names(includeHidden: true) where name.hasPrefix(prefix) && name.hasSuffix("）") {
            guard let directory = try? root.child(name), try identities.keys.contains(where: {
                try matchesArchiveRecord($0, in: directory, identities: identities)
            }) else { continue }
            guard match == nil else { throw ShelfError.ambiguousArchive }
            match = OpenArchive(name: name, directory: directory)
        }
        return match
    }

    private func prepareArchive(in root: DiskDirectory, state: Journal.State) throws -> DiskDirectory {
        let canonicalName = locations.archiveDirectoryName
        guard let archive = try openArchive(in: root, state: state) else { return try root.makeChild(canonicalName) }
        if archive.name != canonicalName {
            let identities = state.activeArchiveIdentities
            let names = try archive.directory.names(includeHidden: true)
            // Only an explicit archive operation may rename a recovered folder. Keep unrelated files in place.
            guard try names.allSatisfy({ name in
                if name == ".DS_Store" { return (try archive.directory.info(name))?.isRegular == true }
                return try matchesArchiveRecord(name, in: archive.directory, identities: identities)
            }) else { throw ShelfError.mixedArchive }
            try root.move(archive.name, to: root, as: canonicalName, identity: archive.directory.identity)
        }
        return archive.directory
    }

    private func matchesArchiveRecord(_ name: String, in directory: DiskDirectory,
                                      identities: [String: Set<FileIdentity>]) throws -> Bool {
        guard let known = identities[name], let info = try directory.info(name),
              info.isDirectory || info.isRegular else { return false }
        return known.contains(info.identity)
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

        var activeArchiveIdentities: [String: Set<FileIdentity>] {
            var identities: [String: Set<FileIdentity>] = [:]
            for batch in batches {
                for entry in batch.entries {
                    switch entry.status {
                    case .filing, .archived, .restoring:
                        identities[entry.archivedName, default: []].insert(entry.identity)
                    case .trashing where entry.trashOrigin == .archived:
                        identities[entry.archivedName, default: []].insert(entry.identity)
                    case .restored, .trashing, .trashed: break
                    }
                }
            }
            return identities
        }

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
                    case .trashing:
                        let fromDownloads = entry.trashOrigin == .downloads
                        let directory = fromDownloads ? downloads : archive
                        let name = fromDownloads ? entry.originalName : entry.archivedName
                        // A missing item alone does not establish that it reached the Trash.
                        if (try? directory?.info(name))?.identity == entry.identity {
                            guard entry.trashOrigin == .archived else { return nil }
                            entry.status = .archived
                            entry.trashOrigin = nil
                        }
                    case .archived, .restored, .trashed: break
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
