import Darwin
import Foundation

/// Single background reader. Classifications are informational and never feed the archive journal.
public actor AudioPluginInspector {
    public init() {}

    public struct Batch: Sendable {
        fileprivate var listings: [Data: String] = [:]
        public init() {}
    }

    public func inspect(_ item: InstallerItem, at url: URL, includingDiskImage: Bool = false) -> AudioPluginInspection {
        var batch = Batch()
        return inspect(item, at: url, includingDiskImage: includingDiskImage, batch: &batch)
    }

    public func inspect(_ item: InstallerItem, at url: URL, includingDiskImage: Bool,
                        batch: inout Batch) -> AudioPluginInspection {
        let changed = AudioPluginInspection(verdict: .unknown, formats: [], evidence: ["项目已变化或移走，请刷新后检查。"])
        func matchesRevision(_ lhs: DiskInfo, _ rhs: DiskInfo) -> Bool {
            // Attaching an image read-only can still update its metadata change time.
            item.isDiskImage ? lhs == rhs : lhs.matchesIncludingChangeTime(rhs)
        }
        guard url.lastPathComponent == item.name, let parent = try? DiskDirectory(url.deletingLastPathComponent()),
              let before = try? parent.info(item.name), matchesRevision(before, item.disk) else { return changed }
        guard item.canInspectAudio else { return .unsupported }
        if item.isDiskImage && !includingDiskImage { return .initial(for: item) }

        let scan = AudioContentScan(includingDiskImages: includingDiskImage, batch: batch)
        defer { batch = scan.batch }
        if item.isDiskImage {
            scan.inspectImage(at: url)
        } else if item.kind == .other {
            scan.evidence.unresolved("此文件没有可检查的安装清单。")
        } else {
            scan.inspectEntry(item.name, info: item.disk, in: parent, at: url, parts: [item.name], depth: 0)
        }
        guard let after = try? parent.info(item.name), matchesRevision(after, before) else { return changed }
        var result = scan.evidence.result(for: item.name)
        result.hasEmbeddedDiskImage = scan.hasEmbeddedDiskImage
        result.isComplete = scan.isComplete
        return result
    }
}

private final class AudioContentScan {
    var evidence = AudioEvidence()
    var batch: AudioPluginInspector.Batch
    private let deadline: ContinuousClock.Instant
    private var entriesLeft = 12_000
    private var containersLeft = 12
    private var membersLeft = 12
    private let plistLimit = PackageArchiveMetadata.plistLimit
    private let includingDiskImages: Bool
    private var embeddedBytesLeft: Int
    private var mountsLeft = 2
    private(set) var hasEmbeddedDiskImage = false
    var isComplete: Bool { inTime && evidence.incomplete == nil }

    init(includingDiskImages: Bool, batch: AudioPluginInspector.Batch) {
        self.includingDiskImages = includingDiskImages
        self.batch = batch
        deadline = .now + .seconds(includingDiskImages ? 35 : 10)
        embeddedBytesLeft = (includingDiskImages ? 512 : 192) * 1024 * 1024
    }

    private var inTime: Bool { !Task.isCancelled && ContinuousClock.now < deadline }

    func inspectEntry(_ name: String, info: DiskInfo, in parent: DiskDirectory, at url: URL, parts: [String], depth: Int) {
        guard inTime, entriesLeft > 0, depth <= 16 else {
            evidence.unresolved("内容较多，已达到本次检查上限。")
            return
        }
        entriesLeft -= 1
        let path = parts.joined(separator: "/")
        let source = depth == 0 ? "" : path + " › "
        let suffix = url.pathExtension.lowercased()
        if info.isDirectory {
            guard let child = try? parent.child(name) else { evidence.unresolved("部分文件夹无法读取。"); return }
            if suffix == "pkg" || suffix == "mpkg" { evidence.unresolved("旧式安装包可能另含封装载荷。") }
            inspectDirectory(child, at: url, parts: parts, depth: depth)
        } else if info.isRegular {
            if info.size > 0 { evidence.member(parts, source: "") }
            if let bundle = AudioEvidence.manifestBundle(in: parts) {
                guard evidence.needsManifest(for: bundle) else { return }
                if info.size <= plistLimit, let file = try? parent.openRegularFile(name, matching: info),
                   let data = try? file.read(upToCount: plistLimit + 1), data.count == info.size {
                    evidence.manifest(data, bundle: bundle, displayPath: path)
                } else { evidence.unresolved("部分插件描述文件无法读取。") }
            } else if suffix == "pkg" || suffix == "mpkg" {
                evidence.hint(from: name)
                if allowContainer() {
                    inspectPackage(at: url, source: source, size: info.size, file: try? parent.openRegularFile(name, matching: info))
                }
            } else if let format = CompressedInstallerFormat(rawValue: suffix) {
                if allowContainer() { inspectArchive(format, name: name, info: info, parent: parent, url: url, source: source) }
            } else if ["dmg", "iso"].contains(suffix) {
                evidence.hint(from: name)
                markEmbeddedImage()
                if includingDiskImages { inspectImage(at: url, prefix: parts) }
            } else if Self.opaqueSuffixes.contains(suffix) {
                evidence.hint(from: name)
                evidence.unresolved("内部封装文件的安装内容无法确认。")
            }
        }
    }

    private func inspectDirectory(_ directory: DiskDirectory, at url: URL, parts: [String], depth: Int) {
        guard let names = try? directory.names(limit: entriesLeft + 1) else { evidence.unresolved("部分目录无法读取。"); return }
        for name in names.sorted() where name != "__MACOSX" {
            guard inTime, entriesLeft > 0 else { evidence.unresolved("内容较多，已达到本次检查上限。"); break }
            guard let info = try? directory.info(name) else { evidence.unresolved("部分项目已移走或无法读取。"); continue }
            guard info.isRegular || info.isDirectory else { continue }
            guard info.identity.device == directory.device else { evidence.unresolved("内容中包含其他宗卷。"); continue }
            inspectEntry(name, info: info, in: directory, at: url.appendingPathComponent(name),
                         parts: parts + [name], depth: depth + 1)
        }
    }

    private func allowContainer() -> Bool {
        guard containersLeft > 0, inTime else { evidence.unresolved("部分内嵌安装包超出检查上限。"); return false }
        containersLeft -= 1
        return true
    }

    private func inspectPackage(at url: URL, source: String, size: Int64, file: FileHandle?) {
        if let file, Self.isTinyPlainTextPackage(file, size: size) {
            evidence.unresolved("安装包的目标位置或脚本信息无法确认。")
            return
        }
        let metadata = file.flatMap { PackageArchiveMetadata.read($0, deadline: deadline, normalize: Self.packageMemberPath) }
        let toc = metadata?.paths ?? InspectionCommand.output("/usr/bin/bsdtar", ["-tf", url.path], limit: 256 * 1024, deadline: deadline)
            .flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\n").map(String.init) ?? []
        func packageMember(_ member: String, limit: Int) -> Data? {
            if let metadata { return metadata.members[member] }
            return memberData(member, in: url, limit: limit)
        }
        let entries = Dictionary(toc.map { (Self.packageMemberPath($0), $0) }, uniquingKeysWith: { first, _ in first })
        let manifests = entries.keys.filter { ($0 as NSString).lastPathComponent == "PackageInfo" && AudioEvidence.components($0) != nil }.sorted()
        if manifests.isEmpty { evidence.unresolved("安装包的目标位置或脚本信息无法确认。") }
        var installRoot: [String] = []
        var checkedComponents = 0
        for manifest in manifests.prefix(12) {
            guard let member = entries[manifest], let xml = packageMember(member, limit: plistLimit),
                  let doc = try? XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever),
                  let package = doc.rootElement(), package.name == "pkg-info" else {
                evidence.unresolved("无法核实安装包组件的目标位置。")
                continue
            }
            if let identifier = package.attribute(forName: "identifier")?.stringValue, identifier.utf8.count <= 255 {
                evidence.hint(from: identifier, source: "安装包标识")
            }
            let location = package.attribute(forName: "install-location")?.stringValue ?? "/"
            let relative = location.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let root = relative.isEmpty ? [] : AudioEvidence.components(relative) else {
                evidence.unresolved("无法核实安装包组件的目标位置。")
                continue
            }
            if manifests.count == 1 { installRoot = root }
            // Each component's regular-file BOM belongs to its own install location.
            let prefix = (manifest as NSString).deletingLastPathComponent
            let bom = (prefix.isEmpty ? "" : prefix + "/") + "Bom"
            if let member = entries[bom], let data = packageMember(member, limit: PackageArchiveMetadata.bomLimit),
               let files = regularFiles(inBOM: data) {
                inspectPayload(files, root: root, source: source)
                checkedComponents += 1
            }
        }
        if manifests.count > 12 { evidence.unresolved("部分组件包超出检查上限。") }
        if checkedComponents == 0 || checkedComponents < manifests.count {
            if manifests.count > 1 { evidence.unresolved("部分组件的安装载荷无法单独读取。") }
            if let data = InspectionCommand.output("/usr/sbin/pkgutil", ["--payload-files", url.path],
                    limit: 3 * 1024 * 1024, deadline: deadline), let list = String(data: data, encoding: .utf8) {
                evidence.unresolved("无法核实备用安装清单中的文件类型。")
                inspectPayload(list, root: installRoot, source: source, fileTypeKnown: false)
            } else {
                evidence.hint(from: url.lastPathComponent)
                evidence.unresolved("无法读取 PKG 安装载荷。")
            }
        }
        if entries.keys.contains(where: { ($0 as NSString).lastPathComponent == "Scripts" }) {
            evidence.unresolved("安装包包含脚本，脚本产生的文件无法从载荷清单确认。")
        }
    }

    // Even an empty flat package has binary framing. Preserve the legacy-reader fallback for all other inputs.
    private static func isTinyPlainTextPackage(_ file: FileHandle, size: Int64) -> Bool {
        guard (1...128).contains(size) else { return false }
        let count = Int(size)
        var bytes = [UInt8](repeating: 0, count: count)
        guard pread(file.fileDescriptor, &bytes, count, 0) == count,
              bytes.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || (32...126).contains($0) }) else { return false }
        return !["xar!", "070701", "070702", "070707", "<", "#!"].contains { bytes.starts(with: $0.utf8) }
    }

    // The system bsdtar on macOS 15 can repeat a nested XAR path in both its listing and its selector.
    // Pair PackageInfo and Bom by their logical paths, then read each using its original selector.
    private static func packageMemberPath(_ raw: String) -> String {
        let half = raw.prefix(raw.count / 2)
        if half.contains("/"), half == raw.dropFirst(half.count) { return String(half) }
        return raw
    }

    private func regularFiles(inBOM data: Data) -> String? {
        guard inTime else { return nil }
        // Reuse only successful lsbom output for byte-identical small BOMs in this batch.
        // Every component still checks its own PackageInfo, install root and payload budget.
        let small = data.count <= 64 * 1024
        if small, let cached = batch.listings[data] { return cached }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bom")
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard let output = InspectionCommand.output("/usr/bin/lsbom", ["-f", "-s", temporary.path],
                                                         limit: 3 * 1024 * 1024, deadline: deadline),
                  let list = String(data: output, encoding: .utf8), inTime else { return nil }
            if small, output.count <= 64 * 1024, batch.listings.count < 4 { batch.listings[data] = list }
            return list
        } catch { return nil }
    }

    private func inspectPayload(_ list: String, root: [String], source: String, fileTypeKnown: Bool = true) {
        var foundEntry = false
        var unresolvedManifests: [String: String] = [:]
        for line in list.split(separator: "\n") {
            guard inTime, entriesLeft > 0 else { evidence.unresolved("安装载荷清单超出检查上限。"); break }
            guard let parts = AudioEvidence.components(String(line)), let last = parts.last else { continue }
            entriesLeft -= 1
            foundEntry = true
            let installedPath = root + parts
            if let ambiguous = evidence.member(installedPath, source: source, fileTypeKnown: fileTypeKnown) {
                if let bundle = AudioEvidence.manifestBundle(in: installedPath), let format = AudioEvidence.manifestFormat(for: bundle) {
                    if unresolvedManifests[format] == nil { unresolvedManifests[format] = ambiguous }
                } else {
                    evidence.unresolved("载荷清单未说明扩展的音频用途：" + ambiguous)
                }
            }
            if ["dmg", "iso", "pkg", "mpkg", "zip", "rar", "7z", "xip"].contains((last as NSString).pathExtension.lowercased()) {
                evidence.hint(from: last)
                evidence.unresolved("安装载荷中还包含封装文件。")
            }
        }
        if let format = unresolvedManifests.keys.sorted().first(where: evidence.lacksFormat), let path = unresolvedManifests[format] {
            evidence.unresolved("无法核实载荷清单中的插件描述文件：" + path)
        }
        if !foundEntry { evidence.unresolved("安装包未提供可识别的载荷清单。") }
    }

    private static let opaqueSuffixes: Set<String> = ["xip", "exe", "msi", "cab", "tar", "gz", "xz", "bz2"]

    private func markEmbeddedImage() {
        hasEmbeddedDiskImage = true
        if !includingDiskImages { evidence.unresolved("还可只读检查内部磁盘映像。") }
    }

    private func inspectArchive(_ format: CompressedInstallerFormat, name: String, info: DiskInfo,
                                parent: DiskDirectory, url: URL, source: String) {
        typealias Member = (name: String, size: Int64, parts: [String], bundle: String?)
        var manifests: [String: [Member]] = [:]
        var containers: [Member] = []
        let previous = evidence
        let previousImage = hasEmbeddedDiskImage
        var seenEntries = 0
        func member(_ raw: String, _ bytes: Int64, _ encrypted: Bool) {
            guard let parts = AudioEvidence.components(raw), let last = parts.last else { return }
            seenEntries += 1
            guard seenEntries <= 20_000 else { evidence.unresolved("压缩包目录超出检查上限。"); return }
            if encrypted { evidence.unresolved("压缩包包含加密项目。"); return }
            if bytes > 0 { evidence.member(parts, source: source) }
            let suffix = (last as NSString).pathExtension.lowercased()
            let image = ["dmg", "iso"].contains(suffix)
            if image {
                evidence.hint(from: last)
                markEmbeddedImage()
                if !includingDiskImages { return }
            }
            if let bundle = AudioEvidence.manifestBundle(in: parts), let manifestFormat = AudioEvidence.manifestFormat(for: bundle),
               evidence.lacksFormat(manifestFormat) {
                guard manifests[manifestFormat, default: []].count < membersLeft else {
                    evidence.unresolved("部分插件描述文件超出检查上限。")
                    return
                }
                manifests[manifestFormat, default: []].append((raw, bytes, parts, bundle))
            } else if image || ["pkg", "mpkg"].contains(suffix) || CompressedInstallerFormat(rawValue: suffix) != nil {
                guard containers.count < membersLeft else { evidence.unresolved("部分内嵌文件超出检查上限。"); return }
                containers.append((raw, bytes, parts, nil))
            } else if Self.opaqueSuffixes.contains(suffix) {
                evidence.hint(from: last)
                evidence.unresolved("压缩包中包含无法检查的封装文件。")
            }
        }
        let complete: Bool
        switch format {
        case .zip: complete = ZipInstaller.visit(in: parent, name: name, info: info, member: member)
        case .rar, .sevenZip:
            complete = NativeArchiveInstaller.visit(in: parent, name: name, info: info, format: format) { raw, size, encrypted in
                member(raw, size, encrypted)
                return self.inTime && seenEntries <= 20_000
            }
        }
        if !complete {
            evidence = previous
            hasEmbeddedDiskImage = previousImage
            evidence.unresolved("压缩包目录不完整、受保护或无法读取。")
            return
        }
        let unresolvedManifests = manifests.keys.sorted().filter(evidence.lacksFormat).compactMap { manifests[$0] }
        let candidates = unresolvedManifests.compactMap(\.first) + containers + unresolvedManifests.flatMap { $0.dropFirst() }
        let smallMembers: [String: Data]
        if format == .zip {
            let sizes = candidates.prefix(membersLeft).filter { (1...Int64(plistLimit)).contains($0.size) }
            smallMembers = ZipInstaller.readSmallMembers(in: parent, name: name, info: info,
                requested: Dictionary(sizes.map { ($0.name, $0.size) }, uniquingKeysWith: { first, _ in first }), deadline: deadline)
        } else {
            smallMembers = [:]
        }
        for entry in candidates {
            if let bundle = entry.bundle, !evidence.needsManifest(for: bundle) { continue }
            guard membersLeft > 0, inTime else { evidence.unresolved("部分内嵌文件超出检查上限。"); break }
            membersLeft -= 1
            let path = source + entry.parts.joined(separator: "/")
            let filename = entry.parts.last ?? ""
            evidence.hint(from: filename)
            if let bundle = entry.bundle {
                guard entry.size <= plistLimit, let data = smallMembers[entry.name] ?? memberData(entry.name, in: url, limit: plistLimit),
                      data.count == entry.size else { evidence.unresolved("部分插件描述文件无法读取。"); continue }
                evidence.manifest(data, bundle: bundle, displayPath: path)
            } else if allowContainer() {
                inspectEmbedded(entry.name, size: entry.size, in: url, displayPath: path, data: smallMembers[entry.name])
            }
        }
    }

    private func inspectEmbedded(_ member: String, size: Int64, in archive: URL, displayPath: String, data: Data?) {
        guard size > 0, size <= embeddedBytesLeft, inTime else { evidence.unresolved("部分内嵌文件超出检查上限。"); return }
        embeddedBytesLeft -= Int(size)
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suffix = (member as NSString).pathExtension.lowercased()
        let temporary = folder.appendingPathComponent("payload." + suffix)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { _ = unlink(temporary.path); _ = rmdir(folder.path) }
            guard fm.createFile(atPath: temporary.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let file = try FileHandle(forWritingTo: temporary)
            defer { try? file.close() }
            if let data { try file.write(contentsOf: data) }
            else if memberData(member, in: archive, limit: Int(size), destination: file) == nil {
                evidence.unresolved("部分内嵌文件无法读取。")
                return
            }
            guard try file.offset() == UInt64(size) else { evidence.unresolved("部分内嵌文件无法读取。"); return }
            if suffix == "dmg" || suffix == "iso" {
                inspectImage(at: temporary, prefix: [displayPath])
                return
            }
            let directory = try DiskDirectory(folder)
            let name = temporary.lastPathComponent
            guard let info = try directory.info(name) else { throw CocoaError(.fileNoSuchFile) }
            let source = displayPath + " › "
            if let format = CompressedInstallerFormat(rawValue: suffix) {
                inspectArchive(format, name: name, info: info, parent: directory, url: temporary, source: source)
            } else {
                inspectPackage(at: temporary, source: source, size: info.size, file: try? directory.openRegularFile(name, matching: info))
            }
        } catch { evidence.unresolved("无法读取内嵌安装文件。") }
    }

    private func memberData(_ path: String, in url: URL, limit: Int, destination: FileHandle? = nil) -> Data? {
        // bsdtar treats member arguments as globs. Escape metacharacters to select the literal member only.
        let literal = path.reduce(into: "") { result, c in
            if "\\*?[".contains(c) { result.append("\\") }
            result.append(c)
        }
        return InspectionCommand.output("/usr/bin/bsdtar", ["-xOf", url.path, "--", literal], limit: limit, deadline: deadline,
                                        destination: destination)
    }

    func inspectImage(at url: URL, prefix: [String] = []) {
        guard mountsLeft > 0, inTime else { evidence.unresolved("已达到本次映像检查上限。"); return }
        mountsLeft -= 1
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("InstallerShelf-" + UUID().uuidString)
        do { try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { evidence.unresolved("无法创建只读检查的临时挂载位置。"); return }
        defer { _ = rmdir(root.path) }

        func ownedMounts() -> [URL] {
            guard let dir = try? DiskDirectory(root),
                  let names = try? dir.names(checkingCancellation: false) else { return [] }
            return names.compactMap { name in
                guard let info = try? dir.info(name), info.isDirectory, info.identity.device != dir.device else { return nil }
                return root.appendingPathComponent(name)
            }
        }
        defer {
            for mount in ownedMounts() {
                for flags in [[], ["-force"]] {
                    _ = InspectionCommand.output("/usr/bin/hdiutil", ["detach"] + flags + [mount.path], limit: 32_768,
                                                 deadline: .now + .seconds(8), cleanup: true)
                    if !ownedMounts().contains(mount) { break }
                }
            }
            if !ownedMounts().isEmpty { evidence.incomplete = "临时映像仍挂载在 " + root.path }
        }
        let arguments = ["attach", "-readonly", "-nobrowse", "-noautoopen", "-stdinpass", "-mount", "required",
                         "-mountrandom", root.path, "-plist", url.path]
        guard InspectionCommand.output("/usr/bin/hdiutil", arguments, limit: 256 * 1024, deadline: deadline) != nil,
              !ownedMounts().isEmpty else {
            evidence.unresolved("无法只读打开映像，文件可能已挂载、受保护或损坏。")
            return
        }
        for mount in ownedMounts() {
            guard let directory = try? DiskDirectory(mount) else { evidence.unresolved("无法读取映像宗卷。"); continue }
            inspectDirectory(directory, at: mount, parts: prefix, depth: 0)
        }
    }
}
