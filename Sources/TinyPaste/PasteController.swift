import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin

enum PasteController {
    /// 保持延迟数据提供器存活。它只持有文件路径，不持有图片数据。
    private static var activeProviders: [ImagePasteboardProvider] = []

    /// 粘贴用文本：去掉开头和末尾的换行，保留内容内部的换行与空格/缩进。
    static func textForPaste(_ text: String) -> String {
        text.trimmingCharacters(in: .newlines)
    }

    static func writeText(_ text: String) {
        activeProviders.removeAll()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(textForPaste(text), forType: .string)
    }

    @discardableResult
    static func writeImage(from url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let provider = ImagePasteboardProvider(url: url)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.png, .tiff])
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { return false }
        activeProviders = [provider]
        return true
    }

    /// 把记录的文件路径重新写回剪贴板（只写引用，不读取或复制文件内容）。
    /// 参考访达/Maccy 的写法：先把文件图标和文件名用 setData 写成普通剪贴板类型，
    /// 再用 writeObjects 追加文件 URL 条目；这样访达会按“粘贴项目”处理，IDEA/终端也能读取文件名。
    @discardableResult
    static func writeFiles(paths: [String], to pasteboard: NSPasteboard = .general) -> Bool {
        let urls = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return false }
        if pasteboard === NSPasteboard.general { activeProviders.removeAll() }

        let utf16Type = NSPasteboard.PasteboardType("public.utf16-external-plain-text")
        let icnsType = NSPasteboard.PasteboardType("com.apple.icns")
        pasteboard.clearContents()
        for (index, url) in urls.enumerated() {
            let name = url.lastPathComponent
            if let nameData = name.data(using: .utf16LittleEndian) {
                pasteboard.setData(Data([0xFF, 0xFE]) + nameData, forType: utf16Type)
            }
            pasteboard.setString(name, forType: .string)
            if index == 0, let icon = fileIconData(for: url) {
                pasteboard.setData(icon, forType: icnsType)
            }
        }

        let fileURLItems: [NSPasteboardItem] = urls.map { url in
            let item = NSPasteboardItem()
            // 直接取 CFURL 字符串，保留访达使用的 file:///.file/id=... 文件引用 URL。
            let fileReference: String?
            if let cfURL = CFURLCreateFileReferenceURL(nil, url as CFURL, nil)?.takeRetainedValue() {
                fileReference = CFURLGetString(cfURL) as String?
            } else {
                fileReference = nil
            }
            if let data = (fileReference ?? url.absoluteString).data(using: .utf8) {
                item.setData(data, forType: .fileURL)
            }
            return item
        }
        return pasteboard.writeObjects(fileURLItems)
    }

    /// 返回当前无法读取的文件路径。系统剪贴板服务会静默丢弃未获授权文件（如“文稿”“桌面”“下载”
    /// 等受保护文件夹中的文件）的 file-url，导致访达把剪贴板当成纯文本、粘成 .textClipping。
    /// 这里先以只读方式打开一次，让系统弹出“文件与文件夹”授权并在已授权时立刻放行。
    static func inaccessibleFilePaths(_ paths: [String]) -> [String] {
        paths.filter { path in
            guard FileManager.default.fileExists(atPath: path) else { return false }
            let descriptor = open(path, O_RDONLY)
            if descriptor >= 0 {
                close(descriptor)
                return false
            }
            return true
        }
    }

    /// 用系统文件图标生成一个最小可用的 ICNS（256×256 PNG 块）。
    private static func fileIconData(for url: URL) -> Data? {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        let side = 256
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }

        var data = Data("icns".utf8)
        var totalLength = UInt32(8 + 8 + png.count).bigEndian
        data.append(withUnsafeBytes(of: &totalLength) { Data($0) })
        data.append(Data("ic08".utf8))
        var chunkLength = UInt32(8 + png.count).bigEndian
        data.append(withUnsafeBytes(of: &chunkLength) { Data($0) })
        data.append(png)
        return data
    }

    /// macOS 27.3 起“辅助功能”权限改为“系统与 App 保护覆盖”面板，并支持按目标 App 授权。
    static var usesSystemAndAppProtectionPane: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    static var isAccessibilityTrusted: Bool {
        isTrustedForAllApplications && CGPreflightPostEventAccess()
    }

    /// 模拟按键需要全局控制权限，不能只授权单个目标 App。
    private static var isTrustedForAllApplications: Bool {
        if #available(macOS 27.3, *) {
            let options = [
                kAXTrustedCheckOptionTargetBundleIdentifier as String: kAXTrustedCheckTargetAllApplications as String
            ] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// 触发系统授权请求，让 TinyPaste 出现在授权面板的“最近请求”里；
    /// 同时在尚未允许模拟按键时请求发送事件权限。
    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        var options: [String: Any] = [key: true]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = kAXTrustedCheckTargetAllApplications as String
        }
        let axTrusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if !CGPreflightPostEventAccess() {
            _ = CGRequestPostEventAccess()
        }
        return axTrusted && CGPreflightPostEventAccess()
    }

    /// 直接打开授权设置页：macOS 27.3+ 是“系统与 App 保护覆盖”，旧系统是“辅助功能”。
    /// 系统提示只在首次出现或可能被忽略，直接打开设置页才是可靠的授权入口。
    @discardableResult
    static func openAccessibilitySettings() -> Bool {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) {
                return true
            }
        }
        return false
    }

    static func activate(_ app: NSRunningApplication?) {
        guard let app, !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        NSApp.yieldActivation(to: app)
        let options: NSApplication.ActivationOptions = app.bundleIdentifier == "com.apple.finder" ? [.activateAllWindows] : []
        _ = app.activate(from: NSRunningApplication.current, options: options)
    }

    /// 先等触发选择的回车键松开，再激活目标 App，等它真正成为前台且窗口就绪后发送 ⌘V。
    static func paste(into app: NSRunningApplication?) {
        guard let app, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              isAccessibilityTrusted else { return }
        let keyReleaseDeadline = Date().addingTimeInterval(1.0)
        activateAfterTriggerKeyRelease(app, deadline: keyReleaseDeadline)
    }

    /// 用回车键选择历史条目时，面板会在按键尚未松开前关闭。如果立刻激活目标 App，
    /// 回车 keyUp 会落到目标 App，终端可能把它当成一次回车，导致已输入的命令被提前执行
    /// 或粘贴完成后又被自动执行。这里等回车键完全松开后再激活目标 App。
    private static func activateAfterTriggerKeyRelease(_ app: NSRunningApplication, deadline: Date) {
        guard !app.isTerminated, isAccessibilityTrusted else { return }
        let returnKey = CGKeyCode(kVK_Return)
        let keypadEnterKey = CGKeyCode(kVK_ANSI_KeypadEnter)
        let triggerKeyDown = CGEventSource.keyState(.combinedSessionState, key: returnKey)
            || CGEventSource.keyState(.combinedSessionState, key: keypadEnterKey)
        if triggerKeyDown, Date() < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                activateAfterTriggerKeyRelease(app, deadline: deadline)
            }
            return
        }
        activate(app)
        let frontmostDeadline = Date().addingTimeInterval(1.0)
        postCommandVWhenFrontmost(app, deadline: frontmostDeadline)
    }

    /// 通过辅助功能触发访达的“粘贴项目”（⌘V）。
    /// 剪贴板刚被改写时，访达菜单可能还停留在旧的文本粘贴项（标题为“粘贴”，⌘V）；
    /// 文件剪贴板就绪时会出现“粘贴项目/精确粘贴项目”等多个 ⌘V 菜单项，此时再按 ⌘V 匹配项。
    private static func pressFinderPasteItem(for app: NSRunningApplication) -> Bool {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let deadline = Date().addingTimeInterval(1.2)
        var fallback: AXUIElement?
        repeat {
            var commandVItems: [(element: AXUIElement, title: String, enabled: Bool, modifiers: Int)] = []
            if let menuBarValue = axAttribute(appElement, kAXMenuBarAttribute as String) {
                let menuBar = menuBarValue as! AXUIElement
                for menuBarItem in axChildren(menuBar) {
                    for menu in axChildren(menuBarItem) {
                        for item in axChildren(menu) {
                            guard axString(item, kAXRoleAttribute as String) == (kAXMenuItemRole as String),
                                  axString(item, kAXMenuItemCmdCharAttribute as String)?.uppercased() == "V"
                            else { continue }
                            let title = axString(item, kAXTitleAttribute as String) ?? ""
                            let enabled = (axAttribute(item, kAXEnabledAttribute as String) as? NSNumber)?.boolValue ?? false
                            let modifiers = (axAttribute(item, kAXMenuItemCmdModifiersAttribute as String) as? NSNumber)?.intValue ?? -1
                            commandVItems.append((item, title, enabled, modifiers))
                        }
                    }
                }
            }
            let enabledItems = commandVItems.filter(\.enabled)
            if let pasteItem = enabledItems.first(where: { $0.modifiers == 0 }) {
                if enabledItems.count >= 2 {
                    return AXUIElementPerformAction(pasteItem.element, kAXPressAction as CFString) == .success
                }
                if fallback == nil { fallback = pasteItem.element }
            }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        guard let fallback else { return false }
        return AXUIElementPerformAction(fallback, kAXPressAction as CFString) == .success
    }

    private static func axAttribute(_ element: AXUIElement, _ key: String) -> AnyObject? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, key as CFString, &value)
        guard result == .success else { return nil }
        return value
    }

    private static func axTitle(_ value: AnyObject?) -> String {
        guard let value else { return "nil" }
        let element = value as! AXUIElement
        return axString(element, kAXTitleAttribute as String) ?? axString(element, kAXRoleAttribute as String) ?? "?"
    }

    private static func axString(_ element: AXUIElement, _ key: String) -> String? {
        axAttribute(element, key) as? String
    }

    private static func axChildren(_ element: AXUIElement) -> [AXUIElement] {
        (axAttribute(element, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
    }

    private static func postCommandVWhenFrontmost(_ app: NSRunningApplication, deadline: Date) {
        guard !app.isTerminated, isAccessibilityTrusted else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            // 前台切换是异步的，稍等目标 App 的窗口成为 key window 再发送。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard isAccessibilityTrusted else { return }
                // 若期间焦点被切走，重新等待；绝不把 ⌘V 发给错误的 App。
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                    postCommandVWhenFrontmost(app, deadline: deadline)
                    return
                }
                guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
                source.setLocalEventsFilterDuringSuppressionState(
                    [.permitLocalMouseEvents, .permitSystemDefinedEvents],
                    state: .eventSuppressionStateSuppressionInterval
                )
                let keyCode = CGKeyCode(kVK_ANSI_V)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
                if app.bundleIdentifier == "com.apple.finder" {
                    // 访达收到合成 ⌘V 时会把文件剪贴板当文本粘成 .textClipping；
                    // 直接触发访达菜单里的“粘贴项目”（⌘V）与真实按键一致。
                    if pressFinderPasteItem(for: app) { return }
                }
                let flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x000008)
                down.flags = flags
                up.flags = flags
                down.post(tap: .cgSessionEventTap)
                up.post(tap: .cgSessionEventTap)
            }
            return
        }
        guard Date() < deadline else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            postCommandVWhenFrontmost(app, deadline: deadline)
        }
    }
}

final class ImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let data = try? Data(contentsOf: url) else { return }
        switch type {
        case .png:
            item.setData(data, forType: .png)
        case .tiff:
            if let tiff = ImageStore.tiffData(fromPNG: data) {
                item.setData(tiff, forType: .tiff)
            }
        default:
            break
        }
    }
}
