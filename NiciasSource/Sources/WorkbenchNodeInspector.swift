import SwiftUI

// MARK: - Node inspector (node selected)

struct NodeInspectorView: View {
    @Binding var node: WorkflowNode
    @Binding var workflow: Workflow
    @ObservedObject var model: WorkbenchModel
    @StateObject private var iconPicker = NodeIconPickerState()

    private var accent: Color { Color(nsColor: node.kind.category.tint) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(accent.opacity(0.18)).frame(width: 38, height: 38)
                        Image(systemName: node.displayIcon).font(.system(size: 17, weight: .semibold)).foregroundColor(accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.kind.category.title + " · " + node.kind.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text("卡片设置").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("启用", isOn: $node.enabled).toggleStyle(.switch).controlSize(.small)
                }
                TextField(node.kind == .triggerKeyword ? "卡片名称 / 面板条目 Title（可选，支持 **粗体** 等富文本）" : "卡片名称（可选，默认使用类型名）", text: $node.title).textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    Text(node.kind == .triggerKeyword || node.kind == .triggerDefault ? "卡片 / 面板条目图标" : "卡片图标").font(.caption).foregroundColor(.secondary)
                    Text(node.displayIcon).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary).lineLimit(1)
                    Spacer()
                    Button {
                        iconPicker.showing = true
                    } label: {
                        Label("选择图标…", systemImage: "square.grid.2x2")
                            .font(.caption)
                    }
                    .popover(isPresented: $iconPicker.showing, arrowEdge: .trailing) {
                        NodeIconPickerView(node: $node, state: iconPicker)
                    }
                }
                Divider()
                parameters
                delaySection
                Text(node.kind.help)
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                connections
                Divider()
                HStack(spacing: 8) {
                    Button {
                        model.ensureSelected(node.id)
                        model.copySelectedNodes()
                    } label: { Label("复制 ⌘C", systemImage: "doc.on.doc") }
                    Button {
                        model.ensureSelected(node.id)
                        model.duplicateSelectedNodes()
                    } label: { Label("副本 ⌘D", systemImage: "plus.square.on.square") }
                }
                Button(role: .destructive) {
                    model.ensureSelected(node.id)
                    model.deleteSelectedNodes()
                } label: {
                    Label("删除这张卡片", systemImage: "trash")
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var parameters: some View {
        switch node.kind {
        case .triggerKeyword:
            VStack(alignment: .leading, spacing: 8) {
                Text("关键词").font(.caption).foregroundColor(.secondary)
                TextField("例如 oot", text: $node.keyword).textFieldStyle(.roundedBorder)
                Toggle("需要输入参数（为空时只显示面板条目作为用法提示）", isOn: $node.requiresArgument).toggleStyle(.checkbox)
                Text("在面板里输入这个关键词时，会生成一条可选条目：Title 使用上方「卡片名称」，图标使用上方「卡片 / 面板条目图标」，Title 支持 **粗体**、*斜体*、`代码`、{icon:sf.symbol} 等富文本标记；下方可以自定义两个副标题。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Subtitle1（左下；留空自动显示触发说明）", text: $node.value).textFieldStyle(.roundedBorder)
                TextField("Subtitle2（右下，可选）", text: $node.value2).textFieldStyle(.roundedBorder)
                Text("输出：关键词后面输入的文本（关闭「需要输入参数」时不传参数；关键词本身不会传给脚本）。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .triggerHotkey:
            VStack(alignment: .leading, spacing: 8) {
                Text("全局快捷键").font(.caption).foregroundColor(.secondary)
                HotKeyRecorder(combo: $node.hotkey).frame(width: 190, height: 26)
                Text("点击后按下新快捷键；Delete 清除。热键可以直接接数据卡片，也可以在这里设置输入来源。要设置双击 Option / Command / Control / Shift，请添加一张「双击修饰键」触发卡片。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                triggerInputOptions
            }
        case .triggerQuick:
            VStack(alignment: .leading, spacing: 8) {
                Text("这个触发卡片会出现在空面板和菜单栏「快捷运行」里；上面的卡片名称会显示为快捷动作标签。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                triggerInputOptions
            }
        case .triggerDoubleTap:
            VStack(alignment: .leading, spacing: 8) {
                Picker("双击按键", selection: Binding(
                    get: { DoubleTapKey.normalized(node.option).rawValue },
                    set: { node.option = $0 }
                )) {
                    ForEach(DoubleTapKey.allCases) { key in
                        Text(key.title).tag(key.rawValue)
                    }
                }
                Text("同一时间只会有排序最靠前的启用 workflow 响应；需要辅助功能权限。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                triggerInputOptions
            }
        case .triggerPrompt:
            VStack(alignment: .leading, spacing: 8) {
                Text("呼出对话框的全局快捷键").font(.caption).foregroundColor(.secondary)
                HotKeyRecorder(combo: $node.hotkey).frame(width: 190, height: 26)
                Text("按下热键会打开无前缀输入框；停止输入「延迟」秒后自动运行（延迟设 0 则按回车运行）。输出是面板里输入的内容，向右连线可以用「上个卡片生成的内容」传给下一张卡片。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .triggerDefault:
            VStack(alignment: .leading, spacing: 6) {
                Text("这是一张可选的兜底触发卡片：当面板输入既不是保留命令、也没有匹配任何关键词触发卡片时，才由它接管，并把整段输入原样传给后面的卡片。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("注意：它会优先于设置中的默认结果；普通流程一般不需要添加它。")
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                Divider()
                TextField("面板条目 Title（留空 = 执行：workflow 名称）", text: $node.title).textFieldStyle(.roundedBorder)
                TextField("面板条目 Subtitle1（左下，可选）", text: $node.value).textFieldStyle(.roundedBorder)
                TextField("面板条目 Subtitle2（右下，可选）", text: $node.value2).textFieldStyle(.roundedBorder)
                Text("如果这条流有「显示到面板」结果输出，会直接展示结果；否则在面板里生成这条可执行条目，按回车运行。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .screenshot:
            Text("动作卡片：调起系统框选截图（需要屏幕录制权限），把截图保存为临时 PNG 文件，并把文件路径作为上游内容传给后面的卡片——脚本中用 $A 读取。连线上设置的键值参数会穿透这张卡片继续传给后续脚本。")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        case .appleMusic:
            VStack(alignment: .leading, spacing: 8) {
                Picker("子动作", selection: Binding(
                    get: { node.appleMusicAction.rawValue },
                    set: { node.option = $0 }
                )) {
                    ForEach(AppleMusicAction.allCases) { action in
                        Label(action.title, systemImage: action.icon).tag(action.rawValue)
                    }
                }
                Text("在系统「音乐」App 中执行选中的动作。上游内容与连线参数会原样透传，方便连续接多张 Apple Music 动作卡片，或接「显示通知」等卡片。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("首次执行时 macOS 会询问是否允许 Nicias 控制「音乐」，请到 系统设置 → 隐私与安全性 → 自动化 中允许；如果之前拒绝过，需要在那里重新打开。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .shell:
            VStack(alignment: .leading, spacing: 8) {
                Text("命令行 / Shell 脚本（在 workflow 包根目录用 /bin/zsh -lc 执行，stdout 作为输出）")
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("示例：python3 ./scripts/foo.py $A $K   ·   python3 ./scripts/foo.py $A   ·   ./bin/my-go-tool $A $K")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("$A = 传进来的内容（文本，或图片临时 PNG 的路径）；$K = 上一条线键值对组成的 JSON 字典（没有键值对时可以不用写 $K）。zsh 里不加引号也会作为单个参数传入。另外仍可用 $NICIAS_INPUT / $NICIAS_INPUT_FILE / $NICIAS_INPUT_TYPE / $API_KEY。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $node.value)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 180)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
            }
        case .scriptFile:
            VStack(alignment: .leading, spacing: 8) {
                Text("workflow 包内脚本 / 可执行文件（相对包根目录）").font(.caption).foregroundColor(.secondary)
                TextField("例如 scripts/foo.sh 或 bin/tool", text: $node.file).textFieldStyle(.roundedBorder)
                if !node.file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let file = WorkflowResourceID(workflowID: workflow.id, relativePath: node.file)
                    BundleResourceTextEditor(model: model, file: file)
                        .id(file)
                } else {
                    Text("在右侧 Workflow 设置 → 添加资源… 把脚本放进包内，或填写包内已有相对路径。")
                        .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("可直接运行脚本文件：.py 用 python3，.rb 用 ruby，.sh/.zsh 用 zsh，可执行文件（Go/Rust 编译产物）直接运行。同样读取 $A（输入）、$K（连线键值对 JSON 字典）、$NICIAS_INPUT_FILE 和 $KEY。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .copyToClipboard:
            VStack(alignment: .leading, spacing: 6) {
                TextField("复制内容模板（留空 = {input}）", text: $node.value).textFieldStyle(.roundedBorder)
                Toggle("透传 output（把复制后的文本继续传给后面的卡片）", isOn: $node.passThrough).toggleStyle(.switch).controlSize(.small)
                Text(node.passThrough
                     ? "复制的内容会作为 output 继续传给下一张卡片，例如可以接「显示通知」来提示复制了什么。"
                     : "已关闭透传：复制完成后这条分支就停止，不再执行后面的卡片。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .showNotification:
            VStack(alignment: .leading, spacing: 6) {
                TextField("标题模板（留空 = workflow 名称）", text: $node.value).textFieldStyle(.roundedBorder)
                TextField("内容模板（留空 = {input}）", text: $node.value2).textFieldStyle(.roundedBorder)
                Text("接在「复制到剪贴板」后面时，内容留空就会显示复制出的文本（过长会截断）。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .speak:
            TextField("朗读内容模板（留空 = {input}）", text: $node.value).textFieldStyle(.roundedBorder)
        case .openURL:
            TextField("URL 模板", text: $node.value).textFieldStyle(.roundedBorder)
        case .outputPalette:
            Text("把上游内容显示到面板：纯文本直接显示；脚本输出的 JSON 数组 / 对象会自动展开成一条条结果，按回车复制，⇧↵ 预览。")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var triggerInputOptions: some View {
        let source = TriggerInputSource.normalized(node.inputSource)
        let options = TriggerInputSource.allCases.filter { $0 != .paletteInput || source == .paletteInput }
        VStack(alignment: .leading, spacing: 5) {
            Picker("输入来源", selection: Binding(
                get: { TriggerInputSource.normalized(node.inputSource) },
                set: { newValue in
                    node.inputSource = newValue == TriggerInputSource.none ? "" : newValue.rawValue
                    if newValue == .paletteInput && node.delay <= 0 { node.delay = 0.5 }
                }
            )) {
                ForEach(options) { item in
                    Text(item.title).tag(item)
                }
            }
            Text(source.detail)
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if source != .paletteInput {
                Text("如果想让这个快捷键先弹出输入框再运行，请改用「唤出对话框」触发卡片。")
                    .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var delaySection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("延迟（秒）").font(.caption).foregroundColor(.secondary)
                TextField("0", value: $node.delay, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 78)
                if node.delay > 0 {
                    Button("清零") { node.delay = 0 }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                Spacer()
            }
            Text(delayCaption)
                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var delayCaption: String {
        let source = TriggerInputSource.normalized(node.inputSource)
        if node.kind.isTrigger && source == .paletteInput {
            return "面板输入模式：停止输入这么多秒后自动运行；设为 0 则按回车才运行。"
        }
        if node.kind.isTrigger {
            return "触发后等待这么多秒再读取输入 / 开始执行（0 = 立即）。"
        }
        return "这张卡片执行前等待这么多秒（0 = 不等待）。"
    }

    private var connections: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("连线").font(.system(size: 13, weight: .semibold))
            let incoming = workflow.incomingEdges(to: node.id)
            let outgoing = workflow.outgoingEdges(from: node.id)
            if incoming.isEmpty && outgoing.isEmpty {
                Text("还没有连线。从其他卡片右侧圆点拖线到本卡片左侧圆点，或从本卡片右侧圆点拖到另一张卡片。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !incoming.isEmpty {
                Text("输入（来自）").font(.caption).foregroundColor(.secondary)
                ForEach(incoming) { edge in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundColor(.secondary)
                        Text(workflow.node(edge.fromNodeID)?.displayTitle ?? "未知卡片").font(.caption).lineLimit(1)
                        Spacer()
                        Button { model.removeEdge(workflowID: workflow.id, edgeID: edge.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }.buttonStyle(.plain).help("断开这条连线")
                    }
                }
            }
            if !outgoing.isEmpty {
                Text("输出（去往）").font(.caption).foregroundColor(.secondary)
                ForEach(outgoing) { edge in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundColor(.secondary)
                        Text(workflow.node(edge.toNodeID)?.displayTitle ?? "未知卡片").font(.caption).lineLimit(1)
                        Spacer()
                        Button { model.removeEdge(workflowID: workflow.id, edgeID: edge.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }.buttonStyle(.plain).help("断开这条连线")
                    }
                }
            }
        }
    }
}

// MARK: - Node icon picker

@MainActor
final class NodeIconPickerState: ObservableObject {
    @Published var showing = false
    @Published var search = ""
}

private struct NodeIconPickerView: View {
    @Binding var node: WorkflowNode
    @ObservedObject var state: NodeIconPickerState

    private static let presetSymbols: [String] = [
        "command", "option", "keyboard", "text.cursor", "magnifyingglass", "folder", "folder.fill",
        "doc.text", "doc.text.fill", "doc.on.doc", "terminal.fill", "chevron.left.forwardslash.chevron.right",
        "curlybraces", "number", "function", "gearshape.fill", "wrench.and.screwdriver.fill", "hammer.fill",
        "sparkles", "wand.and.stars", "bolt.fill", "star.fill", "heart.fill", "flag.fill", "bell.fill",
        "envelope.fill", "link", "globe", "safari.fill", "cloud.fill", "tray.fill", "archivebox.fill",
        "book.fill", "books.vertical.fill", "bookmark.fill", "pencil", "square.and.pencil", "scissors",
        "paperclip", "camera.fill", "photo.fill", "mic.fill", "speaker.wave.2.fill", "play.fill",
        "pause.fill", "stop.fill", "forward.fill", "arrow.right.circle.fill", "arrow.turn.down.right",
        "arrow.triangle.branch", "checkmark.circle.fill", "exclamationmark.triangle.fill", "questionmark.circle",
        "info.circle.fill", "lock.fill", "key.fill", "shield.fill", "person.fill", "person.2.fill",
        "house.fill", "building.columns.fill", "cart.fill", "creditcard.fill", "gift.fill", "clock.fill",
        "calendar", "alarm.fill", "map.fill", "location.fill", "car.fill", "airplane", "cup.and.saucer.fill",
        "fork.knife", "leaf.fill", "sun.max.fill", "moon.fill", "cloud.sun.fill", "umbrella.fill", "flame.fill",
        "drop.fill", "snowflake", "waveform", "music.note", "film.fill", "tv.fill", "gamecontroller.fill",
        "puzzlepiece.fill", "cube.fill", "shippingbox.fill", "cpu", "memorychip", "externaldrive.fill",
        "display", "desktopcomputer", "laptopcomputer", "iphone", "ipad", "apple.logo", "swift",
        "chart.bar.fill", "list.bullet", "list.number", "checklist", "tablecells", "rectangle.grid.2x2.fill",
        "square.stack.3d.up.fill", "rectangle.on.rectangle", "cursorarrow.rays", "hand.tap.fill", "eye.fill",
        "ear.fill", "brain.head.profile", "lightbulb.fill", "paintpalette.fill", "pawprint.fill", "ladybug.fill",
        "bird.fill", "fish.fill", "tortoise.fill", "hare.fill", "dollarsign.circle.fill", "yensign.circle.fill",
        "chart.pie.fill", "printer.fill", "wifi", "antenna.radiowaves.left.and.right", "battery.100",
        "power", "togglepower", "switch.2", "slider.horizontal.3", "line.3.horizontal.decrease"
    ]

    private var filtered: [String] {
        let q = state.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Self.presetSymbols }
        return Self.presetSymbols.filter { $0.lowercased().contains(q) }
    }

    private let columns = [GridItem(.adaptive(minimum: 34), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("选择卡片图标").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("恢复默认") {
                    node.iconSymbol = ""
                    state.showing = false
                }
                .font(.caption)
            }
            TextField("搜索或输入 SF Symbol 名称", text: $state.search)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            if let custom = trimmedCustom, !Self.presetSymbols.contains(custom), !state.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    node.iconSymbol = custom
                    state.showing = false
                } label: {
                    Label("使用「\(custom)」", systemImage: NSImage(systemSymbolName: custom, accessibilityDescription: nil) != nil ? custom : "questionmark.square.dashed")
                        .font(.caption)
                }
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(filtered, id: \.self) { symbol in
                        Button {
                            node.iconSymbol = symbol
                            state.showing = false
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 32, height: 32)
                                .foregroundColor(node.iconSymbol == symbol ? .white : .primary)
                                .background(RoundedRectangle(cornerRadius: 7)
                                    .fill(node.iconSymbol == symbol ? Color.accentColor : Color(nsColor: .controlBackgroundColor)))
                        }
                        .buttonStyle(.plain)
                        .help(symbol)
                    }
                }
                .padding(2)
            }
            .frame(height: 250)
            Text("当前：\(node.displayIcon)")
                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(12)
        .frame(width: 320)
    }

    private var trimmedCustom: String? {
        let q = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !q.contains(" ") else { return nil }
        return q
    }
}
