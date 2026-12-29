import Foundation

enum InstallerScanner {
    private static let temporaryExtensions: Set<String> = [
        "crdownload", "download", "part", "partial", "opdownload", "filepart", "aria2"
    ]
    // An image can contain arbitrary user data. Keep ISO opt-in even though it shares DMG's inspector.
    private static let containerKinds: [String: InstallerKind] = [
        "zip": .compressed, "rar": .compressed, "7z": .compressed, "xip": .compressed, "iso": .diskImage
    ]
    private static let opaqueBundles: Set<String> = [
        "app", "appex", "bundle", "component", "framework", "kext", "logicx", "mpkg", "musiclibrary", "photoslibrary",
        "pkg", "playground", "plugin", "rtfd", "sparsebundle", "vst", "vst3", "xcarchive", "xcodeproj", "xcworkspace", "xpc"
    ]
    private static let skippedDirectories: Set<String> = ["__MACOSX", "node_modules"]
    private static let folderDepth = 3
    private static let folderEntryLimit = 1_500

    static func downloads(_ root: DiskDirectory, kept: Set<FileIdentity>,
                          selectedNames: Set<String>? = nil) throws -> (items: [InstallerItem], pending: Int) {
        let names = try root.names()
        let temporary = PendingDownloads(names)
        var pending = temporary.count
        var items: [InstallerItem] = []
        for name in names where name != ShelfLocations.archiveName && !temporary.matches(name) {
            try Task.checkCancellation()
            if let selectedNames, !selectedNames.contains(name) { continue }
            guard let info = try? root.info(name), info.identity.device == root.device else { continue }
            let suffix = suffix(of: name)
            let kind: InstallerKind
            let reason: MatchReason
            if let recognized = installerKind(for: name, suffix: suffix, info: info, in: root) {
                if info.isRegular && info.size == 0 { pending += 1; continue }
                kind = recognized
                reason = recognized == .pluginBundle ? .reviewPluginBundle : .fileExtension
            } else if info.isRegular, let containerKind = containerKinds[suffix] {
                if info.size == 0 { pending += 1; continue }
                kind = containerKind
                if let format = CompressedInstallerFormat(rawValue: suffix),
                   let match = format.find(in: root, name: name, info: info) {
                    reason = .containsInstaller(match.path, needsReview: false)
                } else {
                    reason = .reviewArchive
                }
            } else if info.isDirectory, mayInspect(name, suffix: suffix), let child = try? root.child(name) {
                var remaining = folderEntryLimit
                var match = FolderMatch()
                inspect(child, levels: folderDepth, remaining: &remaining, match: &match)
                guard let evidence = match.installer else { continue }
                if match.hasPartialDownload { pending += 1; continue }
                kind = .folder
                reason = .containsInstaller(evidence.path, needsReview: evidence.needsReview || match.incomplete)
            } else {
                continue
            }
            items.append(InstallerItem(name: name, kind: kind, reason: reason, isRetained: kept.contains(info.identity),
                                       origin: nil, disk: info))
        }
        try Task.checkCancellation()
        return (items, pending)
    }

    private struct ArchiveKey: Hashable {
        let name: String
        let identity: FileIdentity
    }

    static func archived(_ root: DiskDirectory, history: [ArchiveBatch], selectedNames: Set<String>? = nil) throws -> [InstallerItem] {
        var origins: [ArchiveKey: ArchiveOrigin] = [:]
        for batch in history.reversed() {
            for entry in batch.entries where entry.status == .archived {
                if let selectedNames, !selectedNames.contains(entry.archivedName) { continue }
                let key = ArchiveKey(name: entry.archivedName, identity: entry.identity)
                origins[key] = ArchiveOrigin(
                    batchID: batch.id, entryID: entry.id, originalName: entry.originalName, date: batch.date)
            }
        }
        return try root.names().compactMap { name in
            try Task.checkCancellation()
            if let selectedNames, !selectedNames.contains(name) { return nil }
            guard let info = try? root.info(name), info.identity.device == root.device,
                  info.isRegular || info.isDirectory else { return nil }
            let suffix = suffix(of: name)
            let kind = installerKind(for: name, suffix: suffix, info: info, in: root)
                ?? (info.isDirectory ? .folder : containerKinds[suffix] ?? .other)
            let origin = origins[ArchiveKey(name: name, identity: info.identity)]
            return InstallerItem(name: name, kind: kind, reason: .existingArchiveItem, isRetained: false,
                                 origin: origin, disk: info)
        }
    }

    private static func installerKind(for name: String, suffix: String, info: DiskInfo, in parent: DiskDirectory) -> InstallerKind? {
        switch suffix {
        case "dmg" where info.isRegular: return .diskImage
        case "pkg", "mpkg": return info.isRegular || info.isDirectory ? .package : nil
        case "app" where info.isDirectory: return .application
        default: return info.isDirectory && AudioEvidence.isLoosePlugin(named: name, in: parent) ? .pluginBundle : nil
        }
    }

    private static func suffix(of name: String) -> String { (name as NSString).pathExtension.lowercased() }

    private static func mayInspect(_ name: String, suffix: String) -> Bool {
        !opaqueBundles.contains(suffix) && !skippedDirectories.contains(name) && name != ShelfLocations.archiveName
    }

    private struct FolderMatch {
        var installer: (path: String, needsReview: Bool)?
        var hasPartialDownload = false
        var incomplete = false
        var archiveChecksRemaining = 12
    }

    private static func inspect(_ directory: DiskDirectory, prefix: String = "", levels: Int, remaining: inout Int,
                                match: inout FolderMatch) {
        guard remaining > 0, let names = try? directory.names(limit: remaining + 1) else {
            match.incomplete = true
            return
        }
        let visible = names.prefix(remaining).sorted()
        if visible.count < names.count { match.incomplete = true }
        remaining -= visible.count
        let temporary = PendingDownloads(visible)
        match.hasPartialDownload = match.hasPartialDownload || temporary.count > 0
        var subfolders: [String] = []
        var archives: [(name: String, info: DiskInfo, format: CompressedInstallerFormat)] = []
        for name in visible where !temporary.matches(name) {
            guard let info = try? directory.info(name), info.identity.device == directory.device else { continue }
            let suffix = suffix(of: name)
            if let kind = installerKind(for: name, suffix: suffix, info: info, in: directory) {
                if info.isRegular && info.size == 0 { match.hasPartialDownload = true }
                else {
                    let needsReview = !prefix.isEmpty || kind == .pluginBundle
                    if match.installer == nil || (match.installer?.needsReview == true && !needsReview) {
                        match.installer = (prefix + name, needsReview)
                    }
                }
            } else if info.isRegular, info.size > 0, let format = CompressedInstallerFormat(rawValue: suffix) {
                archives.append((name, info, format))
            } else if levels > 1, info.isDirectory, mayInspect(name, suffix: suffix) {
                subfolders.append(name)
            }
        }
        if match.installer == nil && !match.hasPartialDownload {
            for archive in archives.prefix(match.archiveChecksRemaining) {
                match.archiveChecksRemaining -= 1
                if let evidence = archive.format.find(in: directory, name: archive.name, info: archive.info) {
                    match.installer = (prefix + archive.name + " › " + evidence.path, !prefix.isEmpty)
                    break
                }
            }
        }
        for name in subfolders where !match.hasPartialDownload {
            guard let child = try? directory.child(name) else {
                match.incomplete = true
                continue
            }
            inspect(child, prefix: prefix + name + "/", levels: levels - 1, remaining: &remaining, match: &match)
        }
    }

    private struct PendingDownloads {
        private(set) var count = 0
        private var temporaryNames: Set<String> = []
        private var bases: Set<String> = []

        init(_ names: some Sequence<String>) {
            for name in names {
                let extensionName = suffix(of: name)
                guard temporaryExtensions.contains(extensionName) else { continue }
                count += 1
                temporaryNames.insert(name)
                let stem = ((name as NSString).deletingPathExtension as NSString)
                bases.insert(stem.lowercased)
                // Firefox may add a random component before the .part suffix.
                if extensionName == "part",
                   !stem.pathExtension.isEmpty,
                   ["dmg", "pkg", "mpkg", "zip", "rar", "7z", "xip", "iso"].contains(suffix(of: stem.deletingPathExtension)) {
                    bases.insert(stem.deletingPathExtension.lowercased())
                }
            }
        }

        func matches(_ name: String) -> Bool {
            temporaryNames.contains(name) || (!bases.isEmpty && bases.contains(name.lowercased()))
        }
    }
}
