import CryptoKit
import Foundation

/// A bookmark locates the folder. The separate identifier names its journal and checks the opened root.
public struct ManagedInstallerFolder: Codable, Sendable {
    private let path: String
    private let bookmark: Data?
    private let identifier: String

    public init(_ url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let directory = try DiskDirectory(root)
        path = root.path
        identifier = directory.journalIdentifier(at: root)
        bookmark = (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }

    public func locations(relativeTo defaults: ShelfLocations) -> ShelfLocations? {
        let parts = identifier.split(separator: "-", maxSplits: 1)
        guard path.hasPrefix("/"), parts.count == 2, ["volume", "path"].contains(parts[0]),
              parts[1].utf8.count == 64, parts[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var stale = false
        let resolved = bookmark.flatMap { data in
            let quiet: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
            return (try? URL(resolvingBookmarkData: data, options: quiet.union(.withSecurityScope), relativeTo: nil, bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: data, options: quiet, relativeTo: nil, bookmarkDataIsStale: &stale))
        }
        let url = resolved ?? URL(fileURLWithPath: path, isDirectory: true)
        let records = defaults.stateDirectory.appendingPathComponent("ManagedFolders", isDirectory: true)
        let stateDirectory = records.appendingPathComponent(identifier, isDirectory: true)
        var locations = ShelfLocations(downloads: url, stateDirectory: stateDirectory, archiveNamespace: defaults.archiveNamespace)
        locations.expectedFolderID = identifier
        return locations
    }
}

extension DiskDirectory {
    func journalIdentifier(at url: URL) -> String {
        let volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        let prefix: String
        let value: String
        if let volume, identity.inode != 0 {
            prefix = "volume-"
            value = "\(volume):\(identity.inode):\(identity.birthSeconds):\(identity.birthNanoseconds)"
        } else {
            // Some network volumes do not expose a persistent volume UUID.
            prefix = "path-"
            value = url.standardizedFileURL.path
        }
        return prefix + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
