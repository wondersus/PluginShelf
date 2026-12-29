import Foundation
import Darwin
import os

public struct ShelfError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum Format: String, CaseIterable, Codable, Sendable {
    case au = "AU", vst2 = "VST2", vst3 = "VST3", aax = "AAX", clap = "CLAP", rtas = "RTAS"
    public var suffix: String {
        switch self {
        case .au: return "component"
        case .aax: return "aaxplugin"
        case .rtas: return "dpm"
        default: return self == .vst2 ? "vst" : rawValue.lowercased()
        }
    }
    var directory: String {
        switch self {
        case .au: return "Audio/Plug-Ins/Components"
        case .vst2: return "Audio/Plug-Ins/VST"
        case .vst3: return "Audio/Plug-Ins/VST3"
        case .clap: return "Audio/Plug-Ins/CLAP"
        case .aax: return "Application Support/Avid/Audio/Plug-Ins"
        case .rtas: return "Application Support/Digidesign/Plug-Ins"
        }
    }
}

public struct Identity: Codable, Equatable, Sendable {
    let device: Int32
    let mode: UInt16
    let inode: UInt64
    let seconds: Int
    let nanos: Int
    static func read(_ path: String) throws -> Self {
        Self(try status(at: path))
    }
    static func status(at path: String) throws -> stat {
        var metadata = stat()
        guard lstat(path, &metadata) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return metadata
    }
    init(_ metadata: stat) {
        device = metadata.st_dev
        inode = metadata.st_ino
        seconds = metadata.st_mtimespec.tv_sec
        nanos = metadata.st_mtimespec.tv_nsec
        mode = metadata.st_mode
    }
    var isLink: Bool { mode & S_IFMT == S_IFLNK }
    var isDirectory: Bool { mode & S_IFMT == S_IFDIR }
    var isFile: Bool { mode & S_IFMT == S_IFREG }
    func sameObject(_ other: Self) -> Bool { device == other.device && inode == other.inode }
}

public struct Plugin: Identifiable, Codable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let format: Format
    public let scope: String
    public let version: String
    public let bundleID: String
    public let modified: Date
    public let link: Bool
    public var metadata: CatalogMetadata?

    package func precedesByName(_ other: Plugin) -> Bool {
        let order = name.localizedStandardCompare(other.name)
        return order == .orderedSame ? path < other.path : order == .orderedAscending
    }
}

public struct Layout: Sendable {
    public static let independentStoreName = "PluginShelf Independent"

    public let libraries: [URL]
    public let applications: URL
    public let store: URL
    let standardHostRoots: [String]
    private let formatDirectories: [FormatDirectory]
    private let supportPrefixes: [String]
    private let managedStores: Set<String>

    public init(user: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
                system: URL = URL(fileURLWithPath: "/Library"),
                applications: URL = URL(fileURLWithPath: "/Applications"), store: URL? = nil) {
        self.libraries = [user, system]
        self.applications = applications
        let support = user.appendingPathComponent("Application Support")
        let originalStore = support.appendingPathComponent("PluginShelf")
        self.store = store ?? originalStore
        managedStores = Set([self.store.path, originalStore.path, support.appendingPathComponent("InstallerShelf").path,
                             support.appendingPathComponent(Self.independentStoreName).path].map { $0.lowercased() })
        let directories = libraries.map { library in
            Format.allCases.map { library.appendingPathComponent($0.directory).path }
        }
        standardHostRoots = directories.flatMap { $0 }
        formatDirectories = Format.allCases.enumerated().map { index, format in
            FormatDirectory(format: format, suffix: "." + format.suffix, prefixes: directories.map { $0[index] + "/" })
        }
        supportPrefixes = libraries.flatMap { library in
            ["Audio/Presets", "Audio/Impulse Responses", "Audio/Sounds", "Application Support", "Preferences", "Documentation"]
                .map { library.appendingPathComponent($0).path + "/" }
        }
    }
    public func root(_ format: Format, user: Bool) -> URL {
        libraries[user ? 0 : 1].appendingPathComponent(format.directory)
    }
    public func format(at path: String) -> Format? {
        guard let directory = pluginDirectory(for: path), directory.prefixes.contains(where: path.hasPrefix)
        else { return nil }
        return directory.format
    }
    func matchesPluginPath(_ path: String, extraRoots: [String]) -> Bool {
        guard let directory = pluginDirectory(for: path) else { return false }
        return directory.prefixes.contains(where: path.hasPrefix) || extraRoots.contains { below(path, $0) }
    }
    func supportFile(_ path: String) -> Bool {
        let parentPrefix = path + "/"
        guard !standardHostRoots.contains(where: { $0 == path || $0.hasPrefix(parentPrefix) }) else { return false }
        return supportPrefixes.contains(where: path.hasPrefix) && !containsManagedData(path)
    }
    func containsManagedData(_ path: String) -> Bool {
        let key = path.lowercased()
        return managedStores.contains { key == $0 || below(key, $0) }
    }
    func overlapsManagedData(_ path: String) -> Bool {
        let key = path.lowercased()
        return managedStores.contains { key == $0 || below(key, $0) || below($0, key) }
    }
    func standalone(_ path: String) -> Bool {
        below(path, applications.path) && path.lowercased().hasSuffix(".app")
    }

    private struct FormatDirectory: Sendable {
        let format: Format
        let suffix: String
        let prefixes: [String]
    }

    private func pluginDirectory(for path: String) -> FormatDirectory? {
        let name = path.lowercased()
        return formatDirectories.first { name.hasSuffix($0.suffix) }
    }
}

func below(_ path: String, _ directory: String) -> Bool { path.hasPrefix(directory + "/") }

func plainAncestors(_ url: URL) throws {
    // Check every ancestor on disk on every call. Only the path splitting is lexical.
    var parent = url.deletingLastPathComponent().path
    while !parent.isEmpty && parent != "/" {
        if let node = try? Identity.read(parent), node.isLink {
            throw ShelfError("上级目录是符号链接：" + parent)
        }
        guard let slash = parent.utf8.lastIndex(of: UInt8(ascii: "/")) else { break }
        parent = String(decoding: parent.utf8[..<slash], as: UTF8.self)
    }
}

public struct Inventory: Sendable {
    public var plugins: [Plugin] = []
    public var warnings: [String] = []
    // Only the live scan owns file identities. Saved snapshots are portable and retain their original schema.
    fileprivate(set) var identities: [String: Identity] = [:]
    public init() {}

    package func retainedSelection(_ ids: Set<String>, after previous: Inventory) -> Set<String> {
        ids.filter { id in
            guard let current = identities[id] else { return false }
            return previous.identities[id] == current
        }
    }
}

private struct PluginDirectory: Sendable {
    let url: URL
    let format: Format
    let scope: String

    static func roots(in layout: Layout) -> [Self] {
        [true, false].flatMap { user in
            Format.allCases.map { Self(url: layout.root($0, user: user), format: $0, scope: user ? "当前用户" : "全机") }
        }
    }
}

public func scan(_ layout: Layout) -> Inventory {
    let roots = PluginDirectory.roots(in: layout)
    // Read independent roots concurrently. Merge in traversal order, including errors and duplicate paths.
    let work = OSAllocatedUnfairLock(initialState: (next: 0, parts: Array(repeating: Inventory(), count: roots.count)))
    let workers = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
    DispatchQueue.concurrentPerform(iterations: workers) { _ in
        while let index = work.withLock({ state -> Int? in
            guard state.next < roots.count else { return nil }
            defer { state.next += 1 }
            return state.next
        }) {
            let part = scanDirectory(roots[index])
            work.withLock { $0.parts[index] = part }
        }
    }
    var result = work.withLock { state -> Inventory in
        var result = Inventory()
        let total = state.parts.reduce(0) { $0 + $1.plugins.count }
        for index in state.parts.indices {
            if result.plugins.isEmpty {
                result.plugins = state.parts[index].plugins
                result.identities = state.parts[index].identities
            } else if !state.parts[index].plugins.isEmpty {
                result.identities.reserveCapacity(total)
                result.identities.merge(state.parts[index].identities) { first, _ in first }
                result.plugins.reserveCapacity(total)
                result.plugins.append(contentsOf: state.parts[index].plugins)
            }
            result.warnings.append(contentsOf: state.parts[index].warnings)
            state.parts[index] = Inventory()
        }
        return result
    }
    result.plugins.sort { $0.precedesByName($1) }
    return result
}

private func scanDirectory(_ directory: PluginDirectory) -> Inventory {
    let rootDepth = directory.url.pathComponents.count
    var result = Inventory()
    result.warnings = visitPluginEntries(directory, checkCancellation: {}) { url, path, status in
        let node = Identity(status)
        result.identities[path] = node
        result.plugins.append(autoreleasepool {
            let info = node.isDirectory ? (plist(atPath: path + "/Contents/Info.plist") ?? [:]) : [:]
            let module = node.isDirectory && directory.format == .vst3 ? (vstModule(in: path) ?? [:]) : [:]
            let name = url.deletingPathExtension().lastPathComponent
            let created = creationDate(status.st_birthtimespec, fallback: url)
            let metadata = CatalogMetadata(name: name, format: directory.format, info: info, module: module,
                                           fileCreated: created,
                                           parentFolders: url.pathComponents.dropFirst(rootDepth).dropLast())
            return Plugin(path: path, name: name, format: directory.format, scope: directory.scope,
                          version: (info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]) as? String
                              ?? (module["Version"] as? String ?? "—"),
                          bundleID: info["CFBundleIdentifier"] as? String ?? "",
                          modified: Date(timeIntervalSince1970: Double(node.seconds) + Double(node.nanos) / 1e9),
                          link: node.isLink, metadata: metadata)
        })
    }
    return result
}

/// Preference ownership requires bundle identifiers and the same traversal boundaries as the library.
func visitPluginIdentifiers(_ layout: Layout, _ visit: (String, String) -> Void) throws -> [String] {
    var warnings: [String] = []
    for directory in PluginDirectory.roots(in: layout) {
        warnings += try visitPluginEntries(directory, checkCancellation: { try Task.checkCancellation() }) { _, path, status in
            guard status.st_mode & S_IFMT == S_IFDIR else { return }
            if let identifier = autoreleasepool(invoking: {
                plist(atPath: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
            }), !identifier.isEmpty {
                visit(path, identifier)
            }
        }
    }
    return warnings
}

private func visitPluginEntries(_ directory: PluginDirectory, checkCancellation: () throws -> Void,
                                _ visit: (URL, String, stat) -> Void) rethrows -> [String] {
    try checkCancellation()
    let root = directory.url
    let suffix = directory.format.suffix
    var warnings: [String] = []
    do {
        try plainAncestors(root)
        let identity = try Identity.read(root.path)
        guard identity.isDirectory else { throw ShelfError("目录不是普通文件夹：" + root.path) }
    } catch let e as POSIXError where e.code == .ENOENT { return [] }
    catch { return [root.path + " · " + error.localizedDescription] }
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles], errorHandler: { url, error in
            warnings.append(url.path + " · " + error.localizedDescription); return true
        }) else { return ["未能读取 " + root.path] }
    for case let url as URL in walker {
        try checkCancellation()
        let path = url.path
        let status: stat
        do { status = try Identity.status(at: path) }
        catch let error as POSIXError where error.code == .ENOENT { continue }
        catch { warnings.append(path + " · " + error.localizedDescription); continue }
        let type = status.st_mode & S_IFMT
        let ext = url.pathExtension.lowercased()
        guard ext == suffix else {
            if type == S_IFLNK || ["app", "bundle", "framework"].contains(ext) { walker.skipDescendants() }
            continue
        }
        walker.skipDescendants()
        guard type == S_IFDIR || type == S_IFREG || type == S_IFLNK else { continue }
        visit(url, path, status)
    }
    return warnings
}

private func creationDate(_ birth: timespec, fallback url: URL) -> Date? {
    // A volume can omit birth time. Preserve the URL query for that case.
    guard birth.tv_sec != 0 || birth.tv_nsec != 0 else {
        return try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
    }
    return Date(timeIntervalSinceReferenceDate: Double(birth.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate
                + Double(birth.tv_nsec) * 1e-9)
}

private func metadataFile(_ path: String) -> Data? {
    let limit = 4 * 1024 * 1024
    // The descriptor pins the inspected file and rejects links in the entire path in one open.
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
          info.st_size >= 0, info.st_size <= limit,
          let data = try? file.read(upToCount: Int(info.st_size) + 1), data.count <= limit else { return nil }
    return data
}

func plist(_ url: URL) -> [String: Any]? {
    plist(atPath: url.path)
}
private func plist(atPath path: String) -> [String: Any]? {
    guard let data = metadataFile(path) else { return nil }
    return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
}
func vstModule(_ url: URL) -> [String: Any]? {
    vstModule(in: url.path)
}
private func vstModule(in path: String) -> [String: Any]? {
    for suffix in ["Contents/Resources/moduleinfo.json", "Contents/moduleinfo.json"] {
        guard let data = metadataFile(path + "/" + suffix) else { continue }
        if let value = (try? JSONSerialization.jsonObject(with: data, options: .json5Allowed)) as? [String: Any] {
            return value
        }
    }
    return nil
}

public struct Snapshot: Codable, Sendable {
    public struct Change: Identifiable, Sendable {
        public enum Kind: Sendable {
            case added, removed, modified(from: String, to: String)
        }

        public let path: String
        public let kind: Kind
        public var id: String { path }

        fileprivate var summary: String {
            switch kind {
            case .added: return "＋ 新增  " + path
            case .removed: return "− 移除  " + path
            case .modified(let from, let to): return "≈ 变更  " + path + "  (" + from + " → " + to + ")"
            }
        }
    }

    public let date: Date
    public let plugins: [Plugin]
    public init(_ plugins: [Plugin]) { date = Date(); self.plugins = plugins }
    public func changes(from old: Snapshot) -> [String] {
        changeEntries(from: old).map(\.summary)
    }

    private static func unchanged(_ prior: Plugin, _ current: Plugin) -> Bool {
        prior.name == current.name && prior.format == current.format && prior.scope == current.scope &&
            prior.version == current.version && prior.bundleID == current.bundleID &&
            prior.modified == current.modified && prior.link == current.link
    }

    public func changeEntries(from old: Snapshot) -> [Change] {
        if plugins.count == old.plugins.count,
           plugins.elementsEqual(old.plugins, by: { $0.path == $1.path && Self.unchanged($0, $1) }) { return [] }
        // A negative index marks paths already compared, including newly added paths.
        let compared = -1
        var indices: [String: Int] = [:]
        indices.reserveCapacity(max(old.plugins.count, plugins.count))
        for index in old.plugins.indices { indices[old.plugins[index].path] = index }
        var changes: [Change] = []
        for current in plugins.reversed() {
            guard let index = indices.updateValue(compared, forKey: current.path) else {
                changes.append(Change(path: current.path, kind: .added))
                continue
            }
            guard index != compared else { continue }
            let prior = old.plugins[index]
            if !Self.unchanged(prior, current) {
                changes.append(Change(path: current.path, kind: .modified(from: prior.version, to: current.version)))
            }
        }
        for (path, index) in indices where index != compared {
            changes.append(Change(path: path, kind: .removed))
        }
        changes.sort { $0.path < $1.path }
        return changes
    }
}

public func installLocal(_ source: URL, layout: Layout) throws -> URL {
    let fm = FileManager.default
    guard let format = Format.allCases.first(where: { $0.suffix == source.pathExtension.lowercased() }),
          try Identity.read(source.path).isDirectory,
          let info = plist(source.appendingPathComponent("Contents/Info.plist")),
          let exe = info["CFBundleExecutable"] as? String, !exe.isEmpty, !exe.contains("/"),
          fm.isExecutableFile(atPath: source.appendingPathComponent("Contents/MacOS").appendingPathComponent(exe).path)
    else { throw ShelfError("请选择带有 Info.plist 和可执行文件的独立插件包") }
    let root = layout.root(format, user: true)
    let dest = root.appendingPathComponent(source.lastPathComponent)
    try plainAncestors(dest)
    let canonical = source.resolvingSymlinksInPath().standardizedFileURL.path
    guard !below(root.path, canonical), root.path != canonical else { throw ShelfError("来源目录包含安装目标") }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let temp = root.appendingPathComponent(".pluginshelf-" + UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    try fm.copyItem(at: source, to: temp)
    guard renamex_np(temp.path, dest.path, UInt32(RENAME_EXCL)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return dest
}
