import Foundation
@testable import InstallerShelfCore
import Testing

@Test func zipReadsSmallMembersByTheirLiteralNames() throws {
    let fixture = try ShelfFixture()
    let name = "Members.zip"
    let manifest = "合奏 [混音].appex/Contents/Info.plist"
    let package = "Unit?.pkg"
    let manifestBody = "sample manifest"
    let packageBody = String(repeating: "compressed fixture\n", count: 100)
    try fixture.zip(name, entries: [manifest: manifestBody, package: packageBody],
                    links: ["Alias.pkg": package])
    let directory = try DiskDirectory(fixture.downloads)
    let info = try #require(try directory.info(name))
    let result = ZipInstaller.readSmallMembers(in: directory, name: name, info: info, requested: [
        manifest: Int64(manifestBody.utf8.count), package: Int64(packageBody.utf8.count),
        "Alias.pkg": Int64(package.utf8.count), "Missing.pkg": 12, "Too large.pkg": 1_048_576
    ], deadline: .now + .seconds(2))
    #expect(result == [manifest: Data(manifestBody.utf8), package: Data(packageBody.utf8)])
    #expect(ZipInstaller.readSmallMembers(in: directory, name: name, info: info,
                                        requested: [package: 2], deadline: .now + .seconds(2)).isEmpty)
    #expect(ZipInstaller.readSmallMembers(in: directory, name: name, info: info,
                                        requested: [package: Int64(packageBody.utf8.count)], deadline: .now).isEmpty)
}

@Test func zip64ReadsActualMemberSizeFromTheCentralExtraField() throws {
    let fixture = try ShelfFixture()
    let name = "Delivery.zip"
    let package = "Unit.pkg"
    let payload = "zip64 fixture"
    let url = try fixture.zip(name, entries: [package: payload])
    var archive = try Data(contentsOf: url)
    let end = archive.count - 22
    func integer<T: FixedWidthInteger>(at offset: Int) -> T {
        T(littleEndian: archive.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) })
    }
    func write<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) {
            archive.replaceSubrange(offset..<(offset + $0.count), with: $0)
        }
    }
    let directoryOffset = Int(integer(at: end + 16) as UInt32)
    let oldDirectorySize: UInt32 = integer(at: end + 12)
    let nameLength = Int(integer(at: directoryOffset + 28) as UInt16)
    let oldExtraLength: UInt16 = integer(at: directoryOffset + 30)
    var zip64 = Data()
    withUnsafeBytes(of: UInt16(1).littleEndian) { zip64.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt16(8).littleEndian) { zip64.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt64(payload.utf8.count).littleEndian) { zip64.append(contentsOf: $0) }
    write(UInt16(45), at: directoryOffset + 6)
    write(UInt32.max, at: directoryOffset + 24)
    write(oldExtraLength + UInt16(zip64.count), at: directoryOffset + 30)
    write(oldDirectorySize + UInt32(zip64.count), at: end + 12)
    archive.insert(contentsOf: zip64, at: directoryOffset + 46 + nameLength)
    try archive.write(to: url)

    let directory = try DiskDirectory(fixture.downloads)
    let info = try #require(try directory.info(name))
    var sizes: [String: Int64] = [:]
    #expect(ZipInstaller.visit(in: directory, name: name, info: info) { path, size, _ in sizes[path] = size })
    #expect(sizes == [package: Int64(payload.utf8.count)])
    let contents = ZipInstaller.readSmallMembers(in: directory, name: name, info: info,
                                                requested: sizes, deadline: .now + .seconds(2))
    #expect(contents[package] == Data(payload.utf8))
}

@Test func packageReadsUnicodeComponentMetadataInProcess() throws {
    let fixture = try ShelfFixture()
    let root = fixture.base.appendingPathComponent("Payload")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: root.appendingPathComponent("Tone"))
    let component = fixture.downloads.appendingPathComponent("合奏.pkg")
    let suite = fixture.downloads.appendingPathComponent("Suite.pkg")
    func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
    try run("/usr/bin/pkgbuild", ["--root", root.path, "--identifier", "test.shelf.unicode",
                                 "--install-location", "/Library/Audio/Plug-Ins/VST3/Tone.vst3/Contents/MacOS",
                                 component.path])
    try run("/usr/bin/productbuild", ["--package", component.path, suite.path])
    let file = try FileHandle(forReadingFrom: suite)
    defer { try? file.close() }
    let metadata = try #require(PackageArchiveMetadata.read(file, deadline: .now + .seconds(2), normalize: { $0 }))
    #expect(metadata.members.keys.contains { $0.contains("合奏.pkg") && $0.hasSuffix("/PackageInfo") })
    #expect(metadata.members.keys.contains { $0.contains("合奏.pkg") && $0.hasSuffix("/Bom") })
}
