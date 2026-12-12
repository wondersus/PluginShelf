import Foundation

public enum VendorSource: Codable, Hashable, Sendable {
    case metadata
    case bundleIdentifier
    case folder(String)
    case manual

    public var label: String {
        switch self {
        case .metadata: return "插件元数据"
        case .bundleIdentifier: return "Bundle ID"
        case .folder(let name): return "父文件夹「" + name + "」"
        case .manual: return "手动分类"
        }
    }
}

public enum VendorCatalog {
    /// Normalize a recognized alias while preserving an unfamiliar or user-defined name.
    public static func canonicalName(_ name: String) -> String {
        recognizedName(name) ?? name
    }

    static func recognizedName(_ name: String) -> String? { recognizedName(words(in: name)) }

    private static func recognizedName(_ words: [String], lookupKey: String? = nil) -> String? {
        if let brand = byAlias[lookupKey ?? words.joined()] { return brand }
        guard words.count > 1 else { return nil }
        for suffix in legalSuffixes where words.suffix(suffix.count).elementsEqual(suffix) {
            if let brand = byAlias[words.dropLast(suffix.count).joined()] { return brand }
        }
        return nil
    }

    static func declaredName(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let nameWords = words(in: name)
        let lookupKey = nameWords.joined()
        guard lookupKey.contains(where: \.isLetter), !placeholders.contains(lookupKey) else { return nil }
        return recognizedName(nameWords, lookupKey: lookupKey) ?? name
    }

    static func name(forBundleIdentifier identifier: String) -> String? {
        let parts = identifier.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, (2...5).contains(parts[0].count),
              parts[0].allSatisfy({ $0.isASCII && $0.isLetter }),
              parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        // Recognize both com.vendor.product and reverse-DNS names such as jp.co.vendor.product.
        let ownerIndex = parts[0].count == 2 && ["co", "com", "org", "net"].contains(parts[1]) ? 2 : 1
        guard parts.count > ownerIndex + 1 else { return nil }
        let owner = key(String(parts[ownerIndex]))
        return knownNamespaces.contains(owner) ? byAlias[owner] : nil
    }

    static func nearestParent(in folders: ArraySlice<String>) -> (name: String, source: VendorSource)? {
        for folder in folders.reversed() {
            if let vendor = folderName(folder) { return (vendor, .folder(folder)) }
        }
        return nil
    }

    private static func folderName(_ folder: String) -> String? {
        var parts = words(in: folder)
        while let last = parts.last {
            let lookupKey = parts.joined()
            if !ambiguousFolders.contains(lookupKey), let vendor = recognizedName(parts, lookupKey: lookupKey) {
                return vendor
            }
            if folderSuffixPairs.contains(where: { parts.suffix(2).elementsEqual($0) }) {
                parts.removeLast(2)
            } else if folderSuffixes.contains(last) {
                parts.removeLast()
            } else {
                break
            }
        }
        return nil
    }

    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let wordSeparators = CharacterSet.alphanumerics.inverted
    private static func words(in value: String) -> [String] {
        if value.utf8.allSatisfy({ $0 < 128 }) {
            return value.lowercased().utf8.split { !(48...57).contains($0) && !(97...122).contains($0) }
                .map { String(decoding: $0, as: UTF8.self) }
        }
        return value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .components(separatedBy: wordSeparators)
            .filter { !$0.isEmpty }
    }

    private static func key(_ value: String) -> String { words(in: value).joined() }

    private static let legalSuffixes = [
        ["co", "ltd"], ["pte", "ltd"], ["pty", "ltd"], ["inc"], ["incorporated"],
        ["llc"], ["ltd"], ["limited"], ["corporation"], ["corp"], ["gmbh"], ["ag"], ["srl"]
    ]
    private static let placeholders: Set<String> = [
        "", "na", "nil", "none", "null", "unknown", "unknownvendor", "unknownmanufacturer",
        "unspecified", "default", "generic", "novendor", "vendor", "manufacturer", "developer", "yourcompany",
        "yourcompanyname", "example", "examplevendor", "examplecompany", "vst3sdk", "未识别", "未知", "未知厂商"
    ]
    private static let folderSuffixes: Set<String> = [
        "plugin", "plugins", "vst", "vst2", "vst3", "au", "auv2", "aax", "clap", "rtas",
        "mac", "macos", "64bit", "64", "x64", "arm64", "插件"
    ]
    private static let folderSuffixPairs = [["plug", "ins"], ["plug", "in"], ["64", "bit"],
                                            ["vst", "2"], ["vst", "3"]]
    // These brand or alias spellings have common unrelated uses as directory names.
    private static let ambiguousFolders: Set<String> = ["access", "blackbox", "cherry", "output", "slate", "surge"]

    private static let byAlias: [String: String] = {
        var index: [String: String] = [:]
        var ambiguous: Set<String> = []
        for line in vendorAliasRows.split(separator: "\n") {
            let names = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let canonical = names.first, !canonical.isEmpty else { continue }
            for name in names {
                let lookupKey = key(name)
                guard !lookupKey.isEmpty else { continue }
                if let previous = index[lookupKey], previous != canonical { ambiguous.insert(lookupKey) }
                index[lookupKey] = canonical
            }
        }
        for alias in ambiguous { index.removeValue(forKey: alias) }
        return index
    }()

    // Explicit reverse-DNS owner components, without generic short aliases.
    private static let knownNamespaces: Set<String> = [
        "acondigital", "acoustica", "acustica", "acusticaaudio", "airwindows", "amplesound", "antares",
        "apogee", "apple", "arturia", "auburnsounds", "audified", "audiodamage", "audiomodeling",
        "audiomodern", "audiority", "audiorealism", "audiothing", "avid", "babyaudio", "blackroosteraudio",
        "bluecataudio", "bogrendigital", "borisfx", "brainworx", "cableguys", "celemony", "cherryaudio",
        "cinesamples", "crumplepop", "crumplepopcomplete", "cytomic", "d16group", "dadalife", "decentsamples",
        "decentsampler", "deviousmachines", "digidesign", "digitalsuburban", "discodsp", "dmgaudio",
        "eastwest", "eventide", "fabfilter",
        "focusrite", "fuseaudiolabs", "fxpansion", "gforcesoftware", "goodhertz", "heavyocity", "hitnmix",
        "hornetplugins", "ikmultimedia", "imageline", "izotope", "kilohearts", "kiiveaudio", "klevgrand",
        "korg", "kuassa", "kush", "kv331audio", "lexiconpro", "liquidsonics", "mcdsp", "meldaproduction",
        "mercuriall", "metrichalo", "minimalaudio", "mlsoundlab", "moogmusic", "motu", "nativeinstruments",
        "neuraldsp", "noiseash",
        "nomadfactory", "nugenaudio", "oeksound", "orchestraltools", "overloud", "pluginalliance",
        "plogue", "positivegrid", "presonus", "propellerheads", "pspaudioware", "pulsaraudio",
        "pulsarmodular", "reasonstudios", "relabdevelopment", "revealsound", "robpapen", "roland",
        "scalermusic", "sinevibes", "slatedigital", "softube", "solidstatelogic", "sonarworks", "sonible", "sonnox",
        "soundradix", "soundsonline", "soundtoys", "spectrasonics", "spitfireaudio", "steinberg",
        "stltones", "sugarbytes", "synchroarts", "tailorednoise", "talsoftware", "tbproaudio", "tcelectronic",
        "threebodytech", "tokyodawn",
        "toontrack", "tone2", "tracktion", "uaudio", "uhe", "ujam", "unfilteredaudio",
        "universalaudio", "uvi", "valhalladsp", "vsl", "waldorf", "waves", "wavesaudio",
        "wavesfactory", "xferrecords", "xlnaudio", "yamaha", "zynaptiq"
    ]
}
