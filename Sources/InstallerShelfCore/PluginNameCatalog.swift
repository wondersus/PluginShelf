import Foundation

/// Installer-name clues only. A product, brand or format in a name never proves a plug-in is present.
enum PluginNameCatalog {
    struct Match {
        let formats: [String]
        let reasons: [String]
    }

    private struct Brand {
        let name: String
        let distinctive: [String]
        let qualified: [String]

        init(_ name: String, _ distinctive: [String], qualified: [String] = []) {
            self.name = name
            self.distinctive = distinctive
            self.qualified = qualified
        }
    }

    // Sources and the procedure for adding a product are in docs/0.5.0.md.
    // Qualified names such as "Diva" or "Trash" must appear with their manufacturer.
    private static let brands = [
        Brand("FabFilter", ["Pro-Q", "Pro-MB", "Pro-DS"],
              qualified: ["Pro-C", "Pro-G", "Pro-L", "Pro-R", "Saturn", "Timeless", "Volcano", "Twin", "Total Bundle"]),
        Brand("Xfer Records", ["Serum 2", "Serum 1", "Serum", "LFO Tool"]),
        Brand("Native Instruments", ["Kontakt", "Reaktor", "Guitar Rig", "Massive X", "FM8", "Absynth"],
              qualified: ["Massive", "Battery", "Super 8", "Komplete"]),
        Brand("iZotope", ["VocalSynth", "Neoverb", "Insight 2", "Ozone 10", "Ozone 11", "Ozone 12", "RX 11 Advanced"],
              qualified: ["Ozone", "Neutron", "Nectar", "RX", "Trash", "Tonal Balance Control"]),
        Brand("Valhalla DSP", ["Valhalla VintageVerb", "Valhalla Supermassive", "Valhalla Room", "Valhalla Delay",
                               "Valhalla Shimmer", "Valhalla Plate", "Valhalla FutureVerb", "Valhalla UberMod",
                               "Valhalla Space Modulator", "Valhalla Freq Echo"]),
        Brand("Soundtoys", ["EchoBoy", "Little AlterBoy", "SpaceBlender", "SuperPlate", "PrimalTap", "FilterFreak",
                            "PhaseMistress", "PanMan", "Devil-Loc", "Sie-Q", "Decapitator", "Soundtoys 5"],
              qualified: ["Radiator", "Effect Rack", "Little Plate", "Crystallizer", "MicroShift"]),
        Brand("u-he", ["Bazille", "Presswerk", "Filterscape", "Twangström", "Uhbik", "Diva 1", "Hive 2",
                       "Zebra 2", "Zebra 3"], qualified: ["Diva", "Hive", "Zebra", "Satin", "Repro", "ACE", "Colour Copy"]),
        Brand("Spectrasonics", ["Omnisphere", "Trilian", "Keyscape", "Stylus RMX"]),
        Brand("Toontrack", ["EZdrummer", "Superior Drummer", "EZkeys", "EZbass", "EZmix"]),
        Brand("Waves", ["Vocal Rider", "Clarity Vx", "CLA-76", "Renaissance Vox"], qualified: ["Mercury", "H-Delay"]),
        Brand("Arturia", ["Analog Lab", "Efx Fragments", "Pigments 5", "Pigments 6"], qualified: ["Pigments", "V Collection", "Mini V", "Piano V"]),
        Brand("Celemony", ["Melodyne"]),
        Brand("oeksound", ["soothe2"], qualified: ["spiff", "bloom"]),
        Brand("Antares", ["Auto-Tune Pro", "Auto-Tune Artist", "Auto-Tune EFX", "Auto-Tune Vocodist"],
              qualified: ["Auto-Key", "Harmony Engine", "Auto-Tune"]),
        Brand("IK Multimedia", ["AmpliTube", "T-RackS", "SampleTank", "MODO BASS", "MODO DRUM"])
    ]

    private static let formatNames = ["vst": "VST2", "vsti": "VST2", "vst2": "VST2", "vst3": "VST3",
        "au": "AU", "auv2": "AU", "auv3": "AUv3", "audiounit": "AU", "audiounits": "AU", "aax": "AAX",
        "aaxplugin": "AAX", "clap": "CLAP", "rtas": "RTAS"]
    private static let formatPattern = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:vst[ ._-]*[23]|vsti?|au[ ._-]*v[23]|au|audio[ ._-]*units?|aaxplugin|aax|clap|rtas)(?![a-z0-9])"#,
        options: .caseInsensitive)
    private static let wordBreak = try! NSRegularExpression(
        pattern: #"(?<=[a-z])(?=[A-Z])|(?<=[A-Za-z])(?=[0-9])|(?<=[0-9])(?=[A-Za-z])|(?<=\p{Han})(?=[A-Za-z0-9])|(?<=[A-Za-z0-9])(?=\p{Han})"#)
    private static let keywords = ["audio plug-in", "virtual instrument", "audio effect plug-in", "instrument plug-in",
        "synth plug-in", "reverb plug-in", "mixing plug-in", "FX plug-in", "software synthesizer",
        "音频插件", "音效插件", "效果器插件", "混响插件", "合成器插件", "虚拟乐器", "软音源", "混音插件", "母带插件"]
    private static let accessories = ["presets", "preset", "soundbank", "soundbanks", "soundset", "soundsets",
        "sample pack", "samples", "sample library", "expansion", "expansions", "MIDI pack", "manual", "guide",
        "tutorial", "documentation", "for Kontakt", "for Serum", "for Omnisphere", "Kontakt library",
        "Kontakt libraries", "EZX", "SDX", "EKX", "EBX", "impulse responses", "wavetables", "driver", "firmware", "license manager",
        "product manager", "download manager", "Waves Central", "Native Access", "Arturia Software Center",
        "uninstaller", "卸载", "预设", "音色库", "音色包", "音源库", "预置包", "采样包", "采样库", "扩展包", "教程", "手册", "说明书", "驱动"]
    private static let resourceSuffixes: Set<String> = ["pdf", "txt", "md", "html", "wav", "aif", "aiff", "mp3",
        "mid", "midi", "nki", "nksf", "fxp", "fxb", "vstpreset", "aupreset", "png", "jpg"]
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let separators = CharacterSet.alphanumerics.inverted
    private static let containers: Set<String> = ["pkg", "mpkg", "dmg", "iso", "zip", "rar", "7z", "xip", "app", "exe", "msi", "cab"]

    private static func key(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .components(separatedBy: separators).joined()
    }

    private struct Product {
        let name: String
        let key: String
        let brand: String
        let brandKeys: [String]
        let qualified: Bool
    }
    private static let products: [Product] = brands.flatMap { brand in
        let names = brand.name == "Xfer Records" ? ["Xfer Records", "Xfer"] : [brand.name]
        let brandKeys = names.map(key)
        return (brand.distinctive + brand.qualified).map { name in
            Product(name: name, key: key(name), brand: brand.name, brandKeys: brandKeys,
                    qualified: brand.qualified.contains(name))
        }
    }
    private static let keywordKeys = keywords.map { ($0, key($0)) }
    private struct ProductHit {
        let index: Int
        let needsBrand: Bool
    }

    private static let productsByKey: [String: [ProductHit]] = {
        var matches: [String: [ProductHit]] = [:]
        for (index, product) in products.enumerated() {
            matches[product.key, default: []].append(ProductHit(index: index, needsBrand: product.qualified))
            for brand in product.brandKeys {
                matches[brand + product.key, default: []].append(ProductHit(index: index, needsBrand: false))
            }
        }
        return matches
    }()
    private static let accessoryKeys = Set(accessories.map(key))
    private static let unicodeAccessoryKeys = accessoryKeys.filter { $0.first?.isASCII == false }
    private static let unicodeProductKeys = productsByKey.keys.filter { $0.first?.isASCII == false }

    struct Clues {
        let excluded: Bool
        let match: Match?
    }

    // For ASCII, split camel-case and letter/number boundaries without round trips through NSString.
    private static func words(in text: String, ascii: Bool) -> [String] {
        guard ascii else {
            let separated = wordBreak.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            return separated.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }
        }
        var result: [String] = []
        var token: [UInt8] = []
        var wasLower = false, wasDigit = false
        for byte in text.utf8 {
            let digit = (48...57).contains(byte)
            let upper = (65...90).contains(byte)
            let lower = (97...122).contains(byte)
            let word = digit || upper || lower
            if !token.isEmpty && (!word || wasLower && upper || digit != wasDigit) {
                result.append(String(decoding: token, as: UTF8.self))
                token.removeAll(keepingCapacity: true)
            }
            if word { token.append(upper ? byte + 32 : byte) }
            wasLower = lower
            wasDigit = digit
        }
        if !token.isEmpty { result.append(String(decoding: token, as: UTF8.self)) }
        return result
    }

    static func clues(for name: String) -> Clues {
        let file = name as NSString
        let suffix = file.pathExtension.lowercased()
        guard !resourceSuffixes.contains(suffix) else { return Clues(excluded: true, match: nil) }
        // Only strip known container extensions. A dotted version may itself be the end of a folder name.
        let stem = containers.contains(suffix) ? file.deletingPathExtension : name
        let ascii = stem.utf8.allSatisfy { $0 < 128 }
        let text = ascii ? stem : stem.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
        let words = words(in: text, ascii: ascii)
        var terms = Set<String>()
        terms.reserveCapacity(min(28, words.count * 3))
        for start in words.indices {
            var term = ""
            for word in words[start...].prefix(7) {
                term += word
                terms.insert(term)
            }
        }
        func matches(_ key: String) -> Bool {
            terms.contains(key) || (!ascii && key.first?.isASCII == false && text.contains(key))
        }
        guard accessoryKeys.isDisjoint(with: terms), ascii || !unicodeAccessoryKeys.contains(where: text.contains)
        else { return Clues(excluded: true, match: nil) }

        var reasons: [String] = []
        // Keep the catalog's original priority when one name contains several products.
        let candidates = ascii ? terms : terms.union(unicodeProductKeys.filter(text.contains))
        var first: Int?
        for term in candidates {
            guard let hits = productsByKey[term] else { continue }
            for hit in hits where hit.index < (first ?? .max) {
                if !hit.needsBrand || products[hit.index].brandKeys.contains(where: matches) { first = hit.index }
            }
        }
        if let first {
            let product = products[first]
            reasons.append("产品名匹配 \(product.brand) \(product.name)")
        }
        if let (keyword, _) = keywordKeys.first(where: { matches($0.1) }) {
            reasons.append("插件关键词「\(keyword)」")
        }
        let formats = Set(formatPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).flatMap { formatNames[key(String(text[$0]))] }
        }).sorted()
        if !formats.isEmpty { reasons.append("格式关键词「" + formats.joined(separator: "、") + "」") }
        let match = reasons.isEmpty ? nil : Match(formats: formats, reasons: reasons.map { "「\(name)」\($0)。" })
        return Clues(excluded: false, match: match)
    }
}
