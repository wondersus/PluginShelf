import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

@MainActor @Test func installerSelectAllUsesOnlyVisibleFilesAndNeverInverts() async throws {
    let fixture = try ShelfFixture()
    for name in ["Studio.pkg", "Keys.pkg", "Studio.iso", "Other.ISO", "Review.xip", "Kept.iso"] {
        try fixture.file(name)
    }
    let kept = try #require(try await fixture.store.snapshot().downloads.first { $0.name == "Kept.iso" })
    try await fixture.store.setRetained(true, item: kept)
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let downloads = try #require(model.snapshot).downloads
    model.order = .checked
    for scope in ShelfScope.allCases {
        for format in [ShelfFormat.all, .iso, .package, .compressed] {
            for query in ["", "Studio", "Review", "missing"] {
                model.scope = scope
                model.format = format
                model.query = query
                for item in downloads { model.setChecked(false, for: item) }
                let visible = model.visibleItems.filter { !$0.isRetained }
                let ready = visible.filter { !$0.needsReview }
                let mixed = !ready.isEmpty && ready.count < visible.count
                let target = Set(visible.map(\.id))
                let hidden = downloads.first { !$0.isRetained && !model.visibleFileIDs.contains($0.id) }
                if let hidden { model.setChecked(true, for: hidden) }
                let expected: InstallerCheckAction? = visible.isEmpty ? nil :
                    mixed ? .selectReady : ready.isEmpty ? .selectReview : .selectAll
                try #require(model.visibleCheckAction == expected)
                try #require(model.canIncludeReview == mixed)
                if mixed {
                    model.checkVisible(.toggle)
                    try #require(Set(model.checkedItems.map(\.id)) == Set(ready.map(\.id)))
                    try #require(model.visibleCheckAction == .clear && model.canIncludeReview)
                }
                model.checkVisible(.selectAll)
                try #require(Set(model.checkedItems.map(\.id)) == target)
                let revision = model.fileContentRevision
                model.checkVisible(.selectAll)
                try #require(model.fileContentRevision == revision)
                try #require(Set(model.checkedItems.map(\.id)) == target)
                try #require(!model.canIncludeReview && !model.isChecked(kept))
                if !visible.isEmpty {
                    try #require(model.visibleCheckAction == .clear)
                    model.checkVisible(.toggle)
                    try #require(model.checkedItems.isEmpty)
                }
                if let hidden { try #require(model.isChecked(hidden)) }
            }
        }
    }
}

@MainActor @Test func installerExplicitBulkReviewTracksFileRevisionAndAudioSelection() async throws {
    let fixture = try ShelfFixture()
    let image = try fixture.file("Studio.iso")
    try fixture.file("Keys.clap/Contents/MacOS/Keys")
    try fixture.file("Tools.pkg")
    try fixture.archiveFile("Archived.pkg")
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    model.checkVisible(.selectAll)
    #expect(model.visibleCheckedCount == 3)
    try Data("different content".utf8).write(to: image)
    try #require(await model.readSnapshot())
    #expect(!model.checkedItems.contains { $0.name == "Studio.iso" })
    let plugin = try #require(model.visibleItems.first { $0.name == "Keys.clap" })
    await model.checkAudio(plugin, on: .inbox)
    model.format = .audioPlugins
    try #require(model.visibleCheckAction == .selectAll && model.checkedItems.isEmpty)
    model.checkVisible(.selectAll)
    model.checkVisible(.selectAll)
    #expect(model.checkedItems.map(\.id) == [plugin.id])
    model.checkVisible(.toggle)
    model.format = .all
    #expect(model.isChecked(plugin))
    model.page = .archive
    let revision = model.fileContentRevision
    model.checkVisible(.selectAll)
    #expect(model.visibleCheckAction == nil && model.checkedItems.isEmpty && model.fileContentRevision == revision)
}
