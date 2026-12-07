import AppKit

/// Detects "press and release a modifier alone, twice in quick succession" system-wide.
/// Uses a listen-only CGEventTap, which needs the Input Monitoring permission; `start` returns false without it.
@MainActor
final class ModifierDoubleTapDetector {
    var onDoubleTap: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private var modifier: DoubleTapModifier = .option
    private var interval: TimeInterval = 0.3

    private static let relevantFlags: CGEventFlags = [.maskAlternate, .maskCommand, .maskControl, .maskShift]
    /// A "tap" is held no longer than this; a long hold is not a tap.
    private let maxHold: TimeInterval = 0.5

    private var previous: CGEventFlags = []
    private var isDown = false
    private var downIsClean = false
    private var pressTime: TimeInterval = 0
    private var secondTapCandidate = false
    private var lastRelease: TimeInterval?

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start(modifier: DoubleTapModifier, interval: TimeInterval) -> Bool {
        stop()
        self.modifier = modifier
        self.interval = interval

        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let info = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: detectorTapCallback, userInfo: info
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        reset()
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil
        tap = nil
        reset()
    }

    private func reset() {
        previous = []
        isDown = false
        downIsClean = false
        secondTapCandidate = false
        lastRelease = nil
    }

    fileprivate func handle(type: CGEventType, flags: CGEventFlags) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            reset()
        case .flagsChanged:
            handleFlags(flags.intersection(Self.relevantFlags))
        default:
            // Any key or click in between spoils the gesture.
            if isDown { downIsClean = false }
            lastRelease = nil
        }
    }

    private func handleFlags(_ now: CGEventFlags) {
        let target = modifier.cgFlag
        let time = ProcessInfo.processInfo.systemUptime
        defer { previous = now }

        if now == target, previous.isEmpty, !isDown {
            // The target modifier went down on its own.
            isDown = true
            downIsClean = true
            pressTime = time
            secondTapCandidate = lastRelease.map { time - $0 <= interval } ?? false
        } else if now.isEmpty {
            if isDown, downIsClean, time - pressTime <= maxHold {
                if secondTapCandidate {
                    lastRelease = nil
                    isDown = false
                    onDoubleTap?()
                    return
                }
                lastRelease = time
            } else {
                lastRelease = nil
            }
            isDown = false
        } else if now != target {
            // Another modifier joined (or replaced it): not a lone tap.
            if isDown { downIsClean = false }
            lastRelease = nil
        }
    }
}

private func detectorTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let flags = event.flags
        let address = UInt(bitPattern: refcon)
        // The tap's run loop source is on the main run loop, so this runs on the main thread.
        MainActor.assumeIsolated {
            guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
            Unmanaged<ModifierDoubleTapDetector>.fromOpaque(pointer).takeUnretainedValue().handle(type: type, flags: flags)
        }
    }
    return Unmanaged.passUnretained(event)
}
