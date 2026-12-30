import AppKit
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func legacyChoiceVisibleLensFollowsPathThroughReversalsAndReleases() throws {
    _ = NSApplication.shared
    let track = ShelfChoiceTrack.Track(frame: NSRect(x: 0, y: 0, width: 360, height: 30))
    let window = NSWindow(contentRect: track.bounds, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = track
    window.orderFront(nil)
    defer { window.close() }

    let options = [ShelfChoiceTrack.Slot(title: "DMG", rect: NSRect(x: 0, y: 2, width: 62, height: 26),
                                         selected: true, pressed: false, highlight: 0)]
    let colors = ShelfColors(dark: false, contrast: false, showBorders: false)
    var material: NSView?
    for (x, width): (CGFloat, CGFloat) in [(0, 62), (15.75, 62.5), (120, 86), (38.125, 85), (0, 62)] {
        let frame = CGRect(x: x, y: 1, width: width, height: 28)
        track.update(options, colors: colors, reduceMotion: false, lens: frame)
        window.layoutIfNeeded()
        let outline = try #require(track.selection.path?.boundingBoxOfPath)
        #expect(outline == frame)
        if colors.usesControlGlass {
            let visible = track.subviews.filter { !$0.isHidden }
            let glass = try #require(visible.first)
            #expect(visible.count == 1 && track.selection.isHidden)
            if let material { #expect(material === glass) }
            material = glass
            let actual = try #require(glass.layer?.frame)
            #expect(abs(actual.minX - frame.minX) < 0.01 && abs(actual.maxX - frame.maxX) < 0.01)
            #expect(abs(actual.minY - frame.minY) < 0.01 && abs(actual.maxY - frame.maxY) < 0.01)
        } else {
            #expect(!track.selection.isHidden)
        }
    }
    track.update(options, colors: colors, reduceMotion: true)
    #expect(!track.selection.isHidden && track.selection.path?.boundingBoxOfPath == options[0].rect)
    #expect(material?.isHidden != false && material?.layer?.affineTransform().isIdentity != false)
}
