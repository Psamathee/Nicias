import AppKit
import ApplicationServices
import ScreenCaptureKit
import Combine

// MARK: - Permissions

@MainActor
enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestAccessibility(prompt: Bool) -> Bool {
        // ApplicationServices exposes this fixed option key as a mutable C global.
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// One system request per gesture. Asking ScreenCaptureKit for available
    /// sources does not start a stream, save a screenshot or retain the result.
    static func request(_ kind: PermissionKind, retry: Bool) async -> String {
        NSApp.activate(ignoringOtherApps: true)
        switch kind {
        case .screenRecording:
            if screenRecording { return "屏幕录制已授权。" }
            if retry {
                return CGRequestScreenCaptureAccess() ? "屏幕录制已授权。" : "已重新请求录屏。若未弹窗，请前往系统设置。"
            }
            do {
                _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                return screenRecording ? "屏幕录制已授权。" : "录屏请求已完成，请重新打开 Nicias 后检查。"
            } catch {
                let code = (error as NSError).code
                return "录屏请求未获授权或未完成（\(code)）。可重试或前往系统设置。"
            }
        case .accessibility:
            if accessibility { return "辅助功能已授权。" }
            // AX returns the pre-prompt state. Recheck when Nicias becomes active.
            _ = requestAccessibility(prompt: true)
            return "已请求辅助功能。请在系统提示中操作，或前往系统设置。"
        case .musicAutomation:
            return await requestMusic()
        }
    }

    private static func requestMusic() async -> String {
        let bundleID = "com.apple.Music"
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return "未找到「音乐」应用。"
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config) }
            catch { return "无法打开「音乐」，请手动打开后重试。" }
        }
        guard let result = await musicPermission(ask: true) else {
            return "「音乐」未就绪，请在打开后重新申请。"
        }
        switch result {
        case noErr: return "已允许 Nicias 控制「音乐」。"
        case OSStatus(errAEEventNotPermitted): return "未获授权，请到「自动化」中允许 Nicias 控制「音乐」。"
        default: return "自动化请求未完成（\(result)）。请确认「音乐」已打开后重试。"
        }
    }

    /// Never start Music from a status refresh. Only the explicit request
    /// above can launch it and ask for Apple Events consent.
    static func musicPermission(ask: Bool) async -> OSStatus? {
        let bundleID = "com.apple.Music"
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            return nil
        }
        return await Task.detached(priority: .userInitiated) {
            let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
        }.value
    }

    static func openSettings(_ kind: PermissionKind) {
        let root = "x-apple.systempreferences:com.apple.preference.security"
        for link in [root + "?" + kind.anchor, root] {
            if let url = URL(string: link), NSWorkspace.shared.open(url) { return }
        }
        HUDController.shared.show(symbol: "gearshape", title: "请手动打开系统设置",
                                  message: "隐私与安全 → " + kind.section, tint: .systemOrange)
    }
}

extension PermissionKind {
    var anchor: String {
        switch self {
        case .screenRecording: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .musicAutomation: "Privacy_Automation"
        }
    }

    var section: String {
        switch self {
        case .screenRecording: "录屏与系统录音"
        case .accessibility: "设备控制和数据访问（辅助功能）"
        case .musicAutomation: "自动化"
        }
    }

    var explanation: String {
        switch self {
        case .screenRecording:
            "框选截图需要屏幕录制权限。请在「录屏与系统录音」中打开 Nicias，然后重新触发截图。若已打开仍无效，请退出并重新打开 Nicias。"
        case .accessibility:
            "双击修饰键、读取选中文字和自动粘贴需要辅助功能权限。请在「设备控制和数据访问」或「辅助功能」中打开 Nicias。"
        case .musicAutomation:
            "播放和切歌需要控制「音乐」。请在「自动化」中展开 Nicias，允许它控制「音乐」，然后重试。"
        }
    }
}

/// A native request and an app alert must never belong to the same action.
/// AX prompts asynchronously, and a false preflight cannot distinguish a
/// first request from a previous denial. Never race the prompt with a URL.
@MainActor
final class PermissionGuide: ObservableObject {
    static let shared = PermissionGuide()
    @Published private var policy: PermissionPromptPolicy
    @Published private(set) var busy: PermissionKind?
    @Published private(set) var note = ""
    private(set) var lastRequest: PermissionKind?

    func canNavigate(_ kind: PermissionKind) -> Bool {
        policy.hasRequested(kind)
    }
    private var showing = false
    private var lastAction: TimeInterval?
    private let uptime: () -> TimeInterval
    private let confirm: @MainActor (PermissionKind) -> Bool
    private let request: (@MainActor (PermissionKind) -> Void)?
    private let open: @MainActor (PermissionKind) -> Void

    init(policy: PermissionPromptPolicy = PermissionPromptPolicy(),
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         confirm: @escaping @MainActor (PermissionKind) -> Bool = PermissionGuide.alert,
         request: (@MainActor (PermissionKind) -> Void)? = nil,
         open: @escaping @MainActor (PermissionKind) -> Void = Permissions.openSettings) {
        self.policy = policy
        self.uptime = uptime
        self.confirm = confirm
        self.request = request
        self.open = open
    }

    func actionTitle(for kind: PermissionKind) -> String {
        if busy == kind { return "请求中…" }
        return policy.hasRequested(kind) ? "重新申请" : "请求授权"
    }

    /// A retry must reach the native API even if the previous call completed
    /// without presenting a prompt. There is no public list-membership query.
    func requestAccess(_ kind: PermissionKind) {
        guard policy.enabled, !showing, busy == nil else { return }
        let first = policy.shouldRequest(kind)
        launchRequest(kind, retry: !first)
    }

    /// Menu navigation remains available separately after an attempt.
    func manage(_ kind: PermissionKind, granted: Bool) {
        handle(kind, explicit: true, granted: granted)
    }

    func offer(_ kind: PermissionKind) {
        handle(kind, explicit: false, granted: false)
    }

    private func handle(_ kind: PermissionKind, explicit: Bool, granted: Bool) {
        guard policy.enabled, !showing, busy == nil else { return }
        if !explicit, let lastAction, uptime() - lastAction < 2 { return }
        showing = true
        defer {
            lastAction = uptime()
            showing = false
        }
        if !granted && policy.shouldRequest(kind) {
            // A failed Music command may have just shown the native prompt.
            if kind != .musicAutomation || explicit { launchRequest(kind, retry: false) }
            return
        }
        if explicit || confirm(kind) { open(kind) }
    }

    private func launchRequest(_ kind: PermissionKind, retry: Bool) {
        lastAction = uptime()
        if let request { request(kind); return }
        lastRequest = kind
        busy = kind
        note = ""
        Task {
            let result = await Permissions.request(kind, retry: retry)
            note = result
            NiciasLog.shared.info(result)
            lastAction = uptime()
            busy = nil
        }
    }

    private static func alert(_ kind: PermissionKind) -> Bool {
        let alert = NSAlert()
        alert.messageText = switch kind {
        case .screenRecording: "允许 Nicias 框选截图？"
        case .accessibility: "允许 Nicias 使用辅助功能？"
        case .musicAutomation: "允许 Nicias 控制「音乐」？"
        }
        alert.informativeText = kind.explanation
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Poll only while an enabled double-tap trigger needs an event tap. Querying
/// accessibility for a regular Carbon shortcut is unnecessary.
@MainActor
final class DoubleTapWatch {
    private let trusted: () -> Bool
    private let running: () -> Bool
    private let start: () -> Bool
    private let stop: () -> Void
    private let warning: () -> Void
    private var warned = false
    private var wasTrusted = false
    private var timer: Timer?
    var isWatching: Bool { timer != nil }

    init(trusted: @escaping () -> Bool = { Permissions.accessibility },
         running: @escaping () -> Bool = { DoubleTapMonitor.shared.isRunning },
         start: @escaping () -> Bool = { DoubleTapMonitor.shared.start() },
         stop: @escaping () -> Void = { DoubleTapMonitor.shared.stop() },
         warning: @escaping () -> Void = {
            NiciasLog.shared.error("双击修饰键监听启动失败")
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "双击触发监听启动失败",
                                      message: "请检查辅助功能权限，必要时重新打开 Nicias", tint: .systemOrange)
         }) {
        self.trusted = trusted
        self.running = running
        self.start = start
        self.stop = stop
        self.warning = warning
    }

    func update(needed: Bool) {
        guard needed else {
            if timer != nil { stop() }
            timer?.invalidate()
            timer = nil
            wasTrusted = false
            warned = false
            return
        }
        if timer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        refresh()
    }

    func refresh() {
        guard isWatching else { return }
        guard trusted() else {
            // macOS may already have disabled the tap. Release its port and source too.
            if wasTrusted { stop() }
            wasTrusted = false
            warned = false
            return
        }
        wasTrusted = true
        guard !running() else { return }
        if start() {
            warned = false
            NiciasLog.shared.info("双击修饰键监听已启动")
        } else if !warned {
            warned = true
            warning()
        }
    }

    isolated deinit { timer?.invalidate() }
}

struct PermissionPromptPolicy {
    private var requested = Set<PermissionKind>()
    let enabled: Bool

    init(enabled: Bool = ProcessInfo.processInfo.environment["NICIAS_NO_PERMISSION_PROMPT"] != "1" && !CommandLine.arguments.contains("--self-test")) {
        self.enabled = enabled
    }

    func hasRequested(_ kind: PermissionKind) -> Bool {
        requested.contains(kind)
    }

    mutating func shouldRequest(_ kind: PermissionKind) -> Bool {
        enabled && requested.insert(kind).inserted
    }
}
