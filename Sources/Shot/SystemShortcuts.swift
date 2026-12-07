import AppKit
import Carbon.HIToolbox

/// Looks a recorded combo up in the enabled macOS system shortcuts
/// (~/Library/Preferences/com.apple.symbolichotkeys.plist, key AppleSymbolicHotKeys).
///
/// The plist only lists shortcuts the user touched; the screenshot ones (⇧⌘3/4/5 …) are usually absent
/// while still enabled, so a table of the factory defaults fills in for ids the plist does not mention.
@MainActor
enum SystemShortcuts {
    struct Conflict {
        let id: Int
        let name: String
    }

    private struct Entry {
        let name: String
        let keyCode: Int
        let modifiers: UInt32   // Carbon modifier mask
        let enabledByDefault: Bool
    }

    private static let cmd = UInt32(cmdKey), shift = UInt32(shiftKey), option = UInt32(optionKey), control = UInt32(controlKey)

    private static let defaults: [Int: Entry] = [
        27: Entry(name: "切换到同一应用的下一个窗口", keyCode: kVK_ANSI_Grave, modifiers: cmd, enabledByDefault: true),
        28: Entry(name: "截取整个屏幕", keyCode: kVK_ANSI_3, modifiers: cmd | shift, enabledByDefault: true),
        29: Entry(name: "截取整个屏幕到剪贴板", keyCode: kVK_ANSI_3, modifiers: cmd | shift | control, enabledByDefault: true),
        30: Entry(name: "截取所选区域", keyCode: kVK_ANSI_4, modifiers: cmd | shift, enabledByDefault: true),
        31: Entry(name: "截取所选区域到剪贴板", keyCode: kVK_ANSI_4, modifiers: cmd | shift | control, enabledByDefault: true),
        32: Entry(name: "调度中心", keyCode: kVK_UpArrow, modifiers: control, enabledByDefault: true),
        33: Entry(name: "应用程序窗口", keyCode: kVK_DownArrow, modifiers: control, enabledByDefault: true),
        52: Entry(name: "打开/关闭 Dock 隐藏", keyCode: kVK_ANSI_D, modifiers: cmd | option, enabledByDefault: true),
        60: Entry(name: "选择上一个输入法", keyCode: kVK_Space, modifiers: control, enabledByDefault: true),
        61: Entry(name: "选择下一个输入法", keyCode: kVK_Space, modifiers: control | option, enabledByDefault: true),
        64: Entry(name: "Spotlight 搜索", keyCode: kVK_Space, modifiers: cmd, enabledByDefault: true),
        65: Entry(name: "Finder 搜索窗口", keyCode: kVK_Space, modifiers: cmd | option, enabledByDefault: false),
        79: Entry(name: "向左移动一个空间", keyCode: kVK_LeftArrow, modifiers: control, enabledByDefault: true),
        81: Entry(name: "向右移动一个空间", keyCode: kVK_RightArrow, modifiers: control, enabledByDefault: true),
        184: Entry(name: "截屏和录屏选项", keyCode: kVK_ANSI_5, modifiers: cmd | shift, enabledByDefault: true),
    ]

    /// The conflicting enabled system shortcut, if any, read from the user's current settings.
    static func conflict(for hotKey: HotKey) -> Conflict? {
        let path = NSHomeDirectory() + "/Library/Preferences/com.apple.symbolichotkeys.plist"
        let root = NSDictionary(contentsOfFile: path)
        return conflict(for: hotKey, in: root?["AppleSymbolicHotKeys"] as? [String: Any] ?? [:])
    }

    /// Testable core: `table` is the AppleSymbolicHotKeys dictionary.
    static func conflict(for hotKey: HotKey, in table: [String: Any]) -> Conflict? {
        var ids = Set(defaults.keys)
        table.keys.compactMap { Int($0) }.forEach { ids.insert($0) }

        for id in ids.sorted() {
            let entry = table[String(id)] as? [String: Any]
            let known = defaults[id]
            let enabled = (entry?["enabled"] as? NSNumber)?.boolValue ?? known?.enabledByDefault ?? false
            guard enabled else { continue }

            var keyCode = known?.keyCode
            var modifiers = known?.modifiers
            if let value = entry?["value"] as? [String: Any], let p = value["parameters"] as? [NSNumber], p.count >= 3 {
                keyCode = p[1].intValue
                let flags = NSEvent.ModifierFlags(rawValue: p[2].uintValue).intersection(.deviceIndependentFlagsMask)
                modifiers = HotKey.carbonModifiers(from: flags)
            }
            guard let keyCode, let modifiers, keyCode != 65535 else { continue }
            if UInt32(keyCode) == hotKey.keyCode, modifiers == hotKey.modifiers {
                return Conflict(id: id, name: known?.name ?? "系统快捷键 #\(id)")
            }
        }
        return nil
    }
}
