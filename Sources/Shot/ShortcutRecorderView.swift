import AppKit

/// Click, then press a key combination to record it. Esc cancels. A combo needs at least one modifier.
@MainActor
final class ShortcutRecorderView: NSButton {
    var onChange: ((HotKey) -> Void)?

    var hotKey: HotKey = TriggerSettings.defaultCombo { didSet { refreshTitle() } }
    private var recording = false { didSet { refreshTitle() } }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(beginRecording)
        refreshTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }

    private func refreshTitle() {
        title = recording ? "按下快捷键…（Esc 取消）" : hotKey.displayString
    }

    @objc private func beginRecording() {
        recording = true
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        capture(event)
        return true // swallow ⌘-combos so menus do not act on them while recording
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        capture(event)
    }

    private func capture(_ event: NSEvent) {
        if event.keyCode == 53 { // Esc
            recording = false
            return
        }
        let mods = HotKey.carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        guard mods != 0 else {
            NSSound.beep() // a bare key would steal normal typing system-wide
            return
        }
        hotKey = HotKey(keyCode: UInt32(event.keyCode), modifiers: mods)
        recording = false
        onChange?(hotKey)
    }
}
