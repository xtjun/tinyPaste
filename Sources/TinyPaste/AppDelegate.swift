import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = SettingsStore()
    private let hotKeys = HotKeyCenter()

    private var history: HistoryStore!
    private var monitor: ClipboardMonitor!
    private var panelController: HistoryPanelController?
    private var settingsController: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private var lastExternalApp: NSRunningApplication?
    private var currentPanelTarget: NSRunningApplication?
    private var workspaceObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var launchEventInfo: LaunchOrigin.EventInfo?

    // MARK: - Lifecycle

    /// 启动 AppleEvent 只在这两个回调期间可读取，必须先于启动完成保存下来。
    func applicationWillFinishLaunching(_ notification: Notification) {
        launchEventInfo = LaunchOrigin.currentEventInfo()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if launchEventInfo == nil {
            launchEventInfo = LaunchOrigin.currentEventInfo()
        }

        if let frontmost = NSWorkspace.shared.frontmostApplication {
            noteExternalActivation(frontmost)
        }
        observeWorkspace()

        history = HistoryStore(settings: settings)
        settingsObserver = NotificationCenter.default.addObserver(forName: .settingsDidChange, object: settings, queue: .main) { [weak self] _ in
            self?.history.applyLimits()
            self?.updateStatusItemVisibility()
        }
        updateStatusItemVisibility()

        monitor = ClipboardMonitor(settings: settings)
        monitor.onText = { [weak self] text in
            self?.history.addText(text)
        }
        monitor.onImage = { [weak self] data, format, timestamp in
            self?.history.addImage(data, format: format, timestamp: timestamp)
        }
        monitor.onFiles = { [weak self] paths in
            self?.history.addFile(paths: paths)
        }
        monitor.start()

        hotKeys.onHistory = { [weak self] in
            self?.toggleHistory()
        }
        let hotKeyFailure = hotKeys.start(history: settings.historyCombo)

        // 手动启动（访达、启动台、open 等）每次都打开设置；只有登录时启动保持静默后台运行。
        if !LaunchOrigin.isLoginItemLaunch(launchEventInfo) {
            showSettings(hotKeyFailure: hotKeyFailure)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        history?.flush()
        hotKeys.teardown()
        removeStatusItem()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
    }

    // MARK: - Active application tracking

    private func observeWorkspace() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.noteExternalActivation(app)
        }
    }

    private func noteExternalActivation(_ app: NSRunningApplication) {
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastExternalApp = app
    }

    private func validExternalApp() -> NSRunningApplication? {
        if let app = lastExternalApp, !app.isTerminated,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            return app
        }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = frontmost
            return frontmost
        }
        return nil
    }

    private func restoreFocusIfNeeded() {
        guard panelController == nil, settingsController == nil else { return }
        PasteController.activate(validExternalApp())
    }

    // MARK: - Menu bar item

    private func updateStatusItemVisibility() {
        if settings.showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                let symbol = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "TinyPaste")
                    ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "TinyPaste")
                let image = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
                image?.isTemplate = true
                button.image = image
                button.imagePosition = .imageOnly
                button.toolTip = "TinyPaste：点击打开剪贴板历史"
                button.setAccessibilityLabel("TinyPaste 历史")
                button.target = self
                button.action = #selector(statusItemClicked(_:))
            }
            statusItem = item
        } else {
            removeStatusItem()
        }
    }

    private func removeStatusItem() {
        guard let item = statusItem else { return }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        toggleHistory()
    }

    // MARK: - History panel

    private func toggleHistory() {
        if panelController != nil {
            dismissPanel(restoreFocus: true)
        } else {
            showHistory()
        }
    }

    private func showHistory() {
        if let panel = panelController {
            panel.show()
            return
        }
        // 设置窗口有未保存的更改时先确认，避免按快捷键切换窗口时静默丢失草稿。
        if let settings = settingsController, settings.hasUnsavedChanges {
            settings.requestCloseForSwitch { [weak self] proceed in
                guard let self, proceed else { return }
                DispatchQueue.main.async {
                    self.showHistory()
                }
            }
            return
        }
        dismissSettings(restoreFocus: false)

        let target = validExternalApp()
        currentPanelTarget = target

        let controller = HistoryPanelController(store: history, settings: settings)
        controller.onSelect = { [weak self] item in
            self?.choose(item)
        }
        controller.onDelete = { [weak self] item in
            self?.history.delete(id: item.id)
        }
        controller.onClearAll = { [weak self] in
            self?.history.clear()
        }
        controller.onOpenSettings = { [weak self] in
            DispatchQueue.main.async {
                self?.showSettings()
            }
        }
        controller.onQuit = {
            NSApp.terminate(nil)
        }
        controller.onCancel = { [weak self] sender in
            self?.dismissPanel(sender: sender, restoreFocus: true)
        }
        controller.onFocusLost = { [weak self] sender in
            guard let self else { return }
            // 点击菜单栏图标时按钮处于高亮状态，交给按钮动作 toggleHistory 统一开关，
            // 避免先因失焦收起、随后动作又把列表重新打开。
            guard !(self.statusItem?.button?.isHighlighted ?? false) else { return }
            self.dismissPanel(sender: sender, restoreFocus: false)
        }
        panelController = controller
        controller.show()
    }

    private func dismissPanel(sender: HistoryPanelController? = nil, restoreFocus: Bool) {
        guard let controller = panelController else { return }
        if let sender, controller !== sender { return }
        panelController = nil
        let target = currentPanelTarget
        currentPanelTarget = nil
        controller.close()
        if restoreFocus {
            PasteController.activate(target ?? validExternalApp())
        }
    }

    private func choose(_ item: HistoryItem) {
        guard let current = history.item(withID: item.id) else { return }
        let target = currentPanelTarget ?? validExternalApp()

        switch current.kind {
        case .text:
            guard let text = current.text else { return }
            PasteController.writeText(text)
        case .image:
            guard let url = history.imageURL(for: current), PasteController.writeImage(from: url) else {
                NSSound.beep()
                return
            }
        case .file:
            let paths = current.file?.paths ?? []
            guard PasteController.inaccessibleFilePaths(paths).isEmpty else {
                dismissPanel(restoreFocus: false)
                explainFileAccessDenied()
                return
            }
            guard PasteController.writeFiles(paths: paths) else {
                NSSound.beep()
                return
            }
        }
        monitor.markCurrent()
        dismissPanel(restoreFocus: false)
        history.touch(id: current.id)

        guard let target else {
            if !PasteController.isAccessibilityTrusted {
                explainAccessibilityIfNeeded()
            }
            return
        }

        if PasteController.isAccessibilityTrusted {
            PasteController.paste(into: target)
        } else {
            PasteController.activate(target)
            explainAccessibilityIfNeeded()
        }
    }

    private func explainFileAccessDenied() {
        let alert = NSAlert()
        alert.messageText = "无法访问文件"
        alert.informativeText = "TinyPaste 需要获得文件所在文件夹的访问权限，才能把文件引用写回剪贴板。请在“系统设置 → 隐私与安全性 → 文件与文件夹”中允许 TinyPaste 访问对应文件夹，然后重试。"
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "打开设置…")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        } else {
            restoreFocusIfNeeded()
        }
    }

    private func explainAccessibilityIfNeeded() {
        guard !settings.hasShownAccessibilityHint else { return }
        settings.hasShownAccessibilityHint = true

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "已复制到剪贴板"
            let permissionHint = PasteController.usesSystemAndAppProtectionPane
                ? "在“系统设置 → 隐私与安全性 → 系统与 App 保护覆盖”中通过“+”添加并允许 TinyPaste（控制整台 Mac 和所有 App）"
                : "在“系统设置 → 隐私与安全性 → 辅助功能”中允许 TinyPaste"
            alert.informativeText = "要按回车直接粘贴，请\(permissionHint)。未授权时，回到前台 App 后按 ⌘V 即可粘贴。"
            alert.addButton(withTitle: "仅复制")
            alert.addButton(withTitle: "打开设置…")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn {
                self.showSettings()
            } else {
                self.restoreFocusIfNeeded()
            }
        }
    }

    // MARK: - Settings window

    private func showSettings(hotKeyFailure: HotKeyFailure? = nil) {
        if let existing = settingsController {
            dismissPanel(restoreFocus: false)
            existing.bringToFront()
            if let hotKeyFailure {
                existing.showHotKeyFailure(hotKeyFailure)
            }
            return
        }
        if panelController != nil {
            dismissPanel(restoreFocus: false)
        }

        let controller = SettingsWindowController(settings: settings, history: history, hotKeys: hotKeys)
        controller.onClose = { [weak self] sender in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.settingsController === sender {
                    self.settingsController = nil
                }
                if self.panelController == nil && self.settingsController == nil {
                    self.restoreFocusIfNeeded()
                }
            }
        }
        controller.onQuit = {
            NSApp.terminate(nil)
        }
        settingsController = controller
        controller.show()
        if let hotKeyFailure {
            controller.showHotKeyFailure(hotKeyFailure)
        }
    }

    private func dismissSettings(restoreFocus: Bool) {
        guard let controller = settingsController else { return }
        settingsController = nil
        controller.close()
        if restoreFocus {
            restoreFocusIfNeeded()
        }
    }
}
