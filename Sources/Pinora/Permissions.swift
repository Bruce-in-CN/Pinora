import AppKit
import CoreGraphics

@MainActor
enum Permissions {
    static var hasScreenCaptureAccess: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Explains why the permission is needed, then triggers the system prompt / opens System Settings.
    static func showOnboarding() {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        if hasScreenCaptureAccess {
            alert.messageText = "屏幕录制权限已开启"
            alert.informativeText = "现在可以开始截图了。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }

        alert.messageText = "Pinora 需要「屏幕录制」权限"
        alert.informativeText = """
        截图需要读取屏幕内容。请在「系统设置 › 隐私与安全性 › 屏幕与系统录音」中打开 Pinora。

        授权后需要重新启动 Pinora 才会生效。macOS 可能会定期再次确认此权限，这是系统行为。
        """
        alert.addButton(withTitle: "去授权")
        alert.addButton(withTitle: "稍后")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // First call shows the system prompt and registers the app in the list;
        // later calls return false without prompting, so also open Settings.
        if !CGRequestScreenCaptureAccess() {
            openSystemSettings()
        }
    }

    /// Input Monitoring: needed to see a lone modifier double-tap system-wide (listen-only event tap).
    static var hasInputMonitoring: Bool { CGPreflightListenEventAccess() }

    /// Registers Pinora in the Input Monitoring list (system prompt) and opens that pane.
    static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        openInputMonitoringSettings()
    }

    static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Explains why double-tap needs Input Monitoring. Returns true when the user chose to grant it.
    @discardableResult
    static func showInputMonitoringOnboarding(modifierSymbol: String, fallback: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "双击 \(modifierSymbol) 需要「输入监控」权限"
        alert.informativeText = """
        要在任何应用里检测「双击 \(modifierSymbol)」，Pinora 需要在「系统设置 › 隐私与安全性 › 输入监控」中被允许。Pinora 只用它判断修饰键，不记录任何按键内容。

        授权后无需重启，通常几秒内自动生效。在此之前，截图仍可用 \(fallback)。
        """
        alert.addButton(withTitle: "去授权")
        alert.addButton(withTitle: "稍后")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        requestInputMonitoring()
        return true
    }

    static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
