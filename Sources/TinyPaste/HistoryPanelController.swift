import AppKit

final class HistoryPanel: NSPanel {
    var onCommandComma: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "," {
            onCommandComma?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class HistoryTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

private final class TextHistoryCell: NSTableCellView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class ImageHistoryCell: NSTableCellView {
    let thumbView = NSImageView()
    let titleField = NSTextField(labelWithString: "")
    private var thumbWidthConstraint: NSLayoutConstraint!
    private var thumbHeightConstraint: NSLayoutConstraint!
    private var configuredSize: NSSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.imageAlignment = .alignCenter
        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = 5
        thumbView.layer?.masksToBounds = true

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.font = .systemFont(ofSize: 12)
        titleField.textColor = .labelColor
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addSubview(thumbView)
        addSubview(titleField)
        thumbWidthConstraint = thumbView.widthAnchor.constraint(equalToConstant: CGFloat(SettingsStore.defaultThumbnailSize))
        thumbHeightConstraint = thumbView.heightAnchor.constraint(equalToConstant: CGFloat(SettingsStore.defaultThumbnailSize))
        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbWidthConstraint,
            thumbHeightConstraint,
            titleField.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 10),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setThumbnailSize(_ size: NSSize) {
        guard configuredSize != size else { return }
        configuredSize = size
        thumbWidthConstraint.constant = size.width
        thumbHeightConstraint.constant = size.height
        thumbView.layer?.cornerRadius = min(5, size.height / 2)
    }
}

final class HistoryPanelController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let textCellID = NSUserInterfaceItemIdentifier("TextHistoryCell")
    private static let imageCellID = NSUserInterfaceItemIdentifier("ImageHistoryCell")

    private let store: HistoryStore
    private let settings: SettingsStore
    private let panelSize = NSSize(width: 460, height: 380)

    private var panel: HistoryPanel?
    private var searchField: NSSearchField!
    private var clearButton: NSButton!
    private var clearArmTimer: Timer?
    private var isClearArmed = false
    private var tableView: HistoryTableView!
    private var emptyLabel: NSTextField!
    private var allItems: [HistoryItem] = []
    private var visibleItems: [HistoryItem] = []
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private var historyObserver: NSObjectProtocol?
    private var isClosing = false

    private static let trashImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: "trash", accessibilityDescription: "清除全部历史")?.withSymbolConfiguration(configuration)
    }()

    private static let gearImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: "gearshape", accessibilityDescription: "打开设置")?.withSymbolConfiguration(configuration)
    }()

    private static let textRowHeight: CGFloat = 30
    private static let imageRowVerticalPadding: CGFloat = 12
    private static let minImageRowHeight: CGFloat = 20

    private static let trashFilledImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: "trash.fill", accessibilityDescription: "确认清除全部历史")?.withSymbolConfiguration(configuration)
    }()

    private lazy var placeholderImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        return NSImage(systemSymbolName: "photo", accessibilityDescription: "图片")?.withSymbolConfiguration(configuration)
    }()

    var onSelect: ((HistoryItem) -> Void)?
    var onDelete: ((HistoryItem) -> Void)?
    var onClearAll: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onCancel: ((HistoryPanelController) -> Void)?
    var onFocusLost: ((HistoryPanelController) -> Void)?

    init(store: HistoryStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
        super.init()
        thumbnailCache.countLimit = 30
        thumbnailCache.totalCostLimit = 4 * 1024 * 1024
        buildWindow()
        historyObserver = NotificationCenter.default.addObserver(forName: .historyDidChange, object: store, queue: .main) { [weak self] _ in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    deinit {
        clearArmTimer?.invalidate()
        if let historyObserver {
            NotificationCenter.default.removeObserver(historyObserver)
        }
        thumbnailCache.removeAllObjects()
    }

    // MARK: - Presentation

    func show() {
        guard let panel else { return }
        position(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
    }

    func close() {
        guard !isClosing else { return }
        isClosing = true
        if let historyObserver {
            NotificationCenter.default.removeObserver(historyObserver)
            self.historyObserver = nil
        }
        thumbnailCache.removeAllObjects()
        disarmClear()
        searchField?.delegate = nil
        tableView?.dataSource = nil
        tableView?.delegate = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        allItems.removeAll()
        visibleItems.removeAll()
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size

        var x = mouse.x - size.width / 2
        var y = mouse.y - size.height - 16
        if y < visibleFrame.minY + 8 {
            y = mouse.y + 16
        }
        x = min(max(x, visibleFrame.minX + 8), visibleFrame.maxX - size.width - 8)
        y = min(max(y, visibleFrame.minY + 8), visibleFrame.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    private func buildWindow() {
        let panel = HistoryPanel(contentRect: NSRect(origin: .zero, size: panelSize), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.onCommandComma = { [weak self] in self?.onOpenSettings?() }

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: panelSize))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        panel.contentView = effectView

        let search = NSSearchField(frame: .zero)
        search.translatesAutoresizingMaskIntoConstraints = false
        search.placeholderString = "搜索文本…"
        search.font = .systemFont(ofSize: 13)
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.sendsWholeSearchString = false
        search.setAccessibilityLabel("搜索历史文本")
        searchField = search

        let clear = NSButton(image: Self.trashImage ?? NSImage(), target: self, action: #selector(clearClicked(_:)))
        clear.translatesAutoresizingMaskIntoConstraints = false
        clear.isBordered = false
        clear.imagePosition = .imageOnly
        clear.imageScaling = .scaleProportionallyDown
        clear.contentTintColor = .secondaryLabelColor
        clear.widthAnchor.constraint(equalToConstant: 28).isActive = true
        clear.heightAnchor.constraint(equalToConstant: 24).isActive = true
        clear.setContentHuggingPriority(.required, for: .horizontal)
        clear.setContentCompressionResistancePriority(.required, for: .horizontal)
        clear.toolTip = "清除全部剪贴板历史（点击两次确认）"
        clear.setAccessibilityLabel("清除全部历史")
        clearButton = clear

        let settingsButton = NSButton(image: Self.gearImage ?? NSImage(), target: self, action: #selector(settingsClicked(_:)))
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.isBordered = false
        settingsButton.imagePosition = .imageOnly
        settingsButton.imageScaling = .scaleProportionallyDown
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        settingsButton.heightAnchor.constraint(equalToConstant: 24).isActive = true
        settingsButton.setContentHuggingPriority(.required, for: .horizontal)
        settingsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        settingsButton.toolTip = "设置（⌘,）"
        settingsButton.setAccessibilityLabel("打开设置")

        let table = HistoryTableView(frame: NSRect(x: 0, y: 0, width: panelSize.width, height: 100))
        table.headerView = nil
        table.rowHeight = Self.textRowHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.focusRingType = .none
        table.style = .plain
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        column.width = panelSize.width
        column.minWidth = 200
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.target = self
        // 单击条目直接等同回车；不再需要双击。
        table.action = #selector(tableClicked(_:))
        tableView = table

        let scroll = NSScrollView(frame: .zero)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.documentView = table

        let empty = NSTextField(labelWithString: "")
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.font = .systemFont(ofSize: 13)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        emptyLabel = empty

        effectView.addSubview(search)
        effectView.addSubview(clear)
        effectView.addSubview(settingsButton)
        effectView.addSubview(scroll)
        effectView.addSubview(empty)

        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: clear.leadingAnchor, constant: -6),
            clear.centerYAnchor.constraint(equalTo: search.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -2),
            settingsButton.centerYAnchor.constraint(equalTo: search.centerYAnchor),
            settingsButton.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: effectView.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: effectView.centerYAnchor, constant: 10),
            empty.leadingAnchor.constraint(greaterThanOrEqualTo: effectView.leadingAnchor, constant: 16),
            empty.trailingAnchor.constraint(lessThanOrEqualTo: effectView.trailingAnchor, constant: -16)
        ])

        self.panel = panel
    }

    // MARK: - Data

    private func reloadFromStore() {
        allItems = store.items
        applyFilter(preserveSelection: true)
    }

    private func applyFilter(preserveSelection: Bool) {
        let previousID: UUID? = preserveSelection && tableView.selectedRow >= 0 && tableView.selectedRow < visibleItems.count
            ? visibleItems[tableView.selectedRow].id
            : nil
        let query = searchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if query.isEmpty {
            visibleItems = allItems
        } else {
            visibleItems = allItems.filter { item in
                guard item.kind == .text, let text = item.text else { return false }
                return text.localizedCaseInsensitiveContains(query)
            }
        }

        tableView.reloadData()
        if visibleItems.isEmpty {
            tableView.deselectAll(nil)
        } else {
            var row = 0
            if let previousID, let index = visibleItems.firstIndex(where: { $0.id == previousID }) {
                row = index
            }
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        }
        updateEmptyLabel(query: query)
        updateClearButtonState()
    }

    // MARK: - Clear button

    @objc private func clearClicked(_ sender: Any?) {
        guard !isClosing, !allItems.isEmpty else { return }
        if isClearArmed {
            disarmClear()
            onClearAll?()
            return
        }
        armClear()
    }

    private func armClear() {
        isClearArmed = true
        updateClearButtonState()
        clearArmTimer?.invalidate()
        let timer = Timer(timeInterval: 3.0, repeats: false) { [weak self] _ in
            self?.disarmClear()
        }
        RunLoop.main.add(timer, forMode: .common)
        clearArmTimer = timer
    }

    private func disarmClear() {
        clearArmTimer?.invalidate()
        clearArmTimer = nil
        guard isClearArmed else { return }
        isClearArmed = false
        updateClearButtonState()
    }

    private func updateClearButtonState() {
        guard let clearButton else { return }
        let hasItems = !allItems.isEmpty
        if !hasItems, isClearArmed {
            clearArmTimer?.invalidate()
            clearArmTimer = nil
            isClearArmed = false
        }
        clearButton.isEnabled = hasItems
        if !hasItems {
            clearButton.image = Self.trashImage ?? NSImage()
            clearButton.contentTintColor = .tertiaryLabelColor
            clearButton.toolTip = "没有可清除的历史"
            clearButton.setAccessibilityLabel("清除全部历史")
        } else if isClearArmed {
            clearButton.image = Self.trashFilledImage ?? Self.trashImage ?? NSImage()
            clearButton.contentTintColor = .systemRed
            clearButton.toolTip = "再次点击确认清除全部历史"
            clearButton.setAccessibilityLabel("再次点击确认清除全部历史")
        } else {
            clearButton.image = Self.trashImage ?? NSImage()
            clearButton.contentTintColor = .secondaryLabelColor
            clearButton.toolTip = "清除全部剪贴板历史（点击两次确认）"
            clearButton.setAccessibilityLabel("清除全部历史")
        }
    }

    private func updateEmptyLabel(query: String) {
        if visibleItems.isEmpty {
            emptyLabel.isHidden = false
            if allItems.isEmpty {
                emptyLabel.stringValue = "还没有剪贴板历史"
            } else if query.isEmpty {
                emptyLabel.stringValue = "还没有剪贴板历史"
            } else {
                emptyLabel.stringValue = "没有匹配的文本"
            }
        } else {
            emptyLabel.isHidden = true
            emptyLabel.stringValue = ""
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !visibleItems.isEmpty else { return }
        let current = tableView.selectedRow
        var next: Int
        if current < 0 {
            next = delta > 0 ? 0 : visibleItems.count - 1
        } else {
            next = current + delta
        }
        next = min(max(next, 0), visibleItems.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    private func commitSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < visibleItems.count else { return }
        onSelect?(visibleItems[row])
    }

    private func deleteSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < visibleItems.count else {
            NSSound.beep()
            return
        }
        onDelete?(visibleItems[row])
    }

    private func cancel() {
        guard !isClosing else { return }
        close()
        onCancel?(self)
    }

    @objc private func settingsClicked(_ sender: Any?) {
        guard !isClosing else { return }
        onOpenSettings?()
    }

    @objc private func tableClicked(_ sender: Any?) {
        guard !isClosing else { return }
        let row = tableView.clickedRow
        guard row >= 0, row < visibleItems.count else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        onSelect?(visibleItems[row])
    }

    // MARK: - Search field

    func controlTextDidChange(_ obj: Notification) {
        applyFilter(preserveSelection: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch NSStringFromSelector(commandSelector) {
        case "moveUp:":
            moveSelection(-1)
            return true
        case "moveDown:":
            moveSelection(1)
            return true
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:":
            commitSelected()
            return true
        case "cancelOperation:":
            cancel()
            return true
        case "deleteToBeginningOfLine:":
            deleteSelected()
            return true
        default:
            return false
        }
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleItems.count
    }

    private var thumbnailSide: CGFloat {
        CGFloat(settings.thumbnailSize)
    }

    /// 图片按比例缩放到正方形边长内后的实际显示尺寸；不显示缩略图时保留原来的正方形。
    private func thumbnailDisplaySize(for item: HistoryItem) -> NSSize {
        let side = thumbnailSide
        if settings.showThumbnails,
           let image = item.image,
           let fitted = aspectFitSize(pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight, maxSide: side) {
            return fitted
        }
        return NSSize(width: side, height: side)
    }

    private func imageRowHeight(for item: HistoryItem) -> CGFloat {
        let displayHeight = thumbnailDisplaySize(for: item).height
        return max(Self.minImageRowHeight, displayHeight + Self.imageRowVerticalPadding)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0, row < visibleItems.count else { return Self.textRowHeight }
        let item = visibleItems[row]
        return item.kind == .image ? imageRowHeight(for: item) : Self.textRowHeight
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < visibleItems.count else { return nil }
        let item = visibleItems[row]
        switch item.kind {
        case .text:
            let cell = (tableView.makeView(withIdentifier: Self.textCellID, owner: nil) as? TextHistoryCell) ?? {
                let newCell = TextHistoryCell(frame: .zero)
                newCell.identifier = Self.textCellID
                return newCell
            }()
            cell.textField?.stringValue = previewText(item.text ?? "")
            return cell
        case .image:
            let cell = (tableView.makeView(withIdentifier: Self.imageCellID, owner: nil) as? ImageHistoryCell) ?? {
                let newCell = ImageHistoryCell(frame: .zero)
                newCell.identifier = Self.imageCellID
                return newCell
            }()
            cell.titleField.stringValue = imageTitle(item.image)
            configureThumbnail(cell, item: item)
            return cell
        }
    }

    private func previewText(_ text: String) -> String {
        let prefix = text.prefix(600)
        let collapsed = prefix.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? text : collapsed
    }

    private func imageTitle(_ image: ImageMeta?) -> String {
        guard let image else { return "图片" }
        return "图片 \(image.pixelWidth)×\(image.pixelHeight) · \(formatByteCount(image.byteSize))"
    }

    private func configureThumbnail(_ cell: ImageHistoryCell, item: HistoryItem) {
        let side = thumbnailSide
        cell.setThumbnailSize(thumbnailDisplaySize(for: item))
        guard settings.showThumbnails,
              let url = store.thumbURL(for: item),
              FileManager.default.fileExists(atPath: url.path) else {
            cell.thumbView.image = placeholderImage
            cell.thumbView.contentTintColor = .secondaryLabelColor
            return
        }

        let key = "\(item.id.uuidString)-\(Int(side))" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            cell.thumbView.image = cached
            cell.thumbView.contentTintColor = nil
            return
        }
        let maxPixel = min(ImageStore.maxStoredThumbnailPixel, max(32, Int(side * 2)))
        if let cgImage = ImageStore.loadThumbnail(url: url, maxPixel: maxPixel) {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            thumbnailCache.setObject(image, forKey: key, cost: cgImage.width * cgImage.height * 4)
            cell.thumbView.image = image
            cell.thumbView.contentTintColor = nil
        } else {
            cell.thumbView.image = placeholderImage
            cell.thumbView.contentTintColor = .secondaryLabelColor
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard !isClosing else { return }
        close()
        onFocusLost?(self)
    }
}
