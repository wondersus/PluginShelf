import Foundation

public struct HostVisibilityPlan: Identifiable, Sendable {
    public let id = UUID()
    public let roots: [String]
    public internal(set) var files: [Candidate] = []
    public internal(set) var extensions: [HostAudioExtension] = []
    public internal(set) var notices: [String] = []
    public var count: Int { files.count + extensions.count }

    static func protects(_ path: String, _ protected: Set<String>) -> Bool {
        protected.contains { $0 == "/" || path == $0 || below(path, $0) || below($0, path) }
    }
}

public struct HostSession: Codable, Sendable {
    var roots: [String]
    public internal(set) var extensions: [HostExtensionRecord] = []
}

extension Batch {
    public var hostRecoveryCount: Int {
        guard let hostSession else { return 0 }
        return entries.filter { [.stored, .planned, .missing].contains($0.state) }.count
            + hostSession.extensions.filter(\.needsRestore).count
    }
}

extension Layout {
    var standardHostRoots: [String] {
        libraries.flatMap { library in Format.allCases.map { library.appendingPathComponent($0.directory).path } }
    }

    public func validateHostFolder(_ path: String) throws {
        guard path.hasPrefix("/"), !path.hasSuffix("/"), !path.contains("//"), !path.contains("\0"),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              path != store.path, !below(path, store.path), !below(store.path, path),
              path != "/System", !below(path, "/System"), !Receipts.insideForeignBundle(path + "/child") else {
            throw ShelfError("请选择宿主扫描插件的文件夹：" + path)
        }
    }

    func hostPlugin(_ path: String, roots: [String]) -> Bool {
        guard let ext = Format.allCases.first(where: { path.lowercased().hasSuffix("." + $0.suffix) }),
              !Receipts.insideForeignBundle(path), path != store.path, !below(path, store.path) else { return false }
        return libraries.contains { below(path, $0.appendingPathComponent(ext.directory).path) }
            || roots.contains { below(path, $0) }
    }
}

extension Vault {
    public func hostPreview(customRoots: [String], protected: Set<String>) throws -> HostVisibilityPlan {
        var extra = Set(customRoots)
        if layout.libraries[1].path == "/Library", let paths = ProcessInfo.processInfo.environment["CLAP_PATH"] {
            extra.formUnion(paths.split(separator: ":").map(String.init))
        }
        var roots: [String] = [], notices: [String] = []
        var standard = Set(layout.standardHostRoots), protections = protected
        // A standard location may redirect to another volume or pass through a linked ancestor.
        for path in layout.standardHostRoots {
            guard let physical = realpath(path, nil) else { continue }
            let target = String(cString: physical)
            free(physical)
            guard target != path else { continue }
            standard.remove(path)
            do {
                try layout.validateHostFolder(target)
                extra.insert(target)
                for rule in protected {
                    if path == rule || rule == "/" || below(path, rule) { protections.insert(target) }
                    else if below(rule, path) { protections.insert(target + rule.dropFirst(path.count)) }
                }
            } catch { notices.append("标准目录链接需要核对 · " + path + " → " + target) }
        }
        for path in extra.sorted() {
            do { try layout.validateHostFolder(path); roots.append(path) }
            catch { notices.append(error.localizedDescription) }
        }
        let (records, issues) = try readHistory()
        let reserved = Set(records.filter { $0.hostRecoveryCount > 0 }.flatMap(\.entries)
            .filter { [.stored, .missing, .planned].contains($0.state) }.map(\.original))
        var plan = HostVisibilityPlan(roots: roots, notices: notices + issues)
        let fm = FileManager.default
        var seen = Set<String>()
        for root in standard.union(roots).sorted() {
            try Task.checkCancellation()
            let url = URL(fileURLWithPath: root)
            do {
                try plainAncestors(url)
                guard try Identity.read(root).isDirectory else { throw ShelfError("请选择实际目录，或添加符号链接指向的文件夹") }
            } catch let e as POSIXError where e.code == .ENOENT && !extra.contains(root) { continue }
            catch { plan.notices.append(root + " · " + error.localizedDescription); continue }
            guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles],
                errorHandler: { url, error in plan.notices.append(url.path + " · " + error.localizedDescription); return true })
            else { plan.notices.append("无法读取 " + root); continue }
            for case let file as URL in walk {
                try Task.checkCancellation()
                let path = file.path
                do {
                    if layout.hostPlugin(path, roots: roots) {
                        walk.skipDescendants()
                        guard seen.insert(path).inserted else { continue }
                        let candidate = try Candidate(path)
                        if reserved.contains(path) { plan.notices.append("原位已有新副本，请在恢复前移开 · " + path) }
                        else if HostVisibilityPlan.protects(path, protections) { plan.notices.append("受保护 · " + path) }
                        else if candidate.identity.isDirectory || candidate.identity.isFile || candidate.identity.isLink {
                            plan.files.append(candidate)
                        } else { plan.notices.append("文件类型无法暂存 · " + path) }
                    } else if Receipts.insideForeignBundle(path + "/child") {
                        walk.skipDescendants()
                    } else if try Identity.read(path).isLink {
                        walk.skipDescendants()
                        if (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                            || (try? Identity.read(file.resolvingSymlinksInPath().path).isDirectory) == true {
                            plan.notices.append("目录链接，请添加宿主实际扫描的目标 · " + path)
                        }
                    }
                } catch { plan.notices.append(path + " · " + error.localizedDescription) }
            }
        }
        do {
            let listed = try registry.list()
            plan.notices += listed.notices
            for unit in listed.units where unit.election != .ignore {
                if HostVisibilityPlan.protects(unit.path, protected) { plan.notices.append("受保护 · " + unit.path) }
                else { plan.extensions.append(unit) }
            }
        } catch { plan.notices.append("无法核对 AUv3 应用扩展 · " + error.localizedDescription) }
        plan.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        plan.notices = Set(plan.notices).sorted()
        return plan
    }
}
