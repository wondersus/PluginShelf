import AppKit
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Suite(.serialized)
struct AppearanceTests {
    @Test func startupPreferenceTakesEffectOnlyForANewModel() throws {
        let suite = "test.PluginShelf.settings." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let open = Model(defaults: defaults)
        #expect(open.page == .library)
        open.page = .vault
        open.selected = ["fixture"]
        open.query = "合成"
        for destination in ShelfSidebarNavigation.order {
            defaults.set(destination.startupID, forKey: ShelfPreference.startupPage)
            #expect(Model(defaults: defaults).page == destination)
            #expect(open.page == .vault && open.selected == ["fixture"] && open.query == "合成")
        }
        defaults.set("unknown", forKey: ShelfPreference.startupPage)
        #expect(Model(defaults: defaults).page == .library)
    }

    @Test func appearanceOverridesNativeThemeAndReturnsToSystem() {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }

        ShelfAppearance.dark.apply()
        #expect(app.appearance?.name == .darkAqua)
        ShelfAppearance.light.apply()
        #expect(app.appearance?.name == .aqua)
        ShelfAppearance.system.apply()
        #expect(app.appearance == nil)
    }

    @Test func openWindowAndSheetTrackNativeAppearanceAfterReturningToSystem() async throws {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        app.appearance = nil
        let inheritedDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let settings = AppearanceFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AppearanceRoot(settings: settings))
        window.orderFront(nil)
        defer { window.close() }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 80),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: PaletteProbe { settings.sheetDark = $0 })
        window.beginSheet(sheet, completionHandler: nil)
        defer { window.endSheet(sheet); sheet.orderOut(nil) }

        func check(_ dark: Bool, _ step: String) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            func matches() -> Bool {
                let name: NSAppearance.Name = dark ? .darkAqua : .aqua
                return settings.windowDark == dark && settings.sheetDark == dark
                    && [window, sheet].allSatisfy { $0.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == name }
            }
            while !matches() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(matches(), "外观切换失败：\(step)，窗口和浮层应为\(dark ? "深" : "浅")色")
        }
        try await check(inheritedDark, "启动时继承系统")
        settings.mode = inheritedDark ? .light : .dark
        try await check(!inheritedDark, "手动覆盖")
        settings.mode = .system
        try await check(inheritedDark, "切回系统")
        #expect(app.appearance == nil && window.appearance == nil && sheet.appearance == nil)

        // Change only this test process's upstream AppKit appearance, never the logged-in user's preference.
        app.appearance = NSAppearance(named: inheritedDark ? .aqua : .darkAqua)
        try await check(!inheritedDark, "窗口打开时原生外观变化")
        app.appearance = nil
        try await check(inheritedDark, "原生外观再次变化")
    }
}

@MainActor private final class AppearanceFixture: ObservableObject {
    @Published var mode = ShelfAppearance.system
    var windowDark: Bool?
    var sheetDark: Bool?
}

private struct AppearanceRoot: View {
    @ObservedObject var settings: AppearanceFixture

    var body: some View {
        PaletteProbe { settings.windowDark = $0 }.shelfAppearance(settings.mode)
    }
}

private struct PaletteProbe: View {
    @Environment(\.shelfColors) private var colors
    let observe: (Bool) -> Void

    var body: some View {
        colors.surface.onChange(of: colors.dark, initial: true) { _, dark in observe(dark) }
    }
}

@MainActor @Test func shelfPalettePreservesReadingContrast() throws {
    func luminance(_ color: Color) throws -> Double {
        let rgb = try #require(NSColor(color).usingColorSpace(.sRGB))
        func linear(_ channel: CGFloat) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
    for dark in [false, true] {
        for contrast in [false, true] {
            let colors = ShelfColors(dark: dark, contrast: contrast, showBorders: contrast)
            for (name, foreground, background, minimum) in [
                ("窗体正文", colors.ink, colors.surface, 4.5),
                ("操作栏文字", colors.ink, colors.container, 4.5),
                ("分段选项文字", colors.primary, colors.panel, 4.5),
                ("次要正文", colors.muted, colors.panel, 4.5),
                ("侧栏文字", colors.muted, colors.sidebarSurface, 4.5),
                ("侧栏操作", colors.primary, colors.sidebarSurface, 4.5),
                ("工具栏图标", colors.primary, colors.toolbarSurface, 4.5),
                ("设置强调控件", .white, colors.controlAccent, 4.5),
                ("设置图标", colors.primary, colors.surface, 4.5),
                ("主要按钮", colors.onPrimary, colors.primary, 4.5),
                ("筛选与菜单选中", colors.onPrimaryContainer, colors.primaryContainer, 4.5),
                ("收藏与乐器", colors.onSecondaryContainer, colors.secondaryContainer, 4.5),
                ("可恢复状态", colors.onTertiaryContainer, colors.tertiaryContainer, 4.5),
                ("待确认状态", colors.onRoseContainer, colors.roseContainer, 4.5),
                ("危险菜单操作", colors.error, colors.panel, 4.5),
                ("次级操作", colors.primary, colors.container, 4.5),
                ("侧栏选中", colors.onSidebarSelection, colors.sidebarSelection, 4.5),
                ("表格选中", colors.onRowSelection, colors.rowSelection, 4.5),
                ("错误提示", colors.onErrorContainer, colors.errorContainer, 4.5),
                ("搜索提示", colors.muted, colors.container, 4.5),
                ("实色菜单正文", colors.ink, colors.panel, 4.5),
                ("分段选项次要文字", colors.muted, colors.containerHigh, 4.5),
                ("搜索边界", colors.outline, colors.container, 3.0),
                ("搜索焦点", colors.primary, colors.panel, 3.0),
                ("增强对比度按钮边界", colors.outline, colors.panel, 3.0),
                ("工作区控件边界", colors.outline, colors.surface, 3.0)
            ] {
                let a = try luminance(foreground), b = try luminance(background)
                #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) >= minimum, "\(name) · dark=\(dark) · contrast=\(contrast)")
            }
        }
    }
}

@Test func solidChromeFollowsAccessibilityPreferences() {
    for dark in [true, false] {
        let normal = ShelfColors(dark: dark, contrast: false, showBorders: false)
        #expect(!normal.solidChrome)
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *) {
            #expect(normal.usesControlGlass)
        } else {
            #expect(!normal.usesControlGlass)
        }
        #else
        #expect(!normal.usesControlGlass)
        #endif
        for accessible in [
            ShelfColors(dark: dark, contrast: true, showBorders: false),
            ShelfColors(dark: dark, contrast: false, showBorders: true),
            ShelfColors(dark: dark, contrast: false, showBorders: false, reduceTransparency: true)
        ] {
            #expect(accessible.solidChrome)
            #expect(!accessible.usesControlGlass)
        }
    }
}
