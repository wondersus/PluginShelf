import Darwin
import Foundation

/// Single background reader. Classifications are informational and never feed the archive journal.
public actor AudioPluginInspector {
    public init() {}

    public func inspect(_ item: InstallerItem, at url: URL, includingDiskImage: Bool = false) -> AudioPluginInspection {
        let changed = AudioPluginInspection(verdict: .unknown, formats: [], evidence: ["项目已变化或移走，请刷新后检查。"])
        guard url.lastPathComponent == item.name, let parent = try? DiskDirectory(url.deletingLastPathComponent()),
              (try? parent.info(item.name)) == item.disk else { return changed }
        guard item.canInspectAudio else { return .unsupported }
        if item.isDiskImage && !includingDiskImage { return .initial(for: item) }

        let scan = AudioContentScan(includingDiskImages: includingDiskImage)
        if item.isDiskImage {
            scan.inspectImage(at: url)
        } else if item.kind == .other {
            scan.evidence.unresolved("此文件没有可检查的安装清单。")
        } else {
            scan.inspectEntry(item.name, info: item.disk, in: parent, at: url, parts: [item.name], depth: 0)
        }
        guard (try? parent.info(item.name)) == item.disk else { return changed }
        var result = scan.evidence.result(for: item.name)
        result.hasEmbeddedDiskImage = scan.hasEmbeddedDiskImage
        return result
    }
}

private final class AudioContentScan {
    var evidence = AudioEvidence()
    private let deadline: ContinuousClock.Instant
    private var entriesLeft = 12_000
    private var containersLeft = 12
    private var membersLeft = 12
    private let plistLimit = PackageArchiveMetadata.plistLimit
    private let includingDiskImages: Bool
    private var embeddedBytesLeft: Int
    private var mountsLeft = 2
    private(set) var hasEmbeddedDiskImage = false

    init(includingDiskImages: Bool) {
        self.includingDiskImages = includingDiskImages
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
            evidence.member(parts, source: "")
            if Self.isAudioManifest(parts) {
                if info.size <= plistLimit, let file = try? parent.openRegularFile(name, matching: info),
                   let data = try? file.read(upToCount: plistLimit + 1) {
                    evidence.manifest(data, bundle: parts[parts.count - 3], displayPath: path)
                } else { evidence.unresolved("部分插件描述文件无法读取。") }
            } else if suffix == "pkg" || suffix == "mpkg" {
                evidence.hint(from: name)
                if allowContainer() {
                    inspectPackage(at: url, source: source, file: try? parent.openRegularFile(name, matching: info))
                }
            } else if let format = CompressedInstallerFormat(rawValue: suffix) {
                if allowContainer() { inspectArchive(format, name: name, info: info, parent: parent, url: url, source: source) }
            } else if ["dmg", "iso"].contains(suffix) {
                evidence.hint(from: name)
                if includingDiskImages { inspectImage(at: url, prefix: parts) }
                else { markEmbeddedImage() }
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

    private func inspectPackage(at url: URL, source: String, file: FileHandle?) {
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
                  let package = doc.rootElement() else { continue }
            if let identifier = package.attribute(forName: "identifier")?.stringValue, identifier.utf8.count <= 255 {
                evidence.hint(from: identifier, source: "安装包标识")
            }
            let location = package.attribute(forName: "install-location")?.stringValue ?? "/"
            let root = AudioEvidence.components(location.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? []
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
                inspectPayload(list, root: installRoot, source: source)
            } else {
                evidence.hint(from: url.lastPathComponent)
                evidence.unresolved("无法读取 PKG 安装载荷。")
            }
        }
        if entries.keys.contains(where: { ($0 as NSString).lastPathComponent == "Scripts" }) {
            evidence.unresolved("安装包包含脚本，脚本产生的文件无法从载荷清单确认。")
        }
    }

    // The system bsdtar on macOS 15 can repeat a nested XAR path in both its listing and its selector.
    // Pair PackageInfo and Bom by their logical paths, then read each using its original selector.
    private static func packageMemberPath(_ raw: String) -> String {
        let half = raw.prefix(raw.count / 2)
        if half.contains("/"), half == raw.dropFirst(half.count) { return String(half) }
        return raw
    }

    private func regularFiles(inBOM data: Data) -> String? {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bom")
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temporary) }
            return InspectionCommand.output("/usr/bin/lsbom", ["-f", "-s", temporary.path], limit: 3 * 1024 * 1024,
                                            deadline: deadline).flatMap { String(data: $0, encoding: .utf8) }
        } catch { return nil }
    }

    private func inspectPayload(_ list: String, root: [String], source: String) {
        var foundEntry = false
        for line in list.split(separator: "\n") {
            guard inTime, entriesLeft > 0 else { evidence.unresolved("安装载荷清单超出检查上限。"); break }
            guard let parts = AudioEvidence.components(String(line)), let last = parts.last else { continue }
            entriesLeft -= 1
            foundEntry = true
            if let ambiguous = evidence.member(root + parts, source: source) {
                evidence.unresolved("载荷清单未说明扩展的音频用途：" + ambiguous)
            }
            if ["dmg", "iso", "pkg", "mpkg", "zip", "rar", "7z", "xip"].contains((last as NSString).pathExtension.lowercased()) {
                evidence.hint(from: last)
                evidence.unresolved("安装载荷中还包含封装文件。")
            }
        }
        if !foundEntry { evidence.unresolved("安装包未提供可识别的载荷清单。") }
    }

    private static let opaqueSuffixes: Set<String> = ["xip", "exe", "msi", "cab", "tar", "gz", "xz", "bz2"]

    private func markEmbeddedImage() {
        hasEmbeddedDiskImage = true
        evidence.unresolved("还可只读检查内部磁盘映像。")
    }

    private static func isAudioManifest(_ parts: [String]) -> Bool {
        guard parts.count >= 3, parts.last?.lowercased() == "info.plist", parts[parts.count - 2].lowercased() == "contents" else { return false }
        return ["appex", "component"].contains((parts[parts.count - 3] as NSString).pathExtension.lowercased())
    }

    private func inspectArchive(_ format: CompressedInstallerFormat, name: String, info: DiskInfo,
                                parent: DiskDirectory, url: URL, source: String) {
        var inspectable: [(name: String, size: Int64, parts: [String])] = []
        let previous = evidence
        let previousImage = hasEmbeddedDiskImage
        var seenEntries = 0
        func member(_ raw: String, _ bytes: Int64, _ encrypted: Bool) {
            guard let parts = AudioEvidence.components(raw), let last = parts.last else { return }
            seenEntries += 1
            guard seenEntries <= 20_000 else { evidence.unresolved("压缩包目录超出检查上限。"); return }
            if encrypted { evidence.unresolved("压缩包包含加密项目。"); return }
            evidence.member(parts, source: source)
            let suffix = (last as NSString).pathExtension.lowercased()
            if ["dmg", "iso"].contains(suffix), !includingDiskImages {
                evidence.hint(from: last)
                markEmbeddedImage()
            } else if Self.isAudioManifest(parts) || ["pkg", "mpkg", "dmg", "iso"].contains(suffix) {
                guard inspectable.count < membersLeft else { evidence.unresolved("部分内嵌文件超出检查上限。"); return }
                inspectable.append((raw, bytes, parts))
            } else if Self.opaqueSuffixes.contains(suffix) || ["zip", "rar", "7z"].contains(suffix) {
                evidence.hint(from: last)
                evidence.unresolved("压缩包中还有未展开的映像或压缩包。")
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
        for entry in inspectable {
            membersLeft -= 1
            let path = source + entry.parts.joined(separator: "/")
            let filename = entry.parts.last ?? ""
            evidence.hint(from: filename)
            if Self.isAudioManifest(entry.parts) {
                guard entry.size <= plistLimit, let data = memberData(entry.name, in: url, limit: plistLimit),
                      data.count == entry.size else { evidence.unresolved("部分插件描述文件无法读取。"); continue }
                evidence.manifest(data, bundle: entry.parts[entry.parts.count - 3], displayPath: path)
            } else if allowContainer() {
                inspectEmbedded(entry.name, size: entry.size, in: url, displayPath: path)
            }
        }
    }

    private func inspectEmbedded(_ member: String, size: Int64, in archive: URL, displayPath: String) {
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
            guard memberData(member, in: archive, limit: Int(size), destination: file) != nil,
                  try file.offset() == UInt64(size) else { evidence.unresolved("部分内嵌文件无法读取。"); return }
            if suffix == "dmg" || suffix == "iso" { inspectImage(at: temporary, prefix: [displayPath]) }
            else {
                let name = temporary.lastPathComponent
                let readHandle: FileHandle? = (try? DiskDirectory(folder)).flatMap { directory in
                    guard let info = try? directory.info(name) else { return nil }
                    return try? directory.openRegularFile(name, matching: info)
                }
                inspectPackage(at: temporary, source: displayPath + " › ", file: readHandle)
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
