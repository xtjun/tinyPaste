import AppKit
import Carbon

/// 判断本次启动是否由“登录时启动”触发。
///
/// 系统在登录项启动时发送 `kAEOpenApplication` 事件，并以 `keyAELaunchedAsLogInItem`
/// 标记（历史上放在 `keyAEPropData` 枚举值里，也可能直接作为事件参数出现）。
/// 普通双击/`open` 启动不会带这个标记，因此需要在启动时显示设置窗口。
enum LaunchOrigin {
    struct EventInfo: Equatable {
        var eventID: UInt32
        var hasLoginItemKeyword: Bool
        var propDataEnumCode: UInt32?
        var propDataHasLoginItemKeyword: Bool
    }

    static func isLoginItemLaunch(_ info: EventInfo?) -> Bool {
        guard let info, info.eventID == UInt32(kAEOpenApplication) else { return false }
        if info.hasLoginItemKeyword { return true }
        if info.propDataEnumCode == UInt32(keyAELaunchedAsLogInItem) { return true }
        if info.propDataHasLoginItemKeyword { return true }
        return false
    }

    /// 仅在 `applicationWillFinishLaunching` / `applicationDidFinishLaunching` 期间有效。
    static func currentEventInfo() -> EventInfo? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return nil }
        let propData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        return EventInfo(
            eventID: UInt32(event.eventID),
            hasLoginItemKeyword: event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil,
            propDataEnumCode: propData?.enumCodeValue,
            propDataHasLoginItemKeyword: propData?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
        )
    }
}
