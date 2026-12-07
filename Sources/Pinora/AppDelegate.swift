import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var captureItem: NSMenuItem?
    private let triggers = TriggerManager()
    private let coordinator = CaptureCoordinator()
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()

        triggers.onTrigger = { [weak self] in self?.startCapture() }
        triggers.observe { [weak self] status in
            self?.updateCaptureItem(status)
            AppSettings.shared.triggerStatus = status
        }
        AppSettings.shared.onTriggerChange = { [weak self] in self?.triggers.apply() }
        triggers.apply()

        if !Permissions.hasScreenCaptureAccess {
            Permissions.showOnboarding()
        }
        // Double-tap is the default trigger, so explain the extra permission up front (once per launch).
        let status = triggers.status
        if case .doubleTap(let modifier) = status.trigger, !status.detectorActive, !status.permissionGranted {
            let fallback = status.activeCombo?.displayString ?? AppSettings.defaultCombo.displayString
            Permissions.showInputMonitoringOnboarding(modifierSymbol: modifier.symbol, fallback: fallback)
        }
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = Bundle.main.image(forResource: "MenuBarIcon") {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = "Pinora"
            item.button?.image = image
        } else {
            item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Pinora")
        }

        let menu = NSMenu()
        let capture = NSMenuItem(title: "截取区域", action: #selector(captureFromMenu), keyEquivalent: "")
        capture.target = self
        menu.addItem(capture)
        captureItem = capture
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let perm = NSMenuItem(title: "屏幕录制权限…", action: #selector(openPermissions), keyEquivalent: "")
        perm.target = self
        menu.addItem(perm)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 Pinora", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    /// Keeps the menu item's shortcut in step with whatever trigger is actually active.
    private func updateCaptureItem(_ status: TriggerManager.Status) {
        guard let item = captureItem else { return }
        item.keyEquivalent = ""
        item.keyEquivalentModifierMask = []
        item.title = "截取区域"

        if status.detectorActive, case .doubleTap(let modifier) = status.trigger {
            item.title = "截取区域（双击 \(modifier.symbol)）"
        } else if let combo = status.activeCombo {
            let name = KeyNames.name(for: combo.keyCode)
            if name.count == 1 {
                item.keyEquivalent = name.lowercased()
                item.keyEquivalentModifierMask = combo.modifierFlags
            } else {
                item.title = "截取区域（\(combo.displayString)）"
            }
        }
    }

    @objc private func captureFromMenu() {
        // Let the menu close before freezing the screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.startCapture()
        }
    }

    @objc private func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindowController() }
        settingsWindow?.show()
    }

    @objc private func openPermissions() {
        Permissions.showOnboarding()
    }

    private func startCapture() {
        guard Permissions.hasScreenCaptureAccess else {
            Permissions.showOnboarding()
            return
        }
        coordinator.begin()
    }
}
