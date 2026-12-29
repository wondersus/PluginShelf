import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

@MainActor @Test func visibleChecksAndReviewDriveTheArchiveAction() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Alpha.dmg")
    try fixture.file("Beta.pkg")
    try fixture.file("Release/Installer.pkg")
    try fixture.zip("Desk Installer.zip", entries: ["Desk.pkg": "installer"])
    try fixture.rar("Desk Installer.rar", contents: .legacyInstaller)
    try fixture.sevenZip("Desk Installer.7z", entries: ["Desk.dmg": "installer"])
    try fixture.zip("Sound Library.zip", entries: ["Clip.wav": "audio"])
    try fixture.file("Signed Tools.xip")
    try fixture.file("System Image.iso")
    let model = ShelfModel(store: fixture.store)
    #expect(await model.readSnapshot())
    #expect(model.checkedItems.count == 6)
    model.format = .compressed
    #expect(Set(model.checkedItems.map(\.name)) == ["Desk Installer.zip", "Desk Installer.rar", "Desk Installer.7z"])
    for (format, name) in [(ShelfFormat.zip, "Desk Installer.zip"), (.rar, "Desk Installer.rar"), (.sevenZip, "Desk Installer.7z")] {
        model.format = format
        #expect(model.format.category == .compressed)
        #expect(model.checkedItems.map(\.name) == [name])
    }
    model.format = .all

    model.query = "Alpha"
    #expect(model.checkedItems.map(\.name) == ["Alpha.dmg"])
    model.archiveChecked()
    try await waitForWork(model)
    #expect(model.snapshot?.archived.map(\.name) == ["Alpha.dmg"])

    model.query = ""
    model.format = .compressed
    model.scope = .review
    #expect(model.format == .compressed)
    #expect(Set(model.visibleItems.map(\.name)) == ["Sound Library.zip", "Signed Tools.xip"])
    #expect(model.checkedItems.isEmpty)
    model.format = .other
    #expect(model.visibleItems.isEmpty)
    model.format = .iso
    #expect(model.visibleItems.map(\.name) == ["System Image.iso"])
    model.format = .zip
    let manual = try #require(model.visibleItems.first)
    model.setChecked(true, for: manual)
    model.archiveChecked()
    try await waitForWork(model)
    #expect(Set(model.snapshot?.archived.map(\.name) ?? []) == ["Alpha.dmg", "Sound Library.zip"])

    let batch = try #require(model.notice?.batchID)
    model.page = .archive
    model.format = .compressed
    #expect(model.visibleItems.map(\.name) == ["Sound Library.zip"])
    model.page = .inbox
    model.format = .zip
    model.restore(batchID: batch)
    try await waitForWork(model)
    #expect(model.snapshot?.archived.map(\.name) == ["Alpha.dmg"])
    #expect(model.visibleItems.map(\.name) == ["Sound Library.zip"])
    #expect(model.checkedItems.isEmpty)
}

@MainActor @Test func isoFilterSeparatesImagesAndKeepsReviewAcrossArchiveAndRestore() async throws {
    let f = try ShelfFixture()
    try f.file("Keys.dmg")
    let image = try f.file("Studio.ISO", contents: "original")
    try f.file("Library.iSo")
    try f.file("Empty.iso", contents: "")
    try f.file("Pending.iso")
    try f.file("Pending.iso.random.part")
    try f.file("Folder.iso/Setup.pkg")
    try f.file("Samples/Library.iso")
    try FileManager.default.createSymbolicLink(at: f.downloads.appendingPathComponent("Alias.iso"), withDestinationURL: image)
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    #expect(ShelfFormat.categories.map(\.rawValue) == ["全部格式", "音频插件", "DMG", "ISO", "PKG", "压缩包", "文件夹", "其他"])
    #expect(model.visibleFileIDs == ["Folder.iso", "Keys.dmg"])
    #expect(model.snapshot?.pendingDownloads == 2)
    model.chooseCategory(.iso)
    #expect(model.scope == .review && model.checkedItems.isEmpty)
    #expect(model.visibleFileIDs == ["Library.iSo", "Studio.ISO"])
    #expect(model.visibleItems.allSatisfy { $0.isDiskImage && $0.format == "ISO" && $0.needsReview })
    #expect(model.busy == nil && model.activeRecognition == nil)
    model.chooseCategory(.disk)
    #expect(model.scope == .ready && model.visibleFileIDs == ["Keys.dmg"])
    model.chooseCategory(.iso)
    model.query = "studio"
    let item = try #require(model.visibleItems.first)
    #expect(item.name == "Studio.ISO")
    model.setChecked(true, for: item)
    model.archiveChecked()
    try await waitForWork(model)
    let batch = try #require(model.notice?.batchID)
    model.page = .archive
    for format in [ShelfFormat.disk, .other, .compressed] {
        model.chooseCategory(format)
        #expect(model.visibleItems.isEmpty)
    }
    model.chooseCategory(.iso)
    #expect(model.visibleFileIDs == ["Studio.ISO"] && model.visibleItems.first?.kind == .diskImage)
    try f.file("Studio.ISO", contents: "collision")
    model.restore(batchID: batch)
    try await waitForWork(model)
    #expect(model.notice?.issues.count == 1)
    #expect(try f.contents("Studio.ISO") == "collision")
    #expect(try f.contents("Studio.ISO", archived: true) == "original")
    try FileManager.default.removeItem(at: image)
    model.restore(batchID: batch)
    try await waitForWork(model)
    #expect(try f.contents("Studio.ISO") == "original")
    model.page = .inbox
    model.chooseCategory(.iso)
    #expect(model.visibleFileIDs == ["Library.iSo", "Studio.ISO"] && model.checkedItems.isEmpty)
    let kept = try #require(model.visibleItems.first)
    model.toggleRetained(kept)
    try await waitForWork(model)
    model.scope = .kept
    #expect(model.format == .iso && model.visibleFileIDs == [kept.name] && model.checkedItems.isEmpty)
    model.scope = .ready
    #expect(model.format == .all && model.visibleFileIDs == ["Folder.iso", "Keys.dmg"])
}

@MainActor
private func waitForWork(_ model: ShelfModel) async throws {
    for _ in 0..<100 {
        guard model.busy != nil else { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.busy == nil)
}

@MainActor @Test func installerSortUsesBytesAndDatesAndKeepsCheckedIdentities() async throws {
    let f = try ShelfFixture()
    let small = try f.file("Kit 2.pkg", contents: "small")
    let large = try f.file("Kit 10.pkg", contents: String(repeating: "x", count: 2000))
    try f.file("Folder/Setup.pkg")
    for (url, time) in [(small, 200.0), (large, 100.0)] {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: url.path)
    }
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    let item = try #require(model.visibleItems.first { $0.id == large.lastPathComponent })
    model.selectedItemID = item.id
    model.setChecked(false, for: item)
    model.order = .largest
    #expect(model.visibleItems.map(\.name) == ["Kit 10.pkg", "Kit 2.pkg", "Folder"])
    model.fileSort.order = .forward
    #expect(model.visibleItems.map(\.name) == ["Kit 2.pkg", "Kit 10.pkg", "Folder"])
    model.order = .recent
    #expect(model.visibleItems.filter { $0.bytes != nil }.map(\.name) == ["Kit 2.pkg", "Kit 10.pkg"])
    model.order = .checked
    #expect(model.visibleItems.last?.id == item.id)
    model.fileSort.order = .forward
    #expect(model.visibleItems.first?.id == item.id && model.selectedItemID == item.id)
    #expect(!model.checkedItems.contains { $0.id == item.id })

    model.order = .name
    #expect(model.visibleFileIDs == ["Folder", "Kit 2.pkg", "Kit 10.pkg"])
    #expect(model.visibleCheckedCount == 2 && model.visibleEligibleCount == 3)
    model.page = .archive
    #expect(model.visibleFileIDs.isEmpty && model.visibleCheckedCount == 0)
    model.setChecked(true, for: item)
    model.page = .inbox
    model.query = "Kit"
    #expect(model.visibleFileIDs == ["Kit 2.pkg", "Kit 10.pkg"])
    #expect(model.visibleCheckedCount == 2 && model.visibleEligibleCount == 2)
}
