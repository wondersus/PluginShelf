import Darwin
import Foundation

public struct Receipt: Identifiable, Hashable, Sendable {
    public let id: String
    public let version: String
    public let date: Date?
    public let base: String
    public let plugins: [String]
}

public enum Role: String, Codable, Sendable {
    case plugin = "插件", companion = "独立程序", support = "关联文件", preference = "用户偏好", emptyDirectory = "空目录"
}
public struct Candidate: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let role: Role
    public let receipt: String?
    let identity: Identity
    public init(_ path: String, role: Role = .plugin, receipt: String? = nil) throws {
        self.init(path, role: role, receipt: receipt, identity: try Identity.read(path))
    }
    fileprivate init(_ path: String, role: Role, receipt: String?, identity: Identity) {
        self.path = path; self.role = role; self.receipt = receipt
        self.identity = identity
    }
}

extension Inventory {
    package func candidate(at path: String) throws -> Candidate {
        guard let identity = identities[path] else { return try Candidate(path) }
        return Candidate(path, role: .plugin, receipt: nil, identity: identity)
    }
}

public struct PackageDetails: Sendable {
    public var candidates: [Candidate] = []
    public var retained: [String] = []
    public var files: [String] = []
    public init() {}
}

public struct Receipts: Sendable {
    private let run: @Sendable ([String]) throws -> Data
    private let listing: ReceiptListing?

    public init() {
        self.init(receiptDirectory: URL(fileURLWithPath: "/private/var/db/receipts"), query: { try Self.command($0) })
    }

    init(receiptDirectory: URL? = nil, query: @escaping @Sendable ([String]) throws -> Data) {
        run = query
        listing = receiptDirectory.map(ReceiptListing.init)
    }
    private static func command(_ arguments: [String]) throws -> Data {
        let process = Process(), pipe = Pipe()
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/pkgutil")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ended.wait()
        guard process.terminationStatus == 0 else { throw ShelfError("pkgutil 查询失败：" + arguments.joined(separator: " ")) }
        return data
    }
    private func dictionary(_ args: [String]) throws -> [String: Any] {
        guard let info = try PropertyListSerialization.propertyList(from: run(args), format: nil) as? [String: Any] else {
            throw ShelfError("收据格式无法识别")
        }
        return info
    }
    func owners(_ path: String) throws -> Set<String> {
        let info = try dictionary(["--file-info-plist", path])
        guard let records = info["path-info"] as? [[String: Any]], info["path"] as? String == path,
              records.allSatisfy({ $0["pkgid"] is String }) else { throw ShelfError("无法核实归属：" + path) }
        return Set(records.compactMap { $0["pkgid"] as? String })
    }
    static func paths(_ data: Data, base: String) throws -> [String] {
        guard let list = String(data: data, encoding: .utf8) else { throw ShelfError("无法解析收据路径") }
        return try payloadPaths(list, base: base) { $0 }
    }

    private static func payloadPaths<T>(_ list: String, base: String, map: (String) -> T?) throws -> [T] {
        guard base.hasPrefix("/") else { throw ShelfError("无法解析收据路径") }
        guard !base.split(separator: "/").contains("..") else { throw ShelfError("收据安装位置无效") }
        let root = "/" + base.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
        return try list.split(separator: "\n").compactMap { entry in
            let parts = entry.split(separator: "/")
            guard !entry.hasPrefix("/"), !parts.contains("..") else { throw ShelfError("收据包含异常相对路径") }
            let relative = parts.filter { $0 != "." }.joined(separator: "/")
            return map(relative.isEmpty ? root : (root == "/" ? "" : root) + "/" + relative)
        }
    }
    private func paths(for id: String, base: String) throws -> [String] {
        try Self.paths(run(["--files", id]), base: base)
    }
    public func discover(_ layout: Layout, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> ([Receipt], [String]) {
        guard let all = try PropertyListSerialization.propertyList(from: run(["--pkgs-plist"]), format: nil) as? [String] else {
            throw ShelfError("无法读取安装收据数据库")
        }
        let ids = all.filter { !$0.lowercased().hasPrefix("com.apple.") && !$0.hasPrefix("-") }.sorted()
        let libraries = layout.libraries.map(\.path)
        let previous = listing?.entries(for: libraries) ?? [:]
        var resolved = Array<ReceiptQueryResult?>(repeating: nil, count: ids.count)
        var missing: [Int] = []
        for (index, id) in ids.enumerated() {
            try Task.checkCancellation()
            let version = listing?.version(for: id)
            if let entry = previous[id], entry.version == version {
                resolved[index] = ReceiptQueryResult(receipt: entry.receipt, version: entry.version)
            } else {
                missing.append(index)
            }
        }
        var done = ids.count - missing.count
        progress(done, ids.count)
        try await withThrowingTaskGroup(of: (Int, ReceiptQueryResult).self) { group in
            var pending = missing.makeIterator()
            func enqueue() {
                guard let index = pending.next() else { return }
                let id = ids[index]
                group.addTask {
                    try Task.checkCancellation()
                    return (index, autoreleasepool { readReceipt(id, layout: layout) })
                }
            }
            // Limit concurrent system tools and large BOMs, including on Intel.
            for _ in 0..<4 { enqueue() }
            for try await (index, query) in group {
                try Task.checkCancellation()
                resolved[index] = query
                done += 1
                if done.isMultiple(of: 8) || done == ids.count { progress(done, ids.count) }
                enqueue()
            }
        }
        try Task.checkCancellation()
        var current: [String: ReceiptListing.Entry] = [:]
        var result: [Receipt] = [], warnings: [String] = []
        for (id, entry) in zip(ids, resolved) {
            guard let query = entry else { continue }
            if let receipt = query.receipt { result.append(receipt) }
            if let warning = query.warning { warnings.append(warning) }
            if let version = query.version { current[id] = .init(version: version, receipt: query.receipt) }
        }
        listing?.save(current, for: libraries)
        return (result, warnings)
    }

    private struct ReceiptQueryResult: Sendable {
        var receipt: Receipt?
        var version: ReceiptListing.Version?
        var warning: String?
    }

    private func readReceipt(_ id: String, layout: Layout) -> ReceiptQueryResult {
        let version = listing?.version(for: id)
        do {
            let receipt = try pluginReceipt(id, layout: layout)
            return ReceiptQueryResult(receipt: receipt, version: listing?.version(for: id) == version ? version : nil)
        } catch {
            return ReceiptQueryResult(warning: id + " · " + error.localizedDescription)
        }
    }

    private func pluginReceipt(_ id: String, layout: Layout) throws -> Receipt? {
        let meta = try dictionary(["--pkg-info-plist", id])
        guard let location = meta["install-location"] as? String, meta["volume"] as? String == "/" else { return nil }
        let base = location.hasPrefix("/") ? location : "/" + location
        let raw = try run(["--files", id])
        // Discard non-audio receipts before decomposing every payload path.
        let foldedBase = base.lowercased()
        guard let body = String(data: raw, encoding: .utf8) else { return nil }
        let folded = body.lowercased()
        guard pluginSuffixes.contains(where: { foldedBase.contains($0) || folded.range(of: $0, options: .literal) != nil })
        else { return nil }
        let libraries = layout.libraries.map { $0.path == "/" ? "/" : $0.path + "/" }
        let roots = Set(try Self.payloadPaths(body, base: base) { path in
            guard libraries.contains(where: path.hasPrefix) else { return nil as String? }
            return bundleRoot(path, layout: layout, allowApps: false)
        })
        guard !roots.isEmpty else { return nil }
        return Receipt(id: id, version: meta["pkg-version"] as? String ?? "—",
                       date: (meta["install-time"] as? Double).map(Date.init(timeIntervalSince1970:)),
                       base: base, plugins: roots.sorted())
    }
    static func validPreferenceID(_ id: String) -> Bool {
        !id.lowercased().hasPrefix("com.apple.") && id.contains(".") && !id.hasPrefix(".") &&
        id.range(of: "^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)+$", options: .regularExpression) != nil
    }
    private static let foreignBundleExtensions = Set(
        ["app", "framework", "bundle", "appex", "plugin", "kext"] + Format.allCases.map(\.suffix)
    )
    static func insideForeignBundle(_ path: String) -> Bool {
        func isBundle(_ name: String) -> Bool {
            foreignBundleExtensions.contains((name as NSString).pathExtension.lowercased())
        }

        // Inspect only dotted ancestors. Split on POSIX bytes so a combining mark cannot mask a slash.
        let bytes = path.utf8, slash = UInt8(ascii: "/")
        guard bytes.first == slash, bytes.last != slash, let leaf = bytes.lastIndex(of: slash) else {
            return URL(fileURLWithPath: path).deletingLastPathComponent().pathComponents.contains(where: isBundle)
        }
        var ancestors = bytes[..<leaf]
        while let dot = ancestors.lastIndex(of: UInt8(ascii: ".")),
              let parent = ancestors[..<dot].lastIndex(of: slash) {
            let end = ancestors[dot...].firstIndex(of: slash) ?? ancestors.endIndex
            let name = ancestors[ancestors.index(after: parent)..<end]
            if isBundle(String(decoding: name, as: UTF8.self)) { return true }
            ancestors = ancestors[..<parent]
        }
        return false
    }
    public func details(_ receipt: Receipt, layout: Layout) throws -> PackageDetails {
        var result = PackageDetails(), seen = Set<String>()
        let list = try paths(for: receipt.id, base: receipt.base)
        result.files = list
        for path in list {
            try Task.checkCancellation()
            let root = bundleRoot(path, layout: layout, allowApps: true)
            let key = root ?? path
            guard seen.insert(key).inserted else { continue }
            do {
                try plainAncestors(URL(fileURLWithPath: key))
                let node = try Identity.read(key)
                let role: Role
                if layout.format(at: key) != nil { role = .plugin }
                else if layout.standalone(key) { role = .companion }
                else if node.isDirectory && layout.supportFile(key) && !Self.insideForeignBundle(key) &&
                        URL(fileURLWithPath: key).pathExtension.isEmpty &&
                        (try? FileManager.default.contentsOfDirectory(atPath: key).isEmpty) == true { role = .emptyDirectory }
                else if node.isFile && layout.supportFile(key) && !Self.insideForeignBundle(key) { role = .support }
                else { result.retained.append("保留目录或范围外项目  " + key); continue }
                result.candidates.append(Candidate(key, role: role, receipt: receipt.id, identity: node))
            } catch { result.retained.append("缺失或不可访问  " + key) }
        }
        let rootPaths = Set(receipt.plugins)
        let checkPreferenceOwners = try rootPaths.contains { path in
            try Task.checkCancellation()
            return needsPreferenceOwnershipScan(path, layout: layout, excluding: seen)
        }
        if checkPreferenceOwners {
            var identifiers = Set<String>(), otherIdentifiers = Set<String>()
            let warnings = try visitPluginIdentifiers(layout) { path, identifier in
                if rootPaths.contains(path) { identifiers.insert(identifier) }
                else { otherIdentifiers.insert(identifier) }
            }
            for id in identifiers.sorted() {
                guard let file = preferenceFile(for: id, layout: layout, excluding: seen),
                      let node = try? Identity.read(file.path), node.isFile else { continue }
                if otherIdentifiers.contains(id) {
                    result.retained.append("其他在装插件使用此偏好标识  " + file.path)
                } else if !warnings.isEmpty {
                    result.retained.append("无法核对所有插件是否共用此偏好标识  " + file.path)
                } else {
                    result.candidates.append(Candidate(file.path, role: .preference, receipt: receipt.id, identity: node))
                }
            }
        }
        result.candidates.sort { $0.path < $1.path }
        return result
    }

    private func preferenceFile(for id: String, layout: Layout, excluding seen: Set<String>) -> URL? {
        guard Self.validPreferenceID(id) else { return nil }
        let file = layout.libraries[0].appendingPathComponent("Preferences/" + id + ".plist", isDirectory: false)
        return seen.contains(file.path) ? nil : file
    }

    private func needsPreferenceOwnershipScan(_ path: String, layout: Layout, excluding seen: Set<String>) -> Bool {
        guard layout.format(at: path) != nil else { return false }
        do {
            guard try Identity.read(path).isDirectory else { return false }
            let bundle = URL(fileURLWithPath: path, isDirectory: true)
            // The same no-follow read as scan() also rejects linked metadata folders.
            guard let info = plist(bundle.appendingPathComponent("Contents/Info.plist", isDirectory: false)) else {
                return true
            }
            guard let id = info["CFBundleIdentifier"] as? String,
                  let file = preferenceFile(for: id, layout: layout, excluding: seen) else { return false }
            return try Identity.read(file.path).isFile
        } catch let error as POSIXError where error.code == .ENOENT || error.code == .ENOTDIR {
            return false
        } catch {
            return true
        }
    }
}

private let pluginSuffixes = Format.allCases.map { "." + $0.suffix }

// Return the outermost unit, including receipts that only mention a bundle's children.
private func bundleRoot(_ path: String, layout: Layout, allowApps: Bool) -> String? {
    let components = path.split(separator: "/")
    guard let end = components.indices.first(where: { idx in
        let component = components[idx].lowercased()
        return pluginSuffixes.contains(where: component.hasSuffix) || (allowApps && component.hasSuffix(".app"))
    }) else { return nil }
    let candidate = "/" + components[...end].joined(separator: "/")
    return layout.format(at: candidate) != nil || (allowApps && layout.standalone(candidate)) ? candidate : nil
}

/// This cache is for the list and install dates. Details, ownership and removal still query pkgutil.
private final class ReceiptListing: @unchecked Sendable {
    struct Entry: Sendable {
        let version: Version
        let receipt: Receipt?
    }

    struct Version: Equatable, Sendable {
        let info: FileVersion
        let bom: FileVersion
    }

    struct FileVersion: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }
    }

    private let directory: String
    private let lock = NSLock()
    private var libraries: [String] = []
    private var entries: [String: Entry] = [:]

    init(_ directory: URL) { self.directory = directory.path }

    func version(for id: String) -> Version? {
        guard !id.isEmpty, id.utf8.count <= 249,
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                                  (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }),
              let info = FileVersion(directory + "/" + id + ".plist"),
              let bom = FileVersion(directory + "/" + id + ".bom") else { return nil }
        return Version(info: info, bom: bom)
    }

    func entries(for libraries: [String]) -> [String: Entry] {
        lock.withLock { self.libraries == libraries ? entries : [:] }
    }

    func save(_ entries: [String: Entry], for libraries: [String]) {
        lock.withLock {
            self.libraries = libraries
            self.entries = entries
        }
    }
}

extension Candidate {
    func accepts(_ owners: Set<String>) -> Bool {
        guard let receipt else { return true }
        return owners == [receipt] || (role == .preference && owners.isEmpty)
    }
}
