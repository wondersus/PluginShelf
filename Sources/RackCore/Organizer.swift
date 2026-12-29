import Foundation

public enum OrganizationRule: String, CaseIterable, Identifiable, Sendable {
    case vendor = "厂商", kind = "类型", vendorAndKind = "厂商和类型"
    public var id: Self { self }
}

public struct OrganizationMove: Identifiable, Sendable {
    public var id: String { original }
    public let original: String
    public let destination: String
    let identity: Identity
}

public struct OrganizationPlan: Identifiable, Sendable {
    public let id = UUID()
    public var moves: [OrganizationMove] = []
    public var skipped: [String] = []
}

public struct Organizer: Sendable {
    let layout: Layout
    private let inventory: Inventory?
    public init(_ layout: Layout, inventory: Inventory? = nil) {
        self.layout = layout
        self.inventory = inventory
    }

    public func plan(_ items: [CatalogItem], rule: OrganizationRule, protected: Set<String> = [],
                     owners: (String) throws -> Set<String> = { try Receipts().ownership(of: $0) }) throws -> OrganizationPlan {
        var plan = OrganizationPlan()
        var directories: [String: SiblingIndex] = [:]
        func hasCompanion(in directory: String, filename: String, stem: String, firstWord: Substring) throws -> Bool {
            let snapshot: SiblingIndex
            if let indexed = directories[directory] {
                snapshot = indexed
            } else {
                snapshot = try SiblingIndex(FileManager.default.contentsOfDirectory(atPath: directory))
                directories[directory] = snapshot
            }
            return snapshot.hasCompanion(filename: filename, stem: stem, firstWord: firstWord)
        }
        for item in items {
            try Task.checkCancellation()
            let url = URL(fileURLWithPath: item.id)
            do {
                guard let format = layout.format(at: item.id) else { throw ShelfError("格式不在标准目录中") }
                let root = layout.root(format, user: true)
                let sections: [String]
                switch rule {
                case .vendor:
                    guard item.vendor != "未识别" else { throw ShelfError("请先确认厂商") }
                    sections = [item.vendor]
                case .kind:
                    guard item.kind != .unknown else { throw ShelfError("请先确认类型") }
                    sections = [item.kind.rawValue]
                case .vendorAndKind:
                    guard item.vendor != "未识别", item.kind != .unknown else { throw ShelfError("请先确认厂商和类型") }
                    sections = [item.vendor, item.kind.rawValue]
                }
                let destination = sections.reduce(root.appendingPathComponent("PluginShelf")) { folder, section in
                    folder.appendingPathComponent(Self.folderName(section))
                }.appendingPathComponent(url.lastPathComponent)

                if protected.contains(where: { $0 == "/" || $0 == item.id || below(item.id, $0) || below($0, item.id) ||
                    $0 == destination.path || below(destination.path, $0) || below($0, destination.path) }) {
                    throw ShelfError("路径受保护")
                }
                let identity = try Self.check(layout, from: url, to: destination, owners: owners, hasCompanion: hasCompanion)
                if let scanned = inventory?.identities[item.id], scanned != identity { throw ShelfError("项目已变化，请刷新") }
                plan.moves.append(OrganizationMove(original: item.id, destination: destination.path, identity: identity))
            } catch is CancellationError { throw CancellationError() }
            catch { plan.skipped.append(item.id + " · " + error.localizedDescription) }
        }
        let counts = Dictionary(grouping: plan.moves, by: { folded($0.destination) })
        plan.moves = plan.moves.filter { move in
            if counts[folded(move.destination), default: []].count == 1 { return true }
            plan.skipped.append(move.original + " · 多个项目将占用同一目标路径")
            return false
        }
        return plan
    }

    static func validatePaths(_ layout: Layout, from source: URL, to destination: URL) throws {
        guard let format = layout.format(at: source.path), [.vst2, .vst3, .clap].contains(format),
              source.deletingLastPathComponent().path == layout.root(format, user: true).path,
              destination.lastPathComponent == source.lastPathComponent else {
            throw ShelfError("仅支持整理当前用户的 VST2、VST3、CLAP 顶层插件包")
        }
        let base = layout.root(format, user: true).appendingPathComponent("PluginShelf").path
        guard below(destination.path, base), !destination.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !destination.path.contains("//"), !destination.path.contains("\0"),
              (2...3).contains(destination.path.dropFirst(base.count).split(separator: "/").count) else { throw ShelfError("整理目标超出允许的目录") }
    }

    static func check(_ layout: Layout, from source: URL, to destination: URL,
                      owners: (String) throws -> Set<String>) throws -> Identity {
        try check(layout, from: source, to: destination, owners: owners) { directory, filename, stem, firstWord in
            // Always read the live directory again when applying a previously generated plan.
            try FileManager.default.contentsOfDirectory(atPath: directory).contains { name in
                guard name != filename else { return false }
                let entry = Sibling(name)
                return entry.stem == stem || (entry.isCompanion &&
                    (entry.stem.hasPrefix(firstWord) || stem.hasPrefix(entry.stem)))
            }
        }
    }

    private static func check(_ layout: Layout, from source: URL, to destination: URL,
                              owners: (String) throws -> Set<String>,
                              hasCompanion: (String, String, String, Substring) throws -> Bool) throws -> Identity {
        try validatePaths(layout, from: source, to: destination)
        try plainAncestors(source); try plainAncestors(destination)
        let node = try Identity.read(source.path)
        guard node.isDirectory else { throw ShelfError("只移动独立目录式插件包") }
        let fm = FileManager.default
        let info = plist(source.appendingPathComponent("Contents/Info.plist")) ?? [:]
        guard let executable = info["CFBundleExecutable"] as? String,
              !executable.isEmpty, !executable.contains("/"), executable != ".", executable != ".." else {
            throw ShelfError("缺少插件包入口记录")
        }
        let executableURL = source.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
        try plainAncestors(executableURL)
        guard try Identity.read(executableURL.path).isFile, fm.isExecutableFile(atPath: executableURL.path) else {
            throw ShelfError("插件包入口无效")
        }
        let name = folded(source.deletingPathExtension().lastPathComponent)
        let bundleVendor = (info["CFBundleIdentifier"] as? String).flatMap(VendorCatalog.name(forBundleIdentifier:))
        let module = source.pathExtension.lowercased() == Format.vst3.suffix ? (vstModule(source) ?? [:]) : [:]
        let declaredVendor = CatalogMetadata.organizerVendor(info: info, module: module)
        let fixedVendors: Set<String> = ["Acustica Audio", "Waves"]
        guard fixedVendors.isDisjoint(with: [declaredVendor, bundleVendor].compactMap { $0 }), !name.contains("waveshell") else {
            throw ShelfError("厂商管理的组件或共享插件壳保留原位")
        }
        let firstWord = name.split(whereSeparator: { $0.isWhitespace || $0 == "_" || $0 == "-" }).first ?? name[...]
        guard try !hasCompanion(source.deletingLastPathComponent().path, source.lastPathComponent, name, firstWord)
        else { throw ShelfError("存在疑似配套文件，保留原位") }
        guard try owners(source.path).isEmpty, try owners(executableURL.path).isEmpty else {
            throw ShelfError("安装器登记过此插件，移动会导致收据路径过期")
        }
        do {
            _ = try Identity.read(destination.path)
            throw ShelfError("目标路径已存在")
        } catch let error as POSIXError where error.code == .ENOENT { }
        return node
    }

    private struct Sibling {
        static let companionExtensions: Set<String> = [
            "n2v", "n2p", "xml", "n2s", "n2p2", "license", "dat", "bin", "assets", "resources", "data"
        ]
        let stem: String
        let isCompanion: Bool

        init(_ name: String) {
            let filename = name as NSString
            stem = folded(filename.deletingPathExtension)
            isCompanion = Self.companionExtensions.contains(filename.pathExtension.lowercased())
        }
    }

    private struct SiblingIndex {
        private var filenamesByStem: [String: Set<String>] = [:]
        private var companionStems: Set<Substring> = []
        private var companionPrefixes: Set<Substring> = []

        init(_ filenames: [String]) {
            filenamesByStem.reserveCapacity(filenames.count)
            for filename in filenames {
                let entry = Sibling(filename)
                filenamesByStem[entry.stem, default: []].insert(filename)
                guard entry.isCompanion else { continue }
                companionStems.insert(entry.stem[...])
                companionPrefixes.insert(entry.stem[...])
                for end in entry.stem.indices { companionPrefixes.insert(entry.stem[..<end]) }
            }
        }

        func hasCompanion(filename: String, stem: String, firstWord: Substring) -> Bool {
            if let names = filenamesByStem[stem], names.count > 1 || !names.contains(filename) { return true }
            // Supported plugin suffixes cannot also identify companion files, so the prefix index excludes self.
            return companionPrefixes.contains(firstWord) || companionStems.contains(stem[...]) ||
                stem.indices.contains { companionStems.contains(stem[..<$0]) }
        }
    }

    private static func folderName(_ value: String) -> String {
        let safe = value.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return safe.isEmpty ? "其他" : String(safe.prefix(60))
    }
}
