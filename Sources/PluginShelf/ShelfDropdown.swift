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

    static func initialFocus(in items: [Self]) -> Int? {
        let hasBack = if case .back = items.first { true } else { false }
        let choices = items.indices.dropFirst(hasBack ? 1 : 0)
        return choices.first { items[$0].selected && items[$0].enabled }
            ?? choices.first { items[$0].enabled } ?? (hasBack ? 0 : nil)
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
        case .heading: 28
        case .divider: 9
        default: 36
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

    // A non-activating menu leaves its parent's table as first responder.
    @MainActor static func isPresented(in window: NSWindow) -> Bool {
        ShelfDropdown.isPresented(in: window)
    }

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
                            .animation(reduceMotion ? nil : ShelfMotion.spatial, value: expanded)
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

// One native color set per open menu, including the focus layer of every reused row.
private struct ShelfDropdownPalette {
    let ink, selected, muted, disabled, primary, error, divider, checkedFill: NSColor
    let focus, checkedFocus: CGColor
    let showBorders: Bool

    init(_ colors: ShelfColors) {
        ink = NSColor(colors.ink)
        selected = NSColor(colors.onPrimaryContainer)
        muted = NSColor(colors.muted)
        disabled = muted.withAlphaComponent(0.62)
        primary = NSColor(colors.primary)
        error = NSColor(colors.error)
        divider = NSColor(colors.divider)
        checkedFill = NSColor(colors.primaryContainer)
        let opacity: CGFloat = colors.contrast ? 0.15 : 0.09
        focus = ink.withAlphaComponent(opacity).cgColor
        checkedFocus = selected.withAlphaComponent(opacity).cgColor
        showBorders = colors.showBorders
    }
}

@MainActor
private final class ShelfDropdown: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private static var active: ShelfDropdown?
    private static let margin: CGFloat = 6
    private static let radius: CGFloat = 16
    static let rowInset = ShelfRowHighlight.verticalInset
    static let rowRadius = radius - margin - rowInset
    private static let maxHeight: CGFloat = 408
    private static let animationKey = "shelfDropdown"
    private static let levelKey = "shelfDropdownLevel"
    private static let fadeIn = CAMediaTimingFunction(name: .easeOut)
    private static let fadeOut = CAMediaTimingFunction(name: .easeIn)
    private static let expand = CAMediaTimingFunction(controlPoints: 0.05, 0.7, 0.1, 1)
    private static let collapse = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.8, 0.15)

    private weak var anchor: NSView?
    private weak var parent: NSWindow?
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let surface = NSView()
    private var glass: NSView?
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("option"))
    private var items: [ShelfMenuItem] = []
    private var levels: [([ShelfMenuItem], Int)] = []
    private var palette: ShelfDropdownPalette
    private var reduceMotion: Bool
    private let onPresentation: (Bool) -> Void
    private var isOpen = false
    private var pivot = NSPoint.zero
    private var generation = 0
    private var monitor: Any?
    private var search = ""
    private var lastSearch = -TimeInterval.infinity

    static func current(for anchor: NSView?) -> ShelfDropdown? {
        guard let anchor, active?.anchor === anchor else { return nil }
        return active
    }

    static func isPresented(in window: NSWindow) -> Bool {
        guard let active else { return false }
        return active.isOpen && active.parent === window
    }

    static func toggle(from anchor: NSView, title: String, colors: ShelfColors, reduceMotion: Bool,
                       items: () -> [ShelfMenuItem], onPresentation: @escaping (Bool) -> Void) {
        let existing = current(for: anchor)
        if let existing, existing.isOpen { existing.dismiss(); return }
        guard let window = anchor.window, let screen = window.screen ?? NSScreen.main else { return }
        let options = items()
        guard !options.isEmpty else { return }
        if existing == nil { active?.dismiss(immediately: true) }
        let popup = existing ?? ShelfDropdown(anchor: anchor, parent: window, colors: colors,
                                              reduceMotion: reduceMotion, onPresentation: onPresentation)
        active = popup
        // Reverse the surface animation, never the previous action snapshot or submenu.
        popup.levels.removeAll()
        popup.surface.setAccessibilityLabel(title)
        popup.table.setAccessibilityLabel(title)
        popup.show(options, in: screen.visibleFrame, focused: nil)
        popup.open(reversing: existing != nil)
    }

    private init(anchor: NSView, parent: NSWindow, colors: ShelfColors,
                 reduceMotion: Bool, onPresentation: @escaping (Bool) -> Void) {
        self.anchor = anchor
        self.parent = parent
        palette = ShelfDropdownPalette(colors)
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
        surface.layer?.cornerRadius = Self.radius
        surface.layer?.cornerCurve = .circular
        surface.layer?.masksToBounds = true
        surface.setAccessibilityElement(true)
        surface.setAccessibilityRole(.menu)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = table
        applySurface(colors)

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
    }

    private var anchorRect: NSRect {
        guard let anchor, let parent else { return .zero }
        return parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    private func show(_ items: [ShelfMenuItem], in screen: NSRect, focused: Int?) {
        search = ""
        let visible = screen.insetBy(dx: 8, dy: 8)
        let button = anchorRect
        let gap: CGFloat = 4
        let below = max(0, button.minY - gap - visible.minY)
        let above = max(0, visible.maxY - button.maxY - gap)
        var contentHeight = Self.margin * 2
        var widestTitle = ""
        var longest = 0
        for item in items {
            contentHeight += item.height
            let title = item.title
            let length = title.utf16.count
            if length > longest {
                widestTitle = title
                longest = length
            }
        }
        let desired = min(Self.maxHeight, contentHeight)
        let opensAbove = below < desired && above > below
        let height = min(desired, max(1, opensAbove ? above : below))
        let measured = (widestTitle as NSString).size(withAttributes: [.font: ShelfTableCellStyle.body.font]).width
        let width = min(visible.width, max(button.width, min(394, max(178, ceil(measured) + 74))))
        let x = min(max(button.minX, visible.minX), visible.maxX - width)
        let requestedY = opensAbove ? button.maxY + gap : button.minY - gap - height
        let y = min(max(requestedY, visible.minY), visible.maxY - height)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: false)
        pivot = NSPoint(x: min(width, max(0, button.midX - x)), y: opensAbove ? 0 : height)
        scroll.frame = surface.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        column.width = scroll.contentSize.width
        // Resizing the panel can synchronously lay out the previous rows.
        // Publish the new snapshot only when the table can reload its count.
        self.items = items
        table.reloadData()
        table.sizeLastColumnToFit()
        highlight(focused ?? ShelfMenuItem.initialFocus(in: items))
    }

    private func open(reversing: Bool) {
        guard let parent else { dismiss(immediately: true); return }
        isOpen = true
        panel.ignoresMouseEvents = false
        onPresentation(true)
        if reversing {
            scroll.layer?.removeAnimation(forKey: Self.levelKey)
        } else {
            parent.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            installDismissal(for: parent)
        }
        animate(opening: true, startingClosed: !reversing)
    }

    private func applySurface(_ colors: ShelfColors) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // This nonactivating panel has no system backdrop. Keep its table and
        // scroll view alive when accessibility preferences change mid-menu.
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *), !colors.solidChrome {
            if glass == nil {
                let effect = NSGlassEffectView(frame: surface.bounds)
                effect.autoresizingMask = [.width, .height]
                effect.cornerRadius = Self.radius
                effect.style = .regular
                let content = NSView(frame: effect.bounds)
                effect.contentView = content
                surface.addSubview(effect)
                content.addSubview(scroll)
                glass = effect
            }
            (glass as? NSGlassEffectView)?.tintColor = NSColor(colors.glassTint)
            surface.layer?.backgroundColor = nil
            surface.layer?.borderWidth = 0
            return
        }
        #endif
        if scroll.superview !== surface { surface.addSubview(scroll) }
        glass?.removeFromSuperview()
        glass = nil
        surface.layer?.backgroundColor = NSColor(colors.panel).cgColor
        surface.layer?.borderColor = NSColor(colors.controlOutline).cgColor
        surface.layer?.borderWidth = colors.controlBorderWidth
    }

    func updateColors(_ colors: ShelfColors) {
        palette = ShelfDropdownPalette(colors)
        applySurface(colors)
        table.enumerateAvailableRowViews { row, index in
            guard let item = self.item(at: index) else { return }
            (row as? ShelfDropdownRow)?.configure(item, palette: self.palette, reduceMotion: self.reduceMotion)
            if let cell = self.table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ShelfDropdownCell {
                cell.configure(item, palette: self.palette)
            }
        }
    }

    func updateMotion(_ reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        table.enumerateAvailableRowViews { row, _ in
            (row as? ShelfDropdownRow)?.setReduceMotion(reduceMotion)
        }
        guard reduceMotion else { return }
        scroll.layer?.removeAnimation(forKey: Self.levelKey)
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
        NotificationCenter.default.removeObserver(self)
        if Self.active === self { Self.active = nil }
        surface.layer?.removeAnimation(forKey: Self.animationKey)
        scroll.layer?.removeAnimation(forKey: Self.levelKey)
        parent?.removeChildWindow(panel)
        panel.close()
    }

    private func animate(opening: Bool, startingClosed: Bool) {
        guard let layer = surface.layer else { if !opening { finishDismissal() }; return }
        generation += 1
        let ticket = generation
        let previous = startingClosed ? nil : layer.animation(forKey: Self.animationKey) as? CAAnimationGroup
        let start = previous == nil ? nil : layer.presentation()
        let opacity: Float = opening ? 1 : 0
        // Keep the edge facing the trigger fixed, even when the panel is clamped to the screen.
        let size = layer.bounds.size
        let shrink = min(0.06, 14 / max(1, size.width, size.height))
        var collapsed = CATransform3DMakeScale(1 - shrink, 1 - shrink, 1)
        collapsed.m41 = (pivot.x - layer.anchorPoint.x * size.width) * shrink
        collapsed.m42 = (pivot.y - layer.anchorPoint.y * size.height) * shrink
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
        let duration = opening ? 0.18 : 0.10
        let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.fromValue = initialOpacity
        fade.toValue = opacity
        fade.duration = opening ? 0.105 : duration
        fade.timingFunction = opening ? Self.fadeIn : Self.fadeOut
        fade.fillMode = .forwards
        let grow = CABasicAnimation(keyPath: #keyPath(CALayer.transform))
        grow.fromValue = NSValue(caTransform3D: initialTransform)
        grow.toValue = NSValue(caTransform3D: transform)
        grow.duration = duration
        grow.timingFunction = opening ? Self.expand : Self.collapse
        let group = CAAnimationGroup()
        group.animations = [fade, grow]
        group.duration = duration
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
        for name in names {
            let source: NSObject = name == NSApplication.didResignActiveNotification ? NSApp : parent
            NotificationCenter.default.addObserver(self, selector: #selector(parentChanged(_:)), name: name, object: source)
        }
    }

    @objc private func parentChanged(_ notification: Notification) { dismiss(immediately: true) }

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
                if item(at: row)?.enabled == true { highlight(row, scroll: false) }
            }
        case .keyDown:
            guard let parent, event.window === parent || event.window === panel else { return event }
            if (parent.firstResponder as? NSTextView)?.hasMarkedText() == true {
                dismiss()
                return event
            }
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
            if case .submenu = item(at: table.selectedRow) { choose(table.selectedRow) }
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
        guard let row else {
            if table.selectedRow != -1 { table.deselectAll(nil) }
            return
        }
        if row != table.selectedRow { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        if scroll { table.scrollRowToVisible(row) }
    }

    @objc private func clickRow() { choose(table.clickedRow) }

    private func choose(_ row: Int) {
        guard isOpen, let item = item(at: row), item.enabled else { return }
        switch item {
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
        guard let screen = parent?.screen ?? NSScreen.main else { dismiss(immediately: true); return }
        show(items, in: screen.visibleFrame, focused: focused)
        panel.invalidateShadow()
        guard !reduceMotion, let layer = scroll.layer else { return }
        let current = layer.animation(forKey: Self.levelKey) == nil ? nil : layer.presentation()
        let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.fromValue = current?.opacity ?? 0.64
        fade.toValue = 1
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = current?.transform.m41 ?? (focused == nil ? 6 : -6)
        slide.toValue = 0
        let arrival = CAAnimationGroup()
        arrival.duration = 0.14
        fade.duration = arrival.duration
        slide.duration = arrival.duration
        arrival.animations = [fade, slide]
        arrival.timingFunction = ShelfMotion.standardTiming
        layer.add(arrival, forKey: Self.levelKey)
    }

    private func item(at row: Int) -> ShelfMenuItem? {
        items.indices.contains(row) ? items[row] : nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { item(at: row)?.height ?? tableView.rowHeight }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { item(at: row)?.enabled == true }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard let item = item(at: row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("menu state")
        let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? ShelfDropdownRow ?? ShelfDropdownRow()
        view.identifier = identifier
        view.configure(item, palette: palette, reduceMotion: reduceMotion)
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let item = item(at: row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("menu item")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? ShelfDropdownCell ?? ShelfDropdownCell()
        cell.identifier = identifier
        cell.configure(item, palette: palette)
        cell.perform = { [weak self, weak cell] in
            guard let self, let cell else { return }
            self.choose(self.table.row(for: cell))
        }
        return cell
    }
}

private final class ShelfDropdownRow: NSTableRowView {
    private var checkedFill: NSColor?
    private var focusFill: CGColor?
    private var focusOutline: NSColor?
    private var focus = ShelfRowHighlight()
    private var reduceMotion = false

    func configure(_ item: ShelfMenuItem, palette: ShelfDropdownPalette, reduceMotion: Bool) {
        checkedFill = item.selected ? palette.checkedFill : nil
        focusFill = item.selected ? palette.checkedFocus : palette.focus
        focusOutline = palette.showBorders ? (item.selected ? palette.selected : palette.ink) : nil
        setReduceMotion(reduceMotion)
        updateFocus()
        needsDisplay = true
    }

    func setReduceMotion(_ value: Bool) {
        reduceMotion = value
        if value { focus.settle() }
    }

    override func prepareForReuse() {
        focus.remove()
        focusFill = nil
        checkedFill = nil
        focusOutline = nil
        super.prepareForReuse()
    }

    override var isSelected: Bool {
        didSet { if isSelected != oldValue { updateFocus(animate: !reduceMotion) } }
    }

    override func layout() {
        super.layout()
        if isSelected { updateFocus() }
    }

    private func updateFocus(animate: Bool = false) {
        guard let focusFill else { return }
        if isSelected {
            focus.show(in: self, fill: focusFill, inset: ShelfDropdown.rowInset,
                       cornerRadius: ShelfDropdown.rowRadius, animate: animate)
        } else {
            focus.hide(animate: animate)
        }
    }

    private func outline(strokeWidth: CGFloat = 0) -> NSBezierPath {
        let inset = ShelfDropdown.rowInset + strokeWidth / 2
        let radius = ShelfDropdown.rowRadius - strokeWidth / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        path.lineWidth = strokeWidth
        return path
    }

    // The checked value stays visible while AppKit moves the pointer or keyboard focus.
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard let checkedFill else { return }
        checkedFill.setFill()
        outline().fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard let focusOutline else { return }
        focusOutline.setStroke()
        outline(strokeWidth: ShelfMetrics.focusedBorderWidth).stroke()
    }
}

private final class ShelfDropdownCell: NSTableCellView {
    private static let icon = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    private static let chevron = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
    private let titleLabel = NSTextField(labelWithString: "")
    private var detailLabel: NSTextField?
    private var leading: NSImageView?
    private var trailing: NSImageView?
    private var rule: NSBox?
    var perform: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setAccessibilityElement(false)
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) { nil }

    private func attach<T: NSView>(_ child: T) -> T {
        child.setAccessibilityElement(false)
        addSubview(child)
        return child
    }

    private func icon(_ current: NSImageView?, symbol: String?, style: NSImage.SymbolConfiguration,
                      tint: NSColor) -> NSImageView? {
        guard let symbol else {
            current?.isHidden = true
            return current
        }
        let view = current ?? attach(NSImageView())
        view.symbolConfiguration = style
        view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        view.contentTintColor = tint
        view.isHidden = view.image == nil
        return view
    }

    func configure(_ item: ShelfMenuItem, palette: ShelfDropdownPalette) {
        var leadingSymbol: String?
        var trailingSymbol: String?
        var detail = ""
        var divider = false
        var role: NSAccessibility.Role = .menuItem
        let ink: NSColor
        let font: NSFont
        switch item {
        case let .action(_, symbol, selected, enabled, destructive, _):
            leadingSymbol = symbol
            trailingSymbol = selected ? "checkmark.circle.fill" : nil
            let text = selected ? palette.selected : palette.ink
            ink = !enabled ? palette.disabled : destructive ? palette.error : text
            font = selected ? ShelfTableCellStyle.name.font : ShelfTableCellStyle.body.font
        case let .submenu(_, value, _):
            detail = value ?? ""
            trailingSymbol = "chevron.right"
            ink = palette.ink
            font = ShelfTableCellStyle.body.font
        case .back:
            leadingSymbol = "chevron.left"
            ink = palette.primary
            font = ShelfTableCellStyle.label.font
        case .heading:
            role = .staticText
            ink = palette.primary
            font = ShelfTableCellStyle.label.font
        case .divider:
            divider = true
            ink = palette.muted
            font = ShelfTableCellStyle.label.font
        }
        if divider {
            if rule == nil {
                let line = NSBox()
                line.boxType = .custom
                line.borderWidth = 0
                rule = attach(line)
            }
            rule?.fillColor = palette.divider
        }
        rule?.isHidden = !divider
        titleLabel.isHidden = divider
        if !divider {
            if titleLabel.stringValue != item.title { titleLabel.stringValue = item.title }
            if titleLabel.font != font { titleLabel.font = font }
            titleLabel.textColor = ink
        }
        if !detail.isEmpty {
            if detailLabel == nil {
                let label = NSTextField(labelWithString: "")
                label.maximumNumberOfLines = 1
                label.lineBreakMode = .byTruncatingTail
                label.font = ShelfTableCellStyle.subtitleFont
                detailLabel = attach(label)
            }
            detailLabel?.stringValue = detail
            detailLabel?.textColor = palette.muted
        }
        detailLabel?.isHidden = detail.isEmpty
        leading = icon(leading, symbol: leadingSymbol, style: leadingSymbol == "chevron.left" ? Self.chevron : Self.icon,
                       tint: ink)
        trailing = icon(trailing, symbol: trailingSymbol, style: item.selected ? Self.icon : Self.chevron,
                        tint: item.selected ? ink : palette.muted)
        toolTip = item.title.isEmpty ? nil : item.title
        setAccessibilityElement(!divider)
        setAccessibilityRole(role)
        setAccessibilityLabel(item.title)
        setAccessibilityEnabled(item.enabled)
        setAccessibilitySelected(item.selected)
        setAccessibilityValue(detail.isEmpty ? nil : detail)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let middle = bounds.midY
        if let rule, !rule.isHidden {
            rule.frame = NSRect(x: 12, y: floor(middle), width: max(0, bounds.width - 24), height: 1)
            return
        }
        var left: CGFloat = 12
        var right = bounds.width - 12
        if let leading, !leading.isHidden {
            leading.frame = NSRect(x: 11, y: middle - 9, width: 18, height: 18)
            left = 38
        }
        if let trailing, !trailing.isHidden {
            trailing.frame = NSRect(x: bounds.width - 29, y: middle - 9, width: 18, height: 18)
            right = bounds.width - 36
        }
        if let detailLabel, !detailLabel.isHidden {
            let size = detailLabel.intrinsicContentSize
            let width = min(max(0, right - left) * 0.45, size.width)
            detailLabel.frame = NSRect(x: right - width, y: middle - size.height / 2, width: width, height: size.height)
            if width > 0 { right -= width + 8 }
        }
        let titleHeight = titleLabel.intrinsicContentSize.height
        titleLabel.frame = NSRect(x: left, y: middle - titleHeight / 2,
                                  width: max(0, right - left), height: titleHeight)
    }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), let perform else { return false }
        perform()
        return true
    }
}
