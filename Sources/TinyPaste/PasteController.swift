import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum PasteController {
    /// 保持延迟数据提供器存活。它只持有文件路径，不持有图片数据。
    private static var activeProviders: [ImagePasteboardProvider] = []

    static func writeText(_ text: String) {
        activeProviders.removeAll()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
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
        _ = app.activate(from: NSRunningApplication.current, options: [])
    }

    /// 先激活目标 App，等它真正成为前台且窗口就绪后再发送 ⌘V。
    static func paste(into app: NSRunningApplication?) {
        guard let app, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              isAccessibilityTrusted else { return }
        activate(app)
        let deadline = Date().addingTimeInterval(1.0)
        postCommandVWhenFrontmost(app, deadline: deadline)
    }

    private static func postCommandVWhenFrontmost(_ app: NSRunningApplication, deadline: Date) {
        guard !app.isTerminated, isAccessibilityTrusted else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            // 前台切换是异步的，稍等目标 App 的窗口成为 key window 再发送。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard isAccessibilityTrusted else { return }
                // 若期间焦点被切走，重新等待；绝不把 ⌘V 发给错误的 App。
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                    postCommandVWhenFrontmost(app, deadline: deadline)
                    return
                }
                guard let source = CGEventSource(stateID: .hidSystemState) else { return }
                let keyCode = CGKeyCode(kVK_ANSI_V)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            return
        }
        guard Date() < deadline else {
            return
        }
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
