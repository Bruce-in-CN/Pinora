# Pinora

轻量 macOS 截图工具（macOS 14+，Swift + AppKit + ScreenCaptureKit）。

## 构建与运行

```sh
./scripts/build-app.sh      # 产物：build/Pinora.app
open build/Pinora.app
```

首次运行会引导开启「屏幕录制」权限（授权后需重启 Pinora）和「输入监控」权限（双击修饰键用，授权后无需重启）。

> 签名：系统按代码签名记住授权。登录钥匙串里有自签名证书「Pinora Dev Signing」时，构建脚本会自动用它签名，重新构建后授权仍然保留；没有该证书则退回 ad-hoc 签名，每次构建都要重新授权。
> 也可用 `SIGN_IDENTITY="证书名"` 指定其他证书。

## 当前功能（M0 + M1）

- 菜单栏常驻，无 Dock 图标
- 默认触发：**双击 `⌥`**（单独按下并松开，两次间隔 ≤ 300 ms，左右 Option 均可）；可在菜单栏「设置…」（`⌘,`）改成双击 `⌘` / `⌃` / `⇧`，或录制一个普通快捷键组合（默认 `⌥⇧A`，Carbon 热键）；设置立即生效、保存在 UserDefaults
- 双击修饰键需要「输入监控」权限；未授权时自动退回组合键，授权后几秒内自动切换，无需重启；设置窗口显示权限状态、组合键被其他应用占用，以及与 macOS 系统快捷键（含 ⇧⌘3/4/5、Spotlight 等，读取 `com.apple.symbolichotkeys.plist`）的冲突
- 多屏同时冻结画面，每块屏幕一个浮层，盖得住全屏应用
- 拖拽选区，显示像素尺寸
- `Enter` / `⌘C` / 双击选区：复制；`⌘S`：保存并复制；`Esc`：取消；右键：清除选区或取消
- 设置窗口（菜单栏「设置…」/ `⌘,`，SwiftUI + 工具栏标签页）：通用（开机启动、提示条、快门声、变暗程度）/ 快捷键（触发方式、冲突提示、截图内快捷键一览）/ 保存（PNG·JPG 与质量、是否询问位置、默认文件夹、文件名模板）/ 权限（实时状态与跳转）/ 关于；所有设置写入 UserDefaults 并立即生效
- 进入截图后整屏轻微变暗（默认 0.12，可在设置里关 / 轻 / 中），顶部居中显示提示条「拖拽选择区域 · 单击选择窗口 · Esc 取消」（几秒后或开始选择时淡出），保留十字准星
- 窗口识别：鼠标悬停高亮所在窗口（蓝框 + 外部变暗），单击选中该窗口矩形（裁剪冻结画面，不含阴影），拖拽仍是自由选区；不在任何窗口上时高亮整个屏幕，单击选中全屏；窗口列表在截图开始时一次性取得（`CGWindowListCopyWindowInfo`，前到后），悬停只做内存命中测试
- 保存：点保存按钮或 `⌘S` 弹出保存面板（默认文件名 `Pinora yyyy-MM-dd HH.mm.ss.png`，可存 png / jpg，从上次使用的文件夹开始，默认桌面）；保存后同时复制并结束，取消则回到标注状态
- 每次截图开始时没有激活任何工具（工具栏仅用淡轮廓提示上次用的工具），所以双击选区内任意位置都是复制；例外：双击已有文字 = 重新编辑，文字工具下双击空白 = 新建文字
- 按住 `⇧`：箭头吸附 45°，矩形/椭圆/矩形马赛克变正方形/正圆，拖选区变正方形
- 马赛克有「矩形」和「画笔」两种模式（工具栏第二行切换，画笔粗细随 3 档线宽）
- 选中矩形 / 椭圆 / 矩形马赛克会出现 8 个缩放手柄，选中箭头会出现两个端点手柄，缩放可撤销
- 工具栏悬停提示（中文名 + 快捷键，如「矩形 (R)」）
- 文字在选区右边缘自动换行（超出底部会被裁掉），重新编辑保持同样的换行
- 状态机：选择中 → 标注中 → 文字编辑中；松开鼠标得到有效选区后进入标注
- 选区可用 8 个手柄缩放、拖动移动，方向键微调 1px（`⇧` 10px）
- 标注相对选区左上角存储，移动选区时跟着走，缩放选区时保持左上角锚定（不缩放）
- 选区下方浮动工具栏（空间不足时翻到上方或内侧，始终不出屏）：矩形 `R`、椭圆 `O`、箭头 `A`、画笔 `P`、文字 `T`、马赛克 `M`、序号 `N`（自动递增）；撤销 / 重做 / 取消 / 保存 / 复制
- 6 种预设颜色、3 档线宽；工具、颜色、线宽在本次运行内记住
- 标注是矢量对象：单击选中、拖动移动、`Backspace` 删除、双击文字重新编辑；`⌘Z` / `⇧⌘Z` 撤销重做；选中对象时点颜色 / 线宽会改它
- 文字：点击即在原处内联编辑；`Esc` 或点击外部提交文字（不会取消截图）；`⌘Return` 也可提交
- 马赛克：先预渲染一份像素化截图，再按用户框选的区域作为蒙版显示，拖动不卡
- 导出（复制 / 保存）：在裁剪后的原生像素（Retina 全分辨率）上合成标注，不含手柄和工具栏

## 代码结构

| 文件 | 职责 |
|---|---|
| `AppDelegate.swift` | 菜单栏、热键注册、入口 |
| `HotKeyManager.swift` | Carbon 全局热键 |
| `Permissions.swift` | 屏幕录制 / 输入监控权限检测与引导 |
| `ScreenCapturer.swift` | `SCScreenshotManager` 逐屏截图 |
| `CaptureCoordinator.swift` | 一次截图会话的生命周期 |
| `OverlayWindow.swift` / `OverlayView.swift` | 冻结浮层（截图作为 layer 内容，1:1 映射）、状态机、选区与标注交互 |
| `CaptureTrigger.swift` | 触发方式模型、快捷键显示名 |
| `ModifierDoubleTapDetector.swift` | 双击修饰键检测（listen-only CGEventTap） |
| `TriggerManager.swift` | 应用触发方式、权限缺失时回退组合键、轮询授权 |
| `AppSettings.swift` | 全部设置的单一模型（UserDefaults，所有键与迁移说明见文件内） |
| `SettingsWindowController.swift` / `SettingsView.swift` | 设置窗口（NSTabViewController 工具栏标签 + SwiftUI Form） |
| `ShortcutRecorderView.swift` | 快捷键录制控件（SwiftUI 中以 NSViewRepresentable 包装） |
| `Annotation.swift` | 标注矢量模型、撤销/重做 `AnnotationStore`、预设与会话记忆 |
| `AnnotationRenderer.swift` | 标注绘制、马赛克预渲染、原生像素导出合成 |
| `ToolbarView.swift` / `TooltipView.swift` | 手绘的浮动工具栏（工具 / 撤销 / 颜色 / 线宽 / 马赛克模式）与悬停提示 |
| `SystemShortcuts.swift` | 查询 macOS 系统快捷键冲突 |
| `WindowList.swift` | 截图时的窗口列表与全局坐标 → 各屏视图坐标换算 |
| `AnnotationTextView.swift` | 文字标注的内联编辑器 |
| `ImageOutput.swift` | 复制 / 保存 |
