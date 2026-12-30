import Combine
import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Observation
import Testing
import os
@testable import PluginShelf
@testable import RackCore

@MainActor @Test
func installerCursorUpdatesOnlyItsReaders() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = ShelfModel(store: ShelfStore(locations: .init(downloads: root, stateDirectory: root)))
    var broadcasts = 0
    let token = files.objectWillChange.sink { broadcasts += 1 }
    defer { token.cancel() }
    let changes = OSAllocatedUnfairLock(initialState: 0)
    for id in ["Echo.dmg", "回声.iso", "EQ.pkg", nil] {
        withObservationTracking {
            _ = files.selectedItemID
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        files.selectedItemID = id
        #expect(files.selectedItemID == id)
    }
    #expect(changes.withLock { $0 } == 4)
    #expect(broadcasts == 0)
    files.selectedItemID = "Reverb.pkg"
    files.page = .archive
    #expect(files.selectedItemID == nil)
    #expect(broadcasts > 0)
}

@MainActor @Test
func receiptScanPublishesLatestProgressAfterChangingPages() async throws {
    let ids = (0..<24).map { "org.test.audio.\($0)" }
    let reader = Receipts(query: { args in
        if args.first == "--files" { return Data() }
        let info: [String: Any] = ["volume": "/", "install-location": "/Fixture"]
        let value: Any = args.first == "--pkgs-plist" ? ids as Any : info as Any
        return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    })
    let model = Model(receiptReader: reader)
    model.page = .receipts
    model.loadReceipts()
    model.page = .library
    let end = ContinuousClock.now + .seconds(5)
    while model.scanningReceipts && ContinuousClock.now < end {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(model.receiptReady)
    model.page = .receipts
    #expect(model.receiptProgress == "已检查 24 / 24 张收据")
}
