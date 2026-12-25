import Foundation
import AppKit

// MARK: - Node graph model

enum NodeCategory: String, Codable, CaseIterable {
    case hotkeyTrigger
    case keywordTrigger
    case script
    case action
    case result

    var title: String {
        switch self {
        case .hotkeyTrigger: return "热键触发"
        case .keywordTrigger: return "关键词触发"
        case .script: return "脚本执行"
        case .action: return "动作"
        case .result: return "结果"
        }
    }

    var tint: NSColor {
        switch self {
        case .hotkeyTrigger: return .systemIndigo
        case .keywordTrigger: return .systemTeal
        case .script: return .systemPurple
        case .action: return .systemOrange
        case .result: return .systemGreen
        }
    }
}

// MARK: - Trigger helpers

enum DoubleTapKey: String, CaseIterable, Identifiable {
    case optionRight
    case optionLeft
    case option
    case command
    case control
    case shift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionRight: return "双击右 Option"
        case .optionLeft: return "双击左 Option"
        case .option: return "双击 Option（左/右均可）"
        case .command: return "双击 Command（⌘）"
        case .control: return "双击 Control（⌃）"
        case .shift: return "双击 Shift（⇧）"
        }
    }

    var shortTitle: String {
        switch self {
        case .optionRight: return "右 Option"
        case .optionLeft: return "左 Option"
        case .option: return "Option"
        case .command: return "Command"
        case .control: return "Control"
        case .shift: return "Shift"
        }
    }

    /// Legacy nodes left `option` empty; they mean right Option.
    static func normalized(_ raw: String) -> DoubleTapKey {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .optionRight }
        if let key = DoubleTapKey(rawValue: trimmed) { return key }
        switch trimmed.lowercased() {
        case "rightoption", "right_option", "optionright": return .optionRight
        case "leftoption", "left_option", "optionleft": return .optionLeft
        case "cmd", "⌘": return .command
        case "ctrl", "⌃": return .control
        case "opt", "alt", "⌥": return .option
        case "⇧": return .shift
        default: return .optionRight
        }
    }

    /// Whether a physical double-tap event matches this trigger's configured key.
    func matches(_ pressed: DoubleTapKey) -> Bool {
        switch self {
        case .option: return pressed == .optionLeft || pressed == .optionRight || pressed == .option
        case .optionLeft: return pressed == .optionLeft
        case .optionRight: return pressed == .optionRight
        default: return pressed == self
        }
    }
}

enum TriggerInputSource: String, CaseIterable, Identifiable {
    case none
    case clipboard
    case selection
    case paletteInput

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "无（空输入）"
        case .clipboard: return "剪贴板文本"
        case .selection: return "macOS 当前选中的内容"
        case .paletteInput: return "呼出面板，在面板里输入"
        }
    }

    var detail: String {
        switch self {
        case .none:
            return "不额外读取输入；触发卡片只发出开始信号，后面通常接「读取剪贴板 / 截取屏幕」等数据卡片。"
        case .clipboard:
            return "触发时读取剪贴板文本，作为卡片的输入传给下一张卡片。"
        case .selection:
            return "触发时读取前台应用当前选中的文字（需要辅助功能权限），传给下一张卡片。"
        case .paletteInput:
            return "触发时打开无前缀输入框；你输入的内容在停顿指定秒数后自动交给下一张卡片运行（设为 0 则按回车运行）。"
        }
    }

    static func normalized(_ raw: String) -> TriggerInputSource {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "clipboard": return .clipboard
        case "selection", "selected": return .selection
        case "palette", "paletteinput", "input": return .paletteInput
        default: return .none
        }
    }
}

enum NodeKind: String, Codable, CaseIterable, Identifiable {
    // Triggers
    case triggerKeyword
    case triggerHotkey
    case triggerDoubleTap
    case triggerPrompt
    case triggerQuick
    case triggerDefault
    // Scripts
    case shell
    case scriptFile
    // Side-effect actions
    case screenshot
    case appleMusic
    case copyToClipboard
    case showNotification
    case speak
    case openURL
    // Output
    case outputPalette

    var id: String { rawValue }

    var category: NodeCategory {
        switch self {
        case .triggerHotkey, .triggerDoubleTap, .triggerPrompt:
            return .hotkeyTrigger
        case .triggerKeyword, .triggerDefault, .triggerQuick:
            return .keywordTrigger
        case .shell, .scriptFile:
            return .script
        case .screenshot, .appleMusic:
            return .action
        case .copyToClipboard, .showNotification, .speak, .openURL, .outputPalette:
            return .result
        }
    }

    static let catalogKinds: [NodeKind] = [
        .triggerHotkey, .triggerDoubleTap, .triggerPrompt,
        .triggerKeyword, .triggerDefault,
        .shell, .scriptFile,
        .screenshot, .appleMusic,
        .outputPalette, .copyToClipboard, .showNotification, .openURL, .speak
    ]

    var isTrigger: Bool {
        switch self {
        case .triggerHotkey, .triggerDoubleTap, .triggerPrompt, .triggerKeyword, .triggerDefault, .triggerQuick:
            return true
        default:
            return false
        }
    }

    var hasInput: Bool { !isTrigger }

    var hasOutput: Bool { self != .outputPalette }

    var title: String {
        switch self {
        case .triggerKeyword: return "关键词"
        case .triggerHotkey: return "全局快捷键"
        case .triggerDoubleTap: return "双击修饰键"
        case .triggerPrompt: return "唤出对话框"
        case .triggerQuick: return "空面板快捷动作"
        case .triggerDefault: return "未匹配输入回退"
        case .shell: return "内联 Shell 脚本"
        case .scriptFile: return "包内脚本 / 可执行文件"
        case .screenshot: return "截图"
        case .appleMusic: return "Apple Music"
        case .copyToClipboard: return "复制到剪贴板"
        case .showNotification: return "显示通知"
        case .speak: return "系统朗读"
        case .openURL: return "打开链接"
        case .outputPalette: return "显示到面板"
        }
    }

    var icon: String {
        switch self {
        case .triggerKeyword: return "text.cursor"
        case .triggerHotkey: return "command"
        case .triggerDoubleTap: return "option"
        case .triggerPrompt: return "text.bubble.fill"
        case .triggerQuick: return "bolt.circle"
        case .triggerDefault: return "arrow.turn.down.right"
        case .shell: return "terminal.fill"
        case .scriptFile: return "doc.text.fill"
        case .screenshot: return "camera.viewfinder"
        case .appleMusic: return "music.note"
        case .copyToClipboard: return "doc.on.doc"
        case .showNotification: return "bell.fill"
        case .speak: return "speaker.wave.2.fill"
        case .openURL: return "safari.fill"
        case .outputPalette: return "list.bullet.rectangle"
        }
    }

    var help: String {
        switch self {
        case .triggerKeyword:
            return "在面板输入关键词触发；输出关键词后面的文本。可关闭「需要输入参数」作为无参命令。"
        case .triggerHotkey:
            return "按下全局热键触发。可以设置输入来源：剪贴板、当前选中文本，或者无前缀面板输入框（带防抖延迟），也可以留空由连线决定传入内容。"
        case .triggerDoubleTap:
            return "在右侧选择双击哪种修饰键（Option / Command / Control / Shift，支持左右 Option）。同一时间只有排序最靠前的启用 workflow 生效；需要辅助功能权限。"
        case .triggerPrompt:
            return "按下热键时打开无前缀面板输入框；输入停止 delay 秒后自动运行（delay=0 时按回车运行）。输出就是面板里输入的内容，向右连线可以用「上个卡片生成的内容」传给下一张卡片。"
        case .triggerQuick:
            return "在空面板和菜单栏「快捷运行」中显示；可以设置输入来源（剪贴板 / 选中文本 / 面板输入），也可以直接接脚本 / 动作卡片。"
        case .triggerDefault:
            return "可选的特殊兜底触发卡片：当面板输入不是保留命令、也没有匹配任何关键词时，才由它接管，并把整段输入原样传给后面的卡片。它不需要填写关键词，但会优先于设置中的默认结果；普通流程一般不需要添加它。"
        case .shell:
            return "运行内联 Shell 脚本（/bin/zsh -lc）。上游传入内容在 NICIAS_INPUT；连线上设置的自定义键值对会作为环境变量（$KEY）注入，例如 $API_KEY；stdout 作为输出传给后面的卡片。"
        case .scriptFile:
            return "运行 workflow 包内的脚本或可执行文件（相对包根目录，如 scripts/foo.sh 或 bin/tool）。同样通过 NICIAS_INPUT 和连线键值对参数传值，stdout 作为输出。"
        case .screenshot:
            return "动作卡片：调起系统框选截图（需要屏幕录制权限），把截图保存为临时 PNG 文件，并输出这个文件路径给后面的卡片（脚本中用 $A 读取），不会把图片嵌进流程；连线上设置的键值参数会穿透这张卡片继续传给后续脚本。"
        case .appleMusic:
            return "动作卡片：在系统「音乐」App 中执行 Apple Music 子动作（播放 / 暂停、上一首、下一首、音量增减、静音等）。卡片不会改写上游内容，方便连续接多张动作卡片或接通知；首次使用需要在 系统设置 → 隐私与安全性 → 自动化 中允许 Nicias 控制「音乐」。"
        case .copyToClipboard:
            return "把模板结果（留空为 {input}）复制到剪贴板并显示 HUD。可在右侧勾选「透传 output」把实际复制出的文本继续传给后面的卡片（例如接「显示通知」）；关闭后复制完成即停止分支。"
        case .showNotification:
            return "显示右上角 HUD 通知，标题和内容都支持模板（内容留空显示上游文本）；继续传递上游载荷。"
        case .speak:
            return "用系统语音朗读模板结果（留空为 {input}）；继续传递上游载荷。"
        case .openURL:
            return "打开模板生成的 URL；继续传递上游载荷。"
        case .outputPalette:
            return "把上游内容显示到面板：支持纯文本，也支持把脚本输出的 JSON 数组 / 对象自动展开成多条结果；回车复制，⇧↵ 预览。"
        }
    }

    func summary(for node: WorkflowNode) -> String {
        switch self {
        case .triggerKeyword:
            let kw = node.keyword.isEmpty ? "未设置" : node.keyword
            return node.requiresArgument ? "\(kw) <输入>" : "\(kw)（无参）"
        case .triggerHotkey:
            let base = node.hotkey?.display ?? "未设置热键"
            return base + triggerInputSuffix(for: node)
        case .triggerDoubleTap:
            return DoubleTapKey.normalized(node.option).title + triggerInputSuffix(for: node)
        case .triggerPrompt:
            let base = node.hotkey?.display ?? "未设置热键"
            return base + triggerInputSuffix(for: node)
        case .triggerQuick:
            return (node.title.isEmpty ? "空面板 / 菜单快捷动作" : "快捷动作：\(node.title)") + triggerInputSuffix(for: node)
        case .triggerDefault:
            return "兜底：未匹配任何关键词的整段输入"
        case .shell:
            return node.value.isEmpty ? "内联脚本（空）" : snippet(node.value, limit: 34)
        case .scriptFile:
            let path = node.file.trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? "未选择包内脚本" : path
        case .screenshot:
            return "输出 ← 截图临时 PNG 路径"
        case .appleMusic:
            return "执行：\(node.appleMusicAction.title) · 透传上游内容"
        case .copyToClipboard:
            return node.value.isEmpty ? "复制上游文本" : snippet(node.value, limit: 34)
        case .showNotification:
            return node.value.isEmpty ? "显示通知" : snippet(node.value, limit: 34)
        case .speak:
            return node.value.isEmpty ? "朗读上游文本" : snippet(node.value, limit: 34)
        case .openURL:
            return node.value.isEmpty ? "未设置 URL" : snippet(node.value, limit: 34)
        case .outputPalette:
            return "把结果交给面板选择（JSON 会自动展开）"
        }
    }

    private func triggerInputSuffix(for node: WorkflowNode) -> String {
        let source = TriggerInputSource.normalized(node.inputSource)
        let delay = node.delay > 0 ? " " + String(format: "%.2g", node.delay) + "s" : ""
        switch source {
        case .none: return ""
        case .clipboard: return " · 剪贴板" + delay
        case .selection: return " · 选中文本" + delay
        case .paletteInput: return " · 面板输入" + delay
        }
    }
}

struct WorkflowNode: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: NodeKind
    var title: String = ""
    var x: Double
    var y: Double
    var enabled: Bool = true
    // Trigger config
    var keyword: String = ""
    var requiresArgument: Bool = true
    var hotkey: KeyCombo? = nil
    var inputSource: String = ""
    // Processor / action config
    var option: String = ""
    var value: String = ""
    var value2: String = ""
    var flag: Bool = false
    var file: String = ""
    /// Optional custom SF Symbol shown on the card (and in the palette dialog for triggers).
    var iconSymbol: String = ""
    /// Delay in seconds. For normal cards: wait before running. For triggers: wait before
    /// reading clipboard/selection, or (palette input mode) the idle debounce before running.
    var delay: Double = 0
    /// For「复制到剪贴板」: continue passing the copied text to downstream cards.
    /// When false the copy card finishes the branch without invoking outgoing cards.
    var passThrough: Bool = true

    init(id: UUID = UUID(), kind: NodeKind, title: String = "", x: Double, y: Double) {
        self.id = id
        self.kind = kind
        self.title = title
        self.x = x
        self.y = y
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, x, y, enabled
        case keyword, requiresArgument, hotkey, inputSource
        case option, value, value2, flag, file, iconSymbol, delay, passThrough
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(NodeKind.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        requiresArgument = try c.decodeIfPresent(Bool.self, forKey: .requiresArgument) ?? true
        hotkey = try c.decodeIfPresent(KeyCombo.self, forKey: .hotkey)
        inputSource = try c.decodeIfPresent(String.self, forKey: .inputSource) ?? ""
        option = try c.decodeIfPresent(String.self, forKey: .option) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        value2 = try c.decodeIfPresent(String.self, forKey: .value2) ?? ""
        flag = try c.decodeIfPresent(Bool.self, forKey: .flag) ?? false
        file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
        iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? ""
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? 0
        passThrough = try c.decodeIfPresent(Bool.self, forKey: .passThrough) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(keyword, forKey: .keyword)
        try c.encode(requiresArgument, forKey: .requiresArgument)
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
        try c.encode(inputSource, forKey: .inputSource)
        try c.encode(option, forKey: .option)
        try c.encode(value, forKey: .value)
        try c.encode(value2, forKey: .value2)
        try c.encode(flag, forKey: .flag)
        try c.encode(file, forKey: .file)
        try c.encode(iconSymbol, forKey: .iconSymbol)
        try c.encode(delay, forKey: .delay)
        try c.encode(passThrough, forKey: .passThrough)
    }

    var inputSourceKind: TriggerInputSource {
        if kind == .triggerPrompt { return .paletteInput }
        return TriggerInputSource.normalized(inputSource)
    }

    /// Whether this node can supply content to an outgoing edge via "upstream output".
    /// Prompt / keyword / default triggers produce input; immediate hotkeys only do so if
    /// they were explicitly configured with a trigger input source.
    var producesTriggerContent: Bool {
        guard kind.isTrigger else { return true }
        switch kind {
        case .triggerPrompt, .triggerKeyword, .triggerDefault:
            return true
        case .triggerHotkey, .triggerDoubleTap, .triggerQuick:
            return inputSourceKind != .none
        default:
            return true
        }
    }

    var doubleTapKey: DoubleTapKey {
        DoubleTapKey.normalized(option)
    }

    var appleMusicAction: AppleMusicAction {
        AppleMusicAction(rawValue: option) ?? .playPause
    }

    var displayTitle: String {
        let custom = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        if kind == .appleMusic { return "Apple Music · \(appleMusicAction.title)" }
        return kind.title
    }

    @MainActor var displayIcon: String {
        let custom = iconSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty, SystemSymbols.image(custom) != nil { return custom }
        return kind.icon
    }

    // Convenience constructors
    static func keyword(_ keyword: String, requiresArgument: Bool = true, x: Double, y: Double) -> WorkflowNode {
        var n = WorkflowNode(kind: .triggerKeyword, x: x, y: y)
        n.keyword = keyword
        n.requiresArgument = requiresArgument
        return n
    }

    static func hotkey(_ combo: KeyCombo?, title: String = "", x: Double, y: Double) -> WorkflowNode {
        var n = WorkflowNode(kind: .triggerHotkey, title: title, x: x, y: y)
        n.hotkey = combo
        return n
    }

    static func doubleTap(x: Double, y: Double) -> WorkflowNode {
        WorkflowNode(kind: .triggerDoubleTap, x: x, y: y)
    }

    static func prompt(hotkey: KeyCombo? = nil, x: Double, y: Double) -> WorkflowNode {
        var n = WorkflowNode(kind: .triggerPrompt, x: x, y: y)
        n.hotkey = hotkey
        n.delay = 0.5
        return n
    }

    static func quick(title: String = "", x: Double, y: Double) -> WorkflowNode {
        WorkflowNode(kind: .triggerQuick, title: title, x: x, y: y)
    }

    static func defaultInput(x: Double, y: Double) -> WorkflowNode {
        WorkflowNode(kind: .triggerDefault, x: x, y: y)
    }

    static func data(_ kind: NodeKind, x: Double, y: Double) -> WorkflowNode {
        WorkflowNode(kind: kind, x: x, y: y)
    }

    static func processor(_ kind: NodeKind, option: String = "", value: String = "", value2: String = "",
                          flag: Bool = false, file: String = "", title: String = "", x: Double, y: Double) -> WorkflowNode {
        var n = WorkflowNode(kind: kind, title: title, x: x, y: y)
        n.option = option
        n.value = value
        n.value2 = value2
        n.flag = flag
        n.file = file
        return n
    }

    static func action(_ kind: NodeKind, value: String = "", value2: String = "", x: Double, y: Double) -> WorkflowNode {
        var n = WorkflowNode(kind: kind, x: x, y: y)
        n.value = value
        n.value2 = value2
        return n
    }

    static func output(x: Double, y: Double) -> WorkflowNode {
        WorkflowNode(kind: .outputPalette, x: x, y: y)
    }
}

enum EdgeInputSource: String, CaseIterable, Identifiable {
    case upstream
    case clipboard
    case clipboardImage
    case selection
    case fixedText
    case empty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .upstream: return "上个卡片生成的内容"
        case .clipboard: return "剪贴板文本 / 自动识别图片"
        case .clipboardImage: return "剪贴板图片"
        case .selection: return "macOS 选中文字"
        case .fixedText: return "固定文本"
        case .empty: return "空内容"
        }
    }

    var detail: String {
        switch self {
        case .upstream:
            return "沿用上游输出：触发器的关键词 / 面板输入框内容、脚本 stdout（文本或 JSON）等。"
        case .clipboard:
            return "运行到这条连线时读取当前剪贴板：文本放进 NICIAS_INPUT，图片会自动写成临时 PNG 并通过 NICIAS_INPUT_FILE 传给脚本。"
        case .clipboardImage:
            return "只读取剪贴板里的图片，写成临时 PNG 文件，脚本通过 $NICIAS_INPUT_FILE 获取路径。"
        case .selection:
            return "运行到这条连线时读取 macOS 当前选中的文字（需要辅助功能权限）。"
        case .fixedText:
            return "始终传入下面填写的固定文本，忽略上游内容。"
        case .empty:
            return "传入空内容，不把上游内容带到下一张卡片。"
        }
    }

    static func normalized(_ raw: String) -> EdgeInputSource {
        EdgeInputSource(rawValue: raw) ?? .upstream
    }
}

struct EdgeParam: Codable, Identifiable, Equatable {
    var id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }

    enum CodingKeys: String, CodingKey { case id, key, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(value, forKey: .value)
    }
}

struct WorkflowEdge: Codable, Identifiable, Equatable {
    var id: UUID
    var fromNodeID: UUID
    var toNodeID: UUID
    /// What this connection passes to the next card.
    var inputSource: String
    var fixedText: String
    /// Key-value parameters attached to this connection; injected as env vars into
    /// downstream scripts along this path.
    var params: [EdgeParam]

    init(id: UUID = UUID(), fromNodeID: UUID, toNodeID: UUID,
         inputSource: String = EdgeInputSource.upstream.rawValue,
         fixedText: String = "", params: [EdgeParam] = []) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.inputSource = inputSource
        self.fixedText = fixedText
        self.params = params
    }

    enum CodingKeys: String, CodingKey {
        case id, fromNodeID, toNodeID, inputSource, fixedText, params
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fromNodeID = try c.decode(UUID.self, forKey: .fromNodeID)
        toNodeID = try c.decode(UUID.self, forKey: .toNodeID)
        inputSource = try c.decodeIfPresent(String.self, forKey: .inputSource) ?? EdgeInputSource.upstream.rawValue
        fixedText = try c.decodeIfPresent(String.self, forKey: .fixedText) ?? ""
        params = try c.decodeIfPresent([EdgeParam].self, forKey: .params) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(fromNodeID, forKey: .fromNodeID)
        try c.encode(toNodeID, forKey: .toNodeID)
        try c.encode(inputSource, forKey: .inputSource)
        try c.encode(fixedText, forKey: .fixedText)
        try c.encode(params, forKey: .params)
    }

    var inputSourceKind: EdgeInputSource { EdgeInputSource.normalized(inputSource) }
    var hasCustomSettings: Bool {
        inputSourceKind != .upstream || !fixedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !params.isEmpty
    }
    var effectiveParams: [(String, String)] {
        params.compactMap { param in
            let key = param.key.trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty ? nil : (key, param.value)
        }
    }
}

struct WorkflowEnvVar: Codable, Identifiable, Equatable {
    var id: UUID
    var key: String
    var value: String
    var exportValue: Bool

    init(id: UUID = UUID(), key: String = "", value: String = "", exportValue: Bool = true) {
        self.id = id
        self.key = key
        self.value = value
        self.exportValue = exportValue
    }

    enum CodingKeys: String, CodingKey { case id, key, value, exportValue }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        exportValue = try c.decodeIfPresent(Bool.self, forKey: .exportValue) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(value, forKey: .value)
        try c.encode(exportValue, forKey: .exportValue)
    }
}

struct Workflow: Codable, Identifiable, Equatable {
    var formatVersion: Int
    var id: UUID
    var name: String
    var iconSymbol: String
    var colorName: String
    var summary: String
    var category: String
    var enabled: Bool
    var nodes: [WorkflowNode]
    var edges: [WorkflowEdge]
    /// Fixed workflow-wide environment variables injected into every script in this flow.
    var env: [WorkflowEnvVar]
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    init(formatVersion: Int = 2, id: UUID = UUID(), name: String, iconSymbol: String = "square.stack.3d.up.fill",
         colorName: String = "blue", summary: String = "", category: String = "自定义", enabled: Bool = true,
         nodes: [WorkflowNode] = [], edges: [WorkflowEdge] = [], env: [WorkflowEnvVar] = [],
         sortOrder: Int = 0, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.formatVersion = formatVersion
        self.id = id
        self.name = name
        self.iconSymbol = iconSymbol
        self.colorName = colorName
        self.summary = summary
        self.category = category
        self.enabled = enabled
        self.nodes = nodes
        self.edges = edges
        self.env = env
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, id, name, iconSymbol, colorName, summary, category, enabled
        case nodes, edges, env, sortOrder, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 2
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名 workflow"
        iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "square.stack.3d.up.fill"
        colorName = try c.decodeIfPresent(String.self, forKey: .colorName) ?? "blue"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "自定义"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        nodes = try c.decodeIfPresent([WorkflowNode].self, forKey: .nodes) ?? []
        edges = try c.decodeIfPresent([WorkflowEdge].self, forKey: .edges) ?? []
        env = try c.decodeIfPresent([WorkflowEnvVar].self, forKey: .env) ?? []
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(iconSymbol, forKey: .iconSymbol)
        try c.encode(colorName, forKey: .colorName)
        try c.encode(summary, forKey: .summary)
        try c.encode(category, forKey: .category)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(nodes, forKey: .nodes)
        try c.encode(edges, forKey: .edges)
        try c.encode(env, forKey: .env)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
    }

    var tint: NSColor {
        switch colorName {
        case "purple": return .systemPurple
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "teal": return .systemTeal
        case "indigo": return .systemIndigo
        case "pink": return .systemPink
        case "cyan": return .systemCyan
        case "red": return .systemRed
        case "gray": return .systemGray
        default: return .systemBlue
        }
    }

    var triggerNodes: [WorkflowNode] {
        nodes.filter { $0.enabled && $0.kind.isTrigger }
    }

    var quickNodes: [WorkflowNode] {
        nodes.filter { $0.enabled && $0.kind == .triggerQuick }
    }

    var primaryKeywordNode: WorkflowNode? {
        nodes.first { $0.enabled && $0.kind == .triggerKeyword && !$0.keyword.isEmpty }
    }

    var primaryKeyword: String? { primaryKeywordNode?.keyword }

    var triggerSummary: String {
        let items = triggerNodes.prefix(2).map { node -> String in
            if node.kind == .triggerKeyword { return node.keyword.isEmpty ? "关键字" : node.keyword }
            if node.kind == .triggerHotkey { return node.hotkey?.display ?? "热键" }
            if node.kind == .triggerQuick { return "快捷动作" }
            if node.kind == .triggerDoubleTap { return "双击 " + node.doubleTapKey.shortTitle }
            if node.kind == .triggerPrompt { return "唤出对话框" }
            return "默认回退"
        }
        if items.isEmpty { return "尚未添加触发卡片" }
        return items.joined(separator: " · ")
    }

    func node(_ id: UUID) -> WorkflowNode? {
        nodes.first(where: { $0.id == id })
    }

    func outgoingEdges(from id: UUID) -> [WorkflowEdge] {
        edges.filter { $0.fromNodeID == id }
    }

    func incomingEdges(to id: UUID) -> [WorkflowEdge] {
        edges.filter { $0.toNodeID == id }
    }

    func reachableNodeIDs(from start: UUID) -> Set<UUID> {
        WorkflowGraph(self).reachableNodeIDs(from: start)
    }

    func hasPaletteOutput(from triggerID: UUID) -> Bool {
        WorkflowGraph(self).hasPaletteOutput(from: triggerID)
    }

    func canConnect(from: UUID, to: UUID) -> Bool {
        guard from != to,
              let source = node(from), source.kind.hasOutput,
              let target = node(to), target.kind.hasInput else { return false }
        if edges.contains(where: { $0.fromNodeID == from && $0.toNodeID == to }) { return false }
        // Adding from -> to creates a cycle if "to" can already reach "from".
        if reachableNodeIDs(from: to).contains(from) { return false }
        return true
    }

    /// Copy suitable for exporting: variables whose `exportValue` is false keep their key
    /// (and flag) but have their value cleared so secrets stay on this machine.
    func sanitizedForExport() -> Workflow {
        var copy = self
        copy.env = env.map { variable in
            var v = variable
            if !v.exportValue { v.value = "" }
            return v
        }
        return copy
    }

    func duplicated() -> Workflow {
        var copy = self
        copy.id = UUID()
        copy.name = name + " 副本"
        copy.createdAt = Date()
        copy.updatedAt = Date()
        copy.env = env.map { variable in
            var v = variable
            v.id = UUID()
            return v
        }
        var map: [UUID: UUID] = [:]
        copy.nodes = nodes.map { node in
            var n = node
            let newID = UUID()
            map[node.id] = newID
            n.id = newID
            return n
        }
        copy.edges = edges.compactMap { edge in
            guard let from = map[edge.fromNodeID], let to = map[edge.toNodeID] else { return nil }
            var e = edge
            e.id = UUID()
            e.fromNodeID = from
            e.toNodeID = to
            e.params = edge.params.map { param in
                var p = param
                p.id = UUID()
                return p
            }
            return e
        }
        return copy
    }
}

/// An ordered adjacency index for one immutable workflow snapshot.
struct WorkflowGraph {
    let nodes: [UUID: WorkflowNode]
    let outgoing: [UUID: [WorkflowEdge]]

    init(_ workflow: Workflow) {
        nodes = Dictionary(workflow.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        outgoing = Dictionary(grouping: workflow.edges, by: \.fromNodeID)
    }

    func reachableNodeIDs(from start: UUID) -> Set<UUID> {
        var visited = Set<UUID>()
        var pending = [start]
        while let current = pending.popLast() {
            for edge in outgoing[current] ?? [] where visited.insert(edge.toNodeID).inserted {
                pending.append(edge.toNodeID)
            }
        }
        return visited
    }

    struct TriggerRequirements {
        var selection = false
        var screenshot = false
        var palette = false
    }

    /// Match WorkflowEngine's depth-first order. A join reads only its first incoming
    /// edge, and enabled terminal actions do not forward to their outgoing edges.
    func requirements(from triggerID: UUID) -> TriggerRequirements {
        var result = TriggerRequirements()
        guard let trigger = nodes[triggerID], trigger.enabled, trigger.kind.isTrigger,
              let first = outgoing[triggerID] else { return result }
        result.selection = trigger.inputSourceKind == .selection
        var visited = Set<UUID>()
        var pending = Array(first.reversed())
        while let edge = pending.popLast() {
            guard let node = nodes[edge.toNodeID], visited.insert(node.id).inserted,
                  !node.kind.isTrigger else { continue }
            if edge.inputSourceKind == .selection { result.selection = true }
            if node.enabled {
                switch node.kind {
                case .outputPalette:
                    result.palette = true
                    continue
                case .copyToClipboard where !node.passThrough:
                    continue
                case .screenshot:
                    result.screenshot = true
                default:
                    break
                }
            }
            if let next = outgoing[node.id] { pending.append(contentsOf: next.reversed()) }
        }
        return result
    }

    func hasPaletteOutput(from triggerID: UUID) -> Bool {
        requirements(from: triggerID).palette
    }
}
