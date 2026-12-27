import AppKit

final class SettingsWindow: NSWindow {
    var onCommandW: (() -> Void)?
    var onCommandQ: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers == .command, let characters = event.charactersIgnoringModifiers?.lowercased() {
            if characters == "w" {
                onCommandW?()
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

final class SettingsWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private enum FieldTag: Int {
        case maxItems = 1
        case maxTextKB = 2
        case maxImageMB = 3
        case imageBudgetMB = 4
        case thumbnailSize = 5
    }

    private struct SettingsDraft: Equatable {
        var historyCombo: KeyCombo?
        var maxItems: Int
        var maxTextKB: Int
        var maxImageMB: Int
        var imageBudgetMB: Int
        var thumbnailSize: Int
        var showThumbnails: Bool
        var showMenuBarIcon: Bool
        var showTextPreview: Bool
        var showImagePreview: Bool
        var captureImages: Bool
        var captureFiles: Bool
        var launchAtLogin: Bool

        init(settings: SettingsStore, launchAtLogin: Bool) {
            historyCombo = settings.historyCombo
            maxItems = settings.maxItems
            maxTextKB = settings.maxTextKB
            maxImageMB = settings.maxImageMB
            imageBudgetMB = settings.imageBudgetMB
            thumbnailSize = settings.thumbnailSize
            showThumbnails = settings.showThumbnails
            showMenuBarIcon = settings.showMenuBarIcon
            showTextPreview = settings.showTextPreview
            showImagePreview = settings.showImagePreview
            captureImages = settings.captureImages
            captureFiles = settings.captureFiles
            self.launchAtLogin = launchAtLogin
        }

        init(
            historyCombo: KeyCombo?,
            maxItems: Int,
            maxTextKB: Int,
            maxImageMB: Int,
            imageBudgetMB: Int,
            thumbnailSize: Int,
            showThumbnails: Bool,
            showMenuBarIcon: Bool,
            showTextPreview: Bool,
            showImagePreview: Bool,
            captureImages: Bool,
            captureFiles: Bool,
            launchAtLogin: Bool
        ) {
            self.historyCombo = historyCombo
            self.maxItems = maxItems
            self.maxTextKB = maxTextKB
            self.maxImageMB = maxImageMB
            self.imageBudgetMB = imageBudgetMB
            self.thumbnailSize = thumbnailSize
            self.showThumbnails = showThumbnails
            self.showMenuBarIcon = showMenuBarIcon
            self.showTextPreview = showTextPreview
            self.showImagePreview = showImagePreview
            self.captureImages = captureImages
            self.captureFiles = captureFiles
            self.launchAtLogin = launchAtLogin
        }

        var limits: HistoryLimits {
            HistoryLimits(
                maxItems: maxItems,
                maxTextBytes: maxTextKB * 1024,
                maxImageBytes: maxImageMB * 1024 * 1024,
                imageBudgetBytes: imageBudgetMB * 1024 * 1024
            )
        }

        var snapshot: SettingsSnapshot {
            SettingsSnapshot(
                maxItems: maxItems,
                maxTextKB: maxTextKB,
                maxImageMB: maxImageMB,
                imageBudgetMB: imageBudgetMB,
                thumbnailSize: thumbnailSize,
                showThumbnails: showThumbnails,
                showMenuBarIcon: showMenuBarIcon,
                showTextPreview: showTextPreview,
                showImagePreview: showImagePreview,
                captureImages: captureImages,
                captureFiles: captureFiles,
                historyCombo: historyCombo
            )
        }
    }

    private struct NumberFieldError: Error {
        let message: String
        let field: NSTextField
    }

    private let settings: SettingsStore
    private let history: HistoryStore
    private let hotKeys: HotKeyCenter

    private var window: SettingsWindow?
    private var contentStack: NSStackView?
    private var historyRecorder: ShortcutRecorderView!
    private var hotkeyMessageLabel: NSTextField!
    private var limitsMessageLabel: NSTextField!
    private var usageLabel: NSTextField!
    private var countField: NSTextField!
    private var textField: NSTextField!
    private var imageField: NSTextField!
    private var budgetField: NSTextField!
    private var thumbnailSizeField: NSTextField!
    private var thumbnailsCheckbox: NSButton!
    private var textPreviewCheckbox: NSButton!
    private var imagePreviewCheckbox: NSButton!
    private var captureImagesCheckbox: NSButton!
    private var captureFilesCheckbox: NSButton!
    private var menuBarCheckbox: NSButton!
    private var clearButton: NSButton!
    private var pasteStatusLabel: NSTextField!
    private var pasteAuthButton: NSButton!
    private var pasteHintLabel: NSTextField!
    private var launchCheckbox: NSButton!
    private var loginMessageLabel: NSTextField!
    private var loginSettingsButton: NSButton!
    private var saveButton: NSButton!
    private var closeButton: NSButton!
    private var saveStatusLabel: NSTextField!
    private var historyObserver: NSObjectProtocol?
    private var appObserver: NSObjectProtocol?

    /// 最近一次已生效的设置；草稿只有点击“保存”并成功后才成为新的基线。
    private var baseline: SettingsDraft
    private var draft: SettingsDraft
    private var lastDirty = false
    private var isClosing = false
    private var pendingClose = false
    private var isSaving = false

    var onClose: ((SettingsWindowController) -> Void)?
    var onQuit: (() -> Void)?

    init(settings: SettingsStore, history: HistoryStore, hotKeys: HotKeyCenter) {
        self.settings = settings
        self.history = history
        self.hotKeys = hotKeys
        let initial = SettingsDraft(
            settings: settings,
            launchAtLogin: LaunchAtLogin.isEffectivelyEnabled(LaunchAtLogin.status)
        )
        baseline = initial
        draft = initial
        super.init()
        buildWindow()
        historyObserver = NotificationCenter.default.addObserver(forName: .historyDidChange, object: history, queue: .main) { [weak self] _ in
            self?.refreshUsage()
        }
        appObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.isClosing else { return }
            self.refreshAccessibility()
            self.refreshLoginUI()
        }
        refreshInitialUI()
    }

    deinit {
        if let historyObserver {
            NotificationCenter.default.removeObserver(historyObserver)
        }
        if let appObserver {
            NotificationCenter.default.removeObserver(appObserver)
        }
        if hotKeys.isSuspended {
            _ = hotKeys.resumeActive()
        }
    }

    // MARK: - Presentation

    func show() {
        guard let window else { return }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        refreshAccessibility()
        refreshLoginUI()
    }

    func bringToFront() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        refreshAccessibility()
        refreshLoginUI()
    }

    /// 程序请求关闭（例如切换到历史面板）：直接放弃未保存的草稿并关闭窗口。
    func close() {
        guard let window, !isClosing else { return }
        isClosing = true
        pendingClose = false
        historyRecorder?.cancelRecording()
        if hotKeys.isSuspended { _ = hotKeys.resumeActive() }
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
        window.close()
    }

    func showHotKeyFailure(_ failure: HotKeyFailure) {
        showHotkeyMessage(failure.message + " 请重新设置并保存。", isError: true)
    }

    // MARK: - UI construction

    private func buildWindow() {
        let contentWidth: CGFloat = 520
        let innerWidth: CGFloat = 480
        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: 650),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TinyPaste 设置"
        window.acceptsMouseMovedEvents = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.onCommandW = { [weak self] in self?.closeClicked(nil) }
        window.onCommandQ = { [weak self] in self?.quitClicked(nil) }
        self.window = window

        let root = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 650))
        window.contentView = root

        // Header
        let titleLabel = NSTextField(labelWithString: "TinyPaste")
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        let subtitleLabel = makeNote("轻量剪贴板历史。修改后点击“保存”才会生效；关闭窗口不会退出应用。")
        let header = verticalStack([titleLabel, subtitleLabel], spacing: 3)

        // Shortcuts
        historyRecorder = ShortcutRecorderView(frame: .zero)
        historyRecorder.onRecordingChanged = { [weak self] recording in self?.recordingChanged(recording) }
        historyRecorder.onCommit = { [weak self] combo in
            guard let self else { return false }
            return self.commitHotkey(combo: combo)
        }

        let historyRow = makeControlRow(title: "打开历史", control: historyRecorder, titleWidth: 96)
        let shortcutsHelp = makeNote("点击后按下新的组合键；Esc 取消。修改后点击“保存”生效；打开历史快捷键必须保留。")
        hotkeyMessageLabel = makeMessageLabel()
        let shortcutsSection = verticalStack([
            makeSectionTitle("快捷键"),
            historyRow,
            shortcutsHelp,
            hotkeyMessageLabel
        ], spacing: 6)

        // History limits
        usageLabel = makeMessageLabel()
        countField = makeNumberField(tag: .maxItems, label: "最多保留条数")
        textField = makeNumberField(tag: .maxTextKB, label: "单条文本上限 KB")
        imageField = makeNumberField(tag: .maxImageMB, label: "单张图片上限 MB")
        budgetField = makeNumberField(tag: .imageBudgetMB, label: "图片总占用上限 MB")
        thumbnailSizeField = makeNumberField(tag: .thumbnailSize, label: "图片缩略图大小 pt")

        let limitsRows = verticalStack([
            makeNumberRow(title: "最多保留", field: countField, unit: "条", hint: "超出后自动删除最旧的记录"),
            makeNumberRow(title: "单条文本上限", field: textField, unit: "KB", hint: "按 UTF-8 字节计，超出的文本不记录"),
            makeNumberRow(title: "单张图片上限", field: imageField, unit: "MB", hint: "原始数据或转换后的 PNG 超过即忽略"),
            makeNumberRow(title: "图片总占用", field: budgetField, unit: "MB", hint: "所有图片合计，超出后清理最旧的图片"),
            makeNumberRow(title: "缩略图大小", field: thumbnailSizeField, unit: "pt", hint: "缩略图最大边长，宽图行高会自动变矮")
        ], spacing: 5)
        limitsMessageLabel = makeMessageLabel()

        thumbnailsCheckbox = NSButton(checkboxWithTitle: "在历史列表中显示图片缩略图", target: self, action: #selector(thumbnailsToggled(_:)))
        thumbnailsCheckbox.font = .systemFont(ofSize: 13)
        let thumbnailsHint = makeNote("关闭后列表只显示图片占位图标，不解码图片，可进一步节省内存。")

        textPreviewCheckbox = NSButton(checkboxWithTitle: "允许查看完整内容", target: self, action: #selector(textPreviewToggled(_:)))
        textPreviewCheckbox.font = .systemFont(ofSize: 13)
        let textPreviewHint = makeNote("开启后按 → 键或点击每行右侧的折叠箭头打开详情侧栏，↑/↓ 可切换条目；关闭后不创建详情侧栏，可进一步节省内存。")

        imagePreviewCheckbox = NSButton(checkboxWithTitle: "在详情中显示图片预览", target: self, action: #selector(imagePreviewToggled(_:)))
        imagePreviewCheckbox.font = .systemFont(ofSize: 13)
        let imagePreviewHint = makeNote("开启后查看图片条目时，在详情侧栏显示按可用区域等比最大化的完整图片，收起或切换即释放；关闭后不加载原图，可进一步节省内存。")

        captureImagesCheckbox = NSButton(checkboxWithTitle: "支持图片", target: self, action: #selector(captureImagesToggled(_:)))
        captureImagesCheckbox.font = .systemFont(ofSize: 13)
        let captureImagesHint = makeNote("关闭后复制的图片和截图不会写入历史（已有图片保留）；访达复制图片文件时若开启“支持文件”则改按文件路径记录。")

        captureFilesCheckbox = NSButton(checkboxWithTitle: "支持文件", target: self, action: #selector(captureFilesToggled(_:)))
        captureFilesCheckbox.font = .systemFont(ofSize: 13)
        let captureFilesHint = makeNote("开启后复制文件只记录路径引用（单条最多 \(HistoryStore.maxFilesPerEntry) 个），粘贴时写回文件，不复制文件内容；原文件移动或删除后引用会失效。关闭后忽略文件复制（已有记录保留）。")

        clearButton = NSButton(title: "清除全部历史…", target: self, action: #selector(clearHistory(_:)))
        clearButton.bezelStyle = .rounded

        let historySection = verticalStack([
            makeSectionTitle("历史"),
            usageLabel,
            limitsRows,
            limitsMessageLabel,
            thumbnailsCheckbox,
            thumbnailsHint,
            textPreviewCheckbox,
            textPreviewHint,
            imagePreviewCheckbox,
            imagePreviewHint,
            captureImagesCheckbox,
            captureImagesHint,
            captureFilesCheckbox,
            captureFilesHint,
            horizontalStack([clearButton])
        ], spacing: 6)

        // Menu bar
        menuBarCheckbox = NSButton(checkboxWithTitle: "在菜单栏显示图标", target: self, action: #selector(menuBarIconToggled(_:)))
        menuBarCheckbox.font = .systemFont(ofSize: 13)
        let menuBarHint = makeNote("点击菜单栏图标直接打开或收起历史列表；关闭时不创建菜单栏常驻对象。")
        let menuBarSection = verticalStack([
            makeSectionTitle("菜单栏"),
            menuBarCheckbox,
            menuBarHint
        ], spacing: 6)

        // Direct paste / accessibility
        pasteStatusLabel = makeMessageLabel(width: 350)
        pasteAuthButton = NSButton(title: "请求授权…", target: self, action: #selector(requestAccessibility(_:)))
        pasteAuthButton.bezelStyle = .rounded
        pasteHintLabel = makeNote(accessibilityHintText)
        let accessibilityRow = horizontalStack([pasteStatusLabel, pasteAuthButton], spacing: 8)
        let accessibilitySection = verticalStack([
            makeSectionTitle("直接粘贴"),
            accessibilityRow,
            pasteHintLabel
        ], spacing: 6)

        // Launch at login
        launchCheckbox = NSButton(checkboxWithTitle: "登录时启动", target: self, action: #selector(launchAtLoginToggled(_:)))
        launchCheckbox.font = .systemFont(ofSize: 13)
        loginMessageLabel = makeMessageLabel(width: 310)
        loginSettingsButton = NSButton(title: "打开登录项设置…", target: self, action: #selector(openLoginItemsSettings(_:)))
        loginSettingsButton.bezelStyle = .rounded
        let loginRow = horizontalStack([loginMessageLabel, loginSettingsButton], spacing: 8)
        let launchSection = verticalStack([
            makeSectionTitle("启动"),
            launchCheckbox,
            loginRow
        ], spacing: 6)

        // Footer
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

        let quitButton = NSButton(title: "退出", target: self, action: #selector(quitClicked(_:)))
        quitButton.bezelStyle = .rounded
        quitButton.toolTip = "退出 TinyPaste（⌘Q）"

        let resetButton = NSButton(title: "恢复默认值", target: self, action: #selector(resetDefaults(_:)))
        resetButton.bezelStyle = .rounded
        resetButton.toolTip = "将快捷键、历史限制、缩略图、完整内容详情、菜单栏图标和登录时启动恢复为默认值；点击“保存”后生效"

        closeButton = NSButton(title: "关闭", target: self, action: #selector(closeClicked(_:)))
        closeButton.bezelStyle = .rounded
        closeButton.toolTip = "关闭设置窗口（⌘W），不会退出 TinyPaste"

        saveButton = NSButton(title: "保存", target: self, action: #selector(saveClicked(_:)))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.toolTip = "保存并应用所有更改"
        saveButton.isEnabled = false

        saveStatusLabel = NSTextField(labelWithString: "")
        saveStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        saveStatusLabel.font = .systemFont(ofSize: 11)
        saveStatusLabel.textColor = .secondaryLabelColor
        saveStatusLabel.alignment = .right
        saveStatusLabel.lineBreakMode = .byTruncatingTail
        saveStatusLabel.maximumNumberOfLines = 1
        saveStatusLabel.setContentHuggingPriority(.init(251), for: .horizontal)
        saveStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 8).isActive = true

        let footer = horizontalStack([quitButton, resetButton, spacer, saveStatusLabel, closeButton, saveButton], spacing: 8)
        footer.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

        let rootStack = verticalStack([
            header,
            shortcutsSection,
            historySection,
            menuBarSection,
            accessibilitySection,
            launchSection,
            separator,
            footer
        ], spacing: 12)
        rootStack.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

        contentStack = rootStack
        root.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            rootStack.widthAnchor.constraint(equalToConstant: innerWidth)
        ])

        root.layoutSubtreeIfNeeded()
        // 使用实际布局后的高度，避免多行说明文字的 fittingSize 估算偏大而在底部留下空白。
        let neededHeight = ceil(rootStack.frame.height) + 36
        window.setContentSize(NSSize(width: contentWidth, height: neededHeight))
    }

    /// 动态显示/隐藏说明文字后重新贴合内容高度，避免窗口底部出现大块空白。
    private func fitWindowHeight() {
        guard let window, let stack = contentStack else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        stack.layoutSubtreeIfNeeded()
        let neededHeight = ceil(stack.frame.height) + 36
        let currentHeight = window.contentView?.bounds.height ?? window.contentLayoutRect.height
        guard abs(neededHeight - currentHeight) > 0.5 else { return }
        let width = window.contentView?.bounds.width ?? 520
        window.setContentSize(NSSize(width: width, height: neededHeight))
    }

    private func refreshInitialUI() {
        historyRecorder.combo = draft.historyCombo
        thumbnailsCheckbox.state = draft.showThumbnails ? .on : .off
        textPreviewCheckbox.state = draft.showTextPreview ? .on : .off
        imagePreviewCheckbox.state = draft.showImagePreview ? .on : .off
        captureImagesCheckbox.state = draft.captureImages ? .on : .off
        captureFilesCheckbox.state = draft.captureFiles ? .on : .off
        menuBarCheckbox.state = draft.showMenuBarIcon ? .on : .off
        syncNumberFields()
        refreshUsage()
        refreshAccessibility()
        refreshLoginUI()
    }

    private func makeSectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func makeNote(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.widthAnchor.constraint(equalToConstant: 480).isActive = true
        return label
    }

    private func makeMessageLabel(width: CGFloat = 480) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        label.heightAnchor.constraint(equalToConstant: 16).isActive = true
        return label
    }

    private func verticalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func horizontalStack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func makeControlRow(title: String, control: NSView, titleWidth: CGFloat) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13)
        label.widthAnchor.constraint(equalToConstant: titleWidth).isActive = true
        return horizontalStack([label, control], spacing: 8)
    }

    private func makeNumberRow(title: String, field: NSTextField, unit: String, hint: String) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13)
        label.widthAnchor.constraint(equalToConstant: 108).isActive = true

        let unitLabel = NSTextField(labelWithString: unit)
        unitLabel.translatesAutoresizingMaskIntoConstraints = false
        unitLabel.font = .systemFont(ofSize: 12)
        unitLabel.textColor = .secondaryLabelColor
        unitLabel.widthAnchor.constraint(equalToConstant: 28).isActive = true

        let hintLabel = NSTextField(labelWithString: hint)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.maximumNumberOfLines = 1
        hintLabel.cell?.truncatesLastVisibleLine = true
        hintLabel.toolTip = hint
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hintLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = horizontalStack([label, field, unitLabel, hintLabel], spacing: 6)
        row.setCustomSpacing(14, after: unitLabel)
        row.widthAnchor.constraint(equalToConstant: 480).isActive = true
        return row
    }

    private func makeNumberField(tag: FieldTag, label: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.tag = tag.rawValue
        field.alignment = .right
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        field.target = self
        field.action = #selector(numberFieldAction(_:))
        field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        field.heightAnchor.constraint(equalToConstant: 22).isActive = true
        field.setAccessibilityLabel(label)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.allowsFloats = false
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 0
        field.formatter = formatter
        return field
    }

    // MARK: - Dirty state

    private func numberFieldText(_ field: NSTextField) -> String {
        field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasUnsavedChanges: Bool {
        draft.historyCombo != baseline.historyCombo ||
        draft.maxItems != baseline.maxItems ||
        draft.maxTextKB != baseline.maxTextKB ||
        draft.maxImageMB != baseline.maxImageMB ||
        draft.imageBudgetMB != baseline.imageBudgetMB ||
        draft.thumbnailSize != baseline.thumbnailSize ||
        draft.showThumbnails != baseline.showThumbnails ||
        draft.showMenuBarIcon != baseline.showMenuBarIcon ||
        draft.showTextPreview != baseline.showTextPreview ||
        draft.showImagePreview != baseline.showImagePreview ||
        draft.captureImages != baseline.captureImages ||
        draft.captureFiles != baseline.captureFiles ||
        draft.launchAtLogin != baseline.launchAtLogin ||
        numberFieldText(countField) != String(baseline.maxItems) ||
        numberFieldText(textField) != String(baseline.maxTextKB) ||
        numberFieldText(imageField) != String(baseline.maxImageMB) ||
        numberFieldText(budgetField) != String(baseline.imageBudgetMB) ||
        numberFieldText(thumbnailSizeField) != String(baseline.thumbnailSize)
    }

    private func updateDirtyState(showSaved: Bool) {
        guard !isClosing, saveButton != nil else { return }
        let dirty = hasUnsavedChanges
        saveButton.isEnabled = dirty && !isSaving
        if dirty {
            setSaveStatus("有未保存的更改", color: .secondaryLabelColor)
        } else if showSaved {
            setSaveStatus("已保存。", color: .systemGreen)
        } else if lastDirty {
            setSaveStatus("", color: .secondaryLabelColor)
        }
        lastDirty = dirty
    }

    private func reportSaveFailure(_ text: String) {
        updateDirtyState(showSaved: false)
        setSaveStatus(text, color: .systemRed)
    }

    private func setSaveStatus(_ text: String, color: NSColor) {
        saveStatusLabel.stringValue = text
        saveStatusLabel.textColor = color
        saveStatusLabel.toolTip = text.isEmpty ? nil : text
    }

    // MARK: - Hotkeys

    private func recordingChanged(_ recording: Bool) {
        guard !isClosing else { return }
        if recording {
            showHotkeyMessage("", isError: false)
            hotKeys.suspend()
        } else {
            // 录制结束只恢复已保存（基线）的全局快捷键；草稿要等“保存”后才注册。
            if let failure = hotKeys.resumeActive() {
                showHotkeyMessage(failure.message + " 请重新保存或设置。", isError: true)
            }
            updateDirtyState(showSaved: false)
        }
    }

    private func commitHotkey(combo: KeyCombo?) -> Bool {
        if let error = SettingsStore.validateHotkey(combo) {
            showHotkeyMessage(error.message, isError: true)
            return false
        }
        if let failure = hotKeys.probe(history: combo) {
            showHotkeyMessage(failure.message + " 请换一个组合。", isError: true)
            return false
        }

        draft.historyCombo = combo
        if let combo {
            showHotkeyMessage("已修改为 \(combo.displayString)，点击“保存”后生效。", isError: false)
        }
        updateDirtyState(showSaved: false)
        return true
    }

    private func showHotkeyMessage(_ text: String, isError: Bool) {
        hotkeyMessageLabel.stringValue = text
        hotkeyMessageLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        hotkeyMessageLabel.toolTip = text.isEmpty ? nil : text
    }

    // MARK: - History settings

    private func syncNumberFields() {
        countField.stringValue = String(draft.maxItems)
        textField.stringValue = String(draft.maxTextKB)
        imageField.stringValue = String(draft.maxImageMB)
        budgetField.stringValue = String(draft.imageBudgetMB)
        thumbnailSizeField.stringValue = String(draft.thumbnailSize)
    }

    private func refreshUsage() {
        let count = history.items.count
        let worstCase = formatByteCount(settings.worstCaseTextBytes)
        usageLabel.stringValue = "当前 \(count) 条，图片 \(formatByteCount(history.imageBytes))；按当前已保存上限，文本最坏约 \(worstCase)。"
        usageLabel.toolTip = usageLabel.stringValue
        clearButton.isEnabled = count > 0
    }

    private func showLimitsMessage(_ text: String, isError: Bool) {
        limitsMessageLabel.stringValue = text
        limitsMessageLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        limitsMessageLabel.toolTip = text.isEmpty ? nil : text
    }

    private func fieldTitleAndRange(_ tag: FieldTag) -> (title: String, range: ClosedRange<Int>) {
        switch tag {
        case .maxItems:
            return ("最多保留条数", SettingsStore.maxItemsRange)
        case .maxTextKB:
            return ("单条文本上限", SettingsStore.maxTextKBRange)
        case .maxImageMB:
            return ("单张图片上限", SettingsStore.maxImageMBRange)
        case .imageBudgetMB:
            return ("图片总占用", SettingsStore.imageBudgetMBRange)
        case .thumbnailSize:
            return ("图片缩略图大小", SettingsStore.thumbnailSizeRange)
        }
    }

    private func parseField(_ field: NSTextField, tag: FieldTag) throws -> Int {
        let (title, range) = fieldTitleAndRange(tag)
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(text), range.contains(value) else {
            throw NumberFieldError(
                message: "\(title)需为 \(range.lowerBound)–\(range.upperBound) 的整数。",
                field: field
            )
        }
        return value
    }

    @objc private func numberFieldAction(_ sender: NSTextField) {
        performSave(then: nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !isClosing, let field = obj.object as? NSTextField, let tag = FieldTag(rawValue: field.tag) else { return }
        if let value = try? parseField(field, tag: tag) {
            switch tag {
            case .maxItems: draft.maxItems = value
            case .maxTextKB: draft.maxTextKB = value
            case .maxImageMB: draft.maxImageMB = value
            case .imageBudgetMB: draft.imageBudgetMB = value
            case .thumbnailSize: draft.thumbnailSize = value
            }
        }
        updateDirtyState(showSaved: false)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isClosing, let field = obj.object as? NSTextField, FieldTag(rawValue: field.tag) != nil else { return }
        updateDirtyState(showSaved: false)
    }

    @objc private func thumbnailsToggled(_ sender: NSButton) {
        draft.showThumbnails = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func textPreviewToggled(_ sender: NSButton) {
        draft.showTextPreview = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func imagePreviewToggled(_ sender: NSButton) {
        draft.showImagePreview = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func captureImagesToggled(_ sender: NSButton) {
        draft.captureImages = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func captureFilesToggled(_ sender: NSButton) {
        draft.captureFiles = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func resetDefaults(_ sender: Any?) {
        guard !isClosing else { return }
        historyRecorder.cancelRecording()
        window?.makeFirstResponder(nil)
        draft = SettingsDraft(
            historyCombo: KeyCombo.defaultHistory,
            maxItems: SettingsStore.defaultMaxItems,
            maxTextKB: SettingsStore.defaultMaxTextKB,
            maxImageMB: SettingsStore.defaultMaxImageMB,
            imageBudgetMB: SettingsStore.defaultImageBudgetMB,
            thumbnailSize: SettingsStore.defaultThumbnailSize,
            showThumbnails: SettingsStore.defaultShowThumbnails,
            showMenuBarIcon: SettingsStore.defaultShowMenuBarIcon,
            showTextPreview: SettingsStore.defaultShowTextPreview,
            showImagePreview: SettingsStore.defaultShowImagePreview,
            captureImages: SettingsStore.defaultCaptureImages,
            captureFiles: SettingsStore.defaultCaptureFiles,
            launchAtLogin: false
        )
        historyRecorder.combo = draft.historyCombo
        thumbnailsCheckbox.state = draft.showThumbnails ? .on : .off
        textPreviewCheckbox.state = draft.showTextPreview ? .on : .off
        imagePreviewCheckbox.state = draft.showImagePreview ? .on : .off
        captureImagesCheckbox.state = draft.captureImages ? .on : .off
        captureFilesCheckbox.state = draft.captureFiles ? .on : .off
        menuBarCheckbox.state = draft.showMenuBarIcon ? .on : .off
        launchCheckbox.state = draft.launchAtLogin ? .on : .off
        syncNumberFields()
        showHotkeyMessage("", isError: false)
        showLimitsMessage("", isError: false)
        updateDirtyState(showSaved: false)
    }

    @objc private func menuBarIconToggled(_ sender: NSButton) {
        draft.showMenuBarIcon = sender.state == .on
        updateDirtyState(showSaved: false)
    }

    @objc private func clearHistory(_ sender: Any?) {
        let count = history.items.count
        guard count > 0, let window else { return }
        let alert = NSAlert()
        alert.messageText = "清除全部历史记录？"
        alert.informativeText = "将删除全部 \(count) 条记录，以及所有图片和缩略图文件。此操作无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清除")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.isClosing else { return }
            if response == .alertSecondButtonReturn {
                self.history.clear()
                self.refreshUsage()
            }
        }
    }

    // MARK: - Save

    @objc private func saveClicked(_ sender: Any?) {
        performSave(then: nil)
    }

    private func performSave(then completion: ((Bool) -> Void)?) {
        guard !isClosing, let window else {
            completion?(false)
            return
        }
        guard !isSaving else {
            completion?(false)
            return
        }

        // 保存时不在录制状态：先结束录制并恢复当前已应用的全局快捷键。
        historyRecorder.cancelRecording()
        if hotKeys.isSuspended { _ = hotKeys.resumeActive() }

        if let error = SettingsStore.validateHotkey(draft.historyCombo) {
            showHotkeyMessage(error.message, isError: true)
            reportSaveFailure("保存失败：请检查快捷键。")
            completion?(false)
            return
        }

        let parsedCount: Int
        let parsedText: Int
        let parsedImage: Int
        let parsedBudget: Int
        let parsedThumbnailSize: Int
        do {
            parsedCount = try parseField(countField, tag: .maxItems)
            parsedText = try parseField(textField, tag: .maxTextKB)
            parsedImage = try parseField(imageField, tag: .maxImageMB)
            parsedBudget = try parseField(budgetField, tag: .imageBudgetMB)
            parsedThumbnailSize = try parseField(thumbnailSizeField, tag: .thumbnailSize)
        } catch let error as NumberFieldError {
            showLimitsMessage(error.message, isError: true)
            reportSaveFailure("保存失败：请检查数值输入。")
            window.makeFirstResponder(error.field)
            completion?(false)
            return
        } catch {
            completion?(false)
            return
        }

        let candidate = SettingsDraft(
            historyCombo: draft.historyCombo,
            maxItems: parsedCount,
            maxTextKB: parsedText,
            maxImageMB: parsedImage,
            imageBudgetMB: parsedBudget,
            thumbnailSize: parsedThumbnailSize,
            showThumbnails: draft.showThumbnails,
            showMenuBarIcon: draft.showMenuBarIcon,
            showTextPreview: draft.showTextPreview,
            showImagePreview: draft.showImagePreview,
            captureImages: draft.captureImages,
            captureFiles: draft.captureFiles,
            launchAtLogin: draft.launchAtLogin
        )
        draft = candidate

        guard candidate != baseline else {
            showHotkeyMessage("", isError: false)
            showLimitsMessage("", isError: false)
            draft = baseline
            syncNumberFields()
            updateDirtyState(showSaved: false)
            completion?(true)
            return
        }

        let limitsChanged = candidate.limits != baseline.limits
        let removal = limitsChanged
            ? history.previewRemoval(
                maxItems: candidate.maxItems,
                maxTextBytes: candidate.maxTextKB * 1024,
                maxImageBytes: candidate.maxImageMB * 1024 * 1024,
                imageBudgetBytes: candidate.imageBudgetMB * 1024 * 1024
            )
            : 0

        if removal > 0 {
            isSaving = true
            updateDirtyState(showSaved: false)
            let alert = NSAlert()
            alert.messageText = "保存后将删除 \(removal) 条历史记录"
            alert.informativeText = "调低上限会立即裁剪已有历史，被删除图片的文件和缩略图也会一并移除。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "删除并保存")
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                self.isSaving = false
                guard !self.isClosing else { return }
                if response == .alertSecondButtonReturn {
                    self.applySave(candidate, completion: completion)
                } else {
                    self.showLimitsMessage("已取消保存，未改动历史。", isError: false)
                    self.updateDirtyState(showSaved: false)
                    completion?(false)
                }
            }
            return
        }

        applySave(candidate, completion: completion)
    }

    private func applySave(_ candidate: SettingsDraft, completion: ((Bool) -> Void)?) {
        let hotkeysChanged = candidate.historyCombo != baseline.historyCombo
        if hotkeysChanged {
            if let failure = hotKeys.apply(history: candidate.historyCombo) {
                showHotkeyMessage(failure.message + " 未保存，请换一个组合。", isError: true)
                reportSaveFailure("保存失败：快捷键无法注册。")
                completion?(false)
                return
            }
        }

        let loginChanged = candidate.launchAtLogin != baseline.launchAtLogin
        if loginChanged {
            do {
                try LaunchAtLogin.setEnabled(candidate.launchAtLogin)
                if LaunchAtLogin.isEffectivelyEnabled(LaunchAtLogin.status) != candidate.launchAtLogin {
                    throw LaunchAtLogin.LaunchAtLoginError.notApplied
                }
            } catch {
                // 登录项没改成：回滚刚应用的快捷键，保证整次保存是原子的。
                if hotkeysChanged {
                    _ = hotKeys.apply(history: baseline.historyCombo)
                }
                refreshLoginUI()
                setLoginMessage("保存失败：\(error.localizedDescription)", color: .systemRed)
                reportSaveFailure("保存失败：登录时启动未生效。")
                completion?(false)
                return
            }
        }

        settings.apply(candidate.snapshot)
        baseline = candidate
        draft = candidate
        syncNumberFields()
        showHotkeyMessage("", isError: false)
        showLimitsMessage("", isError: false)
        refreshUsage()
        refreshLoginUI()
        // 以系统实际登录项状态为准同步草稿。
        draft.launchAtLogin = baseline.launchAtLogin
        launchCheckbox.state = draft.launchAtLogin ? .on : .off
        refreshAccessibility()
        updateDirtyState(showSaved: true)
        completion?(true)
    }

    // MARK: - Accessibility

    private var accessibilityHintText: String {
        if PasteController.usesSystemAndAppProtectionPane {
            return "macOS 不允许 App 自行授权。点击“请求授权…”会向系统请求控制权限，并打开 系统设置 → 隐私与安全性 → 系统与 App 保护覆盖。若列表里还没有 TinyPaste，请点击左下角“+”，从“最近请求”或“选取 App…”添加 /Applications/TinyPaste.app，并允许“控制整台 Mac 和所有 App”。授权后回到本窗口会自动刷新。"
        }
        return "点击“请求授权…”会打开 系统设置 → 隐私与安全性 → 辅助功能，请为 TinyPaste 打开开关；授权后回到本窗口会自动刷新状态。若更新 App 后仍显示未授权，请在列表中移除旧条目后重新添加。"
    }

    private func refreshAccessibility() {
        if PasteController.isAccessibilityTrusted {
            pasteStatusLabel.stringValue = "直接粘贴：已授权，按回车会直接粘贴到前台 App。"
            pasteStatusLabel.textColor = .secondaryLabelColor
            pasteAuthButton.isHidden = true
            pasteHintLabel.isHidden = true
        } else {
            pasteStatusLabel.stringValue = "直接粘贴：未授权，按回车只会复制到剪贴板。"
            pasteStatusLabel.textColor = .secondaryLabelColor
            pasteAuthButton.isHidden = false
            pasteHintLabel.isHidden = false
        }
        fitWindowHeight()
    }

    @objc private func requestAccessibility(_ sender: Any?) {
        _ = PasteController.requestAccessibilityPrompt()
        PasteController.openAccessibilitySettings()
        refreshAccessibility()
    }

    // MARK: - Launch at login

    private func refreshLoginUI() {
        let status = LaunchAtLogin.status
        let systemEnabled = LaunchAtLogin.isEffectivelyEnabled(status)
        let previousBaseline = baseline.launchAtLogin
        let draftMatchedSystem = draft.launchAtLogin == previousBaseline
        baseline.launchAtLogin = systemEnabled
        // 用户没有主动改过开关时跟随系统实际状态（例如在系统设置里被外部修改）。
        if draftMatchedSystem {
            draft.launchAtLogin = systemEnabled
        }

        launchCheckbox.state = draft.launchAtLogin ? .on : .off

        var message: String
        var color: NSColor = .secondaryLabelColor
        var showSettingsButton = false
        switch status {
        case .enabled:
            message = "当前已开启：登录后自动在后台运行。"
        case .requiresApproval:
            message = "当前已开启，等待批准：请在“登录项”设置中允许 TinyPaste。"
            color = .systemOrange
            showSettingsButton = true
        case .notRegistered, .notFound:
            // 未注册时系统在不同版本上可能返回 notRegistered 或 notFound。
            message = "当前未开启。"
        @unknown default:
            message = "无法读取登录项状态。"
        }
        if draft.launchAtLogin != systemEnabled {
            message += draft.launchAtLogin ? "保存后将开启。" : "保存后将关闭。"
        }
        setLoginMessage(message, color: color)
        loginSettingsButton.isHidden = !showSettingsButton
        updateDirtyState(showSaved: false)
    }

    private func setLoginMessage(_ text: String, color: NSColor) {
        loginMessageLabel.stringValue = text
        loginMessageLabel.textColor = color
        loginMessageLabel.toolTip = text
    }

    @objc private func launchAtLoginToggled(_ sender: NSButton) {
        draft.launchAtLogin = sender.state == .on
        refreshLoginUI()
    }

    @objc private func openLoginItemsSettings(_ sender: Any?) {
        LaunchAtLogin.openLoginItemsSettings()
    }

    // MARK: - Close / Quit

    @objc private func closeClicked(_ sender: Any?) {
        guard !isClosing else { return }
        window?.performClose(nil)
    }

    @objc private func quitClicked(_ sender: Any?) {
        guard !isClosing else { return }
        guard hasUnsavedChanges, let window else {
            onQuit?()
            return
        }
        historyRecorder.cancelRecording()
        let alert = NSAlert()
        alert.messageText = "退出 TinyPaste？"
        alert.informativeText = "有尚未保存的更改，退出后将不会保存。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存并退出")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.isClosing else { return }
            if response == .alertSecondButtonReturn {
                self.isClosing = true
                self.onQuit?()
            }
        }
    }

    /// 用户按全局快捷键要切换到历史面板时调用：没有未保存更改就直接关闭；
    /// 有更改时先走“保存/不保存/取消”确认。completion(true) 表示窗口已关闭，可以继续切换。
    func requestCloseForSwitch(then completion: @escaping (Bool) -> Void) {
        guard !isClosing else {
            completion(false)
            return
        }
        guard hasUnsavedChanges else {
            close()
            completion(true)
            return
        }
        guard !pendingClose, !isSaving, window != nil else {
            completion(false)
            return
        }
        pendingClose = true
        promptUnsavedChangesForClose { [weak self] proceed in
            guard let self, !self.isClosing else {
                completion(false)
                return
            }
            self.pendingClose = false
            if proceed {
                self.forceCloseWindow()
                completion(true)
            } else {
                completion(false)
            }
        }
    }

    private func promptUnsavedChangesForClose(then completion: @escaping (Bool) -> Void) {
        guard let window else {
            completion(false)
            return
        }
        historyRecorder.cancelRecording()

        let alert = NSAlert()
        alert.messageText = "有尚未保存的更改"
        alert.informativeText = "关闭设置窗口后，未保存的更改会被丢弃。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "保存并关闭")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.isClosing else { return }
            switch response {
            case .alertSecondButtonReturn:
                completion(true)
            case .alertThirdButtonReturn:
                self.performSave { saved in
                    completion(saved)
                }
            default:
                completion(false)
            }
        }
    }

    private func forceCloseWindow() {
        guard let window, !isClosing else { return }
        isClosing = true
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .cancel)
        }
        window.close()
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isClosing { return true }
        guard hasUnsavedChanges else {
            isClosing = true
            return true
        }
        guard !pendingClose, !isSaving else { return false }
        pendingClose = true
        promptUnsavedChangesForClose { [weak self] proceed in
            guard let self else { return }
            self.pendingClose = false
            if proceed {
                self.forceCloseWindow()
            }
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshAccessibility()
        refreshLoginUI()
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        pendingClose = false
        if let historyObserver {
            NotificationCenter.default.removeObserver(historyObserver)
            self.historyObserver = nil
        }
        if let appObserver {
            NotificationCenter.default.removeObserver(appObserver)
            self.appObserver = nil
        }
        historyRecorder?.cancelRecording()
        if hotKeys.isSuspended { _ = hotKeys.resumeActive() }
        window?.delegate = nil
        onClose?(self)
    }
}
