import AppKit

/// Applies the chosen capture trigger: a double-tap detector, or a Carbon combo hot key.
/// While double-tap cannot run (no permission) the combo hot key is registered as a fallback,
/// and a poll picks up the grant later, so no restart is needed.
@MainActor
final class TriggerManager {
    struct Status {
        var trigger: CaptureTrigger
        /// Double-tap detector is running.
        var detectorActive = false
        /// Input Monitoring is granted (preflight).
        var permissionGranted = false
        /// Granted, but the event tap still could not be created (macOS may need a restart of the app).
        var tapFailed = false
        /// The combo hot key that is actually registered (selected combo, or the fallback).
        var activeCombo: HotKey?
        /// Registering the combo failed (already taken by another app).
        var comboConflict = false
        var usingFallback = false
    }

    var onTrigger: (() -> Void)?
    private(set) var status = Status(trigger: .doubleTap(.option))

    private var observers: [(Status) -> Void] = []
    private let hotKeys = HotKeyManager()
    private let detector = ModifierDoubleTapDetector()
    private var pollTimer: Timer?

    init() {
        detector.onDoubleTap = { [weak self] in self?.onTrigger?() }
    }

    func observe(_ handler: @escaping (Status) -> Void) { observers.append(handler) }

    func apply() {
        hotKeys.unregisterAll()
        detector.stop()
        pollTimer?.invalidate()
        pollTimer = nil

        let settings = TriggerSettings.shared
        var s = Status(trigger: settings.trigger)

        switch settings.trigger {
        case .combo(let combo):
            if register(combo) { s.activeCombo = combo } else { s.comboConflict = true }

        case .doubleTap(let modifier):
            s.permissionGranted = Permissions.hasInputMonitoring
            if s.permissionGranted {
                if detector.start(modifier: modifier, interval: settings.interval) {
                    s.detectorActive = true
                } else {
                    s.tapFailed = true
                }
            }
            if !s.detectorActive {
                // Capture must keep working: fall back to the combo hot key until double-tap can run.
                let fallback = settings.combo
                s.usingFallback = true
                if register(fallback) { s.activeCombo = fallback } else { s.comboConflict = true }
                startPolling()
            }
        }

        status = s
        observers.forEach { $0(s) }
    }

    private func register(_ combo: HotKey) -> Bool {
        hotKeys.register(combo) { [weak self] in self?.onTrigger?() }
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollTick() }
        }
    }

    private func pollTick() {
        guard case .doubleTap(let modifier) = status.trigger, !status.detectorActive else { return }
        guard Permissions.hasInputMonitoring else { return }
        if detector.start(modifier: modifier, interval: TriggerSettings.shared.interval) {
            apply() // permission arrived: switch over live
        } else if !status.permissionGranted || !status.tapFailed {
            status.permissionGranted = true
            status.tapFailed = true
            observers.forEach { $0(status) }
        }
    }
}
