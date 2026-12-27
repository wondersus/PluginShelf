import SwiftUI

enum ShelfPreference {
    static let startupPage = "shelfStartupPage"
    static let reduceMotion = "shelfReduceMotion"
    static let libraryInspector = "shelfInspector"
    static let installerInspector = "showInstallerInspector"
}

extension Page {
    // Keep the saved destination independent of translated titles and sidebar order.
    var startupID: String {
        switch self {
        case .library: "library"
        case .receipts: "receipts"
        case .installers: "installers"
        case .vault: "vault"
        case .snapshots: "snapshots"
        }
    }

    static func startupPage(for id: String?) -> Page {
        allCases.first { $0.startupID == id } ?? .library
    }
}

struct ShelfSettings: View {
    @Binding var appearance: ShelfAppearance
    @Environment(\.shelfColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @AppStorage(ShelfPreference.startupPage) private var startupID = Page.library.startupID
    @AppStorage(ShelfPreference.reduceMotion) private var reduceMotion = false
    @AppStorage(ShelfPreference.libraryInspector) private var libraryInspector = true
    @AppStorage(ShelfPreference.installerInspector) private var installerInspector = true

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(get: { Page.startupPage(for: startupID) },
                                          set: { startupID = $0.startupID })) {
                    ForEach(ShelfSidebarNavigation.order, id: \.self) { page in
                        Label(page.rawValue, systemImage: page.symbol).tag(page)
                    }
                } label: {
                    row("启动时打开", symbol: "macwindow")
                }
                .pickerStyle(.menu)
                .tint(colors.primary)
            }

            Section("界面") {
                Picker(selection: $appearance) {
                    ForEach(ShelfAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                } label: {
                    row("外观", symbol: "circle.lefthalf.filled")
                }
                .pickerStyle(.segmented)
                Toggle(isOn: systemReducesMotion ? .constant(true) : $reduceMotion) {
                    row("减少动态效果", symbol: "figure.walk.motion",
                        detail: systemReducesMotion ? "已在系统辅助功能中开启。" : "简化页面切换和面板展开时的动画。")
                }
                .disabled(systemReducesMotion)
            }

            Section("右侧详情面板") {
                Toggle(isOn: $libraryInspector) {
                    row("插件库", symbol: Page.library.symbol)
                }
                Toggle(isOn: $installerInspector) {
                    row("安装包", symbol: Page.installers.symbol)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(colors.surface.ignoresSafeArea())
        .tint(colors.controlAccent)
        .toggleStyle(.switch)
        .frame(width: 480, height: 364)
    }

    private func row(_ title: String, symbol: String, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(colors.primary)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}
