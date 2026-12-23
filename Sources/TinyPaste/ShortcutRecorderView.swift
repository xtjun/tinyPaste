import AppKit

extension KeyModifiers {
    init(modifierFlags: NSEvent.ModifierFlags) {
        var raw: UInt = 0
        if modifierFlags.contains(.control) { raw |= KeyModifiers.control.rawValue }
        if modifierFlags.contains(.option) { raw |= KeyModifiers.option.rawValue }
        if modifierFlags.contains(.shift) { raw |= KeyModifiers.shift.rawValue }
        if modifierFlags.contains(.command) { raw |= KeyModifiers.command.rawValue }
        self.init(rawValue: raw)
    }
}

final class ShortcutRecorderView: NSView {
    var combo: KeyCombo? {
        didSet { needsDisplay = true }
    }

    private(set) var isRecording = false

    /// 开始/结束录制。开始时控制器注销全局热键，结束时恢复。
    var onRecordingChanged: ((Bool) -> Void)?
    /// 尝试提交新组合（nil 表示清除）。返回 true 表示已接受并结束录制。
    var onCommit: ((KeyCombo?) -> Bool)?

    private var attemptedDisplay: String?
    private var startsOnNextFocus = false
    private let placeholderText = "点击录制"
    private let recordingText = "按下快捷键…"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 170).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        // 只有鼠标点击（或已聚焦后的点击）才开始录制；窗口自动选为初始焦点时不录制。
        if startsOnNextFocus {
            beginRecording()
        }
        return true
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        stopRecording()
        return result
    }

    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder === self {
            if !isRecording { beginRecording() }
        } else {
            startsOnNextFocus = true
            window?.makeFirstResponder(self)
            startsOnNextFocus = false
        }
    }

    func cancelRecording() {
        guard isRecording else { return }
        stopRecording()
    }

    private func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        attemptedDisplay = nil
        needsDisplay = true
        onRecordingChanged?(true)
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        attemptedDisplay = nil
        needsDisplay = true
        onRecordingChanged?(false)
    }

    private func finishInteraction() {
        stopRecording()
        window?.makeFirstResponder(nil)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 53 { // Esc：取消，不改动原组合
            finishInteraction()
            return
        }

        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let modifiers = KeyModifiers(modifierFlags: flags)

        if modifiers.isEmpty {
            if event.keyCode == 51 || event.keyCode == 117 { // Delete：清除
                if onCommit?(nil) == true {
                    combo = nil
                    finishInteraction()
                }
                return
            }
            NSSound.beep()
            return
        }

        let newCombo = KeyCombo(keyCode: event.keyCode, modifiers: modifiers)
        if onCommit?(newCombo) == true {
            combo = newCombo
            finishInteraction()
        } else {
            attemptedDisplay = newCombo.displayString
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)

        if isRecording {
            NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
        } else {
            NSColor.controlBackgroundColor.setFill()
        }
        path.fill()

        if isRecording {
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
        } else {
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
        }
        path.stroke()

        let text: String
        let color: NSColor
        if isRecording {
            text = attemptedDisplay ?? recordingText
            color = attemptedDisplay == nil ? .secondaryLabelColor : .labelColor
        } else if let combo {
            text = combo.displayString
            color = .labelColor
        } else {
            text = placeholderText
            color = .secondaryLabelColor
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let textRect = NSRect(x: 8, y: (bounds.height - textSize.height) / 2, width: bounds.width - 16, height: textSize.height)
        (text as NSString).draw(in: textRect, withAttributes: attributes)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
