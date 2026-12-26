import AppKit
import SwiftUI

struct ShelfTableColumn<Row> {
    let id: String
    let title: String
    let minWidth: CGFloat
    let width: CGFloat
    let sort: KeyPathComparator<Row>
    var hidden = false
    let content: (Row) -> ShelfTableCellContent
}

struct ShelfTableCellContent {
    var title: String
    var subtitle: String?
    var tooltip: String?
    var style: ShelfTableCellStyle = .label
    var secondary = false
    var icon: ShelfTableIcon?
}

enum ShelfTableCellStyle {
    case name, body, label, numeric

    var font: NSFont {
        switch self {
        case .name: return Self.nameFont
        case .body: return Self.bodyFont
        case .label: return Self.labelFont
        case .numeric: return Self.numericFont
        }
    }

    static let subtitleFont = preferred(.regular, size: 12)
    private static let nameFont = preferred(.medium, size: 14)
    private static let bodyFont = preferred(.regular, size: 14)
    private static let labelFont = preferred(.medium, size: 12)
    private static let numericFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    private static func preferred(_ weight: ShelfTypeface.Weight, size: CGFloat) -> NSFont {
        if let name = ShelfTypeface.postScriptName(for: weight), let font = NSFont(name: name, size: size) { return font }
        return NSFont.systemFont(ofSize: size, weight: weight == .medium ? .medium : .regular)
    }
}

struct ShelfTableIcon {
    let name: String
    let fill: Color
    let ink: Color
}

enum ShelfTableAction {
    case item(String, symbol: String, () -> Void)
    case separator
}

struct ShelfNativeTable<Rows: RandomAccessCollection & Equatable>: NSViewRepresentable
where Rows.Index == Int, Rows.Element: Identifiable & Equatable, Rows.Element.ID == String {
    typealias Row = Rows.Element
    @Environment(\.isEnabled) private var enabled
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let rows: Rows
    @Binding var selection: Set<String>
    @Binding var sort: KeyPathComparator<Row>
    let columns: [ShelfTableColumn<Row>]
    let colors: ShelfColors
    let protectedPaths: Set<String>
    var rowPositions: (() -> [String: Int])? = nil
    var contentRevision: ObjectIdentifier? = nil
    let menuItems: (Set<String>, Row?) -> [ShelfTableAction]
    let open: (Set<String>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true

        let table = MouseTable()
        table.setAccessibilityLabel("插件库")
        table.style = .inset
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 35
        table.intercellSpacing = NSSize(width: 5, height: 1)
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.headerView = NSTableHeaderView()
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openRows)
        table.contextItems = { [weak coordinator = context.coordinator, weak table] row in
            guard let table else { return nil }
            return coordinator?.menu(for: row, table: table)
        }
        scroll.documentView = table
        ShelfTableHeader.apply(to: table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? MouseTable else { return }
        context.coordinator.update(self, in: table)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let table = scroll.documentView as? MouseTable else { return }
        table.contextItems = nil
        table.target = nil
        table.delegate = nil
        table.dataSource = nil
    }

    final class MouseTable: NSTableView {
        var contextItems: ((Int) -> NSMenu?)?

        override func menu(for event: NSEvent) -> NSMenu? {
            guard isEnabled else { return nil }
            let location = convert(event.locationInWindow, from: nil)
            let index = row(at: location)
            guard index >= 0 else { return nil }
            if !selectedRowIndexes.contains(index) {
                selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
            return contextItems?(index)
        }
    }

    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        private var source: ShelfNativeTable
        private var rowFill: CGColor
        private var textInk: TableInk
        private var rowIndices: [String: Int] = [:]
        private var appliedSelection: Set<String>?
        private var applying = false
        private var imageCache: [String: NSImage] = [:]
        private var columnIDs: [String] = []
        private var columnPositions: [String: Int] = [:]
        private var columnWidths: [String: CGFloat] = [:]

        init(_ source: ShelfNativeTable) {
            self.source = source
            rowFill = NSColor(source.colors.rowSelection).cgColor
            textInk = TableInk(colors: source.colors)
        }

        func update(_ next: ShelfNativeTable, in table: NSTableView) {
            let rowsChanged = source.rows != next.rows || table.tableColumns.isEmpty
            let colorsChanged = source.colors != next.colors || table.tableColumns.isEmpty
            let contentChanged = source.protectedPaths != next.protectedPaths || source.contentRevision != next.contentRevision
            let motionChanged = source.reduceMotion != next.reduceMotion
            source = next
            applying = true
            defer { applying = false }
            if rowsChanged { rowIndices = [:] }
            if colorsChanged {
                rowFill = NSColor(next.colors.rowSelection).cgColor
                textInk = TableInk(colors: next.colors)
                table.gridColor = NSColor(next.colors.divider).withAlphaComponent(0.58)
            }
            if table.isEnabled != next.enabled { table.isEnabled = next.enabled }
            let columnsChanged = updateColumns(table)
            let reloaded = rowsChanged || colorsChanged || columnsChanged
            if reloaded {
                table.reloadData()
            } else if contentChanged {
                var available = IndexSet()
                table.enumerateAvailableRowViews { _, row in
                    if next.rows.indices.contains(row) { available.insert(row) }
                }
                if !available.isEmpty {
                    table.reloadData(forRowIndexes: available, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
                }
            }
            if motionChanged {
                table.enumerateAvailableRowViews { view, _ in
                    (view as? HighlightRow)?.setReduceMotion(next.reduceMotion)
                }
            }

            let wanted = next.selection
            if reloaded || contentChanged || appliedSelection != wanted {
                if !wanted.isEmpty && rowIndices.isEmpty {
                    rowIndices = next.rowPositions?() ?? Dictionary(next.rows.enumerated().lazy.map { ($0.element.id, $0.offset) },
                                                                   uniquingKeysWith: { first, _ in first })
                }
                // AppKit coalesces ordered indexes without shifting partial ranges for each insertion.
                let current = IndexSet(wanted.compactMap { rowIndices[$0] }.sorted())
                if table.selectedRowIndexes != current { table.selectRowIndexes(current, byExtendingSelection: false) }
                appliedSelection = wanted
            }

            let descriptors = table.sortDescriptors
            let sort = next.sort
            if let column = next.columns.first(where: { $0.sort.keyPath == sort.keyPath }) {
                let ascending = sort.order == .forward
                if descriptors.count != 1 || descriptors.first?.key != column.id || descriptors.first?.ascending != ascending {
                    table.sortDescriptors = [NSSortDescriptor(key: column.id, ascending: ascending)]
                }
            } else if !descriptors.isEmpty {
                table.sortDescriptors = []
            }
        }

        private func updateColumns(_ table: NSTableView) -> Bool {
            let rebuilt = !columnIDs.elementsEqual(source.columns.lazy.map(\.id))
            var needsFit = rebuilt
            if rebuilt {
                for column in table.tableColumns { table.removeTableColumn(column) }
                columnIDs = source.columns.map(\.id)
                columnPositions = Dictionary(uniqueKeysWithValues: source.columns.enumerated().map { ($0.element.id, $0.offset) })
                columnWidths = Dictionary(uniqueKeysWithValues: source.columns.map { ($0.id, $0.width) })
                for column in source.columns {
                    let native = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                    native.title = column.title
                    native.minWidth = column.minWidth
                    native.width = column.width
                    native.isHidden = column.hidden
                    let flexible = column.id == "name" || column.id == "vendor" || source.columns.count == 1
                    native.resizingMask = flexible ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
                    native.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: column.sort.order == .forward)
                    table.addTableColumn(native)
                }
            } else {
                for native in table.tableColumns {
                    guard let index = columnPositions[native.identifier.rawValue] else { continue }
                    let column = source.columns[index]
                    if native.isHidden != column.hidden {
                        native.isHidden = column.hidden
                        needsFit = true
                    }
                    let width = column.width
                    if columnWidths[native.identifier.rawValue] != width {
                        native.width = width
                        columnWidths[native.identifier.rawValue] = width
                        needsFit = true
                    }
                }
            }
            if needsFit, !source.columns.isEmpty, let scroll = table.enclosingScrollView, scroll.contentSize.width > 0 {
                table.sizeToFit()
            }
            return rebuilt
        }

        func numberOfRows(in tableView: NSTableView) -> Int { source.rows.count }

        func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("ShelfSelection")
            let view = (table.makeView(withIdentifier: id, owner: nil) as? HighlightRow) ?? HighlightRow()
            view.identifier = id
            view.configure(fill: rowFill, reduceMotion: source.reduceMotion)
            return view
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            (rowView as? HighlightRow)?.setDisplayed(true)
        }

        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            (rowView as? HighlightRow)?.setDisplayed(false)
        }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard source.rows.indices.contains(row), let column, let index = columnPositions[column.identifier.rawValue] else { return nil }
            let style = source.columns[index].content(source.rows[row])
            let cell = (table.makeView(withIdentifier: column.identifier, owner: nil) as? TextCell) ?? TextCell()
            cell.identifier = column.identifier
            let icon = style.icon.flatMap { symbol -> NSImage? in
                if let cached = imageCache[symbol.name] { return cached }
                let image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
                imageCache[symbol.name] = image
                return image
            }
            cell.configure(style, icon: icon, ink: textInk)
            return cell
        }

        func tableView(_ table: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !applying, let descriptor = table.sortDescriptors.first, let key = descriptor.key,
                  let index = columnPositions[key] else { return }
            var comparator = source.columns[index].sort
            comparator.order = descriptor.ascending ? .forward : .reverse
            if source.sort != comparator { source.sort = comparator }
        }

        func tableViewSelectionDidChange(_ note: Notification) {
            guard !applying, let table = note.object as? NSTableView else { return }
            let ids = selection(in: table)
            appliedSelection = ids
            if ids != source.selection { source.selection = ids }
        }

        private func selection(in table: NSTableView) -> Set<String> {
            Set(table.selectedRowIndexes.compactMap { source.rows.indices.contains($0) ? source.rows[$0].id : nil })
        }

        @objc func openRows(_ table: NSTableView) {
            guard table.isEnabled, table.clickedRow >= 0 else { return }
            let ids = selection(in: table)
            if !ids.isEmpty { source.open(ids) }
        }

        func menu(for index: Int, table: NSTableView) -> NSMenu? {
            let ids = selection(in: table)
            let clicked = source.rows.indices.contains(index) ? source.rows[index] : nil
            let items = source.menuItems(ids, clicked)
            guard !items.isEmpty else { return nil }
            let menu = NSMenu()
            for action in items {
                switch action {
                case .separator: menu.addItem(.separator())
                case let .item(title, symbol, invoke):
                    let item = NSMenuItem(title: title, action: #selector(invokeMenu(_:)), keyEquivalent: "")
                    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                    item.target = self
                    item.representedObject = invoke
                    menu.addItem(item)
                }
            }
            return menu
        }

        @objc private func invokeMenu(_ item: NSMenuItem) {
            (item.representedObject as? () -> Void)?()
        }
    }
}

private final class HighlightRow: NSTableRowView {
    private var fill: CGColor?
    private var reduceMotion = false
    private var displayed = false
    private var highlight = ShelfRowHighlight()

    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }

    override var isSelected: Bool {
        didSet { if isSelected != oldValue { updateHighlight(animate: !reduceMotion) } }
    }

    override var isNextRowSelected: Bool {
        didSet { if isNextRowSelected != oldValue { needsDisplay = true } }
    }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawSeparator(in dirtyRect: NSRect) {
        guard !isSelected && !isNextRowSelected else { return }
        super.drawSeparator(in: dirtyRect)
    }

    override func layout() {
        super.layout()
        if isSelected { updateHighlight() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateHighlight()
    }

    override func viewDidHide() {
        super.viewDidHide()
        highlight.settle()
    }

    override func prepareForReuse() {
        setDisplayed(false)
        super.prepareForReuse()
    }

    func setDisplayed(_ value: Bool) {
        displayed = value
        if value { updateHighlight() } else { highlight.remove() }
    }

    func configure(fill: CGColor, reduceMotion: Bool) {
        self.fill = fill
        setReduceMotion(reduceMotion)
    }

    func setReduceMotion(_ value: Bool) {
        reduceMotion = value
        if value { highlight.settle() }
    }

    private func updateHighlight(animate: Bool = false) {
        // AppKit may reset the previous selection while preparing a recycled row.
        guard displayed else { return }
        guard window != nil, selectionHighlightStyle != .none, let fill else { highlight.remove(); return }
        let animate = animate && !isHiddenOrHasHiddenAncestor
        if isSelected {
            highlight.show(in: self, fill: fill, inset: 4, animate: animate)
        } else {
            highlight.hide(animate: animate)
        }
    }
}

private struct TableInk {
    let primary: NSColor
    let secondary: NSColor
    let selected: NSColor

    init(colors: ShelfColors) {
        primary = NSColor(colors.ink)
        secondary = NSColor(colors.muted)
        selected = NSColor(colors.onRowSelection)
    }
}

private final class TextCell: NSTableCellView {
    private struct LabelMetrics {
        let height: CGFloat
        let inkCenter: CGFloat
        let baseline: CGFloat

        init(_ label: NSTextField) {
            height = label.intrinsicContentSize.height
            inkCenter = (label.font?.capHeight ?? 0) / 2
            baseline = label.firstBaselineOffsetFromTop
        }
    }

    private let value = NSTextField(labelWithString: "")
    private var caption: NSTextField?
    private var titleMetrics: LabelMetrics?
    private var captionMetrics: LabelMetrics?
    private var badge: NSView?
    private var symbol: NSImageView?
    private var ink: TableInk?
    private var badgeInk: Color?
    private var badgeFill: Color?
    private var secondary = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        value.lineBreakMode = .byTruncatingTail
        value.maximumNumberOfLines = 1
        addSubview(value)
        textField = value
    }

    required init?(coder: NSCoder) { nil }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if backgroundStyle != oldValue { updateInk() } }
    }

    func configure(_ content: ShelfTableCellContent, icon: NSImage?, ink: TableInk) {
        self.ink = ink
        secondary = content.secondary
        var geometryChanged = false
        if value.stringValue != content.title {
            value.stringValue = content.title
            geometryChanged = true
        }
        let font = content.style.font
        if value.font != font {
            value.font = font
            geometryChanged = true
        }
        if let subtitle = content.subtitle {
            if caption == nil { geometryChanged = true }
            let label = caption ?? addCaption()
            if label.stringValue != subtitle {
                label.stringValue = subtitle
                geometryChanged = true
            }
            if label.isHidden {
                label.isHidden = false
                geometryChanged = true
            }
        } else if let caption, !caption.isHidden {
            caption.isHidden = true
            geometryChanged = true
        }
        if let icon, let badgeColors = content.icon {
            if symbol == nil { geometryChanged = true }
            let image = symbol ?? addBadge()
            if image.image !== icon { image.image = icon }
            if badgeInk != badgeColors.ink {
                image.contentTintColor = NSColor(badgeColors.ink)
                badgeInk = badgeColors.ink
            }
            if badgeFill != badgeColors.fill {
                badge?.layer?.backgroundColor = NSColor(badgeColors.fill).cgColor
                badgeFill = badgeColors.fill
            }
            if let badge, badge.isHidden {
                badge.isHidden = false
                geometryChanged = true
            }
        } else if let badge, !badge.isHidden {
            badge.isHidden = true
            geometryChanged = true
        }
        if toolTip != content.tooltip { toolTip = content.tooltip }
        updateInk()
        if geometryChanged { invalidateLabelMetrics() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        invalidateLabelMetrics()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateLabelMetrics()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateLabelMetrics()
    }

    private func invalidateLabelMetrics() {
        titleMetrics = nil
        captionMetrics = nil
        needsLayout = true
    }

    private func updateInk() {
        guard let ink else { return }
        let selected = backgroundStyle == .emphasized
        let titleInk = selected ? ink.selected : secondary ? ink.secondary : ink.primary
        if value.textColor != titleInk { value.textColor = titleInk }
        if let caption {
            let captionInk = selected ? ink.selected : ink.secondary
            if caption.textColor != captionInk { caption.textColor = captionInk }
        }
    }

    private func addCaption() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.font = ShelfTableCellStyle.subtitleFont
        addSubview(label)
        caption = label
        return label
    }

    // Keep the symbol legible on its own tonal background, including in an emphasized table row.
    private final class BadgeSymbolCell: NSImageCell {
        override var backgroundStyle: NSView.BackgroundStyle {
            get { .normal }
            set { super.backgroundStyle = .normal }
        }
    }

    private func addBadge() -> NSImageView {
        let container = NSView()
        let image = NSImageView()
        image.cell = BadgeSymbolCell()
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.cornerCurve = .continuous
        container.setAccessibilityElement(false)
        image.imageScaling = .scaleProportionallyDown
        container.addSubview(image)
        addSubview(container)
        badge = container
        symbol = image
        return image
    }

    override func layout() {
        super.layout()
        let padding: CGFloat = 4
        let gap = badge?.isHidden == false ? 34.0 : 0
        if let badge, !badge.isHidden {
            let frame = NSRect(x: padding, y: (bounds.height - 26) / 2, width: 26, height: 26)
            if badge.frame != frame { badge.frame = frame }
            if let symbol {
                let frame = badge.bounds.insetBy(dx: 6, dy: 6)
                if symbol.frame != frame { symbol.frame = frame }
            }
        }
        let start = padding + gap
        let width = max(0, bounds.width - start - padding)
        let scale = window?.backingScaleFactor ?? 1
        // Sidebar and window resizing can change width repeatedly without changing label metrics.
        let title = titleMetrics ?? LabelMetrics(value)
        titleMetrics = title
        if let caption, !caption.isHidden {
            let gap: CGFloat = 1
            let subtitle = captionMetrics ?? LabelMetrics(caption)
            captionMetrics = subtitle
            position(value, x: start, width: width, metrics: title,
                     center: bounds.midY + (subtitle.height + gap) / 2, scale: scale)
            position(caption, x: start, width: width, metrics: subtitle,
                     center: bounds.midY - (title.height + gap) / 2, scale: scale)
        } else {
            position(value, x: start, width: width, metrics: title, center: bounds.midY, scale: scale)
        }
    }

    private func position(_ label: NSTextField, x: CGFloat, width: CGFloat, metrics: LabelMetrics,
                          center: CGFloat, scale: CGFloat) {
        let top = center - metrics.inkCenter + metrics.baseline
        let y = ((top - metrics.height) * scale).rounded() / scale
        let frame = NSRect(x: x, y: y, width: width, height: metrics.height)
        if label.frame != frame { label.frame = frame }
    }
}
