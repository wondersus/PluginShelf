import Foundation

public enum PluginKind: String, CaseIterable, Codable, Sendable {
    case effect = "效果器", instrument = "乐器", midi = "MIDI 效果", mixed = "多用途", unknown = "未识别"

    var synonyms: [String] {
        switch self {
        case .effect: return ["fx", "effect", "效果"]
        case .instrument: return ["instrument", "inst", "synth"]
        case .midi: return ["midi"]
        case .mixed: return ["mixed", "hybrid"]
        case .unknown: return ["unknown"]
        }
    }
}

public struct CatalogMetadata: Hashable, Codable, Sendable {
    public var vendor: String?
    public var vendorSource: VendorSource?
    public var kind: PluginKind = .unknown
    public var tags: [String] = []
    public var family: String?
    public var variant: String?
    public var fileCreated: Date?
    public var detectedVendor: String { vendor ?? "未识别" }
    public var detectedKind: PluginKind { kind }

    init(name: String, format: Format, info: [String: Any], module: [String: Any], fileCreated: Date?,
         parentFolders: @autoclosure () -> ArraySlice<String> = []) {
        self.fileCreated = fileCreated
        let au = format == .au ? (info["AudioComponents"] as? [[String: Any]] ?? []) : []
        let classes = Self.audioClasses(in: module)
        let evidence = Self.vendorEvidence(info: info, module: module, classes: classes, au: au)
            ?? VendorCatalog.nearestParent(in: parentFolders())
        vendor = evidence?.name
        vendorSource = evidence?.source
        let kindCodes = Set(au.compactMap { ($0["type"] as? String)?.lowercased() })
        let groups = classes.compactMap { $0["Sub Categories"] as? [String] }
        let vst: [String] = groups.joined().flatMap { category in
            category.split(separator: "|").map(String.init)
        }
        let categories = Set(vst.map { $0.lowercased() })
        var kinds = Set<PluginKind>()
        if !kindCodes.isDisjoint(with: ["aumu"]) || categories.contains("instrument") { kinds.insert(.instrument) }
        if !kindCodes.isDisjoint(with: ["aufx", "aumf", "aupn"]) || categories.contains("fx") { kinds.insert(.effect) }
        if kindCodes.contains("aumi") { kinds.insert(.midi) }
        kind = kinds.count > 1 ? .mixed : (kinds.first ?? .unknown)
        tags = Array(Set(vst.filter { !["fx", "instrument"].contains($0.lowercased()) })).sorted()
        if vendor == "Acustica Audio" {
            (family, variant) = acquaFamily(name)
        } else {
            family = name
        }
    }

    /// Organizer checks file-based vendor evidence for VST and CLAP without building catalog tags.
    static func organizerVendor(info: [String: Any], module: [String: Any]) -> String? {
        vendorEvidence(info: info, module: module, classes: nil, au: [])?.name
    }

    private static func audioClasses(in module: [String: Any]) -> [[String: Any]] {
        (module["Classes"] as? [[String: Any]] ?? []).filter {
            ($0["Category"] as? String)?.lowercased() == "audio module class"
        }
    }

    private static func vendorEvidence(info: [String: Any], module: [String: Any], classes: [[String: Any]]?,
                                       au: [[String: Any]]) -> (name: String, source: VendorSource)? {
        let factory = module["Factory Info"] as? [String: Any]
        if let name = VendorCatalog.declaredName(factory?["Vendor"] as? String) { return (name, .metadata) }

        let classVendor = (classes ?? audioClasses(in: module)).lazy.compactMap {
            VendorCatalog.declaredName($0["Vendor"] as? String)
        }.first
        let auVendors = au.lazy.compactMap { component -> String? in
            guard let label = component["name"] as? String, let colon = label.firstIndex(of: ":") else { return nil }
            return VendorCatalog.declaredName(String(label[..<colon]))
        }
        if let name = classVendor ?? auVendors.first ?? VendorCatalog.declaredName(info["CFBundleVendor"] as? String)
            ?? VendorCatalog.declaredName(info["Manufacturer"] as? String) {
            return (name, .metadata)
        }
        if let identifier = info["CFBundleIdentifier"] as? String,
           let name = VendorCatalog.name(forBundleIdentifier: identifier) {
            return (name, .bundleIdentifier)
        }
        return nil
    }
}

private func clean(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
}

private let acquaPattern = try! NSRegularExpression(pattern: #"(?i)^([A-Z][A-Z -]*?)(?:[ _-]*([0-9]+(?:\.[0-9]+)*))?((?:[ _-]*(?:ZERO[ _-]*LATENCY|ZL|COMP(?:RESSOR)?|PRE(?:AMP)?|EQ|STRIP))*)$"#)
private let acquaSeparators = CharacterSet(charactersIn: " _-")

private func acquaFamily(_ name: String) -> (String, String?) {
    guard let match = acquaPattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
          let stemRange = Range(match.range(at: 1), in: name) else { return (name, nil) }
    let stem = name[stemRange].trimmingCharacters(in: acquaSeparators)
    guard stem.count >= 3 else { return (name, nil) }
    let number = Range(match.range(at: 2), in: name).map { String(name[$0]) }
    let suffix = Range(match.range(at: 3), in: name).map { String(name[$0]) } ?? ""
    // With no explicit separator or release number, keep ambiguous alphabetic names intact.
    guard number != nil || suffix.first.map({ " _-".contains($0) }) == true else { return (name, nil) }
    let mode = suffix.trimmingCharacters(in: acquaSeparators).uppercased()
    return (stem.uppercased(), [number.map { "版本 " + $0 }, mode.isEmpty ? nil : mode].compactMap { $0 }.joined(separator: " · "))
}

func folded(_ value: String) -> String {
    // ASCII capital I can fold differently in Turkish and Azerbaijani.
    if value.utf8.allSatisfy({ $0 < 128 && $0 != 73 }) { return value.lowercased() }
    return value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
}

public struct CatalogOverride: Hashable, Codable, Sendable {
    public var vendor: String?
    public var kind: PluginKind?
    public var family: String?
    public init(vendor: String? = nil, kind: PluginKind? = nil, family: String? = nil) {
        self.vendor = clean(vendor); self.kind = kind; self.family = clean(family)
    }
    public var isEmpty: Bool { vendor == nil && kind == nil && family == nil }
}

public struct CatalogItem: Identifiable, Equatable, Sendable {
    public let plugin: Plugin
    public let vendor: String
    public let vendorSource: VendorSource?
    public let kind: PluginKind
    public let family: String
    public let variant: String?
    public package(set) var receiptDate: Date?
    public package(set) var favorite: Bool
    public var id: String { plugin.id }
    public var date: Date? { receiptDate ?? plugin.metadata?.fileCreated }
    public var dateSource: String { receiptDate != nil ? "安装收据" : date != nil ? "文件创建时间" : "无日期记录" }
    public let familyKey: String
    public let canonicalVendor: String
    fileprivate static let searchSeparator = "\u{1f}"
    fileprivate let searchableText: String
    private let simpleText: Bool

    public init(_ plugin: Plugin, receiptDate: Date? = nil, override: CatalogOverride? = nil, favorite: Bool = false,
                relatedKind: PluginKind? = nil) {
        self.plugin = plugin; self.receiptDate = receiptDate; self.favorite = favorite
        vendor = override?.vendor ?? plugin.metadata?.vendor ?? "未识别"
        vendorSource = override?.vendor == nil ? plugin.metadata?.vendorSource : .manual
        let detectedKind = plugin.metadata?.kind ?? .unknown
        kind = override?.kind ?? (detectedKind == .unknown ? relatedKind ?? .unknown : detectedKind)
        family = override?.family ?? plugin.metadata?.family ?? plugin.name
        familyKey = folded(vendor) + "\u{1f}" + folded(family)
        canonicalVendor = VendorCatalog.canonicalName(vendor)
        variant = plugin.metadata?.variant
        searchableText = folded(Self.searchValues(plugin, vendor: vendor, family: family, kind: kind, variant: variant)
                                     .joined(separator: Self.searchSeparator))
        simpleText = searchableText.unicodeScalars.allSatisfy { $0.isASCII || (0x4e00...0x9fff).contains($0.value) }
    }

    fileprivate func matchesText(_ value: String, literalSeparator: Bool) -> Bool {
        if simpleText, !literalSeparator, !value.isEmpty, value.utf8.allSatisfy({ $0 < 128 }) {
            // ASCII cannot split a multibyte Han scalar. Keep canonical matching for other scripts.
            if let found = searchableText.utf8.withContiguousStorageIfAvailable({ text in
                value.utf8.withContiguousStorageIfAvailable { term in
                    memmem(text.baseAddress, text.count, term.baseAddress, term.count) != nil
                }
            }) ?? nil { return found }
        }
        if !literalSeparator { return searchableText.contains(value) }
        return Self.searchValues(plugin, vendor: vendor, family: family, kind: kind, variant: variant)
            .contains { folded($0).contains(value) }
    }

    private static func searchValues(_ plugin: Plugin, vendor: String, family: String, kind: PluginKind, variant: String?) -> [String] {
        var values = [plugin.name, plugin.bundleID, plugin.path, plugin.version, plugin.format.rawValue, vendor]
        // The default family repeats the plugin name in the searchable text for nearly every row.
        if family != plugin.name { values.append(family) }
        if let variant, !variant.isEmpty { values.append(variant) }
        values.append(kind.rawValue)
        values.append(contentsOf: kind.synonyms)
        if let tags = plugin.metadata?.tags { values.append(contentsOf: tags) }
        return values
    }

    public func matches(_ query: String) -> Bool {
        CatalogQuery(query).matches(self)
    }
}

public struct CatalogQuery {
    private struct Term {
        enum Target {
            case all, vendor, vendorAlias(String), kind(Set<PluginKind>), format(Set<Format>)
            case version, family, path, identifier
            case date(DateInterval?, ComparisonResult)
        }

        let target: Target
        let value: String
        let negative: Bool
        let literalSeparator: Bool

        init(field: String, value: String, negative: Bool) {
            self.negative = negative
            switch field {
            case "vendor", "厂家", "厂商":
                target = VendorCatalog.recognizedName(value).map(Target.vendorAlias) ?? .vendor
            case "type", "类型":
                target = .kind(Set(PluginKind.allCases.filter { kind in
                    folded(kind.rawValue).contains(value) || kind.synonyms.contains { folded($0).contains(value) }
                }))
            case "format", "格式":
                target = .format(Set(Format.allCases.filter { folded($0.rawValue).contains(value) }))
            case "version", "版本": target = .version
            case "family", "产品": target = .family
            case "path", "路径": target = .path
            case "id": target = .identifier
            case "after", "晚于": target = .date(dayInterval(value), .orderedDescending)
            case "before", "早于": target = .date(dayInterval(value), .orderedAscending)
            case "date", "日期": target = .date(dayInterval(value), .orderedSame)
            default: target = .all
            }
            if case .all = target, !field.isEmpty { self.value = field + ":" + value }
            else { self.value = value }
            literalSeparator = self.value.contains(CatalogItem.searchSeparator)
        }

        func matches(_ item: CatalogItem) -> Bool {
            let plugin = item.plugin
            func contains(_ input: String) -> Bool { folded(input).contains(value) }
            switch target {
            case .vendor: return contains(item.vendor)
            case .vendorAlias(let name): return item.canonicalVendor == name
            case .kind(let kinds): return kinds.contains(item.kind)
            case .format(let formats): return formats.contains(plugin.format)
            case .version: return contains(plugin.version) || contains(item.variant ?? "")
            case .family: return contains(item.family)
            case .path: return contains(plugin.path)
            case .identifier: return contains(plugin.bundleID)
            case let .date(threshold, comparison):
                guard let threshold, let date = item.date else { return false }
                switch comparison {
                case .orderedAscending: return date < threshold.start
                case .orderedDescending: return date >= threshold.end
                case .orderedSame: return date >= threshold.start && date < threshold.end
                }
            case .all: return item.matchesText(value, literalSeparator: literalSeparator)
            }
        }
    }
    private let terms: [Term]

    public init(_ text: String) {
        var tokens: [String] = [], token = "", quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            else if character.isWhitespace && !quoted {
                if !token.isEmpty { tokens.append(token); token = "" }
            } else { token.append(character) }
        }
        if !token.isEmpty { tokens.append(token) }
        terms = tokens.compactMap { token in
            let negative = token.hasPrefix("-") && token.count > 1
            let word = negative ? String(token.dropFirst()) : token
            let parts = word.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 && !parts[1].isEmpty {
                return Term(field: folded(String(parts[0])), value: folded(String(parts[1])), negative: negative)
            }
            return Term(field: "", value: folded(word), negative: negative)
        }
    }

    public func matches(_ item: CatalogItem) -> Bool {
        terms.allSatisfy { $0.matches(item) != $0.negative }
    }
}


private func dayInterval(_ input: String) -> DateInterval? {
    let parts = input.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
          let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
    let calendar = Calendar(identifier: .gregorian)
    let components = DateComponents(year: year, month: month, day: day)
    guard let date = calendar.date(from: components),
          calendar.component(.year, from: date) == year,
          calendar.component(.month, from: date) == month,
          calendar.component(.day, from: date) == day else { return nil }
    return Calendar.current.dateInterval(of: .day, for: date)
}
