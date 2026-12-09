import AppKit
import SwiftUI

/// 原生多列可展开大纲表格（对齐访达与 Cyberduck：彩色图标、悬停自动展开、原地改名、表内拖拽移动/复制、⌘V 粘贴上传）
struct OutlineFileTableView: NSViewRepresentable {
    let appState: AppState
    let treeRevision: Int
    let searchText: String
    let sortKey: FileSortKey
    let sortAscending: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(appState: appState)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = DS.nsCanvas

        let outlineView = DavOutlineView()
        outlineView.keyHandler = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        outlineView.dragEndedHandler = { [weak coordinator = context.coordinator] in
            coordinator?.cancelSpringLoadTimer()
        }
        outlineView.style = .plain
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.backgroundColor = DS.nsCanvas
        outlineView.selectionHighlightStyle = .regular
        outlineView.rowHeight = 34
        outlineView.intercellSpacing = NSSize(width: 6, height: 0)
        outlineView.indentationPerLevel = 16
        outlineView.allowsMultipleSelection = true
        outlineView.allowsEmptySelection = true
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.autosaveTableColumns = true
        outlineView.autosaveName = "DavDropOutlineColumnsV5"

        let nameCol = NSTableColumn(identifier: ColumnID.name)
        nameCol.headerCell = CleanTableHeaderCell(text: "名称", alignment: .left)
        nameCol.width = 232
        nameCol.minWidth = 135
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.name.rawValue, ascending: true)

        let sizeCol = NSTableColumn(identifier: ColumnID.size)
        sizeCol.headerCell = CleanTableHeaderCell(text: "大小", alignment: .right)
        sizeCol.width = 62
        sizeCol.minWidth = 48
        sizeCol.maxWidth = 120
        sizeCol.resizingMask = .userResizingMask
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.size.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: ColumnID.date)
        dateCol.headerCell = CleanTableHeaderCell(text: "修改日期", alignment: .left)
        dateCol.width = 118
        dateCol.minWidth = 108
        dateCol.maxWidth = 175
        dateCol.resizingMask = .userResizingMask
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.date.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: ColumnID.kind)
        kindCol.headerCell = CleanTableHeaderCell(text: "种类", alignment: .left)
        kindCol.width = 62
        kindCol.minWidth = 54
        kindCol.maxWidth = 150
        kindCol.resizingMask = .userResizingMask
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.kind.rawValue, ascending: true)

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(dateCol)
        outlineView.addTableColumn(kindCol)
        outlineView.outlineTableColumn = nameCol

        outlineView.dataSource = context.coordinator
        outlineView.delegate = context.coordinator
        outlineView.target = context.coordinator
        outlineView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))

        // 同时支持外部访达文件拖入上传 + 表内远程文件拖拽移动/复制
        outlineView.registerForDraggedTypes([.fileURL, Coordinator.internalPasteboardType])
        outlineView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)

        let menu = NSMenu()
        menu.delegate = context.coordinator
        outlineView.menu = menu

        scrollView.documentView = outlineView
        context.coordinator.outlineView = outlineView
        context.coordinator.syncFromState(
            revision: treeRevision,
            searchText: searchText,
            sortKey: sortKey,
            sortAscending: sortAscending,
            force: true
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.appState = appState
        context.coordinator.syncFromState(
            revision: treeRevision,
            searchText: searchText,
            sortKey: sortKey,
            sortAscending: sortAscending,
            force: false
        )
    }

    enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("name")
        static let size = NSUserInterfaceItemIdentifier("size")
        static let date = NSUserInterfaceItemIdentifier("date")
        static let kind = NSUserInterfaceItemIdentifier("kind")
    }

    final class OutlineNode: NSObject {
        var item: RemoteItem
        var children: [AnyObject] = []

        init(item: RemoteItem) {
            self.item = item
        }
    }

    final class LoadingPlaceholderNode: NSObject {
        let parentPath: String

        init(parentPath: String) {
            self.parentPath = parentPath
        }
    }

    final class DavOutlineView: NSOutlineView {
        var keyHandler: ((NSEvent) -> Bool)?
        var dragEndedHandler: (() -> Void)?

        override func keyDown(with event: NSEvent) {
            if let keyHandler, keyHandler(event) {
                return
            }
            super.keyDown(with: event)
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            dragEndedHandler?()
            super.draggingExited(sender)
        }

        override func draggingEnded(_ sender: any NSDraggingInfo) {
            dragEndedHandler?()
            super.draggingEnded(sender)
        }
    }

    /// 现代精致行视图（彻底告别刺眼亮蓝选中条：柔和浅冷灰圆角胶囊 + 细腻描边 + 左侧墨黑指示条 + 鼠标悬停微高亮）
    final class CraftOutlineRowView: NSTableRowView {
        private var isHovered = false {
            didSet {
                if oldValue != isHovered { needsDisplay = true }
            }
        }
        private var trackingArea: NSTrackingArea?

        /// 保持内部文字与图标始终为清晰深墨色，不被 AppKit 强行反白
        override var interiorBackgroundStyle: NSView.BackgroundStyle {
            .normal
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
        }

        override func drawBackground(in dirtyRect: NSRect) {
            DS.nsCanvas.setFill()
            dirtyRect.fill()

            // 未选中时的细腻悬停胶囊
            if isHovered && !isSelected {
                let insetRect = bounds.insetBy(dx: 8, dy: 2)
                let path = NSBezierPath(roundedRect: insetRect, xRadius: 7, yRadius: 7)
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hoverColor = isDark
                    ? NSColor(white: 1.0, alpha: 0.04)
                    : NSColor(srgbRed: 0.965, green: 0.972, blue: 0.984, alpha: 1.0)
                hoverColor.setFill()
                path.fill()
            }

            // 极轻行间分隔线（Linear / Vercel 表格风格）
            if !isSelected && !isHovered {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let lineColor = isDark
                    ? NSColor(white: 1.0, alpha: 0.045)
                    : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.045)
                lineColor.setFill()
                NSRect(x: 14, y: bounds.maxY - 1, width: max(0, bounds.width - 28), height: 1).fill()
            }
        }

        override func drawSelection(in dirtyRect: NSRect) {
            guard selectionHighlightStyle != .none else { return }
            let insetRect = bounds.insetBy(dx: 8, dy: 2)
            let path = NSBezierPath(roundedRect: insetRect, xRadius: 7, yRadius: 7)
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            let fillColor = isDark
                ? NSColor(srgbRed: 0.13, green: 0.15, blue: 0.19, alpha: 1.0)
                : NSColor(srgbRed: 0.945, green: 0.955, blue: 0.975, alpha: 1.0)
            let strokeColor = isDark
                ? NSColor(white: 1.0, alpha: 0.12)
                : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.11)
            let accentColor = isDark
                ? NSColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 0.9)
                : NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 0.85)

            fillColor.setFill()
            path.fill()

            strokeColor.setStroke()
            path.lineWidth = 1
            path.stroke()

            // 左侧精致竖向选中指示条
            let barRect = NSRect(x: insetRect.minX + 3, y: insetRect.minY + 6, width: 2.5, height: max(4, insetRect.height - 12))
            let barPath = NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25)
            accentColor.setFill()
            barPath.fill()
        }
    }

    /// 现代无竖线表头单元格（去掉 AppKit 默认生硬的灰色竖条，保留原生点击排序）
    final class CleanTableHeaderCell: NSTableHeaderCell {
        convenience init(text: String, alignment: NSTextAlignment) {
            self.init(textCell: text)
            self.alignment = alignment
            self.font = .systemFont(ofSize: 11.5, weight: .medium)
        }

        override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
            DS.nsHeaderBg.setFill()
            cellFrame.fill()

            // 仅保留底部 1px 细腻横线，不画生硬竖线
            DS.nsBorder.setFill()
            NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()

            let titleRect = cellFrame.insetBy(dx: 10, dy: 4)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: DS.nsInkMuted,
                .paragraphStyle: paragraph,
            ]
            (stringValue as NSString).draw(in: titleRect, withAttributes: attrs)
        }

        override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView, ascending: Bool, priority: Int) {
            guard priority == 0 else { return }
            let symbolName = ascending ? "chevron.up" : "chevron.down"
            guard let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
            else { return }
            let size = NSSize(width: 9, height: 9)
            let x = alignment == .right ? cellFrame.minX + 6 : cellFrame.maxX - 16
            let y = cellFrame.midY - size.height / 2
            img.draw(in: NSRect(origin: NSPoint(x: x, y: y), size: size), from: .zero, operation: .sourceOver, fraction: 0.55)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        static let internalPasteboardType = NSPasteboard.PasteboardType("com.davdrop.remote-item-path")

        var appState: AppState
        weak var outlineView: NSOutlineView?

        private var nodesByPath: [String: OutlineNode] = [:]
        private var rootNodes: [OutlineNode] = []
        private var lastRevision: Int = -1
        private var lastSearchText: String = ""
        private var lastSortKey: FileSortKey = .name
        private var lastSortAscending: Bool = true
        private var isSyncingSelection = false
        private var isProgrammaticExpandCollapse = false

        private var contextTargetItems: [RemoteItem] = []
        private var contextSingleNode: OutlineNode?

        // 悬停自动展开（Spring-Loaded Folders）状态
        private var springHoverPath: String?
        private var springTask: Task<Void, Never>?

        // 表内原地重命名当前目标
        private var inlineRenamingItem: RemoteItem?

        init(appState: AppState) {
            self.appState = appState
        }

        // MARK: 增量同步树结构

        func syncFromState(
            revision: Int,
            searchText: String,
            sortKey: FileSortKey,
            sortAscending: Bool,
            force: Bool
        ) {
            guard force
                || revision != lastRevision
                || searchText != lastSearchText
                || sortKey != lastSortKey
                || sortAscending != lastSortAscending
            else { return }

            lastRevision = revision
            lastSearchText = searchText
            lastSortKey = sortKey
            lastSortAscending = sortAscending

            guard let outlineView else { return }

            let expectedDescriptor = NSSortDescriptor(key: sortKey.rawValue, ascending: sortAscending)
            if outlineView.sortDescriptors.first?.key != expectedDescriptor.key
                || outlineView.sortDescriptors.first?.ascending != expectedDescriptor.ascending
            {
                outlineView.sortDescriptors = [expectedDescriptor]
            }

            let savedSelectedPaths = Set(appState.selectedItems.map(\.path))
            let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            var nextNodesByPath: [String: OutlineNode] = [:]

            func obtainNode(for item: RemoteItem) -> OutlineNode {
                if let existing = nodesByPath[item.path] {
                    existing.item = item
                    nextNodesByPath[item.path] = existing
                    return existing
                }
                let created = OutlineNode(item: item)
                nextNodesByPath[item.path] = created
                return created
            }

            if keyword.isEmpty {
                func buildChildren(of dirPath: String) -> [AnyObject] {
                    if appState.loadingPaths.contains(dirPath) && appState.childrenByPath[dirPath] == nil {
                        return [LoadingPlaceholderNode(parentPath: dirPath)]
                    }
                    let sorted = appState.sortedChildren(of: dirPath)
                    return sorted.map { item in
                        let node = obtainNode(for: item)
                        if item.isDirectory {
                            if appState.expandedPaths.contains(item.path) || appState.childrenByPath[item.path] != nil {
                                node.children = buildChildren(of: item.path)
                            } else {
                                node.children = []
                            }
                        } else {
                            node.children = []
                        }
                        return node
                    }
                }

                let topObjects = buildChildren(of: appState.currentPath)
                rootNodes = topObjects.compactMap { $0 as? OutlineNode }
            } else {
                var matched: [RemoteItem] = []
                var seen = Set<String>()
                for (_, list) in appState.childrenByPath {
                    for item in list where item.name.lowercased().contains(keyword) {
                        if seen.insert(item.path).inserted {
                            matched.append(item)
                        }
                    }
                }
                let sortedMatched = appState.sortItems(matched)
                rootNodes = sortedMatched.map { item in
                    let node = obtainNode(for: item)
                    node.children = []
                    return node
                }
            }

            nodesByPath = nextNodesByPath

            isSyncingSelection = true
            isProgrammaticExpandCollapse = true
            outlineView.reloadData()

            if keyword.isEmpty {
                let orderedExpanded = appState.expandedPaths.sorted { $0.count < $1.count }
                for path in orderedExpanded {
                    if let node = nodesByPath[path], !outlineView.isItemExpanded(node) {
                        outlineView.expandItem(node)
                    }
                }
                for (path, node) in nodesByPath where !appState.expandedPaths.contains(path) {
                    if outlineView.isItemExpanded(node) {
                        outlineView.collapseItem(node)
                    }
                }
            }

            var indexSet = IndexSet()
            for row in 0..<outlineView.numberOfRows {
                if let node = outlineView.item(atRow: row) as? OutlineNode,
                   savedSelectedPaths.contains(node.item.path)
                {
                    indexSet.insert(row)
                }
            }
            outlineView.selectRowIndexes(indexSet, byExtendingSelection: false)
            isProgrammaticExpandCollapse = false
            isSyncingSelection = false
        }

        // MARK: NSOutlineViewDataSource

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if item == nil { return rootNodes.count }
            if let node = item as? OutlineNode { return node.children.count }
            return 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if item == nil { return rootNodes[index] }
            if let node = item as? OutlineNode { return node.children[index] }
            fatalError("Unexpected outline child request")
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard lastSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            return (item as? OutlineNode)?.item.isDirectory ?? false
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let descriptor = outlineView.sortDescriptors.first,
                  let keyStr = descriptor.key,
                  let newKey = FileSortKey(rawValue: keyStr)
            else { return }
            appState.sortKey = newKey
            appState.sortAscending = descriptor.ascending
        }

        /// 表内拖拽起始：写入被拖拽远程条目的路径
        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
            guard let node = item as? OutlineNode else { return nil }
            let pbItem = NSPasteboardItem()
            pbItem.setString(node.item.path, forType: Self.internalPasteboardType)
            return pbItem
        }

        // MARK: NSOutlineViewDelegate（Lucide 风格线性图标、现代行视图与原地改名）

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("CraftRowView")
            if let reused = outlineView.makeView(withIdentifier: id, owner: self) as? CraftOutlineRowView {
                return reused
            }
            let rowView = CraftOutlineRowView()
            rowView.identifier = id
            return rowView
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let colId = tableColumn?.identifier else { return nil }

            if item is LoadingPlaceholderNode {
                guard colId == ColumnID.name else { return nil }
                let id = NSUserInterfaceItemIdentifier("LoadingCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let view = NSTableCellView()
                    view.identifier = id
                    let spinner = NSProgressIndicator()
                    spinner.style = .spinning
                    spinner.controlSize = .small
                    spinner.translatesAutoresizingMaskIntoConstraints = false
                    spinner.startAnimation(nil)

                    let label = NSTextField(labelWithString: "正在加载...")
                    label.font = .systemFont(ofSize: 12)
                    label.textColor = .secondaryLabelColor
                    label.translatesAutoresizingMaskIntoConstraints = false

                    view.addSubview(spinner)
                    view.addSubview(label)
                    view.textField = label
                    NSLayoutConstraint.activate([
                        spinner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                        spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                        label.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
                        label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    ])
                    return view
                }()
                return cell
            }

            guard let node = item as? OutlineNode else { return nil }
            let remote = node.item

            switch colId {
            case ColumnID.name:
                let id = NSUserInterfaceItemIdentifier("NameCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let view = NSTableCellView()
                    view.identifier = id

                    let iconView = NSImageView()
                    iconView.translatesAutoresizingMaskIntoConstraints = false
                    iconView.imageScaling = .scaleProportionallyDown

                    let textField = NSTextField(labelWithString: "")
                    textField.translatesAutoresizingMaskIntoConstraints = false
                    textField.font = .systemFont(ofSize: 13)
                    textField.lineBreakMode = .byTruncatingMiddle
                    textField.isEditable = false
                    textField.isBezeled = false
                    textField.drawsBackground = false

                    view.addSubview(iconView)
                    view.addSubview(textField)
                    view.imageView = iconView
                    view.textField = textField

                    NSLayoutConstraint.activate([
                        iconView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
                        iconView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                        iconView.widthAnchor.constraint(equalToConstant: 17),
                        iconView.heightAnchor.constraint(equalToConstant: 17),
                        textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
                        textField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
                        textField.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    ])
                    return view
                }()
                cell.imageView?.image = FileIconCache.shared.icon(for: remote, size: 15)
                cell.textField?.stringValue = remote.name
                cell.textField?.textColor = DS.nsInkPrimary
                cell.textField?.font = remote.isDirectory
                    ? .systemFont(ofSize: 13, weight: .medium)
                    : .systemFont(ofSize: 13, weight: .regular)
                cell.textField?.isEditable = false
                cell.textField?.delegate = self
                cell.toolTip = remote.path
                return cell

            case ColumnID.size:
                return makeTextCell(in: outlineView, id: "SizeCell", text: remote.formattedSize, alignment: .right, monospacedDigits: true, tertiary: false)

            case ColumnID.date:
                return makeTextCell(in: outlineView, id: "DateCell", text: remote.formattedDate, alignment: .left, monospacedDigits: true, tertiary: false)

            case ColumnID.kind:
                return makeTextCell(in: outlineView, id: "KindCell", text: FileIconCache.shared.kindDescription(for: remote), alignment: .left, monospacedDigits: false, tertiary: true)

            default:
                return nil
            }
        }

        private func makeTextCell(
            in outlineView: NSOutlineView,
            id: String,
            text: String,
            alignment: NSTextAlignment,
            monospacedDigits: Bool,
            tertiary: Bool
        ) -> NSTableCellView {
            let identifier = NSUserInterfaceItemIdentifier(id)
            let cell = (outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView) ?? {
                let view = NSTableCellView()
                view.identifier = identifier
                let label = NSTextField(labelWithString: "")
                label.translatesAutoresizingMaskIntoConstraints = false
                label.font = monospacedDigits
                    ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                    : .systemFont(ofSize: 11.5)
                label.textColor = tertiary ? DS.nsInkMuted : DS.nsInkSecondary
                label.alignment = alignment
                label.lineBreakMode = .byTruncatingTail
                view.addSubview(label)
                view.textField = label
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                    label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                ])
                return view
            }()
            cell.textField?.stringValue = text
            return cell
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            item is OutlineNode
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let outlineView else { return }
            appState.selectedItems = outlineView.selectedRowIndexes.compactMap { row in
                (outlineView.item(atRow: row) as? OutlineNode)?.item
            }
        }

        func outlineViewItemWillExpand(_ notification: Notification) {
            guard !isProgrammaticExpandCollapse,
                  let node = notification.userInfo?["NSObject"] as? OutlineNode,
                  node.item.isDirectory
            else { return }
            if appState.childrenByPath[node.item.path] == nil {
                node.children = [LoadingPlaceholderNode(parentPath: node.item.path)]
            }
            appState.handleDirectoryExpanded(node.item.path)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !isProgrammaticExpandCollapse,
                  let node = notification.userInfo?["NSObject"] as? OutlineNode,
                  node.item.isDirectory
            else { return }
            appState.handleDirectoryCollapsed(node.item.path)
        }

        // MARK: 表内原地重命名（按 Return 或右键重命名，不弹窗）

        func beginInlineRename(row: Int) {
            guard let outlineView,
                  row >= 0,
                  let node = outlineView.item(atRow: row) as? OutlineNode,
                  let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
                  let textField = cell.textField
            else { return }

            inlineRenamingItem = node.item
            textField.isEditable = true
            textField.isBordered = true
            textField.drawsBackground = true
            textField.backgroundColor = .textBackgroundColor
            outlineView.window?.makeFirstResponder(textField)

            // 选中文件名主体（保留扩展名不误删，与访达行为一致）
            if let editor = textField.currentEditor() {
                let name = node.item.name as NSString
                if !node.item.isDirectory {
                    let extLen = name.pathExtension.count
                    if extLen > 0 && name.length > extLen + 1 {
                        editor.selectedRange = NSRange(location: 0, length: name.length - extLen - 1)
                    } else {
                        editor.selectAll(nil)
                    }
                } else {
                    editor.selectAll(nil)
                }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            let targetItem = inlineRenamingItem
            inlineRenamingItem = nil

            textField.isEditable = false
            textField.isBordered = false
            textField.drawsBackground = false

            guard let item = targetItem else { return }
            let movement = (obj.userInfo?["NSTextMovement"] as? Int) ?? 0
            // Esc 取消时还原原文件名
            if movement == NSTextMovement.cancel.rawValue {
                textField.stringValue = item.name
                return
            }
            let proposed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if proposed.isEmpty || proposed.contains("/") || proposed == item.name {
                textField.stringValue = item.name
                return
            }
            Task { await appState.rename(item: item, to: proposed) }
        }

        // MARK: 双击与键盘快捷键

        @objc func handleDoubleClick(_ sender: NSOutlineView) {
            let row = sender.clickedRow
            guard row >= 0, let node = sender.item(atRow: row) as? OutlineNode else { return }
            if node.item.isDirectory {
                if sender.isItemExpanded(node) {
                    sender.collapseItem(node)
                } else {
                    sender.expandItem(node)
                }
            } else {
                appState.downloadItems([node.item])
            }
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // ⌘⌫ 删除选中项
            if flags == .command && event.keyCode == 51 {
                if !appState.selectedItems.isEmpty {
                    appState.requestDelete(appState.selectedItems)
                    return true
                }
            }
            // ⌘↓ 进入选中的单个文件夹（将其设为根视图，与 Cyberduck 一致）
            if flags == .command && event.keyCode == 125 {
                if appState.selectedItems.count == 1, let single = appState.selectedItems.first, single.isDirectory {
                    appState.navigate(to: single.path)
                    return true
                }
            }
            // ⌘↑ 返回上级目录
            if flags == .command && event.keyCode == 126 {
                appState.goUp()
                return true
            }
            // ⌘V 从访达粘贴上传
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "v" {
                appState.pasteFilesFromClipboard()
                return true
            }
            // Return 原地重命名单个选中项
            if flags.isEmpty && event.keyCode == 36 {
                if let outlineView, outlineView.selectedRowIndexes.count == 1, let row = outlineView.selectedRowIndexes.first {
                    beginInlineRename(row: row)
                    return true
                }
            }
            return false
        }

        // MARK: 原生拖拽（外部文件上传 + 内部移动/复制 + 悬停 0.6s 自动展开文件夹）

        func cancelSpringLoadTimer() {
            springTask?.cancel()
            springTask = nil
            springHoverPath = nil
        }

        private func scheduleSpringLoadIfNeeded(node: OutlineNode, in outlineView: NSOutlineView) {
            guard appState.store.preferences.springLoadedFolders,
                  node.item.isDirectory,
                  !outlineView.isItemExpanded(node)
            else {
                cancelSpringLoadTimer()
                return
            }

            let targetPath = node.item.path
            guard springHoverPath != targetPath else { return }
            cancelSpringLoadTimer()
            springHoverPath = targetPath

            springTask = Task { [weak outlineView, weak node] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let outlineView, let node else { return }
                if !outlineView.isItemExpanded(node) {
                    outlineView.expandItem(node)
                }
            }
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            validateDrop info: any NSDraggingInfo,
            proposedItem item: Any?,
            proposedChildIndex index: Int
        ) -> NSDragOperation {
            guard appState.connectedServer != nil else { return [] }
            let pasteboard = info.draggingPasteboard

            let isInternal = pasteboard.types?.contains(Self.internalPasteboardType) == true
            let isExternalFiles = !isInternal
                && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])

            guard isInternal || isExternalFiles else {
                cancelSpringLoadTimer()
                return []
            }

            if let node = item as? OutlineNode {
                if node.item.isDirectory {
                    outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
                    scheduleSpringLoadIfNeeded(node: node, in: outlineView)
                } else {
                    cancelSpringLoadTimer()
                    let parentNode = outlineView.parent(forItem: node)
                    outlineView.setDropItem(parentNode, dropChildIndex: NSOutlineViewDropOnItemIndex)
                }
            } else {
                cancelSpringLoadTimer()
                outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
            }

            if isInternal {
                return NSEvent.modifierFlags.contains(.option) ? .copy : .move
            }
            return .copy
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            acceptDrop info: any NSDraggingInfo,
            item: Any?,
            childIndex index: Int
        ) -> Bool {
            cancelSpringLoadTimer()
            let pasteboard = info.draggingPasteboard

            let targetDir: String
            if let node = item as? OutlineNode {
                targetDir = node.item.isDirectory ? node.item.path : node.item.parentPath
            } else {
                targetDir = appState.currentPath
            }

            // 1. 表内远程条目拖拽移动或按住 Option 复制
            if let pbItems = pasteboard.pasteboardItems {
                let paths = pbItems.compactMap { $0.string(forType: Self.internalPasteboardType) }
                if !paths.isEmpty {
                    let remoteItems = paths.compactMap { nodesByPath[$0]?.item }
                    guard !remoteItems.isEmpty else { return false }
                    let isCopy = NSEvent.modifierFlags.contains(.option)
                    Task { await appState.moveOrCopyRemoteItems(remoteItems, to: targetDir, isCopy: isCopy) }
                    return true
                }
            }

            // 2. 外部访达文件/文件夹拖入上传
            guard let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL], !urls.isEmpty else {
                return false
            }

            appState.startUpload(localURLs: urls, targetDir: targetDir)
            return true
        }

        // MARK: 原生右键菜单

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let outlineView else { return }

            let clickedRow = outlineView.clickedRow
            let clickedNode = clickedRow >= 0 ? (outlineView.item(atRow: clickedRow) as? OutlineNode) : nil

            if let node = clickedNode {
                if !outlineView.selectedRowIndexes.contains(clickedRow) {
                    outlineView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
                    appState.selectedItems = [node.item]
                }
                contextTargetItems = appState.selectedItems
                contextSingleNode = contextTargetItems.count == 1 ? node : nil
            } else {
                contextTargetItems = []
                contextSingleNode = nil
            }

            if let singleNode = contextSingleNode, singleNode.item.isDirectory {
                let expanded = outlineView.isItemExpanded(singleNode)
                addItem(to: menu, title: expanded ? "折叠文件夹" : "展开文件夹", action: #selector(menuToggleExpand))
                addItem(to: menu, title: "进入此目录", action: #selector(menuEnterFolder))
                menu.addItem(.separator())
                addItem(to: menu, title: "上传到此文件夹...", action: #selector(menuUploadToFolder))
                addItem(to: menu, title: "在此新建文件夹...", action: #selector(menuNewSubfolder))
                menu.addItem(.separator())
            }

            if !contextTargetItems.isEmpty {
                let dlTitle = contextTargetItems.count > 1 ? "下载选中的 \(contextTargetItems.count) 项..." : "下载..."
                addItem(to: menu, title: dlTitle, action: #selector(menuDownload))

                if contextTargetItems.count == 1 {
                    addItem(to: menu, title: "重命名", action: #selector(menuRename))
                    addItem(to: menu, title: "复制远程地址", action: #selector(menuCopyURL))
                }

                menu.addItem(.separator())
                let delTitle = contextTargetItems.count > 1 ? "删除选中的 \(contextTargetItems.count) 项" : "删除"
                addItem(to: menu, title: delTitle, action: #selector(menuDelete))
            } else {
                addItem(to: menu, title: "上传到当前目录...", action: #selector(menuUploadRoot))
                addItem(to: menu, title: "粘贴上传剪贴板文件", action: #selector(menuPasteUpload))
                addItem(to: menu, title: "新建文件夹...", action: #selector(menuNewRootFolder))
                menu.addItem(.separator())
                addItem(to: menu, title: "刷新", action: #selector(menuRefresh))
            }
        }

        private func addItem(to menu: NSMenu, title: String, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        @objc private func menuToggleExpand() {
            guard let outlineView, let node = contextSingleNode else { return }
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
        }

        @objc private func menuEnterFolder() {
            guard let node = contextSingleNode else { return }
            appState.navigate(to: node.item.path)
        }

        @objc private func menuUploadToFolder() {
            guard let node = contextSingleNode else { return }
            appState.openUploadPicker(targetDir: node.item.path)
        }

        @objc private func menuNewSubfolder() {
            guard let node = contextSingleNode else { return }
            appState.presentNewFolderSheet(in: node.item.path)
        }

        @objc private func menuDownload() {
            appState.downloadItems(contextTargetItems)
        }

        @objc private func menuRename() {
            guard let outlineView, let node = contextSingleNode else { return }
            let row = outlineView.row(forItem: node)
            beginInlineRename(row: row)
        }

        @objc private func menuCopyURL() {
            guard let item = contextTargetItems.first else { return }
            appState.copyFullURL(for: item)
        }

        @objc private func menuDelete() {
            appState.requestDelete(contextTargetItems)
        }

        @objc private func menuUploadRoot() {
            appState.openUploadPicker(targetDir: appState.currentPath)
        }

        @objc private func menuPasteUpload() {
            appState.pasteFilesFromClipboard(targetDir: appState.currentPath)
        }

        @objc private func menuNewRootFolder() {
            appState.presentNewFolderSheet(in: appState.currentPath)
        }

        @objc private func menuRefresh() {
            Task { await appState.refresh() }
        }
    }
}
