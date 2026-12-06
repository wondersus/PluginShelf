import Darwin
import Foundation
import os
import Testing
@testable import RackCore

private func permissions(_ mode: Int, _ folders: [URL]) throws {
    for folder in folders {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.path)
    }
}

// CI's disposable macOS hosts can execute the exact worker with admin privileges.
// On a user's Mac the same worker only receives write access to the test's own directories.
func fixtureWorker(_ items: [AssistedMove], admin: Bool = false) throws -> BatchMoveAuthorization.Results {
    try BatchMoveAuthorization.run(items) { arguments in
        let broker = BatchMoveAuthorization.authorizationScript.replacingOccurrences(
            of: "with administrator privileges with prompt (item 5 of argv)", with: "")
        let args = ["-e", broker, "--"] + arguments + ["PluginShelf fixture"]
        return admin
            ? .init(executable: URL(fileURLWithPath: "/usr/bin/sudo"), arguments: ["-n", "/usr/bin/osascript"] + args)
            : .init(executable: URL(fileURLWithPath: "/usr/bin/osascript"), arguments: args)
    }
}

@Test func oneAdminRequestPerStageAndRestoreAcrossDirectories() throws {
    let f = try Fixture()
    let first = try f.plugin("Twin.vst3", at: f.layout.root(.vst3, user: false))
    let second = try f.plugin("Twin.vst3", at: f.layout.root(.vst3, user: false).appendingPathComponent("Older"))
    let quoted = try f.plugin("音乐 ' & $(sample)\nReverb.component", at: f.layout.root(.au, user: false))
    let plain = try f.plugin("User.vst3")
    let parents = [first, second, quoted].map { $0.deletingLastPathComponent() }
    let rootWorker = ProcessInfo.processInfo.environment["PLUGIN_SHELF_TEST_ADMIN_BATCH"] == "1"
    let requests = OSAllocatedUnfairLock(initialState: [[String]]())
    let vault = Vault(f.layout) { pending in
        requests.withLock { $0.append(pending.map(\.name)) }
        if !rootWorker { try permissions(0o755, parents) }
        defer { if !rootWorker { try? permissions(0o555, parents) } }
        return try fixtureWorker(pending, admin: rootWorker)
    }
    try permissions(0o555, parents)
    defer { try? permissions(0o755, parents) }
    let files = [first, second, quoted, plain]
    let before = try files.map { try Identity.read($0.path) }
    let batch = try vault.stage(files.map { try Candidate($0.path) }, finder: true)
    #expect(batch.entries.allSatisfy { $0.state == .stored && $0.note.isEmpty }, "\(batch.entries.map(\.note))")
    #expect(requests.withLock { $0 } == [[first.lastPathComponent, second.lastPathComponent, quoted.lastPathComponent]])
    let restored = try vault.finish(batch.id, entries: Set(batch.entries.map(\.id)), trash: false, finder: true)
    #expect(restored.entries.allSatisfy { $0.state == .restored && $0.note.isEmpty }, "\(restored.entries.map(\.note))")
    #expect(requests.withLock { $0.count } == 2)
    #expect(try files.map { try Identity.read($0.path) } == before)
    #expect(try vault.history().first?.entries.allSatisfy { $0.state == .restored } == true)
    print("Batch move fixture: 3 permission-denied items across 3 directories, 1 request to stage, 1 to restore, elevated worker: \(rootWorker)")
}

@Test func cancellationIsNotRetriedAndWritableFilesNeedNoAuthorization() throws {
    let f = try Fixture()
    let a = try f.plugin("First.vst3", at: f.layout.root(.vst3, user: false))
    let b = try f.plugin("Second.vst3", at: a.deletingLastPathComponent())
    let c = try f.plugin("Writable.vst3")
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let vault = Vault(f.layout) { _ in
        calls.withLock { $0 += 1 }
        throw CancellationError()
    }
    let locked = [a.deletingLastPathComponent()]
    try permissions(0o555, locked)
    defer { try? permissions(0o755, locked) }
    let blocked = try vault.stage([Candidate(a.path)], finder: false)
    #expect(blocked.entries.first?.state == .failed && calls.withLock { $0 } == 0)
    let batch = try vault.stage([Candidate(a.path), Candidate(c.path), Candidate(b.path)], finder: true)
    #expect(calls.withLock { $0 } == 1)
    #expect(batch.entries.map(\.state) == [.failed, .stored, .failed])
    #expect(f.fm.fileExists(atPath: a.path) && f.fm.fileExists(atPath: b.path))
    #expect(batch.entries[0].note.contains("取消") && batch.entries[2].note.contains("取消"))
    _ = try vault.finish(batch.id, entries: Set(batch.entries.map(\.id)), trash: false, finder: true)
    #expect(f.fm.fileExists(atPath: c.path) && calls.withLock { $0 } == 1)
}

@Test func batchWorkerRechecksReplacementsParentLinksConflictsAndEmptyFolders() throws {
    let f = try Fixture()
    let maker = f.layout.root(.vst3, user: false)
    let swapped = try f.plugin("Replaced.vst3", at: maker)
    let collision = try f.plugin("Occupied.vst3", at: maker)
    let good = try f.plugin("Ready.vst3", at: maker)
    let indirect = try f.plugin("Redirected.vst3", at: maker.appendingPathComponent("Original"))
    let decoy = try f.plugin(indirect.lastPathComponent, at: f.root.appendingPathComponent("Decoy"))
    let support = f.layout.libraries[1].appendingPathComponent("Application Support/Example")
    let empty = support.appendingPathComponent("Empty")
    try f.fm.createDirectory(at: empty, withIntermediateDirectories: true)
    let parents = [maker, indirect.deletingLastPathComponent(), support]
    let n = OSAllocatedUnfairLock(initialState: 0)
    let vault = Vault(f.layout) { items in
        n.withLock { $0 += 1 }
        try permissions(0o755, parents)
        let fm = FileManager.default
        try fm.moveItem(at: swapped, to: swapped.deletingLastPathComponent().appendingPathComponent("old copy"))
        try fm.createDirectory(at: swapped, withIntermediateDirectories: false)
        let dest = try #require(items.first { $0.name == collision.lastPathComponent })
        try Data("keep existing".utf8).write(to: URL(fileURLWithPath: dest.destination.path).appendingPathComponent(dest.name))
        let parent = indirect.deletingLastPathComponent()
        try fm.moveItem(at: parent, to: maker.appendingPathComponent("Renamed"))
        try fm.createSymbolicLink(at: parent, withDestinationURL: decoy.deletingLastPathComponent())
        return try fixtureWorker(items)
    }
    try permissions(0o555, parents)
    defer { try? permissions(0o755, [maker, support]) }
    let items = try [swapped, collision, indirect, good].map { try Candidate($0.path) }
        + [Candidate(empty.path, role: .emptyDirectory, receipt: "fixture")]
    let result = try vault.stage(items, finder: true, owners: { _ in ["fixture"] })
    #expect(n.withLock { $0 } == 1)
    #expect(result.entries.map(\.state) == [.failed, .failed, .failed, .stored, .stored], "\(result.entries.map(\.note))")
    #expect(result.entries[0].note.contains("变化"))
    #expect(result.entries[1].note.contains("已存在"))
    #expect(f.fm.fileExists(atPath: decoy.path) && f.fm.fileExists(atPath: collision.path))
    #expect(!f.fm.fileExists(atPath: empty.path))
}

@Test func editedRequestNeverMovesAnItem() throws {
    let f = try Fixture()
    let plugin = try f.plugin()
    let target = f.root.appendingPathComponent("Target")
    try f.fm.createDirectory(at: target, withIntermediateDirectories: false)
    let item = try AssistedMove(index: 0, from: plugin, to: target.appendingPathComponent(plugin.lastPathComponent),
                                 expected: Identity.read(plugin.path), requiresEmptyDirectory: false)
    do {
        _ = try BatchMoveAuthorization.run([item]) { arguments in
            // A different digest simulates a request altered between preview and authorization.
            .init(executable: URL(fileURLWithPath: "/usr/bin/osascript"),
                  arguments: ["-l", "JavaScript", "-e", arguments[0], "--", arguments[1], "incorrect", arguments[3]])
        }
        Issue.record("The worker accepted an unverified request")
    } catch {
        #expect(error.localizedDescription.contains("本次请求内容已变化"))
    }
    #expect(f.fm.fileExists(atPath: plugin.path))
    #expect(try f.fm.contentsOfDirectory(atPath: target.path).isEmpty)
}

@MainActor @Test func systemCanCompileTheBatchAuthorizationPrompt() throws {
    var error: NSDictionary?
    let script = try #require(NSAppleScript(source: BatchMoveAuthorization.authorizationScript))
    let compiled = script.compileAndReturnError(&error)
    #expect(compiled, "\(String(describing: error))")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_INTERACTIVE_ADMIN"] == "1"))
func systemAuthorizationPanelMovesThreeDisposableFiles() throws {
    let f = try Fixture()
    let plugins = try ["First", "Second", "Third"].map { try f.plugin($0 + ".vst3") }
    let parent = [plugins[0].deletingLastPathComponent()]
    let vault = Vault(f.layout)
    try permissions(0o555, parent)
    defer { try? permissions(0o755, parent) }
    let batch = try vault.stage(plugins.map { try Candidate($0.path) }, finder: true)
    try #require(batch.entries.allSatisfy { $0.state == .stored }, "\(batch.entries.map(\.note))")
    try permissions(0o755, parent)
    let result = try vault.finish(batch.id, entries: Set(batch.entries.map(\.id)), trash: false)
    #expect(result.entries.allSatisfy { $0.state == .restored })
}

@Test func interruptedAuthorizedBatchAndCancelledRestoreReconcileActualFiles() throws {
    let f = try Fixture()
    let a = try f.plugin("One.vst3"), b = try f.plugin("Two.vst3")
    let parent = [a.deletingLastPathComponent()]
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let vault = Vault(f.layout) { items in
        let call = calls.withLock { count in count += 1; return count }
        if call == 1 {
            try permissions(0o755, parent)
            defer { try? permissions(0o555, parent) }
            let first = try #require(items.first)
            let errors = try fixtureWorker([first])
            try #require(errors.isEmpty)
            throw ShelfError("批量连接已中断")
        }
        throw CancellationError()
    }
    try permissions(0o555, parent)
    defer { try? permissions(0o755, parent) }
    let batch = try vault.stage([Candidate(a.path), Candidate(b.path)], finder: true)
    #expect(batch.entries.map(\.state) == [.stored, .failed])
    #expect(batch.entries[0].note.isEmpty && batch.entries[1].note.contains("中断"))
    let firstID: Set<UUID> = [batch.entries[0].id]
    let refused = try vault.finish(batch.id, entries: firstID, trash: false, finder: true)
    #expect(refused.entries[0].state == .stored && refused.entries[0].note.contains("取消"))
    #expect(!f.fm.fileExists(atPath: a.path) && f.fm.fileExists(atPath: b.path))
    try permissions(0o755, parent)
    let restored = try vault.finish(batch.id, entries: firstID, trash: false, finder: true)
    #expect(restored.entries[0].state == .restored && restored.entries[0].note.isEmpty)
    #expect(calls.withLock { $0 } == 2 && f.fm.fileExists(atPath: a.path))
}
