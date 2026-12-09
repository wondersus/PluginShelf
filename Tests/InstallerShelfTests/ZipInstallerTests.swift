import Foundation
import InstallerShelfCore
import Testing

@Test func zipDirectoryIdentifiesInstallersWithoutPromotingOrdinaryArchives() async throws {
    let fixture = try ShelfFixture()
    try fixture.zip("Installer.zip", entries: ["Setup.pkg": "installer", "安装说明.txt": "readme"])
    try fixture.zip("Wrapped.ZIP", entries: ["Release/Studio.DMG": "disk image"])
    try fixture.zip("Portable.zip", entries: ["Recorder.app/Contents/Info.plist": "plist"])
    try fixture.zip("Bundled.zip", entries: ["Legacy.mpkg/Contents/Info.plist": "package plist"])
    try fixture.zip("Deep.zip", entries: ["Backup/Versions/Studio.dmg": "disk image"])
    try fixture.zip("Media.zip", entries: ["Demo/Notes.txt": "notes", "__MACOSX/OnlyMetadata.pkg": "metadata"])
    try fixture.zip("Link.zip", entries: ["Readme.txt": "notes"], links: ["Shortcut.pkg": "Readme.txt"])
    try fixture.file("Invalid.zip", contents: "Install.pkg only appears in plain text")
    try fixture.zip("Release Folder/Payload.zip", entries: ["Setup.pkg": "installer"])
    try fixture.zip("Still Downloading.zip", entries: ["Setup.pkg": "installer"])
    try fixture.file("Still Downloading.zip.crdownload")

    let snapshot = try await fixture.store.snapshot()
    let items = Dictionary(uniqueKeysWithValues: snapshot.downloads.map { ($0.name, $0) })
    #expect(items["Installer.zip"]?.reason == .containsInstaller("Setup.pkg", needsReview: false))
    #expect(items["Wrapped.ZIP"]?.reason == .containsInstaller("Release/Studio.DMG", needsReview: false))
    #expect(items["Portable.zip"]?.reason == .containsInstaller("Recorder.app", needsReview: false))
    #expect(items["Bundled.zip"]?.reason == .containsInstaller("Legacy.mpkg", needsReview: false))
    #expect(items["Deep.zip"]?.reason == .containsInstaller("Backup/Versions/Studio.dmg", needsReview: false))
    #expect(items["Release Folder"]?.reason == .containsInstaller("Payload.zip › Setup.pkg", needsReview: false))
    #expect(items["Media.zip"]?.reason == .reviewArchive)
    #expect(items["Link.zip"]?.reason == .reviewArchive)
    #expect(items["Invalid.zip"]?.reason == .reviewArchive)
    #expect(items["Still Downloading.zip"] == nil && snapshot.pendingDownloads == 1)
}

@Test(arguments: [32, 5_000, Int(UInt16.max)])
func zipDirectoryFindsTheRecordAcrossCommentLengths(length: Int) async throws {
    let fixture = try ShelfFixture()
    let url = try fixture.zip("Commented.zip", entries: ["Studio.pkg": "installer"])
    let file = try FileHandle(forUpdating: url)
    let end = try file.seekToEnd()
    try file.seek(toOffset: end - 2)
    try file.write(contentsOf: withUnsafeBytes(of: UInt16(length).littleEndian) { Data($0) })
    try file.write(contentsOf: Data(repeating: 0x41, count: length))
    try file.close()

    let snapshot = try await fixture.store.snapshot()
    #expect(snapshot.downloads.first?.reason == .containsInstaller("Studio.pkg", needsReview: false))
}

@Test func zip64CanFindACentralDirectoryPastFourGiB() async throws {
    let fixture = try ShelfFixture()
    let file = try fixture.zip("Large.zip", entries: ["Studio.pkg": "installer"])
    try moveDirectoryToZip64Offset(file)

    let snapshot = try await fixture.store.snapshot()
    let item = try #require(snapshot.downloads.first)
    #expect(item.bytes ?? 0 > Int64(UInt32.max))
    #expect(item.reason == .containsInstaller("Studio.pkg", needsReview: false))
}

@Test func archivingAndRestoringZipKeepsTheOriginalBytes() async throws {
    let fixture = try ShelfFixture()
    let file = try fixture.zip("Studio Installer.zip", entries: ["Studio.pkg": "installer", "说明.txt": "readme"])
    let original = try Data(contentsOf: file)
    let snapshot = try await fixture.store.snapshot()
    let item = try #require(snapshot.downloads.first)
    let archived = try await fixture.store.archive([item])
    let batch = try #require(archived.batchID)
    let archivedFile = fixture.locations.archive.appendingPathComponent(item.name)
    #expect(archived.count == 1 && archived.issues.isEmpty)
    #expect(try Data(contentsOf: archivedFile) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.locations.archive.path) == [item.name])

    let restored = try await fixture.store.restore(batchID: batch)
    #expect(restored.count == 1 && restored.issues.isEmpty)
    #expect(try Data(contentsOf: file) == original)
}

extension ShelfFixture {
    @discardableResult
    func zip(_ name: String, entries: [String: String], links: [String: String] = [:]) throws -> URL {
        try makeArchive(name, entries: entries, links: links, with: "/usr/bin/zip") { target in
            ["-q", "-r", "-y", target, "."]
        }
    }

    @discardableResult
    func sevenZip(_ name: String, entries: [String: String], links: [String: String] = [:]) throws -> URL {
        try makeArchive(name, entries: entries, links: links, with: "/usr/bin/bsdtar") { target in
            ["--format=7zip", "-cf", target, "."]
        }
    }

    private func makeArchive(_ name: String, entries: [String: String], links: [String: String],
                             with tool: String, arguments: (String) -> [String]) throws -> URL {
        let manager = FileManager.default
        let source = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        let target = downloads.appendingPathComponent(name)
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        for (path, contents) in entries {
            let file = source.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: file)
        }
        for (path, destination) in links {
            try manager.createSymbolicLink(atPath: source.appendingPathComponent(path).path, withDestinationPath: destination)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments(target.path)
        process.currentDirectoryURL = source
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0 && manager.fileExists(atPath: target.path))
        return target
    }
}

private func moveDirectoryToZip64Offset(_ url: URL) throws {
    let original = try Data(contentsOf: url)
    let end = original.count - 22
    let (oldOffset, entries) = original.withUnsafeBytes { bytes in
        (Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: end + 16, as: UInt32.self))),
         UInt64(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: end + 10, as: UInt16.self))))
    }
    let directory = original[oldOffset..<end]
    let offset = UInt64(UInt32.max) + 4_097
    let locatorTarget = offset + UInt64(directory.count)
    let file = try FileHandle(forUpdating: url)
    defer { try? file.close() }
    try file.truncate(atOffset: UInt64(oldOffset))
    try file.seek(toOffset: offset)
    try file.write(contentsOf: directory)

    var endRecords = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { endRecords.append(contentsOf: $0) }
    }
    append(UInt32(0x06064b50))
    append(UInt64(44))
    append(UInt16(45))
    append(UInt16(45))
    append(UInt32(0))
    append(UInt32(0))
    append(entries)
    append(entries)
    append(UInt64(directory.count))
    append(offset)

    append(UInt32(0x07064b50))
    append(UInt32(0))
    append(locatorTarget)
    append(UInt32(1))

    append(UInt32(0x06054b50))
    append(UInt16(0))
    append(UInt16(0))
    append(UInt16.max)
    append(UInt16.max)
    append(UInt32.max)
    append(UInt32.max)
    append(UInt16(0))
    try file.write(contentsOf: endRecords)
}
