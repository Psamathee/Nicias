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

final class SettingsModel: ObservableObject {
    @Published var config: AppConfig
    @Published var status: String = ""
    @Published var permissions: PermissionSnapshot
    @Published var launchAtLogin: Bool = false

    var onSave: ((AppConfig) -> [String])?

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
        let errors = onSave?(config) ?? []
        if errors.isEmpty {
            status = "已保存 ✓"
        } else {
            status = "已保存，但：" + errors.joined(separator: "；")
        }
    }

    func resetHotkeys() {
        config.mainHotkey = .mainPalette
        status = "已恢复主面板默认快捷键，点击保存生效"
    }

    func refreshPermissions() {
        permissions = PermissionSnapshot(screenRecording: Permissions.screenRecording,
                                         accessibility: Permissions.accessibility)
    }

    func requestScreenRecording() {
        _ = Permissions.requestScreenRecording()
        Permissions.openScreenRecordingSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.refreshPermissions() }
    }

    func requestAccessibility() {
        Permissions.requestAccessibility(prompt: true)
        Permissions.openAccessibilitySettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.refreshPermissions() }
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
        if !nsView.isRecording { nsView.combo = combo }
        nsView.onChange = { newValue in
            DispatchQueue.main.async {
                combo = newValue
            }
        }
    }
}

// MARK: - Small reusable views

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundColor(granted ? .green : .orange)
                .font(.system(size: 17))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(granted ? "已授权" : actionTitle, action: action)
                .disabled(granted)
        }
    }
}

// MARK: - Settings view

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("通用") {
                    Toggle("开机自启动（登录 macOS 时自动启动 Nicias）", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    Text("通过 ~/Library/LaunchAgents 中的登录项实现，开关立即生效，无需点击保存；如果之后移动了 Nicias.app，重新打开 Nicias 会自动更新登录项路径。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Toggle("复制结果后自动粘贴到前台应用（需要辅助功能权限）", isOn: $model.config.autoPaste)
                    Text("workflow 的关键字、全局热键、双击修饰键（Option / Command / Control / Shift）、环境变量和空面板快捷动作都在「工作台」里编辑（菜单栏 → 工作台…，或按 \(model.config.mainHotkey?.display ?? "⌥Space") 后输入 wb）。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section {
                    HStack {
                        Text("唤出主面板")
                        Spacer()
                        HotKeyRecorder(combo: $model.config.mainHotkey).frame(width: 190, height: 26)
                    }
                    Text("这是应用级主面板热键。其他全局快捷键（含 ⌃⌘↩ 音乐库内建快捷键之外的 workflow 热键）和双击 Option / Command / Control / Shift 请到「工作台」编辑对应 workflow 的触发卡片。点击右侧按钮后按下新快捷键，Delete 清除，Esc 取消；修改后点击“保存”生效。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } header: {
                    Text("主面板快捷键")
                }

                Section("权限") {
                    PermissionRow(title: "屏幕录制",
                                  detail: "使用工作流里的「截图」动作卡片时需要此权限；首次截图时系统会提示，授权后若仍无效，请退出并重新打开 Nicias。",
                                  granted: model.permissions.screenRecording,
                                  actionTitle: "请求授权", action: { model.requestScreenRecording() })
                    PermissionRow(title: "辅助功能",
                                  detail: "双击修饰键、读取选中文本、自动粘贴需要此权限。⌥Space 等全局快捷键和面板本身不需要。",
                                  granted: model.permissions.accessibility,
                                  actionTitle: "请求授权", action: { model.requestAccessibility() })
                    HStack {
                        Button("重新检查权限") { model.refreshPermissions() }
                        Button("打开屏幕录制设置") { Permissions.openScreenRecordingSettings() }
                        Button("打开辅助功能设置") { Permissions.openAccessibilitySettings() }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack(spacing: 10) {
                Button("恢复默认快捷键") { model.resetHotkeys() }
                Spacer()
                Text(model.status)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("保存") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 720, minHeight: 700)
    }
}

// MARK: - Window controller

final class SettingsWindowController: NSWindowController {
    var onSave: ((AppConfig) -> [String])?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Nicias 设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("NiciasSettingsWindow")
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(config: AppConfig) {
        let model = SettingsModel(config: config)
        model.onSave = { [weak self] newConfig in
            self?.onSave?(newConfig) ?? []
        }
        let host = NSHostingController(rootView: SettingsView(model: model))
        window?.contentViewController = host
        window?.setContentSize(NSSize(width: 740, height: 760))
        window?.title = "Nicias 设置"
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
