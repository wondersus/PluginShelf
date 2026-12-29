import Foundation

public enum AudioPluginVerdict: String, Sendable {
    case confirmed = "包含音频插件"
    case possible = "疑似音频插件"
    case notFound = "未发现音频插件"
    case unknown = "待判断"
}

public struct AudioPluginInspection: Equatable, Sendable {
    public let verdict: AudioPluginVerdict
    public let formats: [String]
    public let evidence: [String]
    public internal(set) var hasEmbeddedDiskImage = false
    public internal(set) var isComplete = false

    public static func initial(for item: InstallerItem) -> Self {
        guard item.canInspectAudio else { return .unsupported }
        let message = item.isDiskImage ? "可只读检查映像中的插件和安装包。" : "等待读取安装内容。"
        return AudioEvidence().result(for: item.name, incomplete: message)
    }
}

extension AudioPluginInspection {
    static let unsupported = Self(verdict: .unknown, formats: [], evidence: ["此文件没有可检查的安装清单。"])
}

public extension InstallerItem {
    var isDiskImage: Bool { kind == .diskImage }
    internal var canInspectAudio: Bool { kind != .other || ["EXE", "MSI", "CAB"].contains(format) }
}

struct AudioEvidence {
    private var paths: [String: String] = [:]
    private var hintedFormats: Set<String> = []
    private var nameEvidence: [String] = []
    private var namesChecked: Set<String> = []
    private var firstClue: (name: String, clues: PluginNameCatalog.Clues)?
    private var containsApplication = false
    var incomplete: String?

    private static let formats = ["vst": "VST2", "vst3": "VST3", "aaxplugin": "AAX", "clap": "CLAP", "dpm": "RTAS"]
    private static let audioUnitTypes: Set<String> = ["auou", "aumu", "aumf", "aufc", "aufx", "aumx", "aupn",
        "auol", "augn", "aumi", "ausp", "aurx", "aurg", "auri", "aurm"]
    private static let resourceExtensions: Set<String> = ["txt", "md", "rtf", "pdf", "htm", "html", "plist",
        "xml", "json", "csv", "strings", "wav", "aif", "aiff", "mp3", "png", "jpg", "jpeg", "icns"]
    private static let documentationNames: Set<String> = ["readme", "license", "licence", "copying", "changelog", "notice"]

    private static func resemblesExecutable(_ name: String) -> Bool {
        let lower = name.lowercased()
        return !documentationNames.contains(lower) && !resourceExtensions.contains((lower as NSString).pathExtension)
    }

    static func manifestBundle(in parts: [String]) -> String? {
        guard parts.count >= 3, parts.last?.lowercased() == "info.plist", parts[parts.count - 2].lowercased() == "contents"
        else { return nil }
        let bundle = parts[parts.count - 3]
        let suffix = (bundle as NSString).pathExtension.lowercased()
        return formats[suffix] != nil || suffix == "component" || suffix == "appex" ? bundle : nil
    }

    static func manifestFormat(for bundle: String) -> String? {
        let suffix = (bundle as NSString).pathExtension.lowercased()
        if suffix == "appex" { return "AUv3" }
        if suffix == "component" { return "AU" }
        return formats[suffix]
    }

    func lacksFormat(_ format: String) -> Bool { paths[format] == nil }

    func needsManifest(for bundle: String) -> Bool { Self.manifestFormat(for: bundle).map(lacksFormat) == true }

    static func isLoosePlugin(named name: String, in directory: DiskDirectory) -> Bool {
        let suffix = (name as NSString).pathExtension.lowercased()
        guard formats[suffix] != nil || suffix == "component" || suffix == "appex",
              let contents = try? directory.child(name).child("Contents") else { return false }
        if let plist = try? contents.info("Info.plist"), plist.isRegular, plist.size > 0,
           plist.size <= PackageArchiveMetadata.plistLimit,
           let file = try? contents.openRegularFile("Info.plist", matching: plist),
           let data = try? file.read(upToCount: PackageArchiveMetadata.plistLimit + 1), data.count == plist.size {
            var evidence = AudioEvidence()
            evidence.manifest(data, bundle: name, displayPath: name)
            if !evidence.paths.isEmpty { return true }
        }
        guard formats[suffix] != nil, let binaries = try? contents.child("MacOS"),
              let names = try? binaries.names(limit: 64) else { return false }
        return names.contains { name in
            guard let binary = try? binaries.info(name) else { return false }
            return binary.isRegular && binary.size > 0 && resemblesExecutable(name)
        }
    }

    static func components(_ path: String) -> [String]? {
        let relative = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        let parts = relative.components(separatedBy: "/")
        guard !parts.isEmpty, !relative.contains("\\"), relative.rangeOfCharacter(from: .controlCharacters) == nil,
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && $0 != "__MACOSX" }) else { return nil }
        return parts
    }

    mutating func record(_ format: String, _ path: String, fileTypeKnown: Bool = true) {
        if fileTypeKnown {
            if paths[format] == nil { paths[format] = path }
        } else {
            hintedFormats.insert(format)
            if nameEvidence.count < 4 { nameEvidence.append("安装清单中可能包含 \(format) 插件：" + path) }
        }
    }

    mutating func hint(from name: String, source: String = "") {
        guard namesChecked.count < 64, namesChecked.insert(name).inserted else { return }
        let clues = PluginNameCatalog.clues(for: name)
        if namesChecked.count == 1 { firstClue = (name, clues) }
        guard let match = clues.match else { return }
        hintedFormats.formUnion(match.formats)
        for reason in match.reasons where nameEvidence.count < 4 {
            nameEvidence.append(source + reason)
        }
    }

    // A bundle's manifest or executable is stronger evidence than a directory name in a manual or preset pack.
    @discardableResult
    mutating func member(_ parts: [String], source: String, fileTypeKnown: Bool = true) -> String? {
        guard parts.count >= 3 else { return nil }
        let parent = parts[parts.count - 2].lowercased()
        let isManifest = parent == "contents" && parts.last?.lowercased() == "info.plist"
        let bundleIndex: Int
        if isManifest {
            bundleIndex = parts.count - 3
        } else if parts.count >= 4, parent == "macos", parts[parts.count - 3].lowercased() == "contents",
                  let executable = parts.last, Self.resemblesExecutable(executable) {
            bundleIndex = parts.count - 4
        } else {
            return nil
        }

        // Only the component beside Contents can name the bundle whose manifest or executable we found.
        let name = parts[bundleIndex]
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "app" {
            containsApplication = true
            hint(from: name)
        } else if !isManifest, let format = Self.formats[ext] {
            record(format, source + parts.prefix(bundleIndex + 1).joined(separator: "/"), fileTypeKnown: fileTypeKnown)
        } else if ext == "component" || ext == "appex" {
            let evidence = source + parts.prefix(bundleIndex + 1).joined(separator: "/")
            let installRoot = parts.prefix(bundleIndex).joined(separator: "/").lowercased()
            if !isManifest, ext == "component", ("/" + installRoot).hasSuffix("/audio/plug-ins/components") {
                record("AU", evidence, fileTypeKnown: fileTypeKnown)
            } else {
                return evidence
            }
        } else if Self.formats[ext] != nil {
            return source + parts.prefix(bundleIndex + 1).joined(separator: "/")
        }
        return nil
    }

    mutating func manifest(_ data: Data, bundle: String, displayPath: String) {
        guard let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            incomplete = incomplete ?? "部分插件描述文件无法读取。"
            return
        }
        let suffix = (bundle as NSString).pathExtension.lowercased()
        if suffix == "appex",
           let ext = info["NSExtension"] as? [String: Any],
           let point = ext["NSExtensionPointIdentifier"] as? String,
           ["com.apple.AudioUnit", "com.apple.AudioUnit-UI"].contains(point) {
            record("AUv3", displayPath)
        } else if suffix == "component",
                  let units = info["AudioComponents"] as? [[String: Any]],
                  units.contains(where: { unit in
                      guard let type = unit["type"] as? String else { return false }
                      return Self.audioUnitTypes.contains(type)
                  }) {
            record("AU", displayPath)
        } else if let format = Self.formats[suffix], let executable = info["CFBundleExecutable"] as? String,
                  Self.components(executable)?.count == 1, Self.resemblesExecutable(executable),
                  info["CFBundlePackageType"] as? String != "APPL" {
            record(format, displayPath)
        }
    }

    mutating func unresolved(_ message: String) { incomplete = incomplete ?? message }

    func result(for name: String, incomplete override: String? = nil) -> AudioPluginInspection {
        let formats = paths.keys.sorted()
        if !formats.isEmpty {
            return AudioPluginInspection(verdict: .confirmed, formats: formats,
                evidence: formats.compactMap { paths[$0] } + (incomplete.map { [$0] } ?? []))
        }
        let reason = override ?? incomplete
        if reason != nil || containsApplication {
            var all = self
            // Evaluate the outer name even when a large bundle exhausted the nested-name budget.
            let outer: PluginNameCatalog.Clues
            if let firstClue, firstClue.name == name { outer = firstClue.clues }
            else { outer = PluginNameCatalog.clues(for: name) }
            if let match = outer.match {
                all.hintedFormats.formUnion(match.formats)
                all.nameEvidence = match.reasons + all.nameEvidence.filter { !match.reasons.contains($0) }
            }
            if !outer.excluded && !all.nameEvidence.isEmpty {
                return AudioPluginInspection(verdict: .possible, formats: all.hintedFormats.sorted(),
                    evidence: Array(all.nameEvidence.prefix(4)) + [reason ?? "仅找到应用程序，尚未找到可确认的音频插件载荷。"])
            }
            if let reason { return AudioPluginInspection(verdict: .unknown, formats: [], evidence: [reason]) }
        }
        return AudioPluginInspection(verdict: .notFound, formats: [], evidence: ["已检查可读取的安装内容，未找到音频插件标记。"])
    }
}
