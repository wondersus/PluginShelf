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
        var kinds = Set<PluginKind>()
        for component in au {
            switch (component["type"] as? String)?.lowercased() {
            case "aumu": kinds.insert(.instrument)
            case "aufx", "aumf", "aupn": kinds.insert(.effect)
            case "aumi": kinds.insert(.midi)
            default: break
            }
        }
        var labels = Set<String>()
        for entry in classes {
            guard let categories = entry["Sub Categories"] as? [String] else { continue }
            for category in categories {
                for token in category.split(separator: "|") {
                    switch token.lowercased() {
                    case "instrument": kinds.insert(.instrument)
                    case "fx": kinds.insert(.effect)
                    default: labels.insert(String(token))
                    }
                }
            }
        }
        kind = kinds.count > 1 ? .mixed : (kinds.first ?? .unknown)
        tags = labels.sorted()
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

private func canMatchLiterally(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { $0.isASCII || (0x4e00...0x9fff).contains($0.value) }
}

private func containsLiteral(_ text: String, _ value: String) -> Bool {
    guard !text.isEmpty else { return false }
    let match = text.utf8.withContiguousStorageIfAvailable { haystack in
        value.utf8.withContiguousStorageIfAvailable { needle in
            memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count) != nil
        }
    } ?? nil
    return match ?? text.contains(value)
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
    private let manualVendor: Bool
    public let kind: PluginKind
    public let vendor: String
    public var vendorSource: VendorSource? { manualVendor ? .manual : plugin.metadata?.vendorSource }
    public let family: String
    public var variant: String? { plugin.metadata?.variant }
    public package(set) var receiptDate: Date?
    public package(set) var favorite: Bool
    private let simpleText: Bool
    public var id: String { plugin.id }
    public var date: Date? { receiptDate ?? plugin.metadata?.fileCreated }
    public var dateSource: String { receiptDate != nil ? "安装收据" : date != nil ? "文件创建时间" : "无日期记录" }
    public let familyKey: String
    public let canonicalVendor: String
    fileprivate static let searchSeparator = "\u{1f}"
    fileprivate let searchableText: String

    // Adjacent formats often share a product. Keep only the last key.
    package struct Preparation {
        fileprivate var product: (vendor: String, family: String, canonical: String, key: String)?
        package init() {}
    }

    public init(_ plugin: Plugin, receiptDate: Date? = nil, override: CatalogOverride? = nil, favorite: Bool = false,
                relatedKind: PluginKind? = nil) {
        var preparation = Preparation()
        self.init(plugin, receiptDate: receiptDate, override: override, favorite: favorite, relatedKind: relatedKind,
                  preparation: &preparation)
    }

    package init(_ plugin: Plugin, receiptDate: Date?, override: CatalogOverride?, favorite: Bool,
                 relatedKind: PluginKind?, preparation: inout Preparation) {
        self.plugin = plugin; self.receiptDate = receiptDate; self.favorite = favorite
        vendor = override?.vendor ?? plugin.metadata?.vendor ?? "未识别"
        manualVendor = override?.vendor != nil || plugin.metadata?.vendorSource == .manual
        let detectedKind = plugin.metadata?.kind ?? .unknown
        kind = override?.kind ?? (detectedKind == .unknown ? relatedKind ?? .unknown : detectedKind)
        family = override?.family ?? plugin.metadata?.family ?? plugin.name
        if let product = preparation.product, product.vendor == vendor, product.family == family {
            canonicalVendor = product.canonical
            familyKey = product.key
        } else {
            let maker = folded(vendor)
            // Metadata can itself contain the search separator. Prefix the vendor length to preserve the boundary.
            familyKey = "\(maker.count):" + maker + Self.searchSeparator + folded(family)
            canonicalVendor = VendorCatalog.canonicalName(vendor)
            preparation.product = (vendor, family, canonicalVendor, familyKey)
        }
        let fields = Self.searchValues(plugin, vendor: vendor, family: family)
        searchableText = folded(fields.joined(separator: Self.searchSeparator))
        simpleText = canMatchLiterally(searchableText)
    }

    fileprivate func matchesText(_ value: String, literalSeparator: Bool, simpleQuery: Bool) -> Bool {
        // ASCII and basic Han need no canonical decomposition. Preserve normal matching elsewhere.
        if simpleText && simpleQuery { return containsLiteral(searchableText, value) }
        if !literalSeparator { return searchableText.contains(value) }
        return Self.searchValues(plugin, vendor: vendor, family: family)
            .contains { folded($0).contains(value) }
    }

    private static func searchValues(_ plugin: Plugin, vendor: String, family: String) -> [String] {
        var values = [plugin.name, plugin.bundleID, plugin.path, plugin.version, plugin.format.rawValue, vendor]
        // The default family repeats the plugin name in the searchable text for nearly every row.
        if family != plugin.name { values.append(family) }
        if let variant = plugin.metadata?.variant, !variant.isEmpty { values.append(variant) }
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
            case all([PluginKind]), vendor, vendorAlias(String), kind([PluginKind]), format([Format])
            case version, family, path, identifier
            case date(DateInterval?, ComparisonResult)
        }

        let target: Target
        let value: String
        let negative: Bool
        let literalSeparator: Bool
        let simpleQuery: Bool

        init(field: String, value: String, negative: Bool) {
            self.negative = negative
            // Match the five type labels once per query instead of storing them in every search index row.
            func kinds(containing term: String) -> [PluginKind] {
                PluginKind.allCases.filter { kind in
                    folded(kind.rawValue).contains(term) || kind.synonyms.contains { folded($0).contains(term) }
                }
            }
            var text = value
            switch field {
            case "vendor", "厂家", "厂商":
                target = VendorCatalog.recognizedName(value).map(Target.vendorAlias) ?? .vendor
            case "type", "类型":
                target = .kind(kinds(containing: value))
            case "format", "格式":
                target = .format(Format.allCases.filter { folded($0.rawValue).contains(value) })
            case "version", "版本": target = .version
            case "family", "产品": target = .family
            case "path", "路径": target = .path
            case "id": target = .identifier
            case "after", "晚于": target = .date(dayInterval(value), .orderedDescending)
            case "before", "早于": target = .date(dayInterval(value), .orderedAscending)
            case "date", "日期": target = .date(dayInterval(value), .orderedSame)
            default:
                if !field.isEmpty { text = field + ":" + value }
                target = .all(kinds(containing: text))
            }
            self.value = text
            literalSeparator = text.contains(CatalogItem.searchSeparator)
            simpleQuery = !literalSeparator && !text.isEmpty && canMatchLiterally(text)
        }

        func matches(_ item: CatalogItem) -> Bool {
            let plugin = item.plugin
            func contains(_ input: String) -> Bool {
                if simpleQuery, input.utf8.allSatisfy({ $0 < 128 && $0 != 73 }) {
                    return containsLiteral(input.lowercased(), value)
                }
                return folded(input).contains(value)
            }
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
            case .all(let kinds):
                return kinds.contains(item.kind) ||
                    item.matchesText(value, literalSeparator: literalSeparator, simpleQuery: simpleQuery)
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
