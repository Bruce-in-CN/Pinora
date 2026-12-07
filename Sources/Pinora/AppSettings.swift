import AppKit
import Carbon.HIToolbox
import Combine

/// How dark the frozen screen is before a selection exists.
enum IdleDim: String, CaseIterable {
    case off, light, medium

    var alpha: CGFloat {
        switch self {
        case .off: 0
        case .light: 0.12
        case .medium: 0.22
        }
    }

    var title: String {
        switch self {
        case .off: "关"
        case .light: "轻"
        case .medium: "中"
        }
    }
}

enum ImageFormat: String, CaseIterable {
    case png, jpg

    var title: String { self == .png ? "PNG" : "JPG" }
    var fileExtension: String { rawValue }
}

/// Every user setting, in one place, backed by UserDefaults. Changes are written at once and applied
/// immediately: trigger changes call `onTriggerChange`, everything else is read at the point of use.
///
/// The trigger and save-folder keys are the ones earlier versions already used, so existing choices survive.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let defaultCombo = HotKey(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey | shiftKey))
    static let defaultInterval: TimeInterval = 0.3
    static let defaultFilenameTemplate = "Pinora {date} {time}"
    static let defaultJPEGQuality = 0.92

    enum Key {
        // Capture trigger (unchanged from earlier versions)
        static let useCombo = "trigger.useCombo"
        static let modifier = "trigger.modifier"
        static let comboKeyCode = "trigger.combo.keyCode"
        static let comboModifiers = "trigger.combo.modifiers"
        static let interval = "trigger.interval"
        // Save folder (unchanged: the save panel has always remembered it here)
        static let saveFolder = "save.lastDirectory"
        // New in the settings window
        static let showHint = "general.showHint"
        static let shutterSound = "general.shutterSound"
        static let idleDim = "general.idleDim"
        static let format = "save.format"
        static let jpegQuality = "save.jpegQuality"
        static let askLocation = "save.askLocation"
        static let filenameTemplate = "save.filenameTemplate"
    }

    /// Called after any trigger-related change so the app can re-apply the trigger immediately.
    var onTriggerChange: (() -> Void)?

    /// Latest state of the trigger machinery, pushed by the app delegate for the shortcut tab.
    @Published var triggerStatus: TriggerManager.Status?

    private let defaults: UserDefaults

    // MARK: General

    @Published var showHint: Bool { didSet { defaults.set(showHint, forKey: Key.showHint) } }
    @Published var shutterSound: Bool { didSet { defaults.set(shutterSound, forKey: Key.shutterSound) } }
    @Published var idleDim: IdleDim { didSet { defaults.set(idleDim.rawValue, forKey: Key.idleDim) } }

    // MARK: Trigger

    @Published var useCombo: Bool {
        didSet { defaults.set(useCombo, forKey: Key.useCombo); onTriggerChange?() }
    }
    @Published var modifier: DoubleTapModifier {
        didSet { defaults.set(modifier.rawValue, forKey: Key.modifier); onTriggerChange?() }
    }
    /// Kept even while double-tap is selected: it doubles as the fallback hot key without permission.
    @Published var combo: HotKey {
        didSet {
            defaults.set(Int(combo.keyCode), forKey: Key.comboKeyCode)
            defaults.set(Int(combo.modifiers), forKey: Key.comboModifiers)
            onTriggerChange?()
        }
    }
    /// Max gap between the two taps, in seconds.
    @Published var interval: TimeInterval {
        didSet { defaults.set(interval, forKey: Key.interval); onTriggerChange?() }
    }

    var trigger: CaptureTrigger { useCombo ? .combo(combo) : .doubleTap(modifier) }

    // MARK: Saving

    @Published var format: ImageFormat { didSet { defaults.set(format.rawValue, forKey: Key.format) } }
    @Published var jpegQuality: Double { didSet { defaults.set(jpegQuality, forKey: Key.jpegQuality) } }
    @Published var askLocation: Bool { didSet { defaults.set(askLocation, forKey: Key.askLocation) } }
    @Published var filenameTemplate: String { didSet { defaults.set(filenameTemplate, forKey: Key.filenameTemplate) } }
    /// Default save folder; also what the save panel opens in and updates after each save.
    @Published var saveFolderPath: String? {
        didSet {
            if let saveFolderPath { defaults.set(saveFolderPath, forKey: Key.saveFolder) } else { defaults.removeObject(forKey: Key.saveFolder) }
        }
    }

    /// One-time copy of settings from the app's previous name (bundle id app.shot.Shot).
    private static func migrateFromShot(into defaults: UserDefaults) {
        let doneKey = "migration.fromShot"
        guard !defaults.bool(forKey: doneKey) else { return }
        defer { defaults.set(true, forKey: doneKey) }
        guard let old = UserDefaults.standard.persistentDomain(forName: "app.shot.Shot") else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            if key == Key.filenameTemplate, let s = value as? String, s == "Shot {date} {time}" {
                continue // keep the new default name
            }
            defaults.set(value, forKey: key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.migrateFromShot(into: defaults)
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        showHint = bool(Key.showHint, true)
        shutterSound = bool(Key.shutterSound, false)
        idleDim = defaults.string(forKey: Key.idleDim).flatMap(IdleDim.init(rawValue:)) ?? .light

        useCombo = defaults.bool(forKey: Key.useCombo)
        modifier = defaults.string(forKey: Key.modifier).flatMap(DoubleTapModifier.init(rawValue:)) ?? .option
        combo = defaults.object(forKey: Key.comboKeyCode) == nil
            ? Self.defaultCombo
            : HotKey(keyCode: UInt32(defaults.integer(forKey: Key.comboKeyCode)),
                     modifiers: UInt32(defaults.integer(forKey: Key.comboModifiers)))
        interval = defaults.object(forKey: Key.interval) == nil ? Self.defaultInterval : defaults.double(forKey: Key.interval)

        format = defaults.string(forKey: Key.format).flatMap(ImageFormat.init(rawValue:)) ?? .png
        jpegQuality = defaults.object(forKey: Key.jpegQuality) == nil ? Self.defaultJPEGQuality : defaults.double(forKey: Key.jpegQuality)
        askLocation = bool(Key.askLocation, true)
        filenameTemplate = defaults.string(forKey: Key.filenameTemplate) ?? Self.defaultFilenameTemplate
        saveFolderPath = defaults.string(forKey: Key.saveFolder)
    }

    // MARK: Derived

    var idleDimAlpha: CGFloat { idleDim.alpha }

    /// The default folder if it still exists, else the Desktop.
    var saveFolder: URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        guard let path = saveFolderPath else { return desktop }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            ? URL(fileURLWithPath: path, isDirectory: true) : desktop
    }

    /// File name (without extension) from the template: {date} {time} {datetime} {timestamp}.
    func fileName(for date: Date = Date()) -> String {
        Self.expand(template: filenameTemplate, date: date)
    }

    static func expand(template: String, date: Date) -> String {
        func format(_ pattern: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = pattern
            return f.string(from: date)
        }
        var name = template
            .replacingOccurrences(of: "{datetime}", with: "\(format("yyyy-MM-dd")) \(format("HH.mm.ss"))")
            .replacingOccurrences(of: "{date}", with: format("yyyy-MM-dd"))
            .replacingOccurrences(of: "{time}", with: format("HH.mm.ss"))
            .replacingOccurrences(of: "{timestamp}", with: String(Int(date.timeIntervalSince1970)))
        // Path separators and colons are not allowed in file names.
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? expand(template: defaultFilenameTemplate, date: date) : name
    }
}
