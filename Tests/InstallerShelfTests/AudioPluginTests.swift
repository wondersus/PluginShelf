import Combine
import Foundation
@testable import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

private func runTool(_ executable: String, _ arguments: [String], in directory: URL? = nil) throws {
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: executable)
    tool.arguments = arguments
    tool.currentDirectoryURL = directory
    tool.standardOutput = FileHandle.nullDevice
    try tool.run()
    tool.waitUntilExit()
    try #require(tool.terminationStatus == 0)
}

private func buildPackage(_ fixture: ShelfFixture, name: String, files: [String], location: String = "/",
                          identifier: String = "test.installershelf." + UUID().uuidString) throws -> URL {
    let root = fixture.base.appendingPathComponent(UUID().uuidString)
    for file in files {
        let url = root.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("test fixture".utf8).write(to: url)
    }
    let output = fixture.downloads.appendingPathComponent(name)
    try runTool("/usr/bin/pkgbuild", ["--root", root.path, "--identifier", identifier,
                                     "--version", "1", "--install-location", location, output.path])
    return output
}

private func inspect(_ fixture: ShelfFixture, _ name: String, diskImage: Bool = false) async throws -> AudioPluginInspection {
    let snapshot = try await fixture.store.snapshot()
    let item = try #require(snapshot.downloads.first { $0.name == name })
    return await AudioPluginInspector().inspect(item, at: fixture.downloads.appendingPathComponent(name), includingDiskImage: diskImage)
}

private func plist(_ values: [String: Any]) throws -> String {
    let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    return try #require(String(data: data, encoding: .utf8))
}

@Test func identifiesRenamedComponentAndDistributionPackagesByPayloadAndNestedZIP() async throws {
    let f = try ShelfFixture()
    let component = try buildPackage(f, name: "Edition 4.pkg", files: [
        "Library/Audio/Plug-Ins/VST3/Delay.vst3/Contents/MacOS/Delay",
        "Library/Application Support/Avid/Audio/Plug-Ins/Delay.aaxplugin/Contents/MacOS/Delay"])
    let handle = try FileHandle(forReadingFrom: component)
    defer { try? handle.close() }
    let flat = try #require(PackageArchiveMetadata.read(handle, deadline: .now + .seconds(2), normalize: { $0 }))
    #expect(flat.members.keys.contains("PackageInfo") && flat.members.keys.contains("Bom"))
    let distribution = f.downloads.appendingPathComponent("Bundle.pkg")
    try runTool("/usr/bin/productbuild", ["--package", component.path, distribution.path])
    try runTool("/usr/bin/zip", ["-q", f.downloads.appendingPathComponent("Delivery.zip").path, component.lastPathComponent], in: f.downloads)
    for name in ["Edition 4.pkg", "Bundle.pkg", "Delivery.zip"] {
        let result = try await inspect(f, name)
        #expect(result.verdict == .confirmed && result.formats == ["AAX", "VST3"])
        #expect(result.evidence.contains(where: { $0.contains("Delay.vst3") }))
    }
    let unit = try buildPackage(f, name: "Unit.pkg", files: ["Echo.component/Contents/MacOS/Echo"],
                         location: "/Library/Audio/Plug-Ins/Components")
    #expect(try await inspect(f, "Unit.pkg").formats == ["AU"])
    let product = f.downloads.appendingPathComponent("Unit Suite.pkg")
    try runTool("/usr/bin/productbuild", ["--package", unit.path, product.path])
    #expect(try await inspect(f, "Unit Suite.pkg").formats == ["AU"])
    let suite = f.downloads.appendingPathComponent("Complete.pkg")
    try runTool("/usr/bin/productbuild", ["--package", component.path, "--package", unit.path, suite.path])
    let complete = try await inspect(f, "Complete.pkg")
    #expect(complete.formats == ["AAX", "AU", "VST3"], "组件包判断依据为 \(complete.evidence)")
    _ = try buildPackage(f, name: "Target.pkg", files: ["Contents/MacOS/Echo"],
                         location: "/Library/Audio/Plug-Ins/VST3/Echo.vst3")
    #expect(try await inspect(f, "Target.pkg").formats == ["VST3"])
    _ = try buildPackage(f, name: "Audio Editor.pkg", files: ["Applications/Editor.app/Contents/MacOS/Editor", "Media/Loop.wav"])
    #expect(try await inspect(f, "Audio Editor.pkg").verdict == .notFound)
}

@Test func nativePackageReaderBoundsDeclaredTableSize() throws {
    let fixture = try ShelfFixture()
    let package = try buildPackage(fixture, name: "Oversize table.pkg", files: ["Content.txt"])
    let writer = try FileHandle(forWritingTo: package)
    try writer.seek(toOffset: 16)
    try writer.write(contentsOf: Data(repeating: 255, count: 8))
    try writer.close()
    let reader = try FileHandle(forReadingFrom: package)
    defer { try? reader.close() }
    #expect(PackageArchiveMetadata.read(reader, deadline: .now + .seconds(2), normalize: { $0 }) == nil)
}

@Test func archiveAndBundleMetadataSeparatesAudioExtensionsFromOtherPlugInsAndSamples() async throws {
    let f = try ShelfFixture()
    let unit = try plist(["NSExtension": ["NSExtensionPointIdentifier": "com.apple.AudioUnit-UI"]])
    let camera = try plist(["CFBundleIdentifier": "test.video.component"])
    let otherExtension = try plist(["NSExtension": ["NSExtensionPointIdentifier": "com.apple.share-services"]])
    let clap = try plist(["CFBundleExecutable": "Grain", "CFBundlePackageType": "BNDL"])
    let formats = ["Mac/Keys.vst/Contents/MacOS/Keys": "bin", "Mac/Grain.clap/Contents/Info.plist": clap,
                   "Mac/Echo.dpm/Contents/MacOS/Echo": "bin", "App.app/Contents/PlugIns/Synth.appex/Contents/Info.plist": unit]
    try f.zip("Collection.zip", entries: formats)
    try f.sevenZip("Collection.7z", entries: formats)
    for name in ["Collection.zip", "Collection.7z"] {
        let result = try await inspect(f, name)
        #expect(result.verdict == .confirmed && result.formats == ["AUv3", "CLAP", "RTAS", "VST2"])
    }
    try f.file("Recorder.app/Contents/PlugIns/Synth.appex/Contents/Info.plist", contents: unit)
    #expect(try await inspect(f, "Recorder.app").formats == ["AUv3"])
    try f.file("Player.app/Contents/PlugIns/Share.appex/Contents/Info.plist", contents: otherExtension)
    try f.file("Player.app/Contents/Camera.component/Contents/Info.plist", contents: camera)
    #expect(try await inspect(f, "Player.app").verdict == .notFound)
    let au = try plist(["AudioComponents": [["type": "aufx", "name": "Chorus"]]])
    try f.zip("Chorus.zip", entries: ["Chorus.component/Contents/Info.plist": au])
    #expect(try await inspect(f, "Chorus.zip").formats == ["AU"])
    try f.zip("VST3 Samples.zip", entries: ["VST3/Loop.wav": "sample", "Guide.vst3.pdf": "manual", "Fake.vst3/Contents/Readme.txt": "note",
              "__MACOSX/Fake.vst3/Contents/MacOS/Fake": "metadata"],
              links: ["Fake.vst3/Contents/Info.plist": "Guide.vst3.pdf"])
    #expect(try await inspect(f, "VST3 Samples.zip").verdict == .notFound)
    try f.rar("Notes.rar", contents: .ordinary)
    #expect(try await inspect(f, "Notes.rar").verdict == .notFound)
    try f.rar("Split.rar", contents: .volume)
    #expect(try await inspect(f, "Split.rar").verdict == .unknown)
}

@Test func incompleteManifestsAndDocumentationCannotConfirmPlugIns() async throws {
    let fixture = try ShelfFixture()
    let camera = try plist(["AudioComponents": [["type": "abcd"]]])
    let plainBundle = try plist(["CFBundleName": "Documentation"])
    let invalidExecutable = try plist(["CFBundleExecutable": "../Readme", "CFBundlePackageType": "BNDL"])
    try fixture.zip("Documents.zip", entries: [
        "Tutorial.vst3/Contents/MacOS/README": "manual",
        "Empty.aaxplugin/Contents/MacOS/Empty": "",
        "Demo.clap/Contents/MacOS/Guide.pdf": "manual",
        "Sample.vst3/Contents/Info.plist": plainBundle,
        "Relative.clap/Contents/Info.plist": invalidExecutable,
        "Camera.component/Contents/Info.plist": camera
    ])
    try fixture.file("Tutorial.vst3/Contents/MacOS/README", contents: "manual")
    try fixture.file("Empty.aaxplugin/Contents/MacOS/Empty", contents: "")
    try fixture.file("Demo.clap/Contents/MacOS/Guide.pdf", contents: "manual")
    try fixture.file("Sample.vst3/Contents/Info.plist", contents: plainBundle)
    try fixture.file("Relative.clap/Contents/Info.plist", contents: invalidExecutable)
    try fixture.file("Camera.component/Contents/Info.plist", contents: camera)
    let items = try await fixture.store.snapshot().downloads
    #expect(items.map(\.name) == ["Documents.zip"])
    let documents = try await inspect(fixture, "Documents.zip")
    #expect(documents.verdict == .notFound && documents.isComplete)

    let pkg = try buildPackage(fixture, name: "Documentation.pkg", files: [
        "Library/Audio/Plug-Ins/VST3/Demo.vst3/Contents/MacOS/Guide.pdf"
    ])
    let scannedPackage = try await inspect(fixture, pkg.lastPathComponent)
    #expect(scannedPackage.verdict == .notFound && scannedPackage.isComplete)
}

@Test func readsNestedCompressedPayloadsWithoutPromotingCorruptContainers() async throws {
    let fixture = try ShelfFixture()
    try fixture.sevenZip("Payload.7z", entries: ["Keys.clap/Contents/MacOS/Keys": "fixture"])
    try fixture.file("Corrupt.zip", contents: "not another ZIP")
    let nested = fixture.downloads.appendingPathComponent("Nested.zip")
    let medium = fixture.downloads.appendingPathComponent("Medium.zip")
    try runTool("/usr/bin/zip", ["-q", medium.path, "Payload.7z"], in: fixture.downloads)
    try runTool("/usr/bin/zip", ["-q", nested.path, medium.lastPathComponent, "Corrupt.zip"], in: fixture.downloads)

    let complete = try await inspect(fixture, medium.lastPathComponent)
    #expect(complete.verdict == .confirmed && complete.formats == ["CLAP"] && complete.isComplete)
    let partial = try await inspect(fixture, nested.lastPathComponent)
    #expect(partial.verdict == .confirmed && partial.formats == ["CLAP"] && !partial.isComplete)
    #expect(partial.evidence.contains { $0.contains("Medium.zip › Payload.7z › Keys.clap") })
    let corrupt = try await inspect(fixture, "Corrupt.zip")
    #expect(corrupt.verdict == .unknown && !corrupt.isComplete)
}

@Test func untypedPackageFallbackDoesNotConfirmDirectoriesOrAliasesAsPlugIns() async throws {
    let fixture = try ShelfFixture()
    let payload = fixture.base.appendingPathComponent("Payload")
    let bundle = payload.appendingPathComponent("Library/Audio/Plug-Ins/Components/Camera.component/Contents/MacOS")
    let fm = FileManager.default
    try fm.createDirectory(at: bundle.appendingPathComponent("Unrelated Folder"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: bundle.appendingPathComponent("Alias").path, withDestinationPath: "Unrelated Folder")
    try Data("notes".utf8).write(to: payload.appendingPathComponent("Notes.txt"))
    let typed = fixture.downloads.appendingPathComponent("With Inventory.pkg")
    try runTool("/usr/bin/pkgbuild", ["--root", payload.path, "--identifier", "test.pluginshelf.untyped",
        "--install-location", "/", typed.path])
    let expanded = fixture.base.appendingPathComponent("Expanded")
    try fm.createDirectory(at: expanded, withIntermediateDirectories: false)
    try runTool("/usr/bin/xar", ["-xf", typed.path], in: expanded)
    let untyped = fixture.downloads.appendingPathComponent("Without Inventory.pkg")
    try runTool("/usr/bin/xar", ["--compression", "none", "-cf", untyped.path, "PackageInfo", "Payload"], in: expanded)
    let trusted = try await inspect(fixture, typed.lastPathComponent)
    #expect(trusted.verdict == .notFound && trusted.isComplete)
    let tentative = try await inspect(fixture, untyped.lastPathComponent)
    #expect(tentative.verdict == .possible && tentative.formats == ["AU"] && !tentative.isComplete)
    #expect(tentative.evidence.contains { $0.contains("Camera.component") })
}

@Test func unreadableOpaqueAndReplacedFilesNeverConfirmAudioFromNames() async throws {
    let f = try ShelfFixture()
    try f.file("VST3 and AAX.pkg", contents: "invalid")
    let suspect = try await inspect(f, "VST3 and AAX.pkg")
    #expect(suspect.verdict == .possible && suspect.formats == ["AAX", "VST3"] && !suspect.isComplete)
    try f.file("Vendor.pkg", contents: "invalid")
    #expect(try await inspect(f, "Vendor.pkg").verdict == .unknown)
    try f.zip("Opaque.zip", entries: ["Setup.dmg": "nested image"])
    #expect(try await inspect(f, "Opaque.zip").verdict == .unknown)
    let before = try await f.store.snapshot()
    let stale = try #require(before.downloads.first { $0.name == "Vendor.pkg" })
    let replacement = try f.file("Vendor.pkg", contents: "different revision")
    let result = await AudioPluginInspector().inspect(stale, at: replacement)
    #expect(result.verdict == .unknown && result.evidence.contains(where: { $0.contains("已变化") }))
}

@Test func inspectsOnlyRequestedDiskImagesAndDetachesOwnVolume() async throws {
    let f = try ShelfFixture()
    let contents = f.base.appendingPathComponent("ImageContents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let package = try buildPackage(f, name: "Setup.pkg", files: ["Echo.vst3/Contents/MacOS/Echo"])
    try FileManager.default.moveItem(at: package, to: contents.appendingPathComponent("Setup.pkg"))
    let volume = "ShelfTest-" + UUID().uuidString.prefix(12)
    let image = f.downloads.appendingPathComponent("Tools.dmg")
    try runTool("/usr/bin/hdiutil", ["create", "-quiet", "-format", "UDZO", "-fs", "HFS+", "-volname", String(volume),
                                    "-srcfolder", contents.path, image.path])
    #expect(try await inspect(f, "Tools.dmg").verdict == .unknown)
    let result = try await inspect(f, "Tools.dmg", diskImage: true)
    #expect(result.verdict == .confirmed && result.formats == ["VST3"], "\(result.evidence)")
    try runTool("/usr/bin/zip", ["-q", f.downloads.appendingPathComponent("Delivery.zip").path, image.lastPathComponent], in: f.downloads)
    let unopened = try await inspect(f, "Delivery.zip")
    #expect(unopened.verdict == .unknown && unopened.hasEmbeddedDiskImage)
    let inspected = try await inspect(f, "Delivery.zip", diskImage: true)
    #expect(inspected.formats == ["VST3"] && inspected.hasEmbeddedDiskImage && inspected.isComplete)
    try await checkImageBatch(f)
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    tool.arguments = ["info", "-plist"]
    let pipe = Pipe()
    tool.standardOutput = pipe
    try tool.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    tool.waitUntilExit()
    let info = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    let images = try #require(info["images"] as? [[String: Any]])
    #expect(images.allSatisfy { ($0["image-path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() != image.resolvingSymlinksInPath() } ?? true })
}

@MainActor private func checkImageBatch(_ f: ShelfFixture) async throws {
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    let wrapper = try #require(model.snapshot?.downloads.first { $0.name == "Delivery.zip" })
    await model.checkAudio(wrapper, on: .inbox)
    #expect(model.audioResult(wrapper, on: .inbox).hasEmbeddedDiskImage)
    model.startPluginRecognition()
    let report = try await finishedRecognition(model)
    #expect(Set(report.groups[.confirmed]?.map(\.item.name) ?? []) == ["Tools.dmg", "Delivery.zip"])
    #expect(model.audioResult(wrapper, on: .inbox).formats == ["VST3"])
}

@MainActor @Test func refreshedWorkspaceReclassifiesReplacementsAndFiledItems() async throws {
    let f = try ShelfFixture()
    let file = try f.zip("Delivery.zip", entries: ["Echo.vst3/Contents/MacOS/Echo": "fixture"])
    let model = ShelfModel(store: f.store)
    #expect(await model.readSnapshot())
    let original = try #require(model.snapshot?.downloads.first)
    await model.checkAudio(original, on: .inbox)
    #expect(model.audioResult(original, on: .inbox).formats == ["VST3"])
    #expect(!model.isChecked(original))
    let filed = try await f.store.archive([original])
    #expect(filed.count == 1)
    try f.zip(file.lastPathComponent, entries: ["Samples/Loop.wav": "sample"])
    #expect(await model.readSnapshot())
    let replacement = try #require(model.snapshot?.downloads.first)
    let archived = try #require(model.snapshot?.archived.first)
    await model.checkAudio(replacement, on: .inbox)
    await model.checkAudio(archived, on: .archive)
    #expect(model.audioResult(replacement, on: .inbox).verdict == .notFound)
    #expect(model.audioResult(archived, on: .archive).verdict == .confirmed)
}

@MainActor @Test func dragInstallPlugInsAreVisibleAndKeepTheirArchiveOptIn() async throws {
    let f = try ShelfFixture()
    try f.file("Loose.vst3/Contents/MacOS/Loose")
    try f.file("Collection/Space.clap/Contents/Info.plist", contents: try plist(["CFBundleExecutable": "Space"]))
    try f.file("Suite/Keys.vst3/Contents/MacOS/Keys")
    try f.file("Suite/Setup.pkg")
    try f.file("Manual.vst3/Contents/Readme.txt")
    try f.file("Video.component/Contents/Info.plist", contents: try plist(["CFBundleIdentifier": "test.video"]))
    try f.file("Gain.component/Contents/Info.plist", contents: try plist(["AudioComponents": [["type": "aufx"]]]))
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    model.scope = .review
    #expect(Set(model.visibleItems.map(\.name)) == ["Loose.vst3", "Collection", "Gain.component"])
    #expect(model.checkedItems.isEmpty)
    for (name, format) in [("Loose.vst3", "VST3"), ("Collection", "CLAP"), ("Gain.component", "AU")] {
        let item = try #require(model.visibleItems.first { $0.name == name })
        await model.checkAudio(item, on: .inbox)
        #expect(model.audioResult(item, on: .inbox).formats == [format])
    }
    model.scope = .ready
    #expect(model.checkedItems.map(\.name) == ["Suite"])
}

@MainActor private func finishedRecognition(_ model: ShelfModel,
                                            report expected: PluginRecognitionReport? = nil) async throws -> PluginRecognitionReport {
    let report = try #require(expected ?? model.recognitionReport)
    try await waitForAudioWorkflow(model)
    try #require(!report.isRunning)
    return report
}

@MainActor private func waitForAudioWorkflow(_ model: ShelfModel) async throws {
    let deadline = ContinuousClock.now + .seconds(60)
    while model.busy != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    try #require(model.busy == nil)
}

@Test func offlineProductNamesAndKeywordsExplainUncertainInstallersWithoutPromotingAccessories() async throws {
    let f = try ShelfFixture()
    let suspects = [
        ("FabFilter_Pro-Q_4.pkg", "FabFilter Pro-Q"), ("XferRecordsSerum.pkg", "Serum"),
        ("SERUM2_Installer.pkg", "Serum 2"), ("Serum.pkg", "Serum"), ("valhallavintageverb-macos.pkg", "Valhalla VintageVerb"),
        ("uhe-Diva-mac.pkg", "u-he Diva"), ("Native Instruments Kontakt 8.pkg", "Kontakt"),
        ("全新虚拟乐器安装程序.pkg", "虚拟乐器"), ("Studio Audio_Plug-In.pkg", "audio plug-in")
    ]
    for (name, expected) in suspects {
        try f.file(name, contents: "opaque")
        let result = try await inspect(f, name)
        #expect(result.verdict == .possible && result.formats.isEmpty, "\(name) → \(result)")
        #expect(result.evidence.contains { $0.contains(name) && $0.contains(expected) })
    }
    for name in ["Xfer Serum 2 Presets.pkg", "Kontakt 8 音色库.pkg", "VST3 Manual.pkg", "u-he.pkg",
                 "Native Access.pkg", "Diva.pkg", "notkontakt.pkg", "AfterClapping.pkg", "Sample Player.pkg"] {
        try f.file(name, contents: "opaque")
        #expect(try await inspect(f, name).verdict == .unknown, "\(name) 只说明内容无法读取")
    }
    try f.zip("Serum 2.zip", entries: ["Bank/Preset.fxp": "preset", "Instructions.pdf": "manual"])
    #expect(try await inspect(f, "Serum 2.zip").verdict == .notFound)
    try f.zip("Bundle.zip", entries: ["Installers/FabFilter Pro-Q 4.pkg": "opaque"])
    let nested = try await inspect(f, "Bundle.zip")
    #expect(nested.verdict == .possible && nested.evidence.contains { $0.contains("FabFilter Pro-Q 4.pkg") })
    try f.zip("Bank for Kontakt.zip", entries: ["Kontakt 8.pkg": "opaque"])
    #expect(try await inspect(f, "Bank for Kontakt.zip").verdict == .unknown)
    try f.zip("Bootstrap.zip", entries: ["Kontakt 8.app/Contents/MacOS/Installer": "executable"])
    #expect(try await inspect(f, "Bootstrap.zip").verdict == .possible)
    _ = try buildPackage(f, name: "Install.pkg", files: ["Applications/Install.app/Contents/MacOS/Install"],
                         identifier: "com.fabfilter.ProQ4")
    let branded = try await inspect(f, "Install.pkg")
    #expect(branded.verdict == .possible && branded.evidence.contains { $0.contains("安装包标识「com.fabfilter.ProQ4」") })
    try f.zip("Serum 2 Presets.zip", entries: ["Real.clap/Contents/MacOS/Real": "fixture"])
    let actual = try await inspect(f, "Serum 2 Presets.zip")
    #expect(actual.formats == ["CLAP"] && actual.verdict == .confirmed)
}

@MainActor @Test func oneClickScansBothLocationsWithFiltersKeepsChecksAndShowsDistinctEvidence() async throws {
    let f = try ShelfFixture()
    let name = "Collection.zip"
    try f.zip(name, entries: ["Tone.vst3/Contents/MacOS/Tone": "fixture"])
    let old = try #require(try await f.store.snapshot().downloads.first)
    try #require(try await f.store.archive([old]).count == 1)
    try f.zip(name, entries: ["Samples/Loop.wav": "loop"])
    try f.file("Opaque.pkg")
    try f.file("Keep.clap/Contents/MacOS/Keep")
    let kept = try #require(try await f.store.snapshot().downloads.first { $0.name == "Keep.clap" })
    try await f.store.setRetained(true, item: kept)
    let state = f.stateDirectory.appendingPathComponent("State.json")
    let journal = try Data(contentsOf: state)
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    let unchecked = try #require(model.snapshot?.downloads.first { $0.name == "Opaque.pkg" })
    model.setChecked(false, for: unchecked)
    model.scope = .kept
    model.format = .disk
    model.query = "no such filename"
    model.selectedItemID = unchecked.id
    try f.file("FabFilter-Pro-Q4.pkg")
    try f.file("Incomplete.dmg.part")
    #expect(model.visibleRows.isEmpty)
    model.startPluginRecognition()
    let initialID = try #require(model.recognitionReport?.id)
    model.startPluginRecognition()
    let report = try await finishedRecognition(model)
    #expect(report.pendingDownloads == 1)
    #expect(report.id == initialID && report.phase == .complete && report.total == 5 && report.completed == 5)
    let confirmed = report.groups[.confirmed] ?? []
    #expect(Set(confirmed.map(\.item.name)) == ["Keep.clap", name])
    let archived = try #require(confirmed.first { $0.page == .archive })
    let plain = try #require(report.groups[.notFound]?.first)
    #expect(archived.item.name == plain.item.name && archived.url != plain.url)
    #expect(archived.inspection.formats == ["VST3"] && plain.page == .inbox)
    #expect(report.groups[.possible]?.first?.item.name == "FabFilter-Pro-Q4.pkg")
    #expect(report.groups[.unknown]?.first?.item.name == "Opaque.pkg")
    #expect(model.audioResult(archived.item, on: .archive) == archived.inspection)
    #expect(model.audioResult(plain.item, on: .inbox) == plain.inspection)
    #expect(model.scope == .kept && model.format == .disk && model.query == "no such filename")
    #expect(model.selectedItemID == unchecked.id && !model.isChecked(unchecked) && model.visibleRows.isEmpty)
    #expect(try Data(contentsOf: state) == journal)
}

@MainActor @Test func audioPluginExclusionIntersectsFileFiltersAndRetainsItsReport() async throws {
    let fixture = try ShelfFixture()
    let collection = "Collection.zip"
    try fixture.zip(collection, entries: ["Tone.vst3/Contents/MacOS/Tone": "fixture"])
    let archived = try #require(try await fixture.store.snapshot().downloads.first)
    try #require(try await fixture.store.archive([archived]).count == 1)
    try fixture.archiveFile("Archived.pkg")
    try fixture.zip(collection, entries: ["Samples/Loop.wav": "loop"])
    try fixture.file("FabFilter-Pro-Q4.pkg", contents: "opaque")
    try fixture.file("Opaque.pkg", contents: "opaque")
    _ = try buildPackage(fixture, name: "Effect.pkg", files: ["Tone.vst3/Contents/MacOS/Tone"])
    let state = fixture.stateDirectory.appendingPathComponent("State.json")
    let journal = try Data(contentsOf: state)

    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let effect = try #require(model.visibleItems.first { $0.name == "Effect.pkg" })
    #expect(model.checkedItems.contains { $0.id == effect.id })
    model.format = .package
    model.toggleAudioPluginExclusion()
    let report = try #require(model.hiddenRecognitionReport)
    #expect(model.activeRecognition === report && model.recognitionReport == nil)
    #expect(model.excludesAudioPlugins && model.format == .package)
    #expect(model.visibleItems.contains { $0.id == effect.id })
    _ = try await finishedRecognition(model, report: report)

    #expect(Set(model.visibleItems.map(\.name)) == ["FabFilter-Pro-Q4.pkg", "Opaque.pkg"])
    #expect(model.checkedItems.allSatisfy { $0.id != effect.id } && model.isChecked(effect))
    #expect(report.groups[.possible]?.first?.item.name == "FabFilter-Pro-Q4.pkg")
    #expect(report.groups[.unknown]?.contains { $0.item.name == "Opaque.pkg" } == true)
    model.scope = .review
    model.format = .zip
    model.query = "Opaque"
    #expect(model.visibleItems.isEmpty)
    model.query = "Collection"
    #expect(model.visibleItems.map(\.name) == [collection])
    model.page = .archive
    #expect(model.excludesAudioPlugins && model.visibleItems.map(\.name) == ["Archived.pkg"])
    model.format = .zip
    #expect(model.visibleItems.isEmpty)
    #expect(try Data(contentsOf: state) == journal)

    model.showPluginRecognition()
    #expect(model.recognitionReport === report && model.hiddenRecognitionReport == nil)
    model.dismissPluginRecognition(report, keepReport: false)
    model.toggleAudioPluginExclusion()
    #expect(!model.excludesAudioPlugins && model.visibleItems.map(\.name) == [collection])
    model.toggleAudioPluginExclusion()
    #expect(model.excludesAudioPlugins && model.visibleItems.isEmpty)
    #expect(model.activeRecognition == nil && model.hiddenRecognitionReport == nil)
    model.format = .audioPlugins
    #expect(!model.excludesAudioPlugins && model.visibleItems.map(\.name) == [collection])
}

@MainActor @Test func audioPluginExclusionReusesAnActiveScanAndRefreshesReplacedFiles() async throws {
    let fixture = try ShelfFixture()
    let name = "Switchable.zip"
    let file = try fixture.zip(name, entries: ["Tone.vst3/Contents/MacOS/Tone": "fixture"])
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    model.scope = .review
    model.chooseCategory(.audioPlugins)
    let initial = try #require(model.activeRecognition)
    #expect(model.hiddenRecognitionReport == nil)
    model.toggleAudioPluginExclusion()
    #expect(model.excludesAudioPlugins && model.format == .all)
    #expect(model.activeRecognition === initial && model.hiddenRecognitionReport === initial)
    _ = try await finishedRecognition(model, report: initial)
    #expect(initial.groups[.confirmed]?.first?.item.name == name && model.visibleItems.isEmpty)

    try FileManager.default.removeItem(at: file)
    try fixture.zip(name, entries: ["Samples/Loop.wav": "loop"])
    model.refresh()
    try await waitForAudioWorkflow(model)
    let refreshed = try #require(model.hiddenRecognitionReport)
    #expect(refreshed !== initial && refreshed.phase == .complete)
    #expect(refreshed.groups[.notFound]?.first?.item.name == name)
    #expect(model.excludesAudioPlugins && model.visibleItems.map(\.name) == [name])

    let folder = fixture.base.appendingPathComponent("Other", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    model.chooseFolder(folder)
    try await waitForAudioWorkflow(model)
    #expect(model.folderName == "Other" && !model.excludesAudioPlugins)
    #expect(model.activeRecognition == nil && model.hiddenRecognitionReport == nil)
}

@MainActor @Test func stoppedAndFailedDiscoveryCanBeRetriedAndAnUnavailableArchiveIsReported() async throws {
    let f = try ShelfFixture()
    let model = ShelfModel(store: f.store)
    model.startPluginRecognition()
    model.stopPluginRecognition()
    let stopped = try await finishedRecognition(model)
    #expect(stopped.phase == .stopped && stopped.completed == 0)
    model.startPluginRecognition()
    let empty = try await finishedRecognition(model)
    #expect(empty.phase == .complete && empty.total == 0 && empty.archiveWarning == nil && empty.id != stopped.id)
    #expect(!FileManager.default.fileExists(atPath: f.locations.archive.path))
    try f.file(ShelfLocations.archiveName)
    try f.zip("Real.zip", entries: ["Real.vst3/Contents/MacOS/Real": "fixture"])
    model.startPluginRecognition()
    let partial = try await finishedRecognition(model)
    #expect(partial.phase == .complete && partial.archiveWarning != nil && partial.groups[.confirmed]?.count == 1)
    let moved = f.base.appendingPathComponent("Unavailable")
    try FileManager.default.moveItem(at: f.downloads, to: moved)
    model.startPluginRecognition()
    let failed = try await finishedRecognition(model)
    if case let .failed(message) = failed.phase { #expect(!message.isEmpty) } else { Issue.record("目录错误应显示失败状态") }
    try FileManager.default.moveItem(at: moved, to: f.downloads)
    model.startPluginRecognition()
    let recovered = try await finishedRecognition(model)
    #expect(recovered.phase == .complete && recovered.completed == 1 && model.loadError == nil)
}

@MainActor @Test func stoppingMidBatchPreservesOnlyCompletedItemsAndRescanFindsTheRest() async throws {
    let f = try ShelfFixture()
    try f.zip("A.zip", entries: ["Keys.clap/Contents/MacOS/Keys": "fixture"])
    try f.file("B.pkg", contents: "opaque")
    let model = ShelfModel(store: f.store)
    model.startPluginRecognition()
    let report = try #require(model.recognitionReport)
    let stop = report.$currentName.sink { name in
        if name == "B.pkg" { model.stopPluginRecognition() }
    }
    _ = try await finishedRecognition(model)
    stop.cancel()
    #expect(report.phase == .stopped && report.total == 2 && report.completed == 1)
    let entry = try #require(report.groups[.confirmed]?.first)
    #expect(entry.item.name == "A.zip" && model.audioResult(entry.item, on: .inbox).formats == ["CLAP"])
    model.startPluginRecognition()
    let retried = try await finishedRecognition(model)
    #expect(retried.id != report.id && retried.phase == .complete && retried.completed == 2)
    #expect(retried.groups[.unknown]?.first?.item.name == "B.pkg")
}

@MainActor @Test func dismissingRecognitionKeepsTheSameRunUntilItsResultsAreSeen() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Effects.clap/Contents/MacOS/Effects")
    let model = ShelfModel(store: fixture.store)
    model.showPluginRecognition()
    let report = try #require(model.recognitionReport)

    model.dismissPluginRecognition(report)
    #expect(model.recognitionReport == nil && model.hiddenRecognitionReport === report)
    #expect(model.activeRecognition === report && report.phase == .preparing)
    model.showPluginRecognition()
    #expect(model.recognitionReport === report && model.hiddenRecognitionReport == nil)

    let dismissal = report.$currentName.sink { name in
        if name == "Effects.clap" { model.dismissPluginRecognition(report) }
    }
    _ = try await finishedRecognition(model, report: report)
    dismissal.cancel()
    #expect(report.phase == .complete && report.groups[.confirmed]?.first?.item.name == "Effects.clap")
    #expect(model.recognitionReport == nil && model.hiddenRecognitionReport === report)
    #expect(model.activeRecognition == nil)

    model.showPluginRecognition()
    #expect(model.recognitionReport === report && model.hiddenRecognitionReport == nil)
    model.dismissPluginRecognition(report)
    #expect(model.recognitionReport == nil && model.hiddenRecognitionReport === report)
    model.showPluginRecognition()
    #expect(model.recognitionReport === report && model.hiddenRecognitionReport == nil)

    model.dismissPluginRecognition(report, keepReport: false)
    #expect(model.recognitionReport == nil && model.hiddenRecognitionReport == nil)
    model.showPluginRecognition()
    let next = try #require(model.recognitionReport)
    #expect(next !== report)
    model.dismissPluginRecognition(report)
    #expect(model.recognitionReport === next && model.hiddenRecognitionReport == nil)
    _ = try await finishedRecognition(model)
}
