import AppKit
import SwiftUI
import Combine
import Carbon
import UniformTypeIdentifiers

// MARK: - Permission snapshot

struct PermissionSnapshot: Equatable {
    var screenRecording: Bool = false
    var accessibility: Bool = false
}

// MARK: - Model

@MainActor
final class SettingsModel: ObservableObject {
    enum Tab: String, CaseIterable {
        case general = "通用"
        case results = "默认结果"
        case permissions = "权限"
    }

    @Published var tab = Tab.general
    @Published var confirmsReset = false
    @Published var config: AppConfig {
        didSet {
            if config != oldValue { status = "更改尚未保存" }
        }
    }
    @Published var status: String = ""
    @Published var screenshotKeys: [ScreenshotShortcut] = []
    var checkShortcuts: ((Bool) -> [ScreenshotShortcut])?
    @Published var permissions: PermissionSnapshot
    @Published private(set) var musicAllowed: Bool?
    private var musicCheck: Task<Void, Never>?
    @Published var launchAtLogin: Bool = false

    var onSave: ((AppConfig) throws -> [String])?

    init(config: AppConfig) {
        self.config = config
        self.permissions = PermissionSnapshot(screenRecording: Permissions.screenRecording,
                                              accessibility: Permissions.accessibility)
        self.launchAtLogin = LaunchAtLogin.isEnabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
            status = launchAtLogin ? "已开启登录时自动启动 ✓" : "已关闭登录时自动启动 ✓"
        } catch {
            launchAtLogin = LaunchAtLogin.isEnabled
            status = "开机自启动设置失败：" + error.localizedDescription
        }
    }

    func save() {
        do {
            try config.builtIns.validate()
        } catch {
            tab = .results
            status = error.localizedDescription
            return
        }
        do {
            let errors = try onSave?(config) ?? []
            status = errors.isEmpty ? "已保存 ✓" : "已保存，但：" + errors.joined(separator: "；")
        } catch {
            status = "设置未保存，原配置保持不变：" + error.localizedDescription
        }
    }

    func resetHotkeys() {
        config.mainHotkey = .mainPalette
        config.builtIns.musicHotkey = .musicLibrary
        status = "已恢复默认快捷键，点击保存生效"
    }

    func refreshPermissions(retry: Bool = false) {
        screenshotKeys = checkShortcuts?(retry) ?? []
        permissions = PermissionSnapshot(screenRecording: Permissions.screenRecording,
                                         accessibility: Permissions.accessibility)
        musicCheck?.cancel()
        guard tab == .permissions, PermissionGuide.shared.busy == nil else { return }
        musicCheck = Task { [weak self] in
            let result = await Permissions.musicPermission(ask: false)
            guard !Task.isCancelled else { return }
            self?.musicAllowed = result.map { $0 == noErr }
        }
    }

    func copyAppPath() {
        let board = NSPasteboard.general
        board.clearContents()
        status = board.setString(Bundle.main.bundleURL.path, forType: .string)
            ? "已复制当前应用的完整路径" : "复制失败，请选择上面的路径手动复制"
    }
}

// MARK: - Hotkey recorder control

final class HotKeyRecorderButton: NSButton {
    var combo: KeyCombo? {
        didSet {
            if !isRecording { updateTitle() }
        }
    }
    var onChange: ((KeyCombo?) -> Void)?
    private(set) var isRecording = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 26))
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(clicked)
        font = .systemFont(ofSize: 13)
        updateTitle()
        toolTip = "点击后按下新快捷键；Delete 清除，Esc 取消"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 170, height: 26) }

    private func updateTitle() {
        title = combo?.display ?? "未设置"
    }

    @objc private func clicked() {
        if isRecording {
            stopRecording()
        } else {
            isRecording = true
            title = "请按下快捷键…"
            window?.makeFirstResponder(self)
        }
    }

    private func stopRecording() {
        isRecording = false
        updateTitle()
    }

    override func resignFirstResponder() -> Bool {
        if isRecording { stopRecording() }
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        let code = Int(event.keyCode)
        if code == kVK_Escape {
            stopRecording()
            return
        }
        if code == kVK_Delete || code == kVK_ForwardDelete {
            combo = nil
            onChange?(nil)
            stopRecording()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        guard carbon != 0 else {
            NSSound.beep()
            return
        }
        let label = Self.keyLabel(code: code, event: event)
        let newCombo = KeyCombo(keyCode: UInt32(code), modifiers: carbon, label: label)
        combo = newCombo
        onChange?(newCombo)
        stopRecording()
    }

    private static func keyLabel(code: Int, event: NSEvent) -> String {
        switch code {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                return chars.uppercased()
            }
            return "Key\(code)"
        }
    }
}

struct HotKeyRecorder: NSViewRepresentable {
    @Binding var combo: KeyCombo?

    func makeNSView(context: Context) -> HotKeyRecorderButton {
        let button = HotKeyRecorderButton()
        button.combo = combo
        return button
    }

    func updateNSView(_ nsView: HotKeyRecorderButton, context: Context) {
        nsView.isEnabled = context.environment.isEnabled
        if !nsView.isRecording { nsView.combo = combo }
        nsView.onChange = { newValue in
            DispatchQueue.main.async {
                combo = newValue
            }
        }
    }
}

// MARK: - Small reusable views

private struct PermissionRow: View {
    @ObservedObject var guide: PermissionGuide
    let kind: PermissionKind
    let title: String
    let detail: String
    let granted: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "lock.circle")
                .foregroundColor(granted ? .green : .secondary)
                .font(.system(size: 17))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Text("已授权").foregroundStyle(.secondary)
            } else {
                Button(guide.actionTitle(for: kind)) { guide.requestAccess(kind) }
                    .disabled(guide.busy != nil)
            }
            if granted || guide.canNavigate(kind) {
                Button("前往设置") { Permissions.openSettings(kind) }
                    .disabled(guide.busy != nil)
            }
        }
    }
}

// MARK: - Settings view

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var guide = PermissionGuide.shared

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置分类", selection: $model.tab) {
                ForEach(SettingsModel.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 360)
            .padding(.vertical, 14)
            Divider()
            switch model.tab {
            case .general:
                general
            case .results:
                DefaultResultsSettings(settings: $model.config.builtIns, confirmsReset: $model.confirmsReset)
            case .permissions:
                permissions
            }
            Divider()
            HStack(spacing: 12) {
                if model.tab == .general {
                    Button("恢复默认快捷键") { model.resetHotkeys() }
                }
                Spacer()
                Text(model.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(model.status)
                Button("保存") { model.save() }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 680, minHeight: 520)
    }

    private var general: some View {
        Form {
            Section("通用") {
                Toggle("登录时启动 Nicias", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Text("登录选项立即生效，其余更改请点击保存。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("复制结果后自动粘贴到前台应用", isOn: $model.config.autoPaste)
            }
            Section("内置功能") {
                Toggle("音乐库", isOn: $model.config.builtIns.musicEnabled)
                Toggle("计算器", isOn: $model.config.builtIns.calculatorEnabled)
                Toggle("本地文件搜索（find 与 Spotlight）", isOn: $model.config.builtIns.fileSearchEnabled)
                Text("关闭音乐库会隐藏菜单入口并释放快捷键。工作流里的播放、切歌动作仍可使用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("全局快捷键") {
                HStack {
                    Text("唤出主面板")
                    Spacer()
                    HotKeyRecorder(combo: $model.config.mainHotkey).frame(width: 190, height: 26)
                }
                HStack {
                    Text("打开音乐库")
                    Spacer()
                    HotKeyRecorder(combo: $model.config.builtIns.musicHotkey).frame(width: 190, height: 26)
                }
                .disabled(!model.config.builtIns.musicEnabled)
                Text("点击按钮后按新的组合键，Delete 清除，Esc 取消。工作流快捷键和双击触发器可在工作台编辑。")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("截图工作流快捷键") {
                    if model.screenshotKeys.isEmpty {
                        Text("没有已启用且连接到截图动作的快捷键，请在工作台检查触发器和连线。")
                    }
                    ForEach(Array(model.screenshotKeys.enumerated()), id: \.offset) { _, item in
                        HStack {
                            Text(item.key).bold().frame(minWidth: 42, alignment: .leading)
                            Text(item.workflow).lineLimit(1).help(item.workflow)
                            if item.duplicates > 0 {
                                Text("另有 \(item.duplicates) 个重复触发器").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.state.rawValue)
                                .foregroundStyle(item.state == .registered ? Color.green : Color.orange)
                        }
                    }
                    if model.screenshotKeys.contains(where: { $0.state == .unavailable }) {
                        Button("重试注册未生效的快捷键") { model.refreshPermissions(retry: true) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var permissions: some View {
        Form {
            Section("权限") {
                PermissionRow(guide: guide, kind: .screenRecording, title: "屏幕录制",
                              detail: "用于框选截图。授权后若未生效，请退出并重新打开 Nicias。",
                              granted: model.permissions.screenRecording)
                PermissionRow(guide: guide, kind: .accessibility, title: "辅助功能",
                              detail: "用于双击修饰键、读取选中文字和自动粘贴。",
                              granted: model.permissions.accessibility)
                PermissionRow(guide: guide, kind: .musicAutomation, title: "自动化 · 音乐",
                              detail: "申请时会打开「音乐」并请求控制权限，不会播放歌曲。",
                              granted: model.musicAllowed == true)
                HStack {
                    Button("重新检查权限") { model.refreshPermissions() }
                    if guide.busy != nil {
                        ProgressView().controlSize(.small)
                    } else if !guide.note.isEmpty &&
                              !(guide.lastRequest == .screenRecording && model.permissions.screenRecording) &&
                              !(guide.lastRequest == .accessibility && model.permissions.accessibility) &&
                              !(guide.lastRequest == .musicAutomation && model.musicAllowed == true) {
                        Text(guide.note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("当前运行的 Nicias " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")) {
                HStack {
                    Text(Bundle.main.bundleURL.path).textSelection(.enabled).font(.caption)
                    Spacer()
                    Button("复制应用路径") { model.copyAppPath() }
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
                if !model.permissions.screenRecording || !model.permissions.accessibility {
                    Text("列表里找不到 Nicias？先点「重新申请」。若仍未列出，复制应用路径，在录屏或辅助功能设置中点 ＋，选择 App 时按 ⇧⌘G，粘贴路径并确认。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: guide.busy) {
            if guide.busy == nil { model.refreshPermissions() }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Window controller

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var model: SettingsModel?
    var checkShortcuts: ((Bool) -> [ScreenshotShortcut])?
    var onSave: ((AppConfig) throws -> [String])?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Nicias 设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("NiciasSettingsWindow")
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(config: AppConfig) {
        if model == nil {
            let model = SettingsModel(config: config)
            self.model = model
            model.checkShortcuts = checkShortcuts
            model.onSave = { [weak self] newConfig in
                try self?.onSave?(newConfig) ?? []
            }
            window?.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            window?.setContentSize(NSSize(width: 760, height: 640))
            window?.title = "Nicias 设置"
        }
        model?.refreshPermissions()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshPermissionsIfVisible() {
        if window?.isVisible == true { model?.refreshPermissions() }
    }

    func windowDidBecomeKey(_ notification: Notification) { model?.refreshPermissions() }

    func windowWillClose(_ notification: Notification) {
        model = nil
        window?.contentViewController = nil
    }
}
