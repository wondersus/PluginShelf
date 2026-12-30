import Foundation
import Testing
@testable import RackCore

@Test func hostPreviewChecksBundleAncestorsWithFoundationExtensionRules() throws {
    let f = try Fixture()
    let suffixes = Set(["app", "framework", "bundle", "appex", "plugin", "kext"] + Format.allCases.map(\.suffix))
    let names = ["", ".", "..", ".app", "a.vst3.bak", "a.b.c", "x.KeXT", "a.app ", "a%2Eapp", "x\0.app",
                 "音.色", "A．app", "\u{301}Studio.app"] + suffixes.map { "Mäag.2." + $0.uppercased() }
    for prefix in [f.root.path + "/", f.root.path + "/artist.name//1.2/", "relative/"] {
        for name in names {
            for tail in ["", "/", "/child", "/\u{301}sub/Kit.vst3", "/sub/../file", "/a.app/x"] {
                let path = prefix + name + tail
                let components = URL(fileURLWithPath: path).deletingLastPathComponent().pathComponents
                let expected = components.contains { suffixes.contains(($0 as NSString).pathExtension.lowercased()) }
                #expect(Receipts.insideForeignBundle(path) == expected, "路径 \(String(reflecting: path))")
            }
        }
    }
}

@Test func hostPreviewDistinguishesDottedAncestorsFromPackageAndLinkBoundaries() throws {
    let f = try Fixture()
    let root = f.root.appendingPathComponent("Mäag.2/音色 1.0")
    let plugin = try f.plugin("Zulu 10.vst3", at: root)
    let nested = root.appendingPathComponent("Synth.2.ApP/Contents")
    _ = try f.plugin("Internal.vst3", at: nested)
    let alias = root.appendingPathComponent("Folder.alias")
    try f.fm.createSymbolicLink(at: alias, withDestinationURL: nested)
    let link = root.appendingPathComponent("Zulu 9.vst3")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: plugin)
    let plan = try Vault(f.layout).hostPreview(customRoots: [root.path, nested.path], protected: [])
    #expect(plan.files.map(\.path) == [link.path, plugin.path])
    #expect(plan.files.first?.identity.isLink == true)
    #expect(plan.notices.contains { $0.contains(alias.path) })
    #expect(plan.notices.contains { $0.contains(nested.path) })
}
