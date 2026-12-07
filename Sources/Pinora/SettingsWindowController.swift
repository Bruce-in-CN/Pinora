import AppKit
import SwiftUI

/// "设置…": a System-Settings-style window. Toolbar tabs (NSTabViewController) hosting SwiftUI forms.
/// One instance only; `show()` brings the existing window to the front.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var keyMonitor: Any?

    init() {
        let settings = AppSettings.shared
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []

        func add<Content: View>(_ title: String, symbol: String, size: NSSize, _ content: Content) {
            let host = NSHostingController(rootView: content)
            host.title = title
            host.preferredContentSize = size
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add("通用", symbol: "gearshape", size: NSSize(width: 520, height: 350), GeneralTab(settings: settings))
        add("快捷键", symbol: "keyboard", size: NSSize(width: 520, height: 720), ShortcutsTab(settings: settings))
        add("保存", symbol: "square.and.arrow.down", size: NSSize(width: 520, height: 590), SaveTab(settings: settings))
        add("权限", symbol: "lock.shield", size: NSSize(width: 520, height: 270), PermissionsTab())
        add("关于", symbol: "info.circle", size: NSSize(width: 520, height: 300), AboutTab())

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Editing shortcuts
    // The app has no Edit menu (it is a menu bar app), so give the settings text fields ⌘C/⌘V/⌘X/⌘A/⌘Z
    // while this window is key. Scoped to this window, so the capture overlay's own keys are unaffected.

    func windowDidBecomeKey(_ notification: Notification) {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleEditingShortcut(event) ?? false }
            return handled ? nil : event
        }
    }

    private func handleEditingShortcut(_ event: NSEvent) -> Bool {
        guard event.window === window,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "w": window?.performClose(nil); return true
        default: return false
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
