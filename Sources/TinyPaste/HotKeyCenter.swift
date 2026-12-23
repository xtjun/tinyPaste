import Foundation
import Carbon

enum HotKeyKind: UInt32 {
    case history = 1
}

struct HotKeyFailure: Equatable {
    let kind: HotKeyKind
    let status: OSStatus

    var message: String {
        "“打开历史”的快捷键无法注册，可能已被其他应用占用。"
    }
}

private let tinyPasteHotKeySignature: OSType = 0x54505354 // "TPST"

private func tinyPasteHotKeyHandler(_ callRef: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID(signature: 0, id: 0)
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    DispatchQueue.main.async {
        HotKeyCenter.shared?.fire(id: hotKeyID.id)
    }
    return noErr
}

final class HotKeyCenter {
    static weak var shared: HotKeyCenter?

    var onHistory: (() -> Void)?

    private var handlerRef: EventHandlerRef?
    private var registeredRef: EventHotKeyRef?
    private var activeHistory: KeyCombo?
    private(set) var isSuspended = false

    init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), tinyPasteHotKeyHandler, 1, &eventType, nil, &handlerRef)
        HotKeyCenter.shared = self
    }

    deinit {
        unregisterAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        if HotKeyCenter.shared === self { HotKeyCenter.shared = nil }
    }

    func fire(id: UInt32) {
        guard id == HotKeyKind.history.rawValue else { return }
        onHistory?()
    }

    /// 启动时注册当前配置的快捷键。
    @discardableResult
    func start(history: KeyCombo?) -> HotKeyFailure? {
        activeHistory = history
        isSuspended = false
        unregisterAll()
        return register(history: history)
    }

    /// 快捷键录制期间注销全局热键，让组合键能到达设置窗口；已应用的配置保留，结束后恢复。
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        unregisterAll()
    }

    /// 录制结束后恢复最近一次已应用（而非草稿）的快捷键。
    @discardableResult
    func resumeActive() -> HotKeyFailure? {
        guard isSuspended else { return nil }
        isSuspended = false
        unregisterAll()
        return register(history: activeHistory)
    }

    /// 保存时应用新的快捷键：先注销旧的，注册失败则回滚注册旧组合。
    @discardableResult
    func apply(history: KeyCombo?) -> HotKeyFailure? {
        unregisterAll()
        if isSuspended {
            // 仍处于录制暂停状态：只更新已应用配置，等录制结束后恢复注册。
            activeHistory = history
            return nil
        }
        if let failure = register(history: history) {
            unregisterAll()
            _ = register(history: activeHistory)
            return failure
        }
        activeHistory = history
        return nil
    }

    /// 在暂停状态下试探新组合是否能被系统接受，结束后恢复原有状态（不改变已应用配置）。
    func probe(history: KeyCombo?) -> HotKeyFailure? {
        let wasSuspended = isSuspended
        unregisterAll()
        let failure = register(history: history)
        unregisterAll()
        if wasSuspended {
            isSuspended = true
        } else {
            isSuspended = false
            _ = register(history: activeHistory)
        }
        return failure
    }

    func teardown() {
        unregisterAll()
        activeHistory = nil
        isSuspended = false
    }

    private func register(history: KeyCombo?) -> HotKeyFailure? {
        guard let history else { return nil }
        return register(combo: history, kind: .history)
    }

    private func register(combo: KeyCombo, kind: HotKeyKind) -> HotKeyFailure? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: tinyPasteHotKeySignature, id: kind.rawValue)
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            carbonModifiers(combo.modifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            return HotKeyFailure(kind: kind, status: status == noErr ? OSStatus(-1) : status)
        }
        registeredRef = ref
        return nil
    }

    private func unregisterAll() {
        if let registeredRef {
            UnregisterEventHotKey(registeredRef)
            self.registeredRef = nil
        }
    }

    private func carbonModifiers(_ modifiers: KeyModifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        return result
    }
}
