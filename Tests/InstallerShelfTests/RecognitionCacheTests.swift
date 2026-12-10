import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

@MainActor @Test func recognitionReusesOnlyCompleteUnchangedRegularFiles() async throws {
    let fixture = try ShelfFixture()
    let url = try fixture.zip("Stable.zip", entries: ["Tone.clap/Contents/MacOS/Tone": "fixture"])
    let ordinary = try fixture.zip("Ordinary.zip", entries: ["Film.docs/Contents/Items/Clip": "fixture"])
    let opaque = try fixture.file("Opaque.pkg", contents: "unreadable installer")
    let date = Date(timeIntervalSince1970: 1_733_068_800)
    let files = FileManager.default
    try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    let contents = try Data(contentsOf: ordinary)
    let originalContents = try Data(contentsOf: url)
    try #require(contents.count == originalContents.count)
    try files.removeItem(at: ordinary)
    let model = ShelfModel(store: fixture.store)

    func scan() async throws -> PluginRecognitionReport {
        model.startPluginRecognition()
        let report = try #require(model.recognitionReport)
        let deadline = ContinuousClock.now + .seconds(5)
        while report.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(report.phase == .complete)
        return report
    }

    let original = try await scan()
    let entry = try #require(original.groups[.confirmed]?.first)
    #expect(entry.inspection.isComplete)
    #expect(original.groups[.unknown]?.first?.inspection.isComplete == false)

    let repeated = try await scan()
    #expect(repeated.groups[.confirmed]?.first?.inspection == entry.inspection)
    // Only the opaque item should need to be checked again.
    #expect(repeated.currentName == opaque.lastPathComponent)

    let writer = try FileHandle(forWritingTo: url)
    try writer.write(contentsOf: contents)
    try writer.close()
    try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)

    let updated = try await scan()
    let replacement = try #require(updated.groups[.notFound]?.first?.item)
    #expect(replacement.identity == entry.item.identity && replacement.modified == entry.item.modified)
    #expect(replacement.bytes == entry.item.bytes && !replacement.matchesAudioRevision(entry.item))
    #expect(updated.groups[.confirmed] == nil)
}
