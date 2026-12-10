import AppKit
import SwiftUI

// Build options on demand so closed menus don't allocate rows or retain action snapshots.
enum ShelfMenuItem {
    case action(String, symbol: String? = nil, selected: Bool = false, enabled: Bool = true,
                destructive: Bool = false, run: () -> Void)
    case submenu(String, value: String? = nil, items: () -> [Self])
    case heading(String)
    case divider
    case back(String)

    static func choices<Value: Equatable>(_ choices: [(String, Value)], selection: Binding<Value>) -> [Self] {
        let selected = selection.wrappedValue
        return choices.map { title, value in
            .action(title, selected: value == selected) { selection.wrappedValue = value }
        }
    }

    static func toggle(_ title: String, selection: Binding<Bool>) -> Self {
        .action(title, selected: selection.wrappedValue) { selection.wrappedValue.toggle() }
    }

    fileprivate var title: String {
        switch self {
        case let .action(title, _, _, _, _, _), let .submenu(title, _, _), let .heading(title), let .back(title): title
        case .divider: ""
        }
    }

    fileprivate var enabled: Bool {
        switch self {
        case let .action(_, _, _, enabled, _, _): enabled
        case .submenu, .back: true
        case .heading, .divider: false
        }
    }

    fileprivate var selected: Bool {
        if case let .action(_, _, selected, _, _, _) = self { return selected }
        return false
    }

    fileprivate var height: CGFloat {
        switch self {
        case .heading: 27
        case .divider: 9
        default: 34
        }
    }
}

struct ShelfMenu: View {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var anchor = ShelfDropdownAnchor.Handle()
    @State private var expanded = false
    let title: String
    let symbol: String
    var active = false
    var iconOnly = false
    let choices: () -> [ShelfMenuItem]

    var body: some View {
        Group {
            if iconOnly {
                Button(action: toggle) { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            } else {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        Label(title, systemImage: symbol).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                            .animation(reduceMotion ? nil : Animation.easeOut(duration: 0.13), value: expanded)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(ShelfButtonStyle(active || expanded ? .activeMenu : .menu, compact: true))
            }
        }
        .accessibilityHint(expanded ? "再按一次关闭" : "展开菜单")
        .background { ShelfDropdownAnchor(handle: anchor).allowsHitTesting(false).accessibilityHidden(true) }
        .onChange(of: reduceMotion) { _, value in
            ShelfDropdown.current(for: anchor.view)?.updateMotion(value)
        }
        .onChange(of: colors) { _, value in
            ShelfDropdown.current(for: anchor.view)?.updateColors(value)
        }
        .onChange(of: enabled) { _, value in
            if !value { ShelfDropdown.current(for: anchor.view)?.dismiss(immediately: true) }
        }
        .onDisappear { ShelfDropdown.current(for: anchor.view)?.dismiss(immediately: true) }
    }

    private func toggle() {
        guard let view = anchor.view else { return }
        ShelfDropdown.toggle(from: view, title: title, colors: colors, reduceMotion: reduceMotion,
                             items: choices, onPresentation: { expanded = $0 })
    }
}

private struct ShelfDropdownAnchor: NSViewRepresentable {
    final class Handle { weak var view: NSView? }
    let handle: Handle

    func makeNSView(context: Context) -> NSView {
        let view = AnchorView()
        handle.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { handle.view = view }

    private final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidHide() {
            super.viewDidHide()
            ShelfDropdown.current(for: self)?.dismiss(immediately: true)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window { ShelfDropdown.current(for: self)?.dismiss(immediately: true) }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

@MainActor
private final class ShelfDropdown: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private static var active: ShelfDropdown?
    private static let margin: CGFloat = 5
    private static let maxHeight: CGFloat = 408
    private static let animationKey = "shelfDropdown"

    private weak var anchor: NSView?
    private weak var parent: NSWindow?
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let surface = NSView()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("option"))
    private var items: [ShelfMenuItem]
    private var levels: [([ShelfMenuItem], Int)] = []
    private var colors: ShelfColors
    private var reduceMotion: Bool
    private let onPresentation: (Bool) -> Void
    private var isOpen = false
    private var opensAbove = false
    private var generation = 0
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var search = ""
    private var lastSearch = -TimeInterval.infinity

    static func current(for anchor: NSView?) -> ShelfDropdown? {
        guard let anchor, active?.anchor === anchor else { return nil }
        return active
    }

    static func toggle(from anchor: NSView, title: String, colors: ShelfColors, reduceMotion: Bool,
                       items: () -> [ShelfMenuItem], onPresentation: @escaping (Bool) -> Void) {
        if let popup = current(for: anchor) {
            if popup.isOpen { popup.dismiss() }
            else { popup.open(reversing: true) }
            return
        }
        guard let window = anchor.window, let screen = window.screen ?? NSScreen.main else { return }
        let options = items()
        guard !options.isEmpty else { return }
        active?.dismiss(immediately: true)
        let popup = ShelfDropdown(anchor: anchor, parent: window, title: title, items: options,
                                  colors: colors, reduceMotion: reduceMotion, onPresentation: onPresentation)
        active = popup
        popup.layout(in: screen.visibleFrame)
        popup.open(reversing: false)
    }

    private init(anchor: NSView, parent: NSWindow, title: String, items: [ShelfMenuItem], colors: ShelfColors,
                 reduceMotion: Bool, onPresentation: @escaping (Bool) -> Void) {
        self.anchor = anchor
        self.parent = parent
        self.items = items
        self.colors = colors
        self.reduceMotion = reduceMotion
        self.onPresentation = onPresentation
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.contentView = surface
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 12
        surface.layer?.masksToBounds = true
        surface.setAccessibilityElement(true)
        surface.setAccessibilityRole(.menu)
        surface.setAccessibilityLabel(title)
        updateColors(colors)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = table
        surface.addSubview(scroll)

        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clickRow)
        table.setAccessibilityLabel(title)
    }

    private var anchorRect: NSRect {
        guard let anchor, let parent else { return .zero }
        return parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    private func layout(in screen: NSRect) {
        let visible = screen.insetBy(dx: 8, dy: 8)
        let button = anchorRect
        let gap: CGFloat = 4
        let below = max(0, button.minY - gap - visible.minY)
        let above = max(0, visible.maxY - button.maxY - gap)
        let contentHeight = items.reduce(Self.margin * 2) { $0 + $1.height }
        let desired = min(Self.maxHeight, contentHeight)
        opensAbove = below < desired && above > below
        let height = min(desired, max(1, opensAbove ? above : below))
        let widestTitle = items.max { $0.title.utf16.count < $1.title.utf16.count }?.title ?? ""
        let measured = (widestTitle as NSString).size(withAttributes: [.font: ShelfTableCellStyle.body.font]).width
        let width = min(visible.width, max(button.width, min(394, max(178, ceil(measured) + 74))))
        let x = min(max(button.minX, visible.minX), visible.maxX - width)
        let requestedY = opensAbove ? button.maxY + gap : button.minY - gap - height
        let y = min(max(requestedY, visible.minY), visible.maxY - height)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: false)
        scroll.frame = surface.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        column.width = scroll.contentSize.width
        table.reloadData()
        table.sizeLastColumnToFit()
    }

    private func open(reversing: Bool) {
        guard let parent else { dismiss(immediately: true); return }
        isOpen = true
        panel.ignoresMouseEvents = false
        onPresentation(true)
        if !reversing {
            parent.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            highlight(items.firstIndex(where: \.selected) ?? items.firstIndex(where: \.enabled))
            installDismissal(for: parent)
        }
        animate(opening: true, startingClosed: !reversing)
    }

    func updateColors(_ colors: ShelfColors) {
        self.colors = colors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer?.backgroundColor = NSColor(colors.containerHigh).cgColor
        surface.layer?.borderColor = NSColor(colors.controlOutline).cgColor
        surface.layer?.borderWidth = colors.controlBorderWidth
        CATransaction.commit()
        table.enumerateAvailableRowViews { row, index in
            guard self.items.indices.contains(index) else { return }
            (row as? ShelfDropdownRow)?.fill = NSColor(colors.rowSelection)
            row.needsDisplay = true
            if let cell = self.table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ShelfDropdownCell {
                cell.configure(self.items[index], colors: colors)
            }
        }
    }

    func updateMotion(_ reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        guard reduceMotion else { return }
        if isOpen { animate(opening: true, startingClosed: false) }
        else { finishDismissal() }
    }

    func dismiss(immediately: Bool = false) {
        if isOpen {
            isOpen = false
            onPresentation(false)
        } else if !immediately { return }
        panel.ignoresMouseEvents = true
        if immediately { finishDismissal() }
        else { animate(opening: false, startingClosed: false) }
    }

    private func finishDismissal() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if Self.active === self { Self.active = nil }
        surface.layer?.removeAnimation(forKey: Self.animationKey)
        parent?.removeChildWindow(panel)
        panel.close()
    }

    private func animate(opening: Bool, startingClosed: Bool) {
        guard let layer = surface.layer else { if !opening { finishDismissal() }; return }
        generation += 1
        let ticket = generation
        let start = startingClosed ? nil : layer.presentation()
        let previous = startingClosed ? nil : layer.animation(forKey: Self.animationKey) as? CAAnimationGroup
        let opacity: Float = opening ? 1 : 0
        let offset = (opensAbove ? -1.0 : 1.0) * layer.bounds.height * 0.018
        let collapsed = CATransform3DTranslate(CATransform3DMakeScale(0.965, 0.965, 1), 0, offset, 0)
        let transform = opening ? CATransform3DIdentity : collapsed
        let previousOpacity = (previous?.animations?.first as? CABasicAnimation)?.fromValue as? Float
        let previousTransform = (previous?.animations?.last as? CABasicAnimation)?.fromValue as? NSValue
        let initialOpacity = start?.opacity ?? previousOpacity ?? (opening ? 0 : 1)
        let initialTransform = start?.transform ?? previousTransform?.caTransform3DValue
            ?? (opening ? collapsed : CATransform3DIdentity)
        layer.removeAnimation(forKey: Self.animationKey)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        layer.transform = transform
        CATransaction.commit()
        guard !reduceMotion else { if !opening { finishDismissal() }; return }

        // A single surface animates without relayout or captured snapshots.
        let duration = opening ? 0.16 : 0.09
        let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.fromValue = initialOpacity
        fade.toValue = opacity
        fade.duration = opening ? 0.10 : duration
        fade.fillMode = .forwards
        let grow = CABasicAnimation(keyPath: #keyPath(CALayer.transform))
        grow.fromValue = NSValue(caTransform3D: initialTransform)
        grow.toValue = NSValue(caTransform3D: transform)
        grow.duration = duration
        let group = CAAnimationGroup()
        group.animations = [fade, grow]
        group.duration = duration
        group.timingFunction = opening ? CAMediaTimingFunction(controlPoints: 0, 0, 0.2, 1)
                                       : CAMediaTimingFunction(controlPoints: 0.3, 0, 1, 1)
        CATransaction.begin()
        if !opening {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == ticket, !self.isOpen else { return }
                    self.finishDismissal()
                }
            }
        }
        layer.add(group, forKey: Self.animationKey)
        CATransaction.commit()
    }

    private func installDismissal(for parent: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown,
            .mouseMoved, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        let names: [Notification.Name] = [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification,
            NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.willBeginSheetNotification,
            NSApplication.didResignActiveNotification]
        observers = names.map { name in
            let source: NSObject = name == NSApplication.didResignActiveNotification ? NSApp : parent
            return NotificationCenter.default.addObserver(forName: name, object: source, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss(immediately: true) }
            }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard isOpen else { return event }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if event.window === panel { return event }
            if event.type == .leftMouseDown, event.window === parent, let parent,
               anchorRect.contains(parent.convertPoint(toScreen: event.locationInWindow)) { return event }
            dismiss()
        case .mouseMoved:
            if event.window === panel {
                let row = table.row(at: table.convert(event.locationInWindow, from: nil))
                if items.indices.contains(row), items[row].enabled, row != table.selectedRow { highlight(row, scroll: false) }
            }
        case .keyDown:
            if handleKey(event) { return nil }
        default: break
        }
        return event
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty else { dismiss(); return false }
        switch event.keyCode {
        case 53: dismiss()
        case 48: dismiss(); return false
        case 125: moveHighlight(by: 1)
        case 126: moveHighlight(by: -1)
        case 115: highlight(items.firstIndex(where: \.enabled))
        case 119: highlight(items.lastIndex(where: \.enabled))
        case 123: if !levels.isEmpty { goBack() }
        case 124:
            if items.indices.contains(table.selectedRow), case .submenu = items[table.selectedRow] { choose(table.selectedRow) }
        case 36, 49, 76: choose(table.selectedRow)
        default:
            guard let characters = event.charactersIgnoringModifiers,
                  characters.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return false }
            typeAhead(characters, timestamp: event.timestamp)
        }
        return true
    }

    private func typeAhead(_ text: String, timestamp: TimeInterval) {
        if timestamp - lastSearch > 0.65 { search = "" }
        lastSearch = timestamp
        search += text
        if let index = items.firstIndex(where: { $0.enabled && $0.title.range(of: search, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }) {
            highlight(index)
        }
    }

    private func moveHighlight(by step: Int) {
        guard !items.isEmpty else { return }
        var index = table.selectedRow
        if index < 0 { index = step > 0 ? items.count - 1 : 0 }
        for _ in items.indices {
            index = (index + step + items.count) % items.count
            if items[index].enabled { highlight(index); return }
        }
    }

    private func highlight(_ row: Int?, scroll: Bool = true) {
        guard let row else { table.deselectAll(nil); return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if scroll { table.scrollRowToVisible(row) }
    }

    @objc private func clickRow() { choose(table.clickedRow) }

    private func choose(_ row: Int) {
        guard isOpen, items.indices.contains(row), items[row].enabled else { return }
        switch items[row] {
        case let .action(_, _, _, _, _, action):
            dismiss()
            action()
        case let .submenu(title, _, children):
            levels.append((items, row))
            showLevel([.back("返回 · " + title)] + children(), focused: nil)
        case .back: goBack()
        case .heading, .divider: break
        }
    }

    private func goBack() {
        guard let (items, index) = levels.popLast() else { return }
        showLevel(items, focused: index)
    }

    private func showLevel(_ items: [ShelfMenuItem], focused: Int?) {
        self.items = items
        search = ""
        if let screen = parent?.screen ?? NSScreen.main { layout(in: screen.visibleFrame) }
        highlight(focused ?? items.dropFirst().indices.first { items[$0].selected }
                  ?? items.dropFirst().indices.first { items[$0].enabled } ?? 0)
        panel.invalidateShadow()
        if !reduceMotion, let layer = surface.layer {
            let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
            fade.fromValue = min(layer.presentation()?.opacity ?? 1, 0.78)
            fade.toValue = 1
            fade.duration = 0.12
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: Self.animationKey)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { items[row].height }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { items[row].enabled }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("menu state")
        let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? ShelfDropdownRow ?? ShelfDropdownRow()
        view.identifier = identifier
        view.fill = NSColor(colors.rowSelection)
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("menu item")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? ShelfDropdownCell ?? ShelfDropdownCell()
        cell.identifier = identifier
        cell.configure(items[row], colors: colors)
        cell.perform = { [weak self, weak cell] in
            guard let self, let cell else { return }
            self.choose(self.table.row(for: cell))
        }
        return cell
    }
}

private final class ShelfDropdownRow: NSTableRowView {
    var fill: NSColor = .clear

    override func drawSelection(in dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
}

private final class ShelfDropdownCell: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let leading = NSImageView()
    private let trailing = NSImageView()
    private let rule = NSBox()
    var perform: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.maximumNumberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail
        rule.boxType = .custom
        rule.borderWidth = 0
        [titleLabel, detailLabel, leading, trailing, rule].forEach {
            $0.setAccessibilityElement(false)
            addSubview($0)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ item: ShelfMenuItem, colors: ShelfColors) {
        var leadingSymbol: String?
        var trailingSymbol: String?
        var detail = ""
        let ink: Color
        let font: NSFont
        switch item {
        case let .action(_, symbol, selected, enabled, destructive, _):
            leadingSymbol = symbol
            trailingSymbol = selected ? "checkmark" : nil
            ink = !enabled ? colors.muted.opacity(0.62) : destructive ? colors.error : colors.ink
            font = ShelfTableCellStyle.body.font
        case let .submenu(_, value, _):
            detail = value ?? ""
            trailingSymbol = "chevron.right"
            ink = colors.ink
            font = ShelfTableCellStyle.body.font
        case .back:
            leadingSymbol = "chevron.left"
            ink = colors.primary
            font = ShelfTableCellStyle.label.font
        case .heading, .divider:
            ink = colors.muted
            font = ShelfTableCellStyle.label.font
        }
        let divider = item.height == 9
        rule.isHidden = !divider
        rule.fillColor = NSColor(colors.divider)
        titleLabel.isHidden = divider
        titleLabel.stringValue = item.title
        titleLabel.font = font
        titleLabel.textColor = NSColor(ink)
        detailLabel.stringValue = detail
        detailLabel.isHidden = detail.isEmpty
        detailLabel.font = ShelfTableCellStyle.subtitleFont
        detailLabel.textColor = NSColor(colors.muted)
        leading.image = leadingSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        leading.contentTintColor = NSColor(ink)
        trailing.image = trailingSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        trailing.contentTintColor = NSColor(item.selected ? colors.primary : colors.muted)
        toolTip = item.title.isEmpty ? nil : item.title
        setAccessibilityElement(!divider)
        setAccessibilityRole(item.height == 27 ? .staticText : .menuItem)
        setAccessibilityLabel(item.title)
        setAccessibilityEnabled(item.enabled)
        setAccessibilitySelected(item.selected)
        setAccessibilityValue(detail.isEmpty ? nil : detail)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let middle = bounds.midY
        let left: CGFloat = leading.image == nil ? 12 : 37
        let right = max(left, bounds.width - (trailing.image == nil ? 12 : 33))
        let detailWidth = detailLabel.isHidden ? 0 : min((right - left) * 0.45, detailLabel.intrinsicContentSize.width)
        leading.frame = NSRect(x: 12, y: middle - 8, width: 16, height: 16)
        trailing.frame = NSRect(x: bounds.width - 27, y: middle - 7, width: 14, height: 14)
        let titleHeight = titleLabel.intrinsicContentSize.height
        titleLabel.frame = NSRect(x: left, y: middle - titleHeight / 2,
                                  width: max(0, right - left - (detailWidth > 0 ? detailWidth + 8 : 0)), height: titleHeight)
        let detailHeight = detailLabel.intrinsicContentSize.height
        detailLabel.frame = NSRect(x: right - detailWidth, y: middle - detailHeight / 2, width: detailWidth, height: detailHeight)
        rule.frame = NSRect(x: 8, y: middle, width: max(0, bounds.width - 16), height: 1)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), let perform else { return false }
        perform()
        return true
    }
}
