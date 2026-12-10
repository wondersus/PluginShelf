import AppKit
import Observation
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func keyboardCommandsRespectSearchEditorAndNativeTableFocus() async throws {
    _ = NSApplication.shared
    let state = KeyboardFixture()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 320),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: KeyboardFixtureView(state: state))
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    state.request = UUID()
    let editor = try #require(await editingTextView(in: window))
    let wholeQuery = NSRange(location: 0, length: state.query.utf16.count)
    #expect(editor.selectedRange() == wholeQuery)
    let copyAction = NSSelectorFromString("copy:")
    #expect(editor.responds(to: copyAction))

    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                             charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    window.sendEvent(escape)
    for _ in 0..<50 where !state.query.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.query.isEmpty)
    #expect(window.firstResponder === editor)

    let table = try #require(findTable(in: window.contentView))
    #expect(window.makeFirstResponder(table))
    #expect(window.firstResponder === table)
    table.selectAll(nil)
    for _ in 0..<50 where table.numberOfSelectedRows != 2 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.selection == Set(["one", "two"]))
    #expect(table.numberOfSelectedRows == 2)
}

@MainActor private func editingTextView(in window: NSWindow) async -> NSTextView? {
    for _ in 0..<50 {
        if let editor = window.firstResponder as? NSTextView { return editor }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return nil
}

@MainActor private func findTable(in root: NSView?) -> NSTableView? {
    guard let root else { return nil }
    if let table = root as? NSTableView { return table }
    return root.subviews.lazy.compactMap { findTable(in: $0) }.first
}

@MainActor @Observable private final class KeyboardFixture {
    var query = "Café 合成器"
    var request: UUID?
    var selection = Set<String>()
    var sort = KeyPathComparator(\Row.id)

    struct Row: Identifiable, Equatable { let id: String }
}

private struct KeyboardFixtureView: View {
    @Environment(\.shelfColors) private var colors
    @Bindable var state: KeyboardFixture

    var body: some View {
        VStack {
            ShelfSearchField(text: $state.query, prompt: "搜索", label: "搜索", focusRequest: $state.request)
            ShelfNativeTable(rows: [KeyboardFixture.Row(id: "one"), KeyboardFixture.Row(id: "two")],
                             selection: $state.selection, sort: $state.sort,
                             columns: [.init(id: "name", title: "名称", minWidth: 40, width: 100, sort: state.sort) {
                                 ShelfTableCellContent(title: $0.id)
                             }], colors: colors, protectedPaths: [],
                             menuItems: { _, _ in [] }, open: { _ in })
        }
        .padding()
    }
}
