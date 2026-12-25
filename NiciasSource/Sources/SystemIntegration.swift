import AppKit
import Carbon
import ApplicationServices

// MARK: - Clipboard / selection / auto paste

@MainActor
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

@MainActor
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

@MainActor
enum AutoPaste {
    private static let pending = AppTasks()

    static func cancelPending() { _ = pending.shutdown() }

    static func paste(after delay: TimeInterval = 0.2) -> Bool {
        guard Permissions.accessibility else {
            PermissionGuide.shared.offer(.accessibility)
            return false
        }
        pending.run(after: .seconds(delay)) {
            guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .hidSystemState),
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
        return true
    }
}

// MARK: - Speech

@MainActor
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

    func stop() {
        synth?.stopSpeaking()
        synth = nil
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

@MainActor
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
        tasks.run {
            do {
                try await Self.play(url)
            } catch {
                guard !Task.isCancelled else { return }
                HUDController.shared.show(symbol: "speaker.slash.fill", title: "在线发音失败", message: "已改用系统朗读", tint: .systemOrange)
                SpeechService.shared.speak(t)
            }
        }
    }

    private let tasks = AppTasks()

    func shutdown() -> [Task<Void, Never>] {
        SpeechService.shared.stop()
        return tasks.shutdown()
    }

    private nonisolated static func play(_ url: URL) async throws {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 1000 else {
            throw AppError("发音下载失败")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-voice-\(UUID().uuidString).mp3")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try await WorkflowProcess.capture(executable: URL(fileURLWithPath: "/usr/bin/afplay"),
                                                       arguments: [file.path], timeout: 120)
        guard result.exitCode == 0 else { throw AppError("发音播放失败") }
    }
}

// MARK: - HUD toast

final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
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

    func show(symbol: String? = nil, title: String, message: String, tint: NSColor = .systemGreen, duration: TimeInterval = 2.4) {
        guard !CommandLine.arguments.contains("--self-test") else { return }
        let p = panel ?? makePanel()
        panel = p
        hideWork?.cancel()
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            iconView?.image = img.withSymbolConfiguration(cfg)
            iconView?.contentTintColor = tint
        } else {
            iconView?.contentTintColor = nil
            iconView?.image = NSApp.applicationIconImage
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
        let work = DispatchWorkItem { [weak p] in
            guard let p = p else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    if p.alphaValue == 0 { p.orderOut(nil) }
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
