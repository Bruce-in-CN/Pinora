import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - Shared pieces

private let settingsWidth: CGFloat = 520

/// Green / orange status pill used for permission rows.
private struct StatusBadge: View {
    let granted: Bool
    var grantedText = "已授权"
    var missingText = "未授权"

    var body: some View {
        Label(granted ? grantedText : missingText, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(granted ? Color.green : Color.orange)
            .accessibilityLabel(granted ? grantedText : missingText)
    }
}

/// Wraps the existing AppKit shortcut recorder.
private struct ShortcutRecorderRepresentable: NSViewRepresentable {
    @Binding var hotKey: HotKey

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.hotKey = hotKey
        view.setAccessibilityLabel("录制快捷键")
        view.onChange = { newValue in hotKey = newValue }
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        if view.hotKey != hotKey { view.hotKey = hotKey }
        view.onChange = { newValue in hotKey = newValue }
    }
}

// MARK: - Launch at login

@MainActor
final class LoginItemModel: ObservableObject {
    @Published private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    @Published var errorMessage: String?

    func refresh() { status = SMAppService.mainApp.status }

    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    var statusText: String {
        switch status {
        case .enabled: "已开启：登录 macOS 后自动启动。"
        case .requiresApproval: "需要批准：请在「系统设置 › 通用 › 登录项」里允许 Pinora。"
        case .notRegistered: "未开启。"
        case .notFound: "找不到可注册的应用。请把 Pinora 放进「应用程序」文件夹后再试。"
        @unknown default: "状态未知。"
        }
    }
}

// MARK: - 通用

struct GeneralTab: View {
    @ObservedObject var settings: AppSettings
    @StateObject private var login = LoginItemModel()

    var body: some View {
        Form {
            Section {
                Toggle("开机时启动 Pinora", isOn: Binding(get: { login.isOn }, set: { login.set($0) }))
                    .accessibilityLabel("开机时启动 Pinora")
                if login.status == .requiresApproval {
                    Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let error = login.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            } header: {
                Text("启动")
            } footer: {
                Text(login.statusText)
            }

            Section {
                Toggle("显示截图提示条", isOn: $settings.showHint)
                Toggle("截图时播放快门声", isOn: $settings.shutterSound)
                Picker("截图前画面变暗", selection: $settings.idleDim) {
                    ForEach(IdleDim.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("截图前画面变暗程度")
            } header: {
                Text("截图")
            } footer: {
                Text("提示条在进入截图时出现在屏幕顶部，几秒后自动淡出。快门声在复制或保存完成时播放。变暗只影响选区出现之前的画面。")
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 350)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }
}

// MARK: - 快捷键

struct ShortcutsTab: View {
    @ObservedObject var settings: AppSettings

    private var status: TriggerManager.Status? { settings.triggerStatus }

    private var warnings: [String] {
        var result: [String] = []
        let combo = settings.combo
        if status?.comboConflict == true {
            result.append("无法注册 \(combo.displayString)：已被其他应用占用，请换一个组合。")
        }
        if settings.useCombo || status?.usingFallback == true, let sys = SystemShortcuts.conflict(for: combo) {
            result.append("与系统快捷键冲突：\(combo.displayString) 已被「\(sys.name)」使用，系统会优先响应。请换一个组合，或在系统设置里关闭它。")
        }
        return result
    }

    private let reference: [(String, String)] = [
        ("R O A P T M N", "矩形·椭圆·箭头·画笔·文字·马赛克·序号"),
        ("⌘Z · ⇧⌘Z", "撤销 · 重做"),
        ("↩ 或 ⌘C", "复制并结束"),
        ("⌘S", "保存"),
        ("Esc", "取消（文字编辑中为提交文字）"),
        ("⇧（拖动时）", "约束为正方形 / 正圆 / 45° 线"),
        ("← → ↑ ↓", "微调选区或选中的对象 1 px（⇧ 为 10 px）"),
        ("⌫", "删除选中的对象"),
    ]

    var body: some View {
        Form {
            Section {
                Picker("触发方式", selection: $settings.useCombo) {
                    Text("双击修饰键").tag(false)
                    Text("快捷键组合").tag(true)
                }
                .pickerStyle(.radioGroup)
                .accessibilityLabel("触发方式")

                if settings.useCombo {
                    LabeledContent("快捷键") {
                        HStack {
                            ShortcutRecorderRepresentable(hotKey: $settings.combo)
                                .frame(width: 150, height: 24)
                            Button("恢复默认") { settings.combo = AppSettings.defaultCombo }
                                .disabled(settings.combo == AppSettings.defaultCombo)
                        }
                    }
                } else {
                    Picker("修饰键", selection: $settings.modifier) {
                        ForEach(DoubleTapModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    LabeledContent("两次间隔") {
                        HStack {
                            Slider(value: $settings.interval, in: 0.2...0.6, step: 0.05)
                                .frame(width: 160)
                                .accessibilityLabel("双击间隔")
                            Text("\(Int((settings.interval * 1000).rounded())) ms")
                                .monospacedDigit()
                                .frame(width: 56, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("截图触发")
            } footer: {
                Text(settings.useCombo
                     ? "点击录制框后按下新的组合键；组合键必须包含至少一个修饰键。"
                     : "单独按下并松开修饰键两次即可截图，期间按其他键不算。")
            }

            if !warnings.isEmpty {
                Section {
                    ForEach(warnings, id: \.self) { text in
                        Label(text, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }
                }
            }

            if !settings.useCombo {
                Section {
                    LabeledContent("输入监控") {
                        HStack(spacing: 10) {
                            StatusBadge(granted: status?.detectorActive == true,
                                        grantedText: "已生效", missingText: status?.tapFailed == true ? "需重启 Pinora" : "未授权")
                            if status?.detectorActive != true, status?.tapFailed != true {
                                Button("去授权") { Permissions.requestInputMonitoring() }
                            }
                        }
                    }
                } footer: {
                    if status?.detectorActive == true {
                        Text("双击修饰键已生效。")
                    } else if status?.tapFailed == true {
                        Text("系统显示已授权，但监听还没建立。请退出并重新打开 Pinora。")
                    } else {
                        Text("双击修饰键需要「输入监控」权限，授权后几秒内自动生效，无需重启。在此之前用 \((status?.activeCombo ?? settings.combo).displayString) 作为临时快捷键。")
                    }
                }
            }

            Section {
                ForEach(reference, id: \.0) { keys, meaning in
                    LabeledContent {
                        Text(meaning).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    } label: {
                        Text(keys).font(.system(.body, design: .monospaced))
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("截图中的快捷键（仅供参考）")
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 720)
    }
}

// MARK: - 保存

struct SaveTab: View {
    @ObservedObject var settings: AppSettings

    private var folderText: String {
        (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    private var preview: String {
        "\(AppSettings.expand(template: settings.filenameTemplate, date: Date())).\(settings.format.fileExtension)"
    }

    var body: some View {
        Form {
            Section {
                Picker("默认格式", selection: $settings.format) {
                    ForEach(ImageFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("默认格式")

                if settings.format == .jpg {
                    LabeledContent("JPG 质量") {
                        HStack {
                            Slider(value: $settings.jpegQuality, in: 0.5...1.0, step: 0.01)
                                .frame(width: 160)
                                .accessibilityLabel("JPG 质量")
                            Text("\(Int((settings.jpegQuality * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("格式")
            } footer: {
                Text("复制到剪贴板始终是无损 PNG；这里只影响保存的文件。")
            }

            Section {
                Toggle("保存时询问位置", isOn: $settings.askLocation)
                LabeledContent("默认文件夹") {
                    Text(folderText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 220, alignment: .trailing)
                        .help(settings.saveFolder.path)
                }
                HStack {
                    Spacer()
                    Button("选择…") { chooseFolder() }
                    Button("在访达中显示") { NSWorkspace.shared.open(settings.saveFolder) }
                }
            } header: {
                Text("位置")
            } footer: {
                Text("关闭「询问位置」后，⌘S 和保存按钮会直接写入默认文件夹；仍然会复制到剪贴板并结束截图。保存面板里选的文件夹也会成为默认文件夹。")
            }

            Section {
                LabeledContent("文件名模板") {
                    TextField("文件名模板", text: $settings.filenameTemplate)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        .accessibilityLabel("文件名模板")
                }
                LabeledContent("预览") {
                    Text(preview).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack {
                    Spacer()
                    Button("恢复默认") { settings.filenameTemplate = AppSettings.defaultFilenameTemplate }
                        .disabled(settings.filenameTemplate == AppSettings.defaultFilenameTemplate)
                }
            } header: {
                Text("文件名")
            } footer: {
                Text("可用占位符：{date} 日期（yyyy-MM-dd）、{time} 时间（HH.mm.ss）、{datetime}、{timestamp}（Unix 秒）。重名时自动加序号。")
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 590)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.directoryURL = settings.saveFolder
        if panel.runModal() == .OK, let url = panel.url { settings.saveFolderPath = url.path }
    }
}

// MARK: - 权限

struct PermissionsTab: View {
    @State private var screenRecording = Permissions.hasScreenCaptureAccess
    @State private var inputMonitoring = Permissions.hasInputMonitoring
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                permissionRow(
                    title: "屏幕录制", granted: screenRecording,
                    detail: "截图需要读取屏幕内容。授权后需要重新启动 Pinora。"
                ) {
                    if !CGRequestScreenCaptureAccess() { Permissions.openSystemSettings() }
                }
                permissionRow(
                    title: "输入监控", granted: inputMonitoring,
                    detail: "用于识别「双击修饰键」。不记录任何按键内容；不授权时可改用快捷键组合。"
                ) {
                    Permissions.requestInputMonitoring()
                }
            } footer: {
                Text("macOS 可能会定期要求你再次确认「屏幕录制」权限，这是系统行为。授权状态每秒自动刷新。")
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 270)
        .onReceive(timer) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        screenRecording = Permissions.hasScreenCaptureAccess
        inputMonitoring = Permissions.hasInputMonitoring
    }

    @ViewBuilder
    private func permissionRow(title: String, granted: Bool, detail: String, grant: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                StatusBadge(granted: granted)
                if !granted { Button("去授权", action: grant).accessibilityLabel("为 \(title) 去授权") }
            }
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - 关于

struct AboutTab: View {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    private var version: String {
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "版本 \(short)（\(build)）"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(info["CFBundleName"] as? String ?? "Pinora")
                .font(.title.weight(.semibold))
            Text(version)
                .foregroundStyle(.secondary)
            Text("轻量的 macOS 截图与标注工具：框选区域或窗口，当场标注，一键复制或保存。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(width: 340)
                .padding(.top, 6)
        }
        .frame(width: settingsWidth, height: 300)
    }
}
