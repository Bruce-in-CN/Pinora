import AppKit
import Carbon.HIToolbox

enum DoubleTapModifier: String, CaseIterable {
    case option, command, control, shift

    var symbol: String {
        switch self {
        case .option: "⌥"
        case .command: "⌘"
        case .control: "⌃"
        case .shift: "⇧"
        }
    }

    var title: String {
        switch self {
        case .option: "⌥ Option"
        case .command: "⌘ Command"
        case .control: "⌃ Control"
        case .shift: "⇧ Shift"
        }
    }

    var cgFlag: CGEventFlags {
        switch self {
        case .option: .maskAlternate
        case .command: .maskCommand
        case .control: .maskControl
        case .shift: .maskShift
        }
    }
}

enum CaptureTrigger: Equatable {
    case doubleTap(DoubleTapModifier)
    case combo(HotKey)
}

/// The user's choice of capture trigger, persisted in UserDefaults.
/// The key combo is kept even while double-tap is selected: it doubles as the fallback hot key
/// whenever the double-tap detector cannot run (no permission).
@MainActor
final class TriggerSettings {
    static let shared = TriggerSettings()

    static let defaultCombo = HotKey(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey | shiftKey))
    static let defaultInterval: TimeInterval = 0.3

    /// Called after any change, so the app can re-apply the trigger immediately.
    var onChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private enum Key {
        static let useCombo = "trigger.useCombo"
        static let modifier = "trigger.modifier"
        static let comboKeyCode = "trigger.combo.keyCode"
        static let comboModifiers = "trigger.combo.modifiers"
        static let interval = "trigger.interval"
    }

    var useCombo: Bool {
        get { defaults.bool(forKey: Key.useCombo) }
        set { defaults.set(newValue, forKey: Key.useCombo); onChange?() }
    }

    var modifier: DoubleTapModifier {
        get { defaults.string(forKey: Key.modifier).flatMap(DoubleTapModifier.init(rawValue:)) ?? .option }
        set { defaults.set(newValue.rawValue, forKey: Key.modifier); onChange?() }
    }

    var combo: HotKey {
        get {
            guard defaults.object(forKey: Key.comboKeyCode) != nil else { return Self.defaultCombo }
            return HotKey(
                keyCode: UInt32(defaults.integer(forKey: Key.comboKeyCode)),
                modifiers: UInt32(defaults.integer(forKey: Key.comboModifiers))
            )
        }
        set {
            defaults.set(Int(newValue.keyCode), forKey: Key.comboKeyCode)
            defaults.set(Int(newValue.modifiers), forKey: Key.comboModifiers)
            onChange?()
        }
    }

    /// Max gap between the two taps.
    var interval: TimeInterval {
        get { defaults.object(forKey: Key.interval) == nil ? Self.defaultInterval : defaults.double(forKey: Key.interval) }
        set { defaults.set(newValue, forKey: Key.interval); onChange?() }
    }

    var trigger: CaptureTrigger { useCombo ? .combo(combo) : .doubleTap(modifier) }
}

// MARK: - Display helpers

@MainActor
extension HotKey {
    /// e.g. "⌥⇧A"
    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }

    /// The same modifiers as AppKit flags (for menu key equivalents).
    var modifierFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }
}

@MainActor
enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// Printable name of a key code on the current keyboard layout.
    static func name(for keyCode: UInt32) -> String {
        if let s = special[Int(keyCode)] { return s }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "Key \(keyCode)"
        }
        let data = unsafeBitCast(raw, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(data) else { return "Key \(keyCode)" }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
            layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars
        )
        guard status == noErr, length > 0 else { return "Key \(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}
