import AppKit
import Carbon
import ApplicationServices

// MARK: - Global hotkeys (Carbon)

struct HotKeyRegistration {
    let slot: UInt32
    let combo: KeyCombo
    let label: String
}

final class HotKeyManager {
    static let shared = HotKeyManager()
    var onPress: ((UInt32) -> Void)?

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private var installed = false

    private init() {}

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ in
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if status == noErr {
                let slot = hkID.id
                DispatchQueue.main.async {
                    HotKeyManager.shared.onPress?(slot)
                }
            }
            return noErr
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, nil, &handlerRef)
        installed = (status == noErr)
    }

    @discardableResult
    func apply(_ registrations: [HotKeyRegistration]) -> [String] {
        installHandlerIfNeeded()
        unregisterAll()
        var errors: [String] = []
        for reg in registrations {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x504C474D), id: reg.slot) // 'PLGM'
            let status = RegisterEventHotKey(reg.combo.keyCode, reg.combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref {
                refs[reg.slot] = ref
            } else {
                errors.append("\(reg.label)（\(reg.combo.display)）注册失败，可能已被系统或其他应用占用")
            }
        }
        return errors
    }

    func unregisterAll() {
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
    }
}

// MARK: - Double-tap modifier keys

final class DoubleTapMonitor {
    static let shared = DoubleTapMonitor()
    var onDoubleTap: ((DoubleTapKey) -> Void)?

    private struct KeyState {
        var isDown = false
        var clean = false
        var keyPressed = false
        var suppressRelease = false
    }

    // Physical modifier keyCode → (modifier flag, emitted key token)
    private let keySpecs: [UInt16: (mask: CGEventFlags, key: DoubleTapKey)] = [
        58: (.maskAlternate, .optionLeft),   // kVK_Option
        61: (.maskAlternate, .optionRight),  // kVK_RightOption
        55: (.maskCommand, .command),        // kVK_Command
        54: (.maskCommand, .command),        // kVK_RightCommand
        59: (.maskControl, .control),        // kVK_Control
        62: (.maskControl, .control),        // kVK_RightControl
        56: (.maskShift, .shift),            // kVK_Shift
        60: (.maskShift, .shift)             // kVK_RightShift
    ]

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var states: [UInt16: KeyState] = [:]
    private var lastReleaseTimes: [UInt16: CFTimeInterval] = [:]

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (CGEventMask(1) << CGEventType.keyDown.rawValue)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                             eventsOfInterest: mask, callback: doubleTapCallback, userInfo: nil) else {
            return false
        }
        let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        source = newSource
        return true
    }

    func stop() {
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        states.removeAll()
        lastReleaseTimes.removeAll()
    }

    private func hasOtherModifier(_ flags: CGEventFlags, besides mask: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        return !flags.intersection(relevant).subtracting(mask).isEmpty
    }

    fileprivate func handleTapEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if type == .keyDown {
            // Pressing a real key between two modifier taps means it's a shortcut, not a double-tap.
            for (code, var state) in states where state.isDown && state.clean {
                state.keyPressed = true
                states[code] = state
            }
            lastReleaseTimes.removeAll()
            return
        }
        guard type == .flagsChanged else { return }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        guard let spec = keySpecs[code] else { return }
        let now = CFAbsoluteTimeGetCurrent()
        var state = states[code] ?? KeyState()
        let down = event.flags.contains(spec.mask)
        let otherMods = hasOtherModifier(event.flags, besides: spec.mask)

        if down && !state.isDown {
            state.isDown = true
            state.keyPressed = false
            state.clean = !otherMods
            state.suppressRelease = false
            if state.clean, let last = lastReleaseTimes[code], now - last > 0.01, now - last <= 0.45 {
                lastReleaseTimes[code] = 0
                state.suppressRelease = true
                let key = spec.key
                DispatchQueue.main.async { [weak self] in self?.onDoubleTap?(key) }
            } else if !state.clean {
                lastReleaseTimes[code] = 0
            }
        } else if !down && state.isDown {
            state.isDown = false
            if state.suppressRelease {
                state.suppressRelease = false
                lastReleaseTimes[code] = 0
            } else if state.clean && !state.keyPressed && !otherMods {
                lastReleaseTimes[code] = now
            } else {
                lastReleaseTimes[code] = 0
            }
        }
        states[code] = state
    }
}

private func doubleTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    DoubleTapMonitor.shared.handleTapEvent(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

// MARK: - Permissions

enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestAccessibility(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Clipboard / selection / auto paste

enum ClipboardHelper {
    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func pasteboardString() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }
}

enum SelectionReader {
    static func axSelectedText() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        guard err == .success, let focused = focused else { return nil }
        let element = focused as! AXUIElement
        var selected: CFTypeRef?
        let err2 = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected)
        guard err2 == .success, let text = selected as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }

    private static func snapshotPasteboard() -> [[(NSPasteboard.PasteboardType, Data)]] {
        let pb = NSPasteboard.general
        return (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }
    }

    private static func restorePasteboard(_ snapshot: [[(NSPasteboard.PasteboardType, Data)]]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let items: [NSPasteboardItem] = snapshot.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    static func copySelectedTextViaKeyboard() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let pb = NSPasteboard.general
        let before = pb.changeCount
        let snapshot = snapshotPasteboard()
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else {
            return nil
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        usleep(15_000)
        up.post(tap: .cghidEventTap)
        var captured: String?
        let deadline = Date().addingTimeInterval(0.35)
        while Date() < deadline {
            usleep(20_000)
            if pb.changeCount != before {
                if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    captured = s
                }
                break
            }
        }
        if pb.changeCount != before {
            restorePasteboard(snapshot)
        }
        return captured
    }

    static func selectedText() -> String? {
        if let t = axSelectedText() { return t }
        if let t = copySelectedTextViaKeyboard() { return t }
        return nil
    }
}

enum AutoPaste {
    static func paste(after delay: TimeInterval = 0.2) {
        guard AXIsProcessTrusted() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let source = CGEventSource(stateID: .hidSystemState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
                return
            }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            usleep(10_000)
            up.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Speech

final class SpeechService {
    static let shared = SpeechService()
    private var synth: NSSpeechSynthesizer?

    private func voiceName(for text: String) -> NSSpeechSynthesizer.VoiceName? {
        let voices = NSSpeechSynthesizer.availableVoices
        func locale(_ v: NSSpeechSynthesizer.VoiceName) -> String {
            (NSSpeechSynthesizer.attributes(forVoice: v)[.localeIdentifier] as? String)?.lowercased() ?? ""
        }
        if containsHan(text) {
            let zh = voices.filter { locale($0).hasPrefix("zh") }
            if let ting = zh.first(where: { $0.rawValue.localizedCaseInsensitiveContains("tingting") }) { return ting }
            if let cn = zh.first(where: { let l = locale($0); return l.contains("cn") || l.contains("hans") }) { return cn }
            return zh.first
        } else {
            if let sam = voices.first(where: { $0.rawValue.localizedCaseInsensitiveContains("samantha") }) { return sam }
            return voices.first { locale($0).hasPrefix("en") }
        }
    }

    func speak(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        synth?.stopSpeaking()
        let voice = voiceName(for: t)
        let s: NSSpeechSynthesizer
        if let voice = voice, let chosen = NSSpeechSynthesizer(voice: voice) {
            s = chosen
        } else if let fallback = NSSpeechSynthesizer(voice: nil) {
            s = fallback
        } else {
            return
        }
        synth = s
        s.startSpeaking(t)
    }
}

final class AudioService {
    static let shared = AudioService()

    func playYoudaoVoice(_ text: String, language: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var comps = URLComponents(string: "https://dict.youdao.com/dictvoice")
        comps?.queryItems = [
            URLQueryItem(name: "audio", value: t),
            URLQueryItem(name: "le", value: language == "zh" ? "zh" : "en"),
            URLQueryItem(name: "type", value: "1")
        ]
        guard let url = comps?.url else {
            SpeechService.shared.speak(t)
            return
        }
        HUDController.shared.show(symbol: "speaker.wave.2.fill", title: "正在获取发音", message: snippet(t, limit: 50), tint: .systemPurple, duration: 1.2)
        Task.detached(priority: .userInitiated) {
            do {
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.httpMethod = "GET"
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 1000 else {
                    throw AppError("发音下载失败")
                }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-voice-\(UUID().uuidString).mp3")
                try data.write(to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
                p.arguments = [file.path]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try p.run()
                p.waitUntilExit()
            } catch {
                DispatchQueue.main.async {
                    HUDController.shared.show(symbol: "speaker.slash.fill", title: "在线发音失败", message: "已改用系统朗读", tint: .systemOrange)
                    SpeechService.shared.speak(t)
                }
            }
        }
    }
}

// MARK: - HUD toast

final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class HUDController {
    static let shared = HUDController()
    private var panel: HUDPanel?
    private var iconView: NSImageView?
    private var titleLabel: NSTextField?
    private var messageLabel: NSTextField?
    private var hideWork: DispatchWorkItem?

    private func makePanel() -> HUDPanel {
        let p = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 72),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        p.contentMinSize = NSSize(width: 360, height: 72)
        p.contentMaxSize = NSSize(width: 360, height: 72)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.appearance = NSAppearance(named: .darkAqua)

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 360, height: 72))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.1).cgColor
        p.contentView = effect

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        effect.addSubview(icon)
        iconView = icon

        let title = NSTextField(labelWithString: "")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .white
        title.usesSingleLineMode = true
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.cell?.wraps = false
        title.cell?.isScrollable = false
        title.cell?.truncatesLastVisibleLine = true
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        effect.addSubview(title)
        titleLabel = title

        let msg = NSTextField(labelWithString: "")
        msg.translatesAutoresizingMaskIntoConstraints = false
        msg.font = .systemFont(ofSize: 12)
        msg.textColor = NSColor.white.withAlphaComponent(0.72)
        msg.usesSingleLineMode = false
        msg.lineBreakMode = .byWordWrapping
        msg.maximumNumberOfLines = 2
        msg.cell?.wraps = true
        msg.cell?.isScrollable = false
        msg.cell?.truncatesLastVisibleLine = true
        msg.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        msg.setContentHuggingPriority(.defaultLow, for: .horizontal)
        effect.addSubview(msg)
        messageLabel = msg

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            title.topAnchor.constraint(equalTo: effect.topAnchor, constant: 13),
            msg.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            msg.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            msg.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            msg.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor, constant: -10)
        ])
        return p
    }

    func show(symbol: String, title: String, message: String, tint: NSColor = .systemGreen, duration: TimeInterval = 2.4) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.show(symbol: symbol, title: title, message: message, tint: tint, duration: duration) }
            return
        }
        let p = panel ?? makePanel()
        panel = p
        hideWork?.cancel()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            iconView?.image = img.withSymbolConfiguration(cfg)
            iconView?.contentTintColor = tint
        } else {
            iconView?.image = nil
        }
        titleLabel?.stringValue = title
        messageLabel?.stringValue = message
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: vf.maxX - p.frame.width - 18, y: vf.maxY - p.frame.height - 14))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            p.animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self, weak p] in
            guard let p = p else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: {
                p.orderOut(nil)
                _ = self
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
