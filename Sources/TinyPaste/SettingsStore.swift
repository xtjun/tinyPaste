import Foundation

extension Notification.Name {
    static let settingsDidChange = Notification.Name("TinyPaste.settingsDidChange")
    static let historyDidChange = Notification.Name("TinyPaste.historyDidChange")
}

struct KeyModifiers: OptionSet, Codable, Equatable {
    let rawValue: UInt

    static let control = KeyModifiers(rawValue: 1 << 0)
    static let option = KeyModifiers(rawValue: 1 << 1)
    static let shift = KeyModifiers(rawValue: 1 << 2)
    static let command = KeyModifiers(rawValue: 1 << 3)

    init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(UInt.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: KeyModifiers

    static let defaultHistory = KeyCombo(keyCode: 9, modifiers: [.option])

    var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        result += Self.keyName(for: keyCode)
        return result
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 71: "⌧", 76: "⌤",
        117: "⌦", 123: "←", 124: "→", 125: "↑", 126: "↓",
        115: "↖", 116: "⇞", 119: "↘", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
        100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13",
        107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"
    ]

    static func keyName(for keyCode: UInt16) -> String {
        keyNames[keyCode] ?? "键\(keyCode)"
    }
}

struct HistoryLimits: Equatable {
    let maxItems: Int
    let maxTextBytes: Int
    let maxImageBytes: Int
    let imageBudgetBytes: Int
}

enum HotKeyValidationError: Error, Equatable {
    case empty
    case missingModifier

    var message: String {
        switch self {
        case .empty: return "打开历史快捷键不能为空，请按下新的组合键。"
        case .missingModifier: return "快捷键至少需要包含一个修饰键。"
        }
    }
}

/// 一组完整的设置值，用于设置窗口的草稿比较和一次性原子保存。
struct SettingsSnapshot: Equatable {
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
    var historyCombo: KeyCombo?
}

final class SettingsStore {
    static let maxItemsRange = 10...2000
    static let maxTextKBRange = 1...1024
    static let maxImageMBRange = 1...100
    static let imageBudgetMBRange = 50...5000
    static let thumbnailSizeRange = 32...160

    static let defaultMaxItems = 200
    static let defaultMaxTextKB = 64
    static let defaultMaxImageMB = 20
    static let defaultImageBudgetMB = 300
    static let defaultThumbnailSize = 64
    static let defaultShowThumbnails = true
    static let defaultShowMenuBarIcon = false
    static let defaultShowTextPreview = true
    static let defaultShowImagePreview = true
    static let defaultCaptureImages = true
    static let defaultCaptureFiles = true

    private enum Key {
        static let maxItems = "maxItems"
        static let maxTextKB = "maxTextKB"
        static let maxImageMB = "maxImageMB"
        static let imageBudgetMB = "imageBudgetMB"
        static let thumbnailSize = "thumbnailSize"
        static let showThumbnails = "showThumbnails"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let showTextPreview = "showTextPreview"
        static let showImagePreview = "showImagePreview"
        static let captureImages = "captureImages"
        static let captureFiles = "captureFiles"
        static let historyKeyCode = "historyKeyCode"
        static let historyModifiers = "historyModifiers"
        static let accessibilityHintShown = "accessibilityHintShown"
    }

    private let defaults: UserDefaults

    private static let legacyDefaultsSuite = "local.tinyclip"
    private static let migrationMarkerKey = "legacyDefaultsMigrated"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults === UserDefaults.standard, defaults.object(forKey: Self.migrationMarkerKey) == nil {
            defaults.set(true, forKey: Self.migrationMarkerKey)
            if let legacy = UserDefaults(suiteName: Self.legacyDefaultsSuite),
               let domain = legacy.persistentDomain(forName: Self.legacyDefaultsSuite) {
                Self.migrateLegacyDefaults(domain: domain, into: defaults)
            }
        }
    }

    /// 从旧名字 TinyClip 的配置域（local.tinyclip）复制一次设置；不覆盖新域里已有的值。
    static func migrateLegacyDefaults(domain: [String: Any], into defaults: UserDefaults) {
        let keys = [
            Key.maxItems, Key.maxTextKB, Key.maxImageMB, Key.imageBudgetMB,
            Key.thumbnailSize, Key.showThumbnails, Key.historyKeyCode, Key.historyModifiers
        ]
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = domain[key] {
                defaults.set(value, forKey: key)
            }
        }
    }

    var maxItems: Int {
        get { clampedInt(Key.maxItems, default: Self.defaultMaxItems, range: Self.maxItemsRange) }
        set { setInt(clamped(newValue, Self.maxItemsRange), forKey: Key.maxItems) }
    }

    var maxTextKB: Int {
        get { clampedInt(Key.maxTextKB, default: Self.defaultMaxTextKB, range: Self.maxTextKBRange) }
        set { setInt(clamped(newValue, Self.maxTextKBRange), forKey: Key.maxTextKB) }
    }

    var maxImageMB: Int {
        get { clampedInt(Key.maxImageMB, default: Self.defaultMaxImageMB, range: Self.maxImageMBRange) }
        set { setInt(clamped(newValue, Self.maxImageMBRange), forKey: Key.maxImageMB) }
    }

    var imageBudgetMB: Int {
        get { clampedInt(Key.imageBudgetMB, default: Self.defaultImageBudgetMB, range: Self.imageBudgetMBRange) }
        set { setInt(clamped(newValue, Self.imageBudgetMBRange), forKey: Key.imageBudgetMB) }
    }

    /// 历史列表中图片缩略图的边长（point）。
    var thumbnailSize: Int {
        get { clampedInt(Key.thumbnailSize, default: Self.defaultThumbnailSize, range: Self.thumbnailSizeRange) }
        set { setInt(clamped(newValue, Self.thumbnailSizeRange), forKey: Key.thumbnailSize) }
    }

    var showThumbnails: Bool {
        get {
            guard defaults.object(forKey: Key.showThumbnails) != nil else { return Self.defaultShowThumbnails }
            return defaults.bool(forKey: Key.showThumbnails)
        }
        set {
            guard newValue != showThumbnails else { return }
            defaults.set(newValue, forKey: Key.showThumbnails)
            notifyChange()
        }
    }

    /// 是否在菜单栏常驻图标；点击图标打开/关闭历史列表。
    var showMenuBarIcon: Bool {
        get {
            guard defaults.object(forKey: Key.showMenuBarIcon) != nil else { return Self.defaultShowMenuBarIcon }
            return defaults.bool(forKey: Key.showMenuBarIcon)
        }
        set {
            guard newValue != showMenuBarIcon else { return }
            defaults.set(newValue, forKey: Key.showMenuBarIcon)
            notifyChange()
        }
    }

    /// 是否允许通过 → 键或行内按钮打开详情侧栏；关闭后不创建侧栏内容。
    var showTextPreview: Bool {
        get {
            guard defaults.object(forKey: Key.showTextPreview) != nil else { return Self.defaultShowTextPreview }
            return defaults.bool(forKey: Key.showTextPreview)
        }
        set {
            guard newValue != showTextPreview else { return }
            defaults.set(newValue, forKey: Key.showTextPreview)
            notifyChange()
        }
    }

    /// 是否在详情侧栏中显示图片预览；关闭后只显示图片尺寸与大小，不解码原图。
    var showImagePreview: Bool {
        get {
            guard defaults.object(forKey: Key.showImagePreview) != nil else { return Self.defaultShowImagePreview }
            return defaults.bool(forKey: Key.showImagePreview)
        }
        set {
            guard newValue != showImagePreview else { return }
            defaults.set(newValue, forKey: Key.showImagePreview)
            notifyChange()
        }
    }

    /// 是否记录复制的图片（截图、浏览器或应用内复制的图片）；关闭后忽略图片复制。
    var captureImages: Bool {
        get {
            guard defaults.object(forKey: Key.captureImages) != nil else { return Self.defaultCaptureImages }
            return defaults.bool(forKey: Key.captureImages)
        }
        set {
            guard newValue != captureImages else { return }
            defaults.set(newValue, forKey: Key.captureImages)
            notifyChange()
        }
    }

    /// 是否记录访达等复制的文件（只记录路径引用，不复制文件内容）。
    var captureFiles: Bool {
        get {
            guard defaults.object(forKey: Key.captureFiles) != nil else { return Self.defaultCaptureFiles }
            return defaults.bool(forKey: Key.captureFiles)
        }
        set {
            guard newValue != captureFiles else { return }
            defaults.set(newValue, forKey: Key.captureFiles)
            notifyChange()
        }
    }

    var maxTextBytes: Int { maxTextKB * 1024 }
    var maxImageBytes: Int { maxImageMB * 1024 * 1024 }
    var imageBudgetBytes: Int { imageBudgetMB * 1024 * 1024 }

    var limits: HistoryLimits {
        HistoryLimits(maxItems: maxItems, maxTextBytes: maxTextBytes, maxImageBytes: maxImageBytes, imageBudgetBytes: imageBudgetBytes)
    }

    /// 最坏情况：全部条目都是达到上限的文本。
    var worstCaseTextBytes: Int { maxItems * maxTextBytes }

    var historyCombo: KeyCombo? {
        get { loadCombo(codeKey: Key.historyKeyCode, modifiersKey: Key.historyModifiers, default: .defaultHistory) }
        set { setCombo(newValue, codeKey: Key.historyKeyCode, modifiersKey: Key.historyModifiers) }
    }

    func updateHotkey(_ combo: KeyCombo?) {
        let changed = combo != historyCombo
        setCombo(combo, codeKey: Key.historyKeyCode, modifiersKey: Key.historyModifiers)
        if changed { notifyChange() }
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

    /// 一次性写入全部设置，先钳制到合法范围，最后只发送一次变更通知。
    func apply(_ snapshot: SettingsSnapshot) {
        let value = SettingsSnapshot(
            maxItems: clamped(snapshot.maxItems, Self.maxItemsRange),
            maxTextKB: clamped(snapshot.maxTextKB, Self.maxTextKBRange),
            maxImageMB: clamped(snapshot.maxImageMB, Self.maxImageMBRange),
            imageBudgetMB: clamped(snapshot.imageBudgetMB, Self.imageBudgetMBRange),
            thumbnailSize: clamped(snapshot.thumbnailSize, Self.thumbnailSizeRange),
            showThumbnails: snapshot.showThumbnails,
            showMenuBarIcon: snapshot.showMenuBarIcon,
            showTextPreview: snapshot.showTextPreview,
            showImagePreview: snapshot.showImagePreview,
            captureImages: snapshot.captureImages,
            captureFiles: snapshot.captureFiles,
            historyCombo: snapshot.historyCombo
        )
        guard value != self.snapshot else { return }
        defaults.set(value.maxItems, forKey: Key.maxItems)
        defaults.set(value.maxTextKB, forKey: Key.maxTextKB)
        defaults.set(value.maxImageMB, forKey: Key.maxImageMB)
        defaults.set(value.imageBudgetMB, forKey: Key.imageBudgetMB)
        defaults.set(value.thumbnailSize, forKey: Key.thumbnailSize)
        defaults.set(value.showThumbnails, forKey: Key.showThumbnails)
        defaults.set(value.showMenuBarIcon, forKey: Key.showMenuBarIcon)
        defaults.set(value.showTextPreview, forKey: Key.showTextPreview)
        defaults.set(value.showImagePreview, forKey: Key.showImagePreview)
        defaults.set(value.captureImages, forKey: Key.captureImages)
        defaults.set(value.captureFiles, forKey: Key.captureFiles)
        setCombo(value.historyCombo, codeKey: Key.historyKeyCode, modifiersKey: Key.historyModifiers)
        notifyChange()
    }

    var hasShownAccessibilityHint: Bool {
        get { defaults.bool(forKey: Key.accessibilityHintShown) }
        set { defaults.set(newValue, forKey: Key.accessibilityHintShown) }
    }

    static func validateHotkey(_ combo: KeyCombo?) -> HotKeyValidationError? {
        guard let combo else { return .empty }
        if combo.modifiers.isEmpty { return .missingModifier }
        return nil
    }

    func validateHotkey(_ combo: KeyCombo?) -> HotKeyValidationError? {
        Self.validateHotkey(combo)
    }

    // MARK: - Helpers

    private func notifyChange() {
        NotificationCenter.default.post(name: .settingsDidChange, object: self)
    }

    private func clamped(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func clampedInt(_ key: String, default defaultValue: Int, range: ClosedRange<Int>) -> Int {
        guard let number = defaults.object(forKey: key) as? NSNumber else { return defaultValue }
        return clamped(number.intValue, range)
    }

    private func setInt(_ value: Int, forKey key: String) {
        let range: ClosedRange<Int>
        switch key {
        case Key.maxItems: range = Self.maxItemsRange
        case Key.maxTextKB: range = Self.maxTextKBRange
        case Key.maxImageMB: range = Self.maxImageMBRange
        case Key.imageBudgetMB: range = Self.imageBudgetMBRange
        default: range = Self.thumbnailSizeRange
        }
        let current = clampedInt(key, default: defaultFor(key), range: range)
        guard value != current else { return }
        defaults.set(value, forKey: key)
        notifyChange()
    }

    private func defaultFor(_ key: String) -> Int {
        switch key {
        case Key.maxItems: return Self.defaultMaxItems
        case Key.maxTextKB: return Self.defaultMaxTextKB
        case Key.maxImageMB: return Self.defaultMaxImageMB
        case Key.imageBudgetMB: return Self.defaultImageBudgetMB
        default: return Self.defaultThumbnailSize
        }
    }

    private func loadCombo(codeKey: String, modifiersKey: String, default defaultCombo: KeyCombo) -> KeyCombo? {
        guard defaults.object(forKey: codeKey) != nil else { return defaultCombo }
        let code = defaults.integer(forKey: codeKey)
        guard code >= 0, code <= Int(UInt16.max) else { return nil }
        let modifiers = UInt(defaults.integer(forKey: modifiersKey))
        return KeyCombo(keyCode: UInt16(code), modifiers: KeyModifiers(rawValue: modifiers))
    }

    private func setCombo(_ combo: KeyCombo?, codeKey: String, modifiersKey: String) {
        if let combo {
            defaults.set(Int(combo.keyCode), forKey: codeKey)
            defaults.set(Int(combo.modifiers.rawValue), forKey: modifiersKey)
        } else {
            defaults.set(-1, forKey: codeKey)
            defaults.set(0, forKey: modifiersKey)
        }
    }
}
