import AppKit

/// "设置…": choose the capture trigger. Changes apply immediately and persist in UserDefaults.
@MainActor
final class SettingsWindowController: NSWindowController {
    private let manager: TriggerManager
    private let settings = TriggerSettings.shared

    private let doubleTapRadio = NSButton(radioButtonWithTitle: "双击修饰键", target: nil, action: nil)
    private let comboRadio = NSButton(radioButtonWithTitle: "快捷键组合", target: nil, action: nil)
    private let modifierPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let intervalSlider = NSSlider(value: 300, minValue: 200, maxValue: 600, target: nil, action: nil)
    private let intervalLabel = NSTextField(labelWithString: "")
    private let recorder = ShortcutRecorderView()
    private let resetButton = NSButton(title: "恢复默认", target: nil, action: nil)
    private let conflictLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionButton = NSButton(title: "授权…", target: nil, action: nil)
    private let noteLabel = NSTextField(wrappingLabelWithString: "")

    init(manager: TriggerManager) {
        self.manager = manager
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 10),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "Shot 设置"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
        manager.observe { [weak self] _ in self?.refresh() }
        refresh()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func show() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - UI

    private func buildUI() {
        doubleTapRadio.target = self; doubleTapRadio.action = #selector(pickDoubleTap)
        comboRadio.target = self; comboRadio.action = #selector(pickCombo)

        DoubleTapModifier.allCases.forEach { modifierPopup.addItem(withTitle: $0.title) }
        modifierPopup.target = self; modifierPopup.action = #selector(modifierChanged)

        intervalSlider.isContinuous = false
        intervalSlider.target = self; intervalSlider.action = #selector(intervalChanged)
        intervalSlider.widthAnchor.constraint(equalToConstant: 140).isActive = true

        recorder.onChange = { [weak self] hotKey in self?.settings.combo = hotKey }
        recorder.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        resetButton.target = self; resetButton.action = #selector(resetCombo)

        conflictLabel.textColor = .systemRed
        permissionButton.target = self; permissionButton.action = #selector(grantPermission)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.font = .systemFont(ofSize: 11)
        for label in [conflictLabel, permissionLabel, noteLabel] {
            label.preferredMaxLayoutWidth = 420
        }

        let doubleTapRow = row([modifierPopup, NSTextField(labelWithString: "间隔"), intervalSlider, intervalLabel])
        let comboRow = row([recorder, resetButton])
        let permissionRow = row([permissionLabel, permissionButton])

        let stack = NSStackView(views: [
            heading("触发方式"),
            doubleTapRadio, indented(doubleTapRow),
            comboRadio, indented(comboRow),
            conflictLabel,
            separator(),
            heading("输入监控权限（双击修饰键需要）"),
            permissionRow,
            noteLabel,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.setCustomSpacing(16, after: conflictLabel)

        window?.contentView = stack
        window?.setContentSize(stack.fittingSize)
    }

    private func heading(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .boldSystemFont(ofSize: 13)
        return l
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        s.alignment = .centerY
        return s
    }

    private func indented(_ view: NSView) -> NSView {
        let wrapper = NSStackView(views: [view])
        wrapper.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        return wrapper
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 440).isActive = true
        return box
    }

    // MARK: - State

    func refresh() {
        let status = manager.status
        let isCombo = settings.useCombo
        doubleTapRadio.state = isCombo ? .off : .on
        comboRadio.state = isCombo ? .on : .off

        if let i = DoubleTapModifier.allCases.firstIndex(of: settings.modifier) { modifierPopup.selectItem(at: i) }
        intervalSlider.doubleValue = settings.interval * 1000
        intervalLabel.stringValue = "\(Int(settings.interval * 1000)) ms"
        recorder.hotKey = settings.combo

        modifierPopup.isEnabled = !isCombo
        intervalSlider.isEnabled = !isCombo
        recorder.isEnabled = isCombo
        resetButton.isEnabled = isCombo && settings.combo != TriggerSettings.defaultCombo

        // Shortcut conflicts: taken by another app (registration failed) and/or by a macOS system shortcut.
        var warnings: [String] = []
        if let combo = comboInConflict(status) {
            if status.comboConflict {
                warnings.append("⚠️ 无法注册 \(combo.displayString)：已被其他应用占用，请换一个组合。")
            }
            if isCombo || status.usingFallback, let sys = SystemShortcuts.conflict(for: combo) {
                warnings.append("⚠️ 与系统快捷键冲突：\(combo.displayString) 已被「\(sys.name)」使用，系统会优先响应。请换一个组合，或在系统设置里关闭它。")
            }
        }
        conflictLabel.stringValue = warnings.joined(separator: "\n")
        conflictLabel.isHidden = warnings.isEmpty

        if status.detectorActive {
            permissionLabel.stringValue = "✅ 已授权，双击 \(settings.modifier.symbol) 生效中"
            permissionButton.isHidden = true
        } else if status.tapFailed {
            permissionLabel.stringValue = "⚠️ 系统显示已授权，但监听还没建立。请退出并重新打开 Shot。"
            permissionButton.isHidden = true
        } else {
            permissionLabel.stringValue = "❌ 未授权"
            permissionButton.isHidden = false
        }

        var note = "「输入监控」授权后会自动生效，无需重启。"
        if status.usingFallback, let combo = status.activeCombo {
            note += "当前用 \(combo.displayString) 作为临时快捷键，截图仍可用。"
        }
        noteLabel.stringValue = note

        if let content = window?.contentView {
            content.layoutSubtreeIfNeeded()
            window?.setContentSize(content.fittingSize)
        }
    }

    /// The combo whose registration failed: the selected one, or the fallback.
    private func comboInConflict(_ status: TriggerManager.Status) -> HotKey? {
        if case .combo(let c) = status.trigger { return c }
        return settings.combo
    }

    // MARK: - Actions

    @objc private func pickDoubleTap() { settings.useCombo = false }
    @objc private func pickCombo() { settings.useCombo = true }

    @objc private func modifierChanged() {
        let i = modifierPopup.indexOfSelectedItem
        guard DoubleTapModifier.allCases.indices.contains(i) else { return }
        settings.modifier = DoubleTapModifier.allCases[i]
    }

    @objc private func intervalChanged() {
        settings.interval = (intervalSlider.doubleValue / 10).rounded() * 10 / 1000
    }

    @objc private func resetCombo() { settings.combo = TriggerSettings.defaultCombo }

    @objc private func grantPermission() { Permissions.requestInputMonitoring() }
}
