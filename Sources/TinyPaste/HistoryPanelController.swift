import AppKit
import UniformTypeIdentifiers

private func makeDetailDisclosureButton() -> NSButton {
    let button = NSButton(frame: .zero)
    let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
    let image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "查看详情")?
        .withSymbolConfiguration(configuration)
    image?.isTemplate = true
    button.image = image
    button.imagePosition = .imageOnly
    button.imageScaling = .scaleProportionallyDown
    button.isBordered = false
    button.contentTintColor = .tertiaryLabelColor
    button.toolTip = "查看详情（→）"
    button.setAccessibilityLabel("查看详情")
    return button
}

final class HistoryPanel: NSPanel {
    var onCommandComma: (() -> Void)?
    var onCommandQ: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers == .command, let characters = event.charactersIgnoringModifiers?.lowercased() {
            if characters == "," {
                onCommandComma?()
                return true
            }
            if characters == "q" {
                onCommandQ?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class HistoryTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }

    /// 没有行或点在行外空白处时，按住拖动历史面板；点在行上仍保留单击粘贴。
    override var mouseDownCanMoveWindow: Bool {
        guard numberOfRows > 0 else { return true }
        guard let event = NSApp.currentEvent else { return false }
        let point = convert(event.locationInWindow, from: nil)
        return row(at: point) < 0
    }
}

/// 非交互背景区域允许拖动整个历史面板。
private final class DraggableBackgroundView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// 列表行内的标签/单元格/行视图不参与背景拖动，避免单击粘贴被当成拖动窗口。
private final class HistoryRowLabel: NSTextField {
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class HistoryRowView: NSTableRowView {
    override var mouseDownCanMoveWindow: Bool { false }
}

/// 详情侧栏的图片视图：尺寸完全由 Auto Layout 的可用区域约束决定，不随图片像素尺寸撑大窗口。
private final class DetailImageView: NSImageView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
}

private final class DetailTextView: NSTextView {
    var onMoveSelection: ((Int) -> Void)?
    var onCloseRequest: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126: // ↑
            onMoveSelection?(-1)
            return
        case 125: // ↓
            onMoveSelection?(1)
            return
        case 123, 53: // ← / Esc
            onCloseRequest?()
            return
        default:
            break
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command, let characters = event.charactersIgnoringModifiers?.lowercased() {
            if characters == "c" {
                if selectedRange().length > 0 { copy(nil) }
                return
            }
            if characters == "a" {
                selectAll(nil)
                return
            }
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCloseRequest?()
    }
}

private final class TextHistoryCell: NSTableCellView {
    override var mouseDownCanMoveWindow: Bool { false }
    private let detailButton = makeDetailDisclosureButton()
    private var detailWidthConstraint: NSLayoutConstraint!
    private var detailLabelTrailingConstraint: NSLayoutConstraint!
    var onDetail: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let label = HistoryRowLabel(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureDetailButton()
        addSubview(label)
        addSubview(detailButton)
        textField = label
        detailWidthConstraint = detailButton.widthAnchor.constraint(equalToConstant: 0)
        detailLabelTrailingConstraint = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            detailLabelTrailingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            detailButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.heightAnchor.constraint(equalToConstant: 26),
            detailWidthConstraint
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureDetailButton() {
        detailButton.translatesAutoresizingMaskIntoConstraints = false
        detailButton.target = self
        detailButton.action = #selector(detailClicked(_:))
        detailButton.isHidden = true
    }

    @objc private func detailClicked(_ sender: Any?) {
        onDetail?()
    }

    func setShowsDetail(_ show: Bool) {
        detailButton.isHidden = !show
        detailWidthConstraint.constant = show ? 40 : 0
        detailLabelTrailingConstraint.constant = show ? -32 : -12
    }
}

private final class FileHistoryCell: NSTableCellView {
    override var mouseDownCanMoveWindow: Bool { false }
    let iconView = NSImageView()
    let titleField = HistoryRowLabel(labelWithString: "")
    private let detailButton = makeDetailDisclosureButton()
    private var detailWidthConstraint: NSLayoutConstraint!
    private var detailLabelTrailingConstraint: NSLayoutConstraint!
    var onDetail: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.imageAlignment = .alignCenter

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.font = .systemFont(ofSize: 12)
        titleField.textColor = .labelColor
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        detailButton.translatesAutoresizingMaskIntoConstraints = false
        detailButton.target = self
        detailButton.action = #selector(detailClicked(_:))
        detailButton.isHidden = true

        addSubview(iconView)
        addSubview(titleField)
        addSubview(detailButton)
        detailWidthConstraint = detailButton.widthAnchor.constraint(equalToConstant: 0)
        detailLabelTrailingConstraint = titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),
            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            detailLabelTrailingConstraint,
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            detailButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.heightAnchor.constraint(equalToConstant: 26),
            detailWidthConstraint
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func detailClicked(_ sender: Any?) {
        onDetail?()
    }

    func setShowsDetail(_ show: Bool) {
        detailButton.isHidden = !show
        detailWidthConstraint.constant = show ? 40 : 0
        detailLabelTrailingConstraint.constant = show ? -32 : -12
    }
}

private final class ImageHistoryCell: NSTableCellView {
    override var mouseDownCanMoveWindow: Bool { false }
    let thumbView = NSImageView()
    let titleField = HistoryRowLabel(labelWithString: "")
    private let detailButton = makeDetailDisclosureButton()
    private var detailWidthConstraint: NSLayoutConstraint!
    private var detailLabelTrailingConstraint: NSLayoutConstraint!
    private var thumbWidthConstraint: NSLayoutConstraint!
    private var thumbHeightConstraint: NSLayoutConstraint!
    private var configuredSize: NSSize = .zero
    var onDetail: (() -> Void)?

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

        detailButton.translatesAutoresizingMaskIntoConstraints = false
        detailButton.target = self
        detailButton.action = #selector(detailClicked(_:))
        detailButton.isHidden = true

        addSubview(thumbView)
        addSubview(titleField)
        addSubview(detailButton)
        thumbWidthConstraint = thumbView.widthAnchor.constraint(equalToConstant: CGFloat(SettingsStore.defaultThumbnailSize))
        thumbHeightConstraint = thumbView.heightAnchor.constraint(equalToConstant: CGFloat(SettingsStore.defaultThumbnailSize))
        detailWidthConstraint = detailButton.widthAnchor.constraint(equalToConstant: 0)
        detailLabelTrailingConstraint = titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbWidthConstraint,
            thumbHeightConstraint,
            titleField.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 10),
            detailLabelTrailingConstraint,
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            detailButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            detailButton.heightAnchor.constraint(equalToConstant: 26),
            detailWidthConstraint
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func detailClicked(_ sender: Any?) {
        onDetail?()
    }

    func setShowsDetail(_ show: Bool) {
        detailButton.isHidden = !show
        detailWidthConstraint.constant = show ? 40 : 0
        detailLabelTrailingConstraint.constant = show ? -32 : -12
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
    private static let fileCellID = NSUserInterfaceItemIdentifier("FileHistoryCell")

    private let store: HistoryStore
    private let settings: SettingsStore
    private let listWidth: CGFloat = 460
    private let sidebarWidth: CGFloat = 360
    private let listSize = NSSize(width: 460, height: 480)

    private var panel: HistoryPanel?
    private var listPane: NSView!
    private var sidebarPane: NSView!
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var detailScrollView: NSScrollView?
    private var detailTextView: DetailTextView?
    private var detailImageView: NSImageView?
    private var imagePreviewToken = 0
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
    private var isDetailOpen = false
    private var detailShiftedLeft = false

    private static let trashImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: "trash", accessibilityDescription: "清除全部历史")?.withSymbolConfiguration(configuration)
    }()

    private static let gearImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        return NSImage(systemSymbolName: "gearshape", accessibilityDescription: "打开设置")?.withSymbolConfiguration(configuration)
    }()

    private static let closeImage: NSImage? = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        return NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭详情")?.withSymbolConfiguration(configuration)
    }()

    private static let textRowHeight: CGFloat = 30
    private static let fileRowHeight: CGFloat = 36
    private static let imageRowVerticalPadding: CGFloat = 12
    private static let minImageRowHeight: CGFloat = 20
    private static let detailHorizontalInset: CGFloat = 12
    private static let detailImageMaxPreviewPixel = 2048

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
    var onQuit: (() -> Void)?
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
        isDetailOpen = false
        releaseSidebarContent()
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
        let maxY = visibleFrame.maxY - size.height - 8
        y = maxY >= visibleFrame.minY + 8
            ? min(max(y, visibleFrame.minY + 8), maxY)
            : visibleFrame.minY + 8
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    private func buildWindow() {
        let panel = HistoryPanel(contentRect: NSRect(origin: .zero, size: listSize), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.onCommandComma = { [weak self] in self?.onOpenSettings?() }
        panel.onCommandQ = { [weak self] in self?.onQuit?() }

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: listSize))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        panel.contentView = effectView

        let list = DraggableBackgroundView(frame: NSRect(origin: .zero, size: listSize))
        list.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(list)
        listPane = list

        let sidebar = DraggableBackgroundView(frame: .zero)
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.isHidden = true
        effectView.addSubview(sidebar)
        sidebarPane = sidebar
        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: 0)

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

        let table = HistoryTableView(frame: NSRect(x: 0, y: 0, width: listSize.width, height: 100))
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
        column.width = listSize.width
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
        scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.documentView = table

        let empty = NSTextField(labelWithString: "")
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.font = .systemFont(ofSize: 13)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        emptyLabel = empty

        list.addSubview(search)
        list.addSubview(clear)
        list.addSubview(settingsButton)
        list.addSubview(scroll)
        list.addSubview(empty)

        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: effectView.topAnchor),
            list.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            list.widthAnchor.constraint(equalToConstant: listWidth),
            sidebar.topAnchor.constraint(equalTo: effectView.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: list.trailingAnchor),
            sidebar.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            sidebarWidthConstraint,
            search.topAnchor.constraint(equalTo: list.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: clear.leadingAnchor, constant: -6),
            clear.centerYAnchor.constraint(equalTo: search.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -2),
            settingsButton.centerYAnchor.constraint(equalTo: search.centerYAnchor),
            settingsButton.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: list.centerYAnchor, constant: 10),
            empty.leadingAnchor.constraint(greaterThanOrEqualTo: list.leadingAnchor, constant: 16),
            empty.trailingAnchor.constraint(lessThanOrEqualTo: list.trailingAnchor, constant: -16)
        ])

        self.panel = panel
    }

    // MARK: - Data

    private func reloadFromStore() {
        // 历史变化（新增/删除/清空）时丢弃已解码缩略图，避免已删除条目的图片继续留在内存里。
        thumbnailCache.removeAllObjects()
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
                switch item.kind {
                case .text:
                    return item.text?.localizedCaseInsensitiveContains(query) ?? false
                case .file:
                    return (item.file?.paths ?? []).contains {
                        URL(fileURLWithPath: $0).lastPathComponent.localizedCaseInsensitiveContains(query)
                    }
                case .image:
                    return false
                }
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
        if isDetailOpen {
            if visibleItems.isEmpty {
                closeDetail()
            } else {
                updateDetailForSelection()
            }
        }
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
                emptyLabel.stringValue = "没有匹配的记录"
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
        if isDetailOpen {
            updateDetailForSelection()
        }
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
        if isDetailOpen {
            closeDetail()
            return
        }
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

    // MARK: - Detail sidebar

    @discardableResult
    private func openDetailForSelected() -> Bool {
        guard !isClosing, settings.showTextPreview else { return false }
        let row = tableView.selectedRow
        guard row >= 0, row < visibleItems.count else { return false }
        if !isDetailOpen {
            isDetailOpen = true
            ensureSidebarContent()
            expandPanelForDetail()
        }
        updateDetailForSelection()
        return true
    }

    private func openDetail(forItemID id: UUID) {
        guard let index = visibleItems.firstIndex(where: { $0.id == id }) else { return }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
        _ = openDetailForSelected()
    }

    @objc private func closeDetailClicked(_ sender: Any?) {
        closeDetail()
    }

    private func closeDetail(restoreFocus: Bool = true) {
        guard isDetailOpen else { return }
        isDetailOpen = false
        releaseSidebarContent()
        shrinkPanelFromDetail()
        if restoreFocus {
            panel?.makeFirstResponder(searchField)
        }
    }

    private var historyVisibleFrame: NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func expandPanelForDetail() {
        guard let panel else { return }
        let oldFrame = panel.frame
        let newWidth = listWidth + sidebarWidth
        let visible = historyVisibleFrame
        let margin: CGFloat = 8
        var newX = oldFrame.minX
        detailShiftedLeft = false
        if newX + newWidth > visible.maxX - margin {
            let leftX = oldFrame.maxX - newWidth
            if leftX >= visible.minX + margin {
                newX = leftX
                detailShiftedLeft = true
            } else {
                newX = visible.maxX - margin - newWidth
            }
        }
        newX = max(visible.minX + margin, newX)
        sidebarWidthConstraint.constant = sidebarWidth
        sidebarPane.isHidden = false
        panel.setFrame(
            NSRect(x: newX.rounded(), y: oldFrame.minY, width: newWidth, height: oldFrame.height),
            display: true
        )
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func shrinkPanelFromDetail() {
        guard let panel else { return }
        let oldFrame = panel.frame
        let newWidth = listWidth
        let visible = historyVisibleFrame
        let margin: CGFloat = 8
        var newX = oldFrame.minX + (detailShiftedLeft ? sidebarWidth : 0)
        newX = min(max(newX, visible.minX + margin), visible.maxX - newWidth - margin)
        sidebarWidthConstraint.constant = 0
        sidebarPane.isHidden = true
        panel.setFrame(
            NSRect(x: newX.rounded(), y: oldFrame.minY, width: newWidth, height: oldFrame.height),
            display: true
        )
        panel.contentView?.layoutSubtreeIfNeeded()
        detailShiftedLeft = false
    }

    private func ensureSidebarContent() {
        guard detailTextView == nil, let sidebarPane else { return }

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "详情")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor

        let close = NSButton(image: Self.closeImage ?? NSImage(), target: self, action: #selector(closeDetailClicked(_:)))
        close.translatesAutoresizingMaskIntoConstraints = false
        close.isBordered = false
        close.imagePosition = .imageOnly
        close.imageScaling = .scaleProportionallyDown
        close.contentTintColor = .secondaryLabelColor
        close.widthAnchor.constraint(equalToConstant: 24).isActive = true
        close.heightAnchor.constraint(equalToConstant: 24).isActive = true
        close.toolTip = "关闭详情（← / Esc）"
        close.setAccessibilityLabel("关闭详情")

        let scroll = NSScrollView(frame: .zero)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let contentWidth = sidebarWidth - Self.detailHorizontalInset * 2
        let text = DetailTextView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 300))
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.importsGraphics = false
        text.drawsBackground = false
        text.textColor = .labelColor
        text.font = .systemFont(ofSize: 13)
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.setAccessibilityLabel("条目详情")
        text.onMoveSelection = { [weak self] delta in
            self?.moveSelection(delta)
        }
        text.onCloseRequest = { [weak self] in
            self?.closeDetail()
        }
        scroll.documentView = text

        // 图片条目详情：只展示图片，按可用区域等比最大化并完整显示，不改变窗口大小。
        let imageView = DetailImageView(frame: .zero)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.isHidden = true
        imageView.setAccessibilityLabel("图片预览")

        sidebarPane.addSubview(divider)
        sidebarPane.addSubview(title)
        sidebarPane.addSubview(close)
        sidebarPane.addSubview(imageView)
        sidebarPane.addSubview(scroll)

        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: sidebarPane.leadingAnchor),
            divider.topAnchor.constraint(equalTo: sidebarPane.topAnchor),
            divider.bottomAnchor.constraint(equalTo: sidebarPane.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            title.topAnchor.constraint(equalTo: sidebarPane.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: sidebarPane.leadingAnchor, constant: 16),
            close.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: sidebarPane.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: sidebarPane.leadingAnchor, constant: Self.detailHorizontalInset),
            scroll.trailingAnchor.constraint(equalTo: sidebarPane.trailingAnchor, constant: -Self.detailHorizontalInset),
            scroll.bottomAnchor.constraint(equalTo: sidebarPane.bottomAnchor, constant: -10),
            imageView.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            imageView.leadingAnchor.constraint(equalTo: sidebarPane.leadingAnchor, constant: Self.detailHorizontalInset),
            imageView.trailingAnchor.constraint(equalTo: sidebarPane.trailingAnchor, constant: -Self.detailHorizontalInset),
            imageView.bottomAnchor.constraint(equalTo: sidebarPane.bottomAnchor, constant: -10)
        ])
        detailScrollView = scroll
        detailTextView = text
        detailImageView = imageView
    }

    private func releaseSidebarContent() {
        imagePreviewToken &+= 1
        detailImageView?.image = nil
        detailImageView = nil
        detailScrollView = nil
        detailTextView?.onMoveSelection = nil
        detailTextView?.onCloseRequest = nil
        detailTextView?.string = ""
        detailTextView?.removeFromSuperview()
        detailTextView = nil
        sidebarPane?.subviews.forEach { $0.removeFromSuperview() }
    }

    private func updateDetailForSelection() {
        guard isDetailOpen, let textView = detailTextView,
              let scroll = detailScrollView, let imageView = detailImageView else { return }
        imagePreviewToken &+= 1
        let token = imagePreviewToken
        // 切换条目前先释放上一张详情预览图，只保留当前打开的一张。
        imageView.image = nil

        let row = tableView.selectedRow
        guard row >= 0, row < visibleItems.count else {
            showTextDocument("", textView: textView, scroll: scroll, imageView: imageView)
            return
        }
        let item = visibleItems[row]
        switch item.kind {
        case .text:
            showTextDocument(item.text ?? "", textView: textView, scroll: scroll, imageView: imageView)
        case .image:
            if panel?.firstResponder === textView {
                panel?.makeFirstResponder(searchField)
            }
            if settings.showImagePreview, let url = store.imageURL(for: item) {
                scroll.isHidden = true
                imageView.isHidden = false
                sidebarPane?.layoutSubtreeIfNeeded()
                loadDetailImage(url: url, itemID: item.id, token: token)
            } else if settings.showImagePreview {
                showTextDocument("图片文件不存在或无法读取。", textView: textView, scroll: scroll, imageView: imageView)
            } else {
                showTextDocument("图片预览已在设置中关闭。", textView: textView, scroll: scroll, imageView: imageView)
            }
        case .file:
            showTextDocument((item.file?.paths ?? []).joined(separator: "\n"), textView: textView, scroll: scroll, imageView: imageView)
        }
    }

    private func showTextDocument(_ string: String, textView: DetailTextView, scroll: NSScrollView, imageView: NSImageView) {
        imageView.isHidden = true
        imageView.image = nil
        scroll.isHidden = false
        let width = sidebarWidth - Self.detailHorizontalInset * 2
        if scroll.documentView !== textView {
            textView.frame = NSRect(x: 0, y: 0, width: width, height: max(textView.frame.height, 300))
            scroll.documentView = textView
        } else if abs(textView.frame.width - width) > 0.5 {
            textView.frame.size.width = width
        }
        textView.string = string
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// 从原图文件按详情图片区域降采样加载预览（不保留原图）；结果回到主线程前校验 token 与当前条目。
    private func loadDetailImage(url: URL, itemID: UUID, token: Int) {
        let scale = panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let area = detailImageView?.bounds.size ?? .zero
        let requested = Int(ceil(max(area.width, area.height) * scale))
        let maxPixel = min(Self.detailImageMaxPreviewPixel, max(64, requested))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let cgImage = ImageStore.loadThumbnail(url: url, maxPixel: maxPixel)
            DispatchQueue.main.async {
                guard let self, self.isDetailOpen, self.imagePreviewToken == token,
                      let imageView = self.detailImageView, !imageView.isHidden else { return }
                let row = self.tableView.selectedRow
                guard row >= 0, row < self.visibleItems.count,
                      self.visibleItems[row].id == itemID else { return }
                if let cgImage {
                    imageView.image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                } else {
                    imageView.isHidden = true
                    if let textView = self.detailTextView, let scroll = self.detailScrollView {
                        self.showTextDocument("图片无法解码。", textView: textView, scroll: scroll, imageView: imageView)
                    }
                }
            }
        }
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
        case "moveRight:", "moveRightAndModifySelection:":
            if isDetailOpen { return true }
            return openDetailForSelected()
        case "moveLeft:", "moveLeftAndModifySelection:":
            if isDetailOpen {
                closeDetail()
                return true
            }
            return false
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

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HistoryRowView()
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0, row < visibleItems.count else { return Self.textRowHeight }
        let item = visibleItems[row]
        switch item.kind {
        case .text: return Self.textRowHeight
        case .file: return Self.fileRowHeight
        case .image: return imageRowHeight(for: item)
        }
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
            let itemID = item.id
            cell.setShowsDetail(settings.showTextPreview)
            cell.onDetail = { [weak self] in self?.openDetail(forItemID: itemID) }
            return cell
        case .image:
            let cell = (tableView.makeView(withIdentifier: Self.imageCellID, owner: nil) as? ImageHistoryCell) ?? {
                let newCell = ImageHistoryCell(frame: .zero)
                newCell.identifier = Self.imageCellID
                return newCell
            }()
            cell.titleField.stringValue = imageTitle(item.image)
            let itemID = item.id
            cell.setShowsDetail(settings.showTextPreview)
            cell.onDetail = { [weak self] in self?.openDetail(forItemID: itemID) }
            configureThumbnail(cell, item: item)
            return cell
        case .file:
            let cell = (tableView.makeView(withIdentifier: Self.fileCellID, owner: nil) as? FileHistoryCell) ?? {
                let newCell = FileHistoryCell(frame: .zero)
                newCell.identifier = Self.fileCellID
                return newCell
            }()
            cell.iconView.image = fileIcon(for: item)
            cell.titleField.stringValue = fileTitle(item)
            cell.titleField.toolTip = (item.file?.paths ?? []).joined(separator: "\n")
            let itemID = item.id
            cell.setShowsDetail(settings.showTextPreview)
            cell.onDetail = { [weak self] in self?.openDetail(forItemID: itemID) }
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

    private func fileTitle(_ item: HistoryItem) -> String {
        let names = (item.file?.paths ?? []).map { URL(fileURLWithPath: $0).lastPathComponent }
        guard let first = names.first else { return "文件" }
        if names.count == 1 { return first }
        let preview = names.prefix(2).joined(separator: "、")
        return names.count > 2 ? "\(names.count) 个文件 · \(preview) 等" : "\(names.count) 个文件 · \(preview)"
    }

    /// 只取系统文件类型图标，不生成 QuickLook 缩略图，避免解码文件内容。
    private func fileIcon(for item: HistoryItem) -> NSImage {
        guard let path = item.file?.paths.first else { return NSWorkspace.shared.icon(for: .data) }
        if FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        let ext = URL(fileURLWithPath: path).pathExtension
        let type = UTType(filenameExtension: ext) ?? .data
        return NSWorkspace.shared.icon(for: type)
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

    // MARK: - NSTableViewDelegate

    /// 行视图离开表格（滚动出屏或清空/重载）后不再持有缩略图，需要时从缓存或磁盘重新取。
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView.view(atColumn: 0) as? ImageHistoryCell)?.thumbView.image = nil
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard !isClosing else { return }
        close()
        onFocusLost?(self)
    }
}
