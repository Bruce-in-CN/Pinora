# Pinora

轻量、原生的 macOS 截图与标注工具（macOS 14+ · Swift · AppKit · ScreenCaptureKit）。

菜单栏常驻、零 Electron/Web 依赖，支持多屏冻结截图、窗口自动识别、常用矢量标注、马赛克与 Retina 原生分辨率导出。

## 功能特性

- **菜单栏常驻**：无 Dock 图标，提供原生 SwiftUI 设置窗口（`⌘,`）
- **灵活触发**：默认**双击 `⌥`**（可改双击 `⌘` / `⌃` / `⇧` 或自定义全局组合键，默认回退 `⌥⇧A`），并检测与 macOS 系统快捷键冲突
- **多屏冻结与窗口识别**：多屏同时冻结（支持覆盖全屏应用），悬停自动高亮窗口并支持单击选中，拖拽自由选区
- **选区微调**：8 个手柄缩放、拖动移动、方向键 1px / `⇧`+方向键 10px 微调
- **丰富标注工具**：
  - 矩形（`R`）、椭圆（`O`）、箭头（`A`，按 `⇧` 吸附 45°）、画笔（`P`）
  - 内联文字（`T`，自动换行、双击重新编辑）
  - 马赛克（`M`，支持矩形与画笔两种模式，预渲染不卡顿）
  - 序号标注（`N`，自动递增）
  - 6 种预设颜色、3 档线宽，支持选中移动、缩放、`⌘Z` / `⇧⌘Z` 撤销重做
- **原生分辨率导出**：在裁剪后的 Retina 原生像素上合成标注，支持 `Enter` / `⌘C` / 双击选区复制、`⌘S` 保存（PNG / JPG，可配置默认目录与文件名模板）

## 安装与运行

### 方式一：下载预编译版本（Releases）

1. 前往 [Releases](https://github.com/Bruce-in-CN/Pinora/releases) 下载 `Pinora-macOS.dmg`（或 `Pinora-macOS.zip`），打开后将 `Pinora.app` 拖入 `Applications`。
2. 由于本应用未经过 Apple Developer 公证（Notarization），首次打开如遇到“无法验证开发者”或“已损坏”提示，请在终端执行以下命令移除隔离属性后再打开：

```sh
xattr -cr /Applications/Pinora.app
```

### 方式二：从源码构建

需要 macOS 14+ 与 Swift 6.0+（Xcode 16+ 或对应 Command Line Tools）：

```sh
git clone https://github.com/Bruce-in-CN/Pinora.git
cd Pinora
./scripts/build-app.sh      # 构建产物位于 build/Pinora.app
open build/Pinora.app
```

> **开发签名提示**：macOS 会按代码签名记住「屏幕录制」权限。若本地登录钥匙串中存在名为 `Pinora Dev Signing` 的自签名证书，构建脚本会自动使用它签名，从而在重新构建后保留授权；否则将回退到 ad-hoc 签名（每次重编后需重新授权）。也可用 `SIGN_IDENTITY="证书名" ./scripts/build-app.sh` 指定证书。

## 权限说明

首次运行时，Pinora 会引导开启以下系统权限：

1. **屏幕录制**（必需）：用于截取屏幕与窗口画面，授权后需重启 Pinora 生效。
2. **输入监控**（可选）：仅用于监听「双击修饰键」触发；未授权时自动回退到组合键（默认 `⌥⇧A`），授权后几秒内自动生效，无需重启。

## 快捷键一览

| 操作 | 快捷键 |
|---|---|
| 触发截图 | 双击 `⌥`（可在设置中修改，回退 `⌥⇧A`） |
| 矩形 / 椭圆 / 箭头 / 画笔 | `R` / `O` / `A` / `P` |
| 文字 / 马赛克 / 序号 | `T` / `M` / `N` |
| 撤销 / 重做 | `⌘Z` / `⇧⌘Z` |
| 复制并完成 | `Enter` / `⌘C` / 双击选区 |
| 保存并复制 | `⌘S` |
| 取消 / 清除选区 | `Esc` / 右键 |

## 代码结构

| 文件 | 职责 |
|---|---|
| `AppDelegate.swift` | 菜单栏、热键注册、入口 |
| `HotKeyManager.swift` | Carbon 全局热键 |
| `Permissions.swift` | 屏幕录制 / 输入监控权限检测与引导 |
| `ScreenCapturer.swift` | `SCScreenshotManager` 逐屏截图 |
| `CaptureCoordinator.swift` | 一次截图会话的生命周期 |
| `OverlayWindow.swift` / `OverlayView.swift` | 冻结浮层、状态机、选区与标注交互 |
| `CaptureTrigger.swift` | 触发方式模型、快捷键显示名 |
| `ModifierDoubleTapDetector.swift` | 双击修饰键检测（listen-only `CGEventTap`） |
| `TriggerManager.swift` | 应用触发方式、权限缺失时回退组合键、轮询授权 |
| `AppSettings.swift` | 全部设置的单一模型（`UserDefaults`） |
| `SettingsWindowController.swift` / `SettingsView.swift` | 设置窗口（`NSTabViewController` + SwiftUI） |
| `ShortcutRecorderView.swift` | 快捷键录制控件 |
| `Annotation.swift` | 标注矢量模型、撤销/重做 `AnnotationStore` |
| `AnnotationRenderer.swift` | 标注绘制、马赛克预渲染、原生像素导出合成 |
| `ToolbarView.swift` / `TooltipView.swift` | 浮动工具栏与悬停提示 |
| `SystemShortcuts.swift` | 查询 macOS 系统快捷键冲突 |
| `WindowList.swift` | 截图时的窗口列表与坐标换算 |
| `AnnotationTextView.swift` | 文字标注的内联编辑器 |
| `ImageOutput.swift` | 复制 / 保存 |

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
