import AppKit
import SwiftUI

struct ShelfTableColumn<Row> {
    let id: String
    let title: String
    let minWidth: CGFloat
    let width: CGFloat
    var sort: KeyPathComparator<Row>? = nil
    var hidden = false
    var checkbox = false
    var refreshesWithContent = true
    let content: (Row) -> ShelfTableCellContent
}

struct ShelfTableCellContent {
    var title: String
    var subtitle: String?
    var tooltip: String?
    var style: ShelfTableCellStyle = .label
    var secondary = false
    var icon: ShelfTableIcon?
    var subtitleSymbol: String?
    var subtitleHelp: String?
    var check: ShelfTableCheck?
}

enum ShelfTableCellStyle {
    case name, filename, body, label, numeric, identifier

    var font: NSFont {
        switch self {
        case .name, .filename: return Self.nameFont
        case .body: return Self.bodyFont
        case .label, .identifier: return Self.labelFont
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
    case item(String, symbol: String, enabled: Bool = true, () -> Void)
    case separator
}

struct ShelfTableCheck {
    let checked: Bool
    let enabled: Bool
    let set: (Bool) -> Void
}

struct ShelfNativeTable<Rows: RandomAccessCollection, Order: Equatable>: NSViewRepresentable
where Rows.Index == Int, Rows.Element: Identifiable, Rows.Element.ID == String {
    typealias Row = Rows.Element
    @Environment(\.isEnabled) private var enabled
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let rows: Rows
    // The row sequence controls recycling. A change to a badge or checkbox only refreshes visible cells.
    let rowOrder: Order
    @Binding var selection: Set<String>
    var sort: Binding<KeyPathComparator<Row>>? = nil
    let columns: [ShelfTableColumn<Row>]
    let colors: ShelfColors
    let protectedPaths: Set<String>
    var rowPositions: (() -> [String: Int])? = nil
    var contentRevision: AnyHashable? = nil
    var label = "插件库"
    var rowHeight: CGFloat = 35
    var multipleSelection = true
    var selectAllChecks: (() -> Void)?
    var keyAction: ((NSEvent, Int) -> Bool)?
    var onDisplay: ((Row) -> Task<Void, Never>?)?
    let menuItems: (Set<String>, Row?) -> [ShelfTableAction]
    let open: (Set<String>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = TableScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true

        let table = InputTable()
        table.setAccessibilityLabel(label)
        table.style = .inset
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAutomaticRowHeights = false
        table.rowHeight = rowHeight
        table.intercellSpacing = NSSize(width: 5, height: 1)
        table.allowsMultipleSelection = multipleSelection
        table.allowsEmptySelection = true
        table.headerView = sort == nil ? nil : NSTableHeaderView()
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openRows)
        table.contextItems = { [weak coordinator = context.coordinator, weak table] row in
            guard let table else { return nil }
            return coordinator?.menu(for: row, table: table)
        }
        table.keyAction = keyAction
        table.selectAllChecks = selectAllChecks
        scroll.documentView = table
        ShelfTableHeader.apply(to: table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? InputTable else { return }
        context.coordinator.update(self, in: table)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let table = scroll.documentView as? InputTable else { return }
        table.contextItems = nil
        table.selectAllChecks = nil
        table.keyAction = nil
        table.target = nil
        table.delegate = nil
        table.dataSource = nil
    }

    final class InputTable: NSTableView {
        var contextItems: ((Int) -> NSMenu?)?
        private var monitor: Any?
        var selectAllChecks: (() -> Void)? {
            didSet { if keyAction == nil && (selectAllChecks == nil) != (oldValue == nil) { updateMonitor() } }
        }
        var keyAction: ((NSEvent, Int) -> Bool)? {
            didSet { if (keyAction == nil) != (oldValue == nil) { updateMonitor() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateMonitor()
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        private var acceptsCommands: Bool {
            guard let window, isEnabled, !isHiddenOrHasHiddenAncestor else { return false }
            return window.attachedSheet == nil && !ShelfMenu.isPresented(in: window)
        }

        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(selectAll(_:)), selectAllChecks != nil { return acceptsCommands }
            return super.validateUserInterfaceItem(item)
        }

        override func selectAll(_ sender: Any?) {
            guard let selectAllChecks else { return super.selectAll(sender) }
            if acceptsCommands { selectAllChecks() }
        }

        private func updateMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil, keyAction != nil || selectAllChecks != nil else { return }
            // A checked list has one cursor. Only Select All can act from elsewhere
            // on the page. Text editing and all row commands keep their own focus.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, self.acceptsCommands else { return event }
                if let selectAll = self.selectAllChecks,
                   event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
                   event.charactersIgnoringModifiers?.lowercased() == "a" {
                    if let editor = window.firstResponder as? NSTextView,
                       !editor.isFieldEditor || !editor.string.isEmpty || editor.hasMarkedText() { return event }
                    if !event.isARepeat { selectAll() }
                    return nil
                }
                guard window.firstResponder === self else { return event }
                return self.keyAction?(event, self.selectedRow) == true ? nil : event
            }
        }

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
        private var appliedSelection: Set<String>?
        private var applying = false
        private var imageCache: [String: NSImage] = [:]
        private var columnPositions: [String: Int] = [:]
        private var checkboxPosition: Int?

        init(_ source: ShelfNativeTable) {
            self.source = source
            rowFill = NSColor(source.colors.rowSelection).cgColor
            textInk = TableInk(colors: source.colors)
        }

        func update(_ next: ShelfNativeTable, in table: InputTable) {
            let rowsChanged = source.rowOrder != next.rowOrder || table.tableColumns.isEmpty
            let colorsChanged = source.colors != next.colors || table.tableColumns.isEmpty
            let contentChanged = source.protectedPaths != next.protectedPaths || source.contentRevision != next.contentRevision || source.enabled != next.enabled
            let motionChanged = source.reduceMotion != next.reduceMotion
            let previous = source.columns
            let pageChanged = source.label != next.label
            // Follow a single selected row through sorting or a cleared search, but
            // don't pull a user back when they have scrolled away from that row.
            let followSelection = !next.multipleSelection && (table.selectedRow < 0 ||
                (rowsChanged && table.visibleRect.intersects(table.rect(ofRow: table.selectedRow))))
            if pageChanged { table.setAccessibilityLabel(next.label) }
            source = next
            applying = true
            defer { applying = false }
            table.keyAction = next.keyAction
            table.selectAllChecks = next.selectAllChecks
            if table.rowHeight != next.rowHeight { table.rowHeight = next.rowHeight }
            if colorsChanged {
                rowFill = NSColor(next.colors.rowSelection).cgColor
                textInk = TableInk(colors: next.colors)
                table.gridColor = NSColor(next.colors.divider).withAlphaComponent(0.58)
            }
            if table.isEnabled != next.enabled { table.isEnabled = next.enabled }
            let columnsChanged = updateColumns(table, from: previous)
            // Rebind existing cells when filtering or sorting. Rows with display tasks
            // need AppKit's remove/add lifecycle so that inspections follow the new items.
            let reloaded = rowsChanged || colorsChanged || columnsChanged
            if colorsChanged || columnsChanged || (rowsChanged && next.onDisplay != nil) {
                table.reloadData()
            } else if rowsChanged || contentChanged {
                if table.numberOfRows != next.rows.count {
                    // A filter replaces the data in place. Animating removal of its tail can
                    // leave a scrolled table displaying an empty area above the new results.
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0
                        table.noteNumberOfRowsChanged()
                    }
                }
                let refresh = table.tableColumns.enumerated().compactMap { index, column -> (Int, ShelfTableColumn<Row>)? in
                    guard !column.isHidden, let spec = specification(for: column), rowsChanged || spec.refreshesWithContent else { return nil }
                    return (index, spec)
                }
                table.enumerateAvailableRowViews { _, row in
                    guard next.rows.indices.contains(row) else { return }
                    for (index, spec) in refresh {
                        if let cell = table.view(atColumn: index, row: row, makeIfNecessary: false) {
                            self.configure(cell, column: spec, row: row)
                        }
                    }
                }
            }
            if motionChanged {
                table.enumerateAvailableRowViews { view, _ in
                    (view as? HighlightRow)?.setReduceMotion(next.reduceMotion)
                }
            }

            let wanted = next.selection
            if reloaded || appliedSelection != wanted {
                let current = selectionIndices(wanted)
                if table.selectedRowIndexes != current { table.selectRowIndexes(current, byExtendingSelection: false) }
                if let first = current.first, followSelection || pageChanged {
                    table.scrollRowToVisible(first)
                } else if pageChanged, !next.rows.isEmpty { table.scrollRowToVisible(0) }
                appliedSelection = wanted
            }

            guard let sort = next.sort?.wrappedValue else { return }
            let descriptors = table.sortDescriptors
            if let column = next.columns.first(where: { $0.sort?.keyPath == sort.keyPath }) {
                let ascending = sort.order == .forward
                if descriptors.count != 1 || descriptors.first?.key != column.id || descriptors.first?.ascending != ascending {
                    table.sortDescriptors = [NSSortDescriptor(key: column.id, ascending: ascending)]
                }
            } else if !descriptors.isEmpty {
                table.sortDescriptors = []
            }
        }

        private func selectionIndices(_ ids: Set<String>) -> IndexSet {
            guard let first = ids.first else { return [] }
            if !source.multipleSelection {
                guard let index = source.rows.firstIndex(where: { $0.id == first }) else { return [] }
                return IndexSet(integer: index)
            }
            if let positions = source.rowPositions?() {
                // AppKit coalesces ordered indexes without shifting partial ranges for each insertion.
                return IndexSet(ids.compactMap { positions[$0] }.sorted())
            }
            return IndexSet(source.rows.indices.filter { ids.contains(source.rows[$0].id) })
        }

        private func updateColumns(_ table: NSTableView, from previous: [ShelfTableColumn<Row>]) -> Bool {
            let columns = source.columns
            let changed = table.tableColumns.isEmpty || !columns.elementsEqual(previous, by: { $0.id == $1.id })
            guard changed || !columns.elementsEqual(previous, by: { $0.width == $1.width && $0.hidden == $1.hidden })
            else { return false }
            // An absent checkbox must not occupy an AX header slot. Restore its user-chosen position on return.
            if changed {
                columnPositions = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($0.element.id, $0.offset) })
                for (index, native) in table.tableColumns.enumerated() where columnPositions[native.identifier.rawValue] == nil {
                    if previous.contains(where: { $0.id == native.identifier.rawValue && $0.checkbox }) { checkboxPosition = index }
                    table.removeTableColumn(native)
                }
            }
            for (index, column) in columns.enumerated() {
                let id = NSUserInterfaceItemIdentifier(column.id)
                if let native = table.tableColumns.first(where: { $0.identifier == id }) {
                    if native.isHidden != column.hidden { native.isHidden = column.hidden }
                    if previous.first(where: { $0.id == column.id })?.width != column.width { native.width = column.width }
                    continue
                }
                let native = NSTableColumn(identifier: id)
                native.title = column.title
                native.minWidth = column.minWidth
                if column.checkbox { native.maxWidth = column.width }
                native.width = column.width
                native.isHidden = column.hidden
                let flexible = column.id == "name" || column.id == "vendor" || columns.count == 1
                native.resizingMask = flexible ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
                if let sort = column.sort {
                    native.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: sort.order == .forward)
                }
                table.addTableColumn(native)
                let position = column.checkbox ? checkboxPosition ?? index : index
                if position < table.numberOfColumns - 1 { table.moveColumn(table.numberOfColumns - 1, toColumn: position) }
            }
            (table.enclosingScrollView as? TableScrollView)?.fitColumns()
            return changed || !columns.elementsEqual(previous, by: { $0.hidden == $1.hidden })
        }

        private func specification(for column: NSTableColumn) -> ShelfTableColumn<Row>? {
            guard let index = columnPositions[column.identifier.rawValue] else { return nil }
            return source.columns[index]
        }

        func numberOfRows(in tableView: NSTableView) -> Int { source.rows.count }

        func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("ShelfSelection")
            let view: HighlightRow
            if let recycled = table.makeView(withIdentifier: id, owner: nil) as? HighlightRow {
                view = recycled
            } else {
                view = HighlightRow()
                view.identifier = id
                // Composite static labels together. Interactive file rows keep
                // the system layers for their checkboxes and status changes.
                view.canDrawSubviewsIntoLayer = !source.columns.contains(where: \.checkbox)
            }
            view.configure(fill: rowFill, reduceMotion: source.reduceMotion)
            return view
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            guard let view = rowView as? HighlightRow else { return }
            view.setDisplayed(true)
            if let onDisplay = source.onDisplay, source.rows.indices.contains(row) {
                view.work = onDisplay(source.rows[row])
            }
        }

        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            (rowView as? HighlightRow)?.setDisplayed(false)
        }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard source.rows.indices.contains(row), let column, let spec = specification(for: column) else { return nil }
            let cell: NSView
            if let recycled = table.makeView(withIdentifier: column.identifier, owner: nil) {
                cell = recycled
            } else {
                cell = spec.checkbox ? CheckCell() : TextCell()
                cell.identifier = column.identifier
            }
            configure(cell, column: spec, row: row)
            return cell
        }

        private func configure(_ cell: NSView, column: ShelfTableColumn<Row>, row: Int) {
            let content = column.content(source.rows[row])
            if let check = cell as? CheckCell, let state = content.check {
                check.configure(content.title, help: content.tooltip, state: state, enabled: source.enabled)
            } else if let text = cell as? TextCell {
                let icon = content.icon.flatMap { image($0.name) }
                let symbol = content.subtitleSymbol.flatMap { image($0) }
                text.configure(content, icon: icon, symbol: symbol, ink: textInk)
            }
        }

        private func image(_ name: String) -> NSImage? {
            if let cached = imageCache[name] { return cached }
            let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            imageCache[name] = image
            return image
        }

        func tableView(_ table: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !applying, let descriptor = table.sortDescriptors.first, let key = descriptor.key,
                  let index = columnPositions[key], var comparator = source.columns[index].sort, let sort = source.sort else { return }
            comparator.order = descriptor.ascending ? .forward : .reverse
            if sort.wrappedValue != comparator { sort.wrappedValue = comparator }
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
            menu.autoenablesItems = false
            for action in items {
                switch action {
                case .separator: menu.addItem(.separator())
                case let .item(title, symbol, enabled, invoke):
                    let item = NSMenuItem(title: title, action: #selector(invokeMenu(_:)), keyEquivalent: "")
                    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                    item.isEnabled = enabled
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

extension ShelfNativeTable where Rows == Order {
    init(rows: Rows, selection: Binding<Set<String>>, sort: Binding<KeyPathComparator<Row>>,
         columns: [ShelfTableColumn<Row>], colors: ShelfColors, protectedPaths: Set<String>,
         rowPositions: (() -> [String: Int])? = nil, contentRevision: ObjectIdentifier? = nil,
         menuItems: @escaping (Set<String>, Row?) -> [ShelfTableAction], open: @escaping (Set<String>) -> Void) {
        self.init(rows: rows, rowOrder: rows, selection: selection, sort: sort, columns: columns,
                  colors: colors, protectedPaths: protectedPaths, rowPositions: rowPositions,
                  contentRevision: contentRevision, menuItems: menuItems, open: open)
    }
}

private final class TableScrollView: NSScrollView {
    private var fittedWidth: CGFloat = 0

    func fitColumns() {
        fittedWidth = 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = contentSize.width
        guard width > 0, fittedWidth != width, let table = documentView as? NSTableView, table.numberOfColumns > 0 else { return }
        // Fit to the final clip view, not the width inherited from a parked page or a previous sidebar frame.
        fittedWidth = width
        table.setFrameSize(NSSize(width: width, height: table.frame.height))
        table.sizeToFit()
    }
}

private final class CheckCell: NSTableCellView {
    private let button = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    override var backgroundStyle: NSView.BackgroundStyle {
        get { .normal }
        set { super.backgroundStyle = .normal }
    }
    private var set: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        button.target = self
        button.action = #selector(changed)
        button.sizeToFit()
        addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ title: String, help: String?, state: ShelfTableCheck, enabled: Bool) {
        set = state.set
        button.setAccessibilityLabel(title)
        button.toolTip = help
        button.isEnabled = enabled && state.enabled
        button.state = state.checked ? .on : .off
    }

    @objc private func changed() { set?(button.state == .on) }

    override func layout() {
        super.layout()
        button.setFrameOrigin(NSPoint(x: (bounds.midX - button.frame.width / 2).rounded(),
                                      y: (bounds.midY - button.frame.height / 2).rounded()))
    }
}

private final class HighlightRow: NSTableRowView {
    private var fill: CGColor?
    private var reduceMotion = false
    var work: Task<Void, Never>?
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
        if value { updateHighlight() }
        else {
            work?.cancel()
            work = nil
            highlight.remove()
        }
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
        let simple: Bool

        init(_ label: NSTextField) {
            height = label.intrinsicContentSize.height
            inkCenter = (label.font?.capHeight ?? 0) / 2
            baseline = label.firstBaselineOffsetFromTop
            simple = Self.isSimple(label.stringValue)
        }

        // Single-line ASCII uses one font. Remeasure fallback glyphs, emoji,
        // combining marks and line breaks with the actual AppKit field.
        static func isSimple(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.allSatisfy { (32...126).contains($0) }
        }
    }

    private let value = NSTextField(labelWithString: "")
    private var caption: NSTextField?
    private var captionSymbol: NSImageView?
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

    func configure(_ content: ShelfTableCellContent, icon: NSImage?, symbol status: NSImage?, ink: TableInk) {
        self.ink = ink
        secondary = content.secondary
        var geometryChanged = false
        if value.stringValue != content.title {
            value.stringValue = content.title
            if titleMetrics?.simple != true || !LabelMetrics.isSimple(content.title) {
                titleMetrics = nil
                geometryChanged = true
            }
        }
        let mode: NSLineBreakMode = content.style == .filename || content.style == .identifier ? .byTruncatingMiddle : .byTruncatingTail
        if value.lineBreakMode != mode { value.lineBreakMode = mode }
        let font = content.style.font
        if value.font != font {
            value.font = font
            titleMetrics = nil
            geometryChanged = true
        }
        if let subtitle = content.subtitle {
            if caption == nil { geometryChanged = true }
            let label = caption ?? addCaption()
            if label.toolTip != content.subtitleHelp { label.toolTip = content.subtitleHelp }
            if label.stringValue != subtitle {
                label.stringValue = subtitle
                captionMetrics = nil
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
        if let status {
            if captionSymbol == nil {
                let image = NSImageView()
                image.cell = BadgeSymbolCell()
                image.setAccessibilityElement(false)
                addSubview(image)
                captionSymbol = image
                geometryChanged = true
            }
            if captionSymbol?.isHidden == true { captionSymbol?.isHidden = false; geometryChanged = true }
            if captionSymbol?.image !== status { captionSymbol?.image = status }
        } else if let captionSymbol, !captionSymbol.isHidden {
            captionSymbol.isHidden = true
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
        if geometryChanged { needsLayout = true }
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
            if let captionSymbol, captionSymbol.contentTintColor != captionInk { captionSymbol.contentTintColor = captionInk }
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
            let center = bounds.midY - (title.height + gap) / 2
            let dx: CGFloat = captionSymbol?.isHidden == false ? 17 : 0
            if let captionSymbol, dx > 0 {
                captionSymbol.frame = NSRect(x: start, y: (center - 6).rounded(), width: 12, height: 12)
            }
            position(caption, x: start + dx, width: max(0, width - dx), metrics: subtitle, center: center, scale: scale)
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
