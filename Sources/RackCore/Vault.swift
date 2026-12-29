import Foundation
import Darwin

public struct Entry: Codable, Identifiable, Sendable {
    public let id: UUID
    public let original: String
    public let role: Role
    public let receipt: String?
    let identity: Identity
    public var state: State
    public var note: String
    public var trashPath: String?
    public var organizedPath: String?
    var staysOnSourceVolume: Bool?
    var volumeUUID: String?

    func matches(_ other: Identity, at path: String) -> Bool {
        guard let volumeUUID else { return other.sameObject(identity) }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        guard (try? folder.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) == volumeUUID else { return false }
        return other.sameObject(identity) || (other.inode == identity.inode && other.mode == identity.mode
            && other.seconds == identity.seconds && other.nanos == identity.nanos)
    }
    public enum State: String, Codable, Sendable {
        case planned = "待执行", organized = "已整理", stored = "已停用", restored = "已恢复", trashed = "已移至废纸篓", failed = "未完成", missing = "需核查"
    }
}
public struct Batch: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public var entries: [Entry]
    public internal(set) var hostSession: HostSession?
}

public struct Vault: Sendable {
    public let layout: Layout
    private let authorize: BatchMoveAuthorization.Runner
    private let recycle: @Sendable (URL) throws -> URL?
    let registry: HostExtensionRegistry
    public init(_ layout: Layout) { self.init(layout, authorize: { try BatchMoveAuthorization.move($0) }) }

    init(_ layout: Layout, registry: HostExtensionRegistry? = nil,
         recycle: @escaping @Sendable (URL) throws -> URL? = { source in
             var result: NSURL?
             try FileManager.default.trashItem(at: source, resultingItemURL: &result)
             return result as URL?
         }, authorize: @escaping BatchMoveAuthorization.Runner) {
        self.layout = layout
        self.authorize = authorize
        self.recycle = recycle
        let systemLibraries = layout.libraries[1].path == "/Library"
            && layout.libraries[0].path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        self.registry = registry ?? (systemLibraries ? .system : .empty)
    }
    private var fm: FileManager { .default }
    private var batches: URL { layout.store.appendingPathComponent("Batches", isDirectory: true) }
    private func folder(_ id: UUID) -> URL { batches.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("manifest.json", isDirectory: false) }
    public func payload(_ batch: UUID, _ item: Entry) -> URL {
        if item.staysOnSourceVolume == true {
            return URL(fileURLWithPath: item.original).deletingLastPathComponent()
                .appendingPathComponent(".PluginShelf-" + item.id.uuidString + ".disabled")
        }
        if let path = item.organizedPath { return URL(fileURLWithPath: path) }
        let name = URL(fileURLWithPath: item.original, isDirectory: item.identity.isDirectory).lastPathComponent
        return folder(batch).appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(name, isDirectory: item.identity.isDirectory)
    }
    private func lock<T>(_ body: () throws -> T) throws -> T {
        try plainAncestors(batches.appendingPathComponent("lock"))
        try fm.createDirectory(at: batches, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(layout.store.appendingPathComponent(".lock").path, O_NOFOLLOW | O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ShelfError("无法打开恢复区锁文件") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ShelfError("另一个操作正在使用恢复区，请稍后重试") }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }
    private func save(_ batch: Batch) throws {
        try JSONEncoder().encode(batch).write(to: manifest(batch.id), options: .atomic)
    }
    private func load(_ id: UUID) throws -> Batch {
        let file = manifest(id)
        try plainAncestors(file)
        guard try Identity.read(file.path).isFile else { throw ShelfError("操作记录类型异常") }
        var batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: file))
        guard batch.id == id, Set(batch.entries.map(\.id)).count == batch.entries.count else { throw ShelfError("操作记录损坏") }
        for root in batch.hostSession?.roots ?? [] { try layout.validateHostFolder(root) }
        for i in batch.entries.indices {
            let e = batch.entries[i], dest = payload(id, e)
            guard e.staysOnSourceVolume != true || batch.hostSession != nil else { throw ShelfError("暂存位置异常") }
            try validatePath(e.original, e.role, e.receipt, session: batch.hostSession)
            if batch.hostSession != nil && e.organizedPath != nil { throw ShelfError("隐藏记录的目标不正确") }
            if e.organizedPath != nil {
                try Organizer.validatePaths(layout, from: URL(fileURLWithPath: e.original), to: dest)
            }
            do {
                try plainAncestors(dest)
                if batch.hostSession != nil { try plainAncestors(URL(fileURLWithPath: e.original)) }
            } catch where batch.hostSession != nil {
                if e.state == .restored || e.state == .failed { continue }
                batch.entries[i].state = .missing
                batch.entries[i].note = error.localizedDescription
                continue
            }
            if let node = try? Identity.read(dest.path) {
                if e.matches(node, at: dest.path) {
                    batch.entries[i].state = e.organizedPath == nil ? .stored : .organized
                    if e.state == .missing { batch.entries[i].note = "" }
                }
                else { batch.entries[i].state = .missing; batch.entries[i].note = "暂存位置的文件已被替换" }
            } else if e.state == .planned || e.state == .stored || e.state == .organized || e.state == .missing {
                if let source = try? Identity.read(e.original), e.matches(source, at: e.original) {
                    batch.entries[i].state = e.state == .planned ? .failed : .restored
                } else {
                    batch.entries[i].state = .missing
                    batch.entries[i].note = e.staysOnSourceVolume == true ? "请连接原来的磁盘，并检查原始目录。" : "原位和暂存位置都无法核对，请检查 Finder 废纸篓及备份"
                }
            }
        }
        return batch
    }
    public func history() throws -> [Batch] {
        let (records, issues) = try readHistory()
        if !issues.isEmpty { throw ShelfError(issues.joined(separator: "\n")) }
        return records
    }
    public func readHistory() throws -> ([Batch], [String]) {
        guard fm.fileExists(atPath: batches.path) else { return ([], []) }
        return try lock { try recordsLocked() }
    }
    private func recordsLocked() throws -> ([Batch], [String]) {
        var records: [Batch] = [], issues: [String] = []
        for url in try fm.contentsOfDirectory(at: batches, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: url.lastPathComponent) else { continue }
            do { records.append(try load(id)) }
            catch { issues.append("无法读取批次 " + url.path + " · " + error.localizedDescription) }
        }
        return (records.sorted { $0.date > $1.date }, issues)
    }
    private func validatePath(_ path: String, _ role: Role, _ receipt: String?, session: HostSession? = nil) throws {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !path.contains("//"), !path.contains("\0"), !path.hasSuffix("/") else { throw ShelfError("路径无效") }
        if let session {
            guard role == .plugin, receipt == nil, layout.hostPlugin(path, roots: session.roots) else {
                throw ShelfError("超出宿主插件目录：" + path)
            }
            return
        }
        let allowed: Bool
        switch role {
        case .plugin: allowed = layout.format(at: path) != nil
        case .companion: allowed = receipt != nil && layout.standalone(path)
        case .support, .emptyDirectory: allowed = receipt != nil && layout.supportFile(path) && !Receipts.insideForeignBundle(path)
        case .preference:
            let url = URL(fileURLWithPath: path)
            allowed = receipt != nil && url.pathExtension == "plist" &&
                url.deletingLastPathComponent().path == layout.libraries[0].appendingPathComponent("Preferences").path &&
                Receipts.validPreferenceID(url.deletingPathExtension().lastPathComponent)
        }
        guard allowed else { throw ShelfError("超出可操作范围：" + path) }
    }
    // An ordinary same-volume rename always gets the first opportunity and never overwrites a file.
    private func move(_ source: URL, _ destination: URL) throws {
        try plainAncestors(source)
        try plainAncestors(destination)
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// False means the original file is still in place, queued for this batch's single authorization.
    private func moveOrQueue(_ source: URL, to destination: URL, expected: Identity, index: Int,
                             assisted: Bool, requiresEmptyDirectory: Bool = false,
                             pending: inout [AssistedMove]) throws -> Bool {
        do {
            try move(source, destination)
            return true
        } catch let error as POSIXError where assisted && !expected.isLink && (error.code == .EACCES || error.code == .EPERM) {
            pending.append(try AssistedMove(index: index, from: source, to: destination, expected: expected,
                                            requiresEmptyDirectory: requiresEmptyDirectory))
            return false
        }
    }

    private func completeAssisted(_ pending: [AssistedMove], batch: inout Batch, restoring: Bool,
                                  authorizationProgress: (Int) -> Void) throws {
        guard !pending.isEmpty else { return }
        let results: BatchMoveAuthorization.Results
        let batchError: String?
        do {
            try Task.checkCancellation()
            authorizationProgress(pending.count)
            results = try authorize(pending)
            batchError = nil
        } catch {
            results = [:]
            batchError = error is CancellationError ? "本次批量移动已取消" : error.localizedDescription
        }
        // Reconcile the actual files even when the broker exits after moving only part of the batch.
        for request in pending {
            let i = request.index
            let entry = batch.entries[i]
            let source = URL(fileURLWithPath: request.source.path).appendingPathComponent(request.name)
            let target = URL(fileURLWithPath: request.destination.path).appendingPathComponent(request.targetName)
            let arrived = (try? entry.matches(Identity.read(target.path), at: target.path)) == true
            let departed: Bool
            do { departed = try !entry.matches(Identity.read(source.path), at: source.path) }
            catch let error as POSIXError where error.code == .ENOENT { departed = true }
            catch { departed = false }
            if arrived && departed {
                batch.entries[i].state = restoring ? .restored : .stored
                batch.entries[i].note = ""
            } else {
                if !restoring { batch.entries[i].state = .failed }
                batch.entries[i].note = results[String(i)] ?? batchError ?? "无法核实移动结果，请检查两个位置后重试"
            }
        }
        try save(batch)
    }

    public func stage(_ items: [Candidate], finder: Bool = false,
                      owners: (String) throws -> Set<String> = { try Receipts().ownership(of: $0) },
                      authorizationProgress: (Int) -> Void = { _ in },
                      progress: (String) -> Void = { _ in }) throws -> Batch {
        guard !items.isEmpty, Set(items.map(\.path)).count == items.count else { throw ShelfError("请选择互不重复的项目") }
        return try lock {
            var batch = Batch(id: UUID(), date: Date(), entries: [])
            try stageItems(items, in: &batch, create: true, finder: finder, owners: owners, authorizationProgress: authorizationProgress, progress: progress)
            return batch
        }
    }

    private func createFolder(_ id: UUID) throws {
        try fm.createDirectory(at: folder(id), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    private func stageItems(_ items: [Candidate], in batch: inout Batch, create: Bool, finder: Bool,
                            owners: (String) throws -> Set<String>, authorizationProgress: (Int) -> Void,
                            progress: (String) -> Void) throws {
        let offset = batch.entries.count
        let storeDevice = try Identity.read(batches.path).device
        for item in items {
            try validatePath(item.path, item.role, item.receipt, session: batch.hostSession)
            let external = batch.hostSession != nil && storeDevice != item.identity.device
            let volume = external ? try? URL(fileURLWithPath: item.path).deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString : nil
            batch.entries.append(Entry(id: UUID(), original: item.path, role: item.role, receipt: item.receipt,
                                       identity: item.identity, state: .planned, note: "",
                                       staysOnSourceVolume: external ? true : nil, volumeUUID: volume))
        }
        if create { try createFolder(batch.id) }
        try save(batch)
        var pending: [AssistedMove] = []
        for i in offset..<batch.entries.count {
            let entry = batch.entries[i], src = URL(fileURLWithPath: entry.original), dest = payload(batch.id, entry)
            progress(entry.original)
            do {
                try Task.checkCancellation()
                try plainAncestors(src)
                guard try Identity.read(src.path) == entry.identity else { throw ShelfError("预览后文件发生变化，请重新扫描") }
                if [.support, .preference].contains(entry.role) && !entry.identity.isFile { throw ShelfError("关联文件类型已变化") }
                if entry.role == .emptyDirectory {
                    guard entry.identity.isDirectory, try fm.contentsOfDirectory(atPath: src.path).isEmpty else { throw ShelfError("目录并非空目录") }
                }
                if entry.role == .preference {
                    guard try items[i - offset].accepts(owners(src.path)) else { throw ShelfError("偏好文件存在其他收据归属") }
                } else if let id = entry.receipt {
                    try verifyTree(src, receipt: id, owners: owners)
                }
                if entry.staysOnSourceVolume != true {
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                }
                guard try Identity.read(src.path) == entry.identity else { throw ShelfError("核对期间文件发生变化") }
                if try moveOrQueue(src, to: dest, expected: entry.identity, index: i, assisted: finder,
                                   requiresEmptyDirectory: entry.role == .emptyDirectory, pending: &pending) {
                    guard try Identity.read(dest.path).sameObject(entry.identity) else { throw ShelfError("移动结果需人工核对") }
                    batch.entries[i].state = .stored
                }
            } catch let error as POSIXError where !finder && !entry.identity.isLink && Self.permissionDenied(error) {
                batch.entries[i].state = .failed
                batch.entries[i].note = "暂存权限不足。请勾选侧栏的「批量授权移动」，再从原页面重试。"
            } catch {
                batch.entries[i].state = .failed; batch.entries[i].note = error.localizedDescription
            }
        }
        // The initial manifest contains every committed intent. load() reconciles by identity
        // if the process leaves before these outcomes can be written.
        try save(batch)
        try completeAssisted(pending, batch: &batch, restoring: false, authorizationProgress: authorizationProgress)
    }
    public func organize(_ plan: OrganizationPlan,
                         owners: (String) throws -> Set<String> = { try Receipts().ownership(of: $0) }) throws -> Batch {
        guard !plan.moves.isEmpty else { throw ShelfError("没有可整理的插件") }
        return try lock {
            var batch = Batch(id: UUID(), date: Date(), entries: plan.moves.map {
                Entry(id: UUID(), original: $0.original, role: .plugin, receipt: nil, identity: $0.identity,
                      state: .planned, note: "", organizedPath: $0.destination)
            })
            try fm.createDirectory(at: folder(batch.id), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try save(batch)
            for index in batch.entries.indices {
                let item = batch.entries[index]
                let source = URL(fileURLWithPath: item.original), destination = payload(batch.id, item)
                do {
                    try Task.checkCancellation()
                    let identity = try Organizer.check(layout, from: source, to: destination, owners: owners)
                    guard identity == item.identity else { throw ShelfError("预览后源插件发生变化") }
                    try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard try Identity.read(source.path) == identity else { throw ShelfError("核对期间文件发生变化") }
                    try move(source, destination)
                    guard try Identity.read(destination.path).sameObject(identity) else { throw ShelfError("移动结果需人工核对") }
                    batch.entries[index].state = .organized
                } catch {
                    batch.entries[index].state = .failed
                    batch.entries[index].note = error.localizedDescription
                }
            }
            // The initial manifest already records every intended rename for crash reconciliation.
            try save(batch)
            return batch
        }
    }

    private func verifyTree(_ root: URL, receipt: String, owners: (String) throws -> Set<String>) throws {
        func check(_ url: URL) throws {
            try Task.checkCancellation()
            let found = try owners(url.path)
            guard found == [receipt] else {
                throw ShelfError("保留共享、未登记或归属变化的项目：" + url.path + "  " + found.sorted().joined(separator: ", "))
            }
        }
        try check(root)
        guard try Identity.read(root.path).isDirectory else { return }
        var failure: Error?
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: nil, errorHandler: { _, error in
            failure = error; return false
        }) else { throw ShelfError("无法核对目录内容") }
        for case let url as URL in walk {
            try check(url)
            if try Identity.read(url.path).isLink { walk.skipDescendants() }
        }
        if let failure { throw failure }
    }
    public func finish(_ id: UUID, entries: Set<UUID>, trash: Bool, finder: Bool = false,
                       authorizationProgress: (Int) -> Void = { _ in }) throws -> Batch {
        try lock {
            var batch = try load(id)
            guard !trash || batch.hostSession == nil else { throw ShelfError("宿主隐藏批次可恢复原位") }
            try finishItems(&batch, entries: entries, trash: trash, finder: finder, authorizationProgress: authorizationProgress)
            return batch
        }
    }

    private static func permissionDenied(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain {
            if error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError { return true }
            if error.code == NSUserCancelledError { return false }
            if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError, cause.domain == NSPOSIXErrorDomain {
                return permissionDenied(cause)
            }
        }
        return error.domain == NSPOSIXErrorDomain && (error.code == EACCES || error.code == EPERM)
    }

    private func trashStoredItem(_ source: URL, expected: Identity, item: Entry, batch: UUID) throws -> URL? {
        do {
            return try recycle(source)
        } catch where Self.permissionDenied(error) && item.role == .plugin && (expected.isDirectory || expected.isFile) {
            // A system-owned bundle may not allow a parent change. Its private vault folder can move intact.
            try Task.checkCancellation()
            let holder = folder(batch).appendingPathComponent(item.id.uuidString)
            try plainAncestors(source)
            let directory = try Identity.status(at: holder.path)
            guard source.deletingLastPathComponent().path == holder.path,
                  directory.st_mode & S_IFMT == S_IFDIR, directory.st_uid == geteuid(),
                  directory.st_mode & 0o077 == 0,
                  try fm.contentsOfDirectory(atPath: holder.path) == [source.lastPathComponent] else {
                throw ShelfError("暂存目录或插件已变化，请在 Finder 中核对暂存文件。")
            }
            let current = try Identity.status(at: source.path)
            guard Identity(current) == expected else { throw ShelfError("暂存项目身份已变化") }
            guard current.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) == 0 else {
                throw ShelfError("插件已锁定，请在 Finder 中检查暂存文件。")
            }
            try Task.checkCancellation()
            return try recycle(holder)?.appendingPathComponent(source.lastPathComponent)
        }
    }

    private func finishItems(_ batch: inout Batch, entries: Set<UUID>, trash: Bool, finder: Bool,
                             authorizationProgress: (Int) -> Void) throws {
        var pending: [AssistedMove] = []
        for i in batch.entries.indices where entries.contains(batch.entries[i].id) {
            let state = batch.entries[i].state
            guard state == .stored || (!trash && state == .organized) else { continue }
            if trash && Task.isCancelled {
                for j in i..<batch.entries.count where entries.contains(batch.entries[j].id) && batch.entries[j].state == .stored {
                    batch.entries[j].note = "已停止，文件仍在恢复区。"
                }
                try save(batch)
                break
            }
            let item = batch.entries[i], source = payload(batch.id, item)
            do {
                try Task.checkCancellation()
                try plainAncestors(source)
                let actual = try Identity.read(source.path)
                guard item.matches(actual, at: source.path) else { throw ShelfError("暂存项目身份已变化") }
                if trash {
                    batch.entries[i].trashPath = try trashStoredItem(source, expected: actual, item: item, batch: batch.id)?.path
                    batch.entries[i].state = .trashed
                } else {
                    let dest = URL(fileURLWithPath: item.original)
                    try plainAncestors(dest)
                    if try moveOrQueue(source, to: dest, expected: actual, index: i, assisted: finder, pending: &pending) {
                        batch.entries[i].state = .restored
                    }
                }
                batch.entries[i].note = ""
            } catch where trash && Self.permissionDenied(error) {
                batch.entries[i].note = "系统拒绝移至废纸篓。请右键选择「查看暂存文件」，在 Finder 中检查权限。"
            } catch where !trash && !finder && !item.identity.isLink && Self.permissionDenied(error) {
                batch.entries[i].note = "恢复权限不足。请勾选侧栏的「批量授权移动」，再点「恢复原位」。"
            } catch is CancellationError {
                batch.entries[i].note = "操作已取消"
            } catch { batch.entries[i].note = error.localizedDescription }
            // Only Finder knows the destination of a trash operation, so record it immediately.
            if trash { try save(batch) }
        }
        if !trash { try save(batch) }
        try completeAssisted(pending, batch: &batch, restoring: true, authorizationProgress: authorizationProgress)
    }
}

extension Receipts {
    public func ownership(of path: String) throws -> Set<String> { try owners(path) }
}

extension Vault {
    public func hideFromHosts(_ plan: HostVisibilityPlan, expectedSession: UUID?,
                              protected: Set<String> = [], authorizationProgress: (Int) -> Void = { _ in }) throws -> Batch {
        try lock {
            let (records, issues) = try recordsLocked()
            guard issues.isEmpty else { throw ShelfError(issues.joined(separator: "\n")) }
            let active = records.filter { $0.hostRecoveryCount > 0 }
            guard active.count <= 1, active.first?.id == expectedSession else {
                throw ShelfError("宿主隐藏记录已改变，请刷新插件库后重试")
            }
            let isNew = active.isEmpty
            var batch = active.first ?? Batch(id: UUID(), date: Date(), entries: [], hostSession: HostSession(roots: []))
            for root in plan.roots { try layout.validateHostFolder(root) }
            var session = batch.hostSession ?? HostSession(roots: [])
            session.roots = Set(session.roots + plan.roots).sorted()
            batch.hostSession = session
            let reserved = Set(batch.entries.filter { [.stored, .missing, .planned].contains($0.state) }.map(\.original))
            let files = plan.files.filter { !reserved.contains($0.path) && !HostVisibilityPlan.protects($0.path, protected) }
            let pendingUnits = Set((batch.hostSession?.extensions ?? []).filter(\.needsRestore).map(\.unit.id))
            let units = plan.extensions.filter { !pendingUnits.contains($0.id) && !HostVisibilityPlan.protects($0.path, protected) }
            guard !files.isEmpty || !units.isEmpty else { throw ShelfError("没有可继续隐藏的项目。若同名插件占用了原位，请在恢复前移开新副本。") }
            try Task.checkCancellation()
            try stageItems(files, in: &batch, create: isNew, finder: true, owners: { _ in [] }, authorizationProgress: authorizationProgress, progress: { _ in })
            for unit in units {
                if Task.isCancelled { break }
                // Capture the exact pre-existing election before making a system change.
                let index = session.extensions.count
                var change = HostExtensionRecord(unit: unit)
                do {
                    guard try registry.current(unit).election == unit.election, unit.election != .ignore else {
                        throw ShelfError("预览后 AUv3 启用设置已改变")
                    }
                } catch {
                    change.state = .unchanged
                    change.note = error.localizedDescription
                }
                session.extensions.append(change)
                batch.hostSession = session
                try save(batch)
                guard change.state == .pending else { continue }
                do {
                    try registry.set(unit, .ignore)
                    guard try registry.current(unit).election == .ignore else { throw ShelfError("系统未确认停用此 AUv3") }
                    change.state = .hidden
                } catch {
                    if let actual = try? registry.current(unit).election {
                        change.state = actual == .ignore ? .hidden : .unchanged
                    }
                    change.note = error.localizedDescription
                }
                session.extensions[index] = change
                batch.hostSession = session
                try save(batch)
            }
            return batch
        }
    }

    public func restoreHostVisibility(_ id: UUID, authorizationProgress: (Int) -> Void = { _ in }) throws -> Batch {
        try lock {
            var batch = try load(id)
            guard var session = batch.hostSession else { throw ShelfError("请选择宿主隐藏记录") }
            try finishItems(&batch, entries: Set(batch.entries.map(\.id)), trash: false, finder: true, authorizationProgress: authorizationProgress)
            for index in session.extensions.indices where session.extensions[index].needsRestore {
                if Task.isCancelled { break }
                var change = session.extensions[index]
                let unit = change.unit
                do {
                    let current = try registry.current(unit)
                    if current.election == .ignore {
                        try registry.set(unit, unit.election)
                        guard try registry.current(unit).election == unit.election else { throw ShelfError("系统未确认恢复此 AUv3") }
                    }
                    change.state = .restored
                    change.note = current.election == .ignore || current.election == unit.election ? "" : "保留了在系统中另行设置的启用状态"
                } catch { change.note = error.localizedDescription }
                session.extensions[index] = change
                batch.hostSession = session
                try save(batch)
            }
            return batch
        }
    }

    public func hostRegistrationNotices(in batch: Batch) -> [String] {
        var notices = (batch.hostSession?.extensions ?? []).filter { $0.state == .hidden && registry.stillEnumerated($0.unit) }
            .map { "Core Audio 仍列出此 AUv3，请在宿主中核对 · " + $0.unit.path }
        let units = Set(batch.entries.filter { $0.state == .stored && $0.original.lowercased().hasSuffix(".component") }.map(\.original))
        if !units.isEmpty, layout.libraries.map(\.path) == Layout().libraries.map(\.path) {
            do {
                let remaining = try units.intersection(HostExtensionRegistry.registeredAUFiles())
                notices += remaining.sorted().map { "Core Audio 缓存仍列出此插件，请在重开宿主后重新扫描 · " + $0 }
            } catch { notices.append("无法检查 Core Audio 缓存 · " + error.localizedDescription) }
        }
        return notices
    }
}
