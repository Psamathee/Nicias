import AppKit
import Carbon
import ApplicationServices

/// A gesture is complete only after both clean releases of the same physical key.
/// A shortcut chord or an intervening key cancels the entire gesture.
struct DoubleTapGesture {
    private var pressed: UInt16?
    private var lastRelease: (code: UInt16, time: TimeInterval)?
    private var second = false

    // Physical modifier keyCode → (modifier flag, emitted key token)
    private static let keySpecs: [UInt16: (mask: CGEventFlags, key: DoubleTapKey)] = [
        58: (.maskAlternate, .optionLeft),   // kVK_Option
        61: (.maskAlternate, .optionRight),  // kVK_RightOption
        55: (.maskCommand, .command),        // kVK_Command
        54: (.maskCommand, .command),        // kVK_RightCommand
        59: (.maskControl, .control),        // kVK_Control
        62: (.maskControl, .control),        // kVK_RightControl
        56: (.maskShift, .shift),            // kVK_Shift
        60: (.maskShift, .shift)             // kVK_RightShift
    ]

    mutating func receive(type: CGEventType, code: UInt16, flags: CGEventFlags,
                          time: TimeInterval) -> DoubleTapKey? {
        guard type == .flagsChanged, let spec = Self.keySpecs[code] else {
            self = Self()
            return nil
        }
        let relevant: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        guard flags.intersection(relevant).subtracting(spec.mask).isEmpty else {
            self = Self()
            return nil
        }
        if flags.contains(spec.mask) {
            guard pressed == nil else {
                self = Self()
                return nil
            }
            pressed = code
            if let prior = lastRelease, prior.code == code {
                let interval = time - prior.time
                second = interval > 0.01 && interval <= 0.45
            }
            lastRelease = nil
            return nil
        }
        guard pressed == code else {
            self = Self()
            return nil
        }
        pressed = nil
        if second {
            self = Self()
            return spec.key
        }
        lastRelease = (code, time)
        return nil
    }
}

// MARK: - Double-tap modifier keys

@MainActor
final class DoubleTapMonitor {
    static let shared = DoubleTapMonitor()
    var onDoubleTap: ((DoubleTapKey) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var gesture = DoubleTapGesture()
    private var revision: UInt64 = 0

    var isRunning: Bool {
        guard let tap else { return false }
        return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
    }

    func start() -> Bool {
        if isRunning { return true }
        stop()
        guard AXIsProcessTrusted() else { return false }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (CGEventMask(1) << CGEventType.keyDown.rawValue)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                             eventsOfInterest: mask, callback: doubleTapCallback, userInfo: nil) else {
            return false
        }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        source = newSource
        guard isRunning else {
            stop()
            return false
        }
        return true
    }

    func resetGesture() {
        revision &+= 1
        gesture = DoubleTapGesture()
    }

    func stop() {
        resetGesture()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    fileprivate func handleTapEvent(type: CGEventType, code: UInt16, flags: CGEventFlags, time: TimeInterval) {
        guard let tap else { return }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetGesture()
            CGEvent.tapEnable(tap: tap, enable: true)
            return
        }
        guard let key = gesture.receive(type: type, code: code, flags: flags, time: time) else { return }
        let ticket = revision
        DispatchQueue.main.async { [weak self] in
            guard let self, self.revision == ticket, self.isRunning else { return }
            self.onDoubleTap?(key)
        }
    }
}

private func doubleTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    // The tap's only run loop source is installed on CFRunLoopGetMain().
    let code = type == .flagsChanged ? UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)) : 0
    let time = TimeInterval(event.timestamp) / 1_000_000_000
    let flags = event.flags
    MainActor.assumeIsolated {
        DoubleTapMonitor.shared.handleTapEvent(type: type, code: code, flags: flags, time: time)
    }
    return Unmanaged.passUnretained(event)
}
