import Foundation
import Testing
@testable import RackCore

@Test func scanningUsesTheCreationDateOfEachPluginEntry() throws {
    let fixture = try Fixture()
    let bundle = try fixture.plugin()
    let legacyRoot = fixture.layout.root(.vst2, user: true)
    try fixture.fm.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
    let file = legacyRoot.appendingPathComponent("Legacy.vst")
    try Data("fixture".utf8).write(to: file)
    let link = bundle.deletingLastPathComponent().appendingPathComponent("Linked.vst3")
    try fixture.fm.createSymbolicLink(at: link, withDestinationURL: bundle)

    let found = scan(fixture.layout).plugins
    #expect(found.count == 3)
    for url in [bundle, file, link] {
        let plugin = try #require(found.first { $0.path == url.path })
        let expectedDate = try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        if let expectedDate {
            let actualDate = try #require(plugin.metadata?.fileCreated)
            #expect(abs(actualDate.timeIntervalSince(expectedDate)) < 0.000_001)
        } else {
            #expect(plugin.metadata?.fileCreated == nil)
        }
        if url == link {
            #expect(plugin.link && plugin.bundleID.isEmpty)
        }
    }
}

@Test func compiledFormatAndTypeTermsPreservePartialMatchesAndExclusions() {
    let instrument = CatalogOverride(kind: .instrument)
    let effect = CatalogOverride(kind: .effect)
    let legacy = CatalogItem(searchPlugin(.vst2), override: instrument)
    let modern = CatalogItem(searchPlugin(.vst3), override: effect)
    let unrelated = CatalogItem(searchPlugin(.aax), override: effect)
    let bothFormats = CatalogQuery("格式:ＶＳＴ")
    #expect([legacy, modern, unrelated].filter(bothFormats.matches).map(\.plugin.format) == [.vst2, .vst3])
    let effects = CatalogQuery("类型:效果 -format:aax")
    #expect([legacy, modern, unrelated].filter(effects.matches).map(\.plugin.format) == [.vst3])
    #expect(CatalogQuery("type:sy").matches(legacy))
}

@Test func receiptDetailKeepsSharedPreferencesAndDoesNotFollowLinkedMetadata() throws {
    let fixture = try Fixture()
    let selected = try fixture.plugin()
    let otherOwner = try fixture.plugin("Another Echo.vst3")
    let user = fixture.layout.libraries[0]
    let preference = user.appendingPathComponent("Preferences/test.echo.plist")
    try fixture.fm.createDirectory(at: preference.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: preference)
    let receipt = Receipt(id: "org.pluginshelf.test.echo", version: "1.2", date: nil, base: user.path,
                          plugins: [selected.path])
    let reader = Receipts(query: { arguments in
        guard arguments == ["--files", receipt.id] else { throw ShelfError("Unexpected query") }
        return Data("Audio/Plug-Ins/VST3/Echo.vst3/Contents/Info.plist".utf8)
    })

    let shared = try reader.details(receipt, layout: fixture.layout)
    #expect(shared.candidates.map(\.path) == [selected.path])
    #expect(shared.retained == ["其他在装插件使用此偏好标识  " + preference.path])

    try fixture.fm.removeItem(at: otherOwner)
    let soleOwner = try reader.details(receipt, layout: fixture.layout)
    #expect(soleOwner.candidates.first { $0.path == preference.path }?.role == .preference)

    let unreadableRoot = fixture.layout.root(.clap, user: true)
    try fixture.fm.createDirectory(at: unreadableRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: unreadableRoot)
    let incomplete = try reader.details(receipt, layout: fixture.layout)
    #expect(incomplete.candidates.map(\.path) == [selected.path])
    #expect(incomplete.retained == ["无法核对所有插件是否共用此偏好标识  " + preference.path])
    try fixture.fm.removeItem(at: unreadableRoot)

    let contents = selected.appendingPathComponent("Contents")
    let outside = fixture.root.appendingPathComponent("LinkedContents")
    try fixture.fm.moveItem(at: contents, to: outside)
    try fixture.fm.createSymbolicLink(at: contents, withDestinationURL: outside)
    let linkedMetadata = try reader.details(receipt, layout: fixture.layout)
    #expect(linkedMetadata.candidates.map(\.path) == [selected.path])
}

private func searchPlugin(_ format: Format) -> Plugin {
    Plugin(path: "/Fixture/Echo." + format.suffix, name: "Echo", format: format, scope: "当前用户",
           version: "1.2", bundleID: "org.pluginshelf.fixture", modified: .distantPast, link: false)
}
