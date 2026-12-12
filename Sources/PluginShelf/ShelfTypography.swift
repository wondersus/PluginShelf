import CoreText
import Foundation
import SwiftUI

enum ShelfTypeface {
    enum Weight: CaseIterable, Hashable {
        case regular, medium, bold

        var smartisanWeights: [String] {
            switch self {
            case .regular: return ["Regular", "Medium", "Light", "Bold", "Thin", "Heavy"]
            case .medium: return ["Medium", "Regular", "Bold", "Light", "Heavy", "Thin"]
            case .bold: return ["Bold", "Heavy", "Medium", "Regular", "Light", "Thin"]
            }
        }

        var pingFangName: String {
            switch self {
            case .regular: return "PingFangSC-Regular"
            case .medium: return "PingFangSC-Medium"
            case .bold: return "PingFangSC-Semibold"
            }
        }

        var systemWeight: Font.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .bold: return .semibold
            }
        }
    }

    private static let smartisanFamilies = ["SmartisanCompactCNS", "SmartisanCompact"]
    private static let installed: Set<String> = {
        registerLocalSmartisanFonts()
        return Set(CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
    }()
    private static let faces: [Weight: String] = Weight.allCases.reduce(into: [:]) { faces, weight in
        faces[weight] = postScriptName(for: weight, in: installed)
    }

    static func font(for weight: Weight, size: CGFloat, relativeTo textStyle: Font.TextStyle) -> Font {
        if let name = postScriptName(for: weight) {
            return .custom(name, size: size, relativeTo: textStyle)
        }
        return .system(size: size, weight: weight.systemWeight)
    }

    static func postScriptName(for weight: Weight) -> String? {
        faces[weight]
    }

    static func postScriptName(for weight: Weight, in names: Set<String>) -> String? {
        for family in smartisanFamilies {
            if let face = weight.smartisanWeights.lazy.map({ family + "-" + $0 }).first(where: names.contains) {
                return face
            }
        }
        return names.contains(weight.pingFangName) ? weight.pingFangName : nil
    }

    private static func registerLocalSmartisanFonts() {
        let manager = FileManager.default
        guard let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let files = try? manager.contentsOfDirectory(
                at: support.appendingPathComponent("PluginShelf/Fonts", isDirectory: true),
                includingPropertiesForKeys: [.isRegularFileKey],
                options: .skipsHiddenFiles
              ) else { return }

        let allowedNames = Set(smartisanFamilies.flatMap { family in
            Weight.regular.smartisanWeights.map { family + "-" + $0 }
        })
        let extensions = Set(["ttf", "otf", "ttc"])
        for file in files where extensions.contains(file.pathExtension.lowercased()) {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let descriptors = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor],
                  !descriptors.isEmpty,
                  descriptors.allSatisfy({ descriptor in
                    guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return false }
                    return allowedNames.contains(name)
                  }) else { continue }
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}

struct ShelfType {
    let size: CGFloat
    let tracking: CGFloat
    let weight: ShelfTypeface.Weight
    let relativeTo: Font.TextStyle

    static let heading = ShelfType(size: 30, tracking: 0, weight: .bold, relativeTo: .largeTitle)
    static let sheetTitle = ShelfType(size: 24, tracking: 0, weight: .bold, relativeTo: .title2)
    static let prominentTitle = ShelfType(size: 20, tracking: 0, weight: .bold, relativeTo: .title3)
    static let title = ShelfType(size: 16, tracking: 0.15, weight: .bold, relativeTo: .headline)
    static let body = ShelfType(size: 14, tracking: 0.25, weight: .regular, relativeTo: .body)
    static let control = ShelfType(size: 14, tracking: 0.10, weight: .medium, relativeTo: .callout)
    static let label = ShelfType(size: 12, tracking: 0.40, weight: .medium, relativeTo: .caption)
    static let supporting = ShelfType(size: 12, tracking: 0.30, weight: .regular, relativeTo: .caption)
    static let data = ShelfType(size: 12, tracking: 0.15, weight: .regular, relativeTo: .caption)

    func font(weight override: ShelfTypeface.Weight?) -> Font {
        ShelfTypeface.font(for: override ?? weight, size: size, relativeTo: relativeTo)
    }
}

extension View {
    func shelfType(_ style: ShelfType, weight: ShelfTypeface.Weight? = nil) -> some View {
        font(style.font(weight: weight)).tracking(style.tracking)
    }
}

extension Text {
    func shelfType(_ style: ShelfType, weight: ShelfTypeface.Weight? = nil) -> Text {
        font(style.font(weight: weight)).tracking(style.tracking)
    }
}
