import SwiftUI

struct WorkbenchInspector: View {
    @ObservedObject var model: WorkbenchModel

    @ViewBuilder
    var body: some View {
        if let edgeBinding = model.selectedEdgeBinding, let workflowBinding = model.selectedWorkflowBinding {
            EdgeInspectorView(edge: edgeBinding, workflow: workflowBinding, model: model)
                .id(edgeBinding.wrappedValue.id)
        } else if model.selectedNodeIDs.count > 1, let workflowBinding = model.selectedWorkflowBinding {
            MultiSelectionInspectorView(workflow: workflowBinding, model: model)
        } else if let nodeBinding = model.selectedNodeBinding, let workflowBinding = model.selectedWorkflowBinding {
            NodeInspectorView(node: nodeBinding, workflow: workflowBinding, model: model)
                .id(nodeBinding.wrappedValue.id)
        } else if let workflowBinding = model.selectedWorkflowBinding {
            WorkflowInspectorView(workflow: workflowBinding, model: model)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "sidebar.right").font(.system(size: 26)).foregroundColor(.secondary)
                Text("这里显示 workflow 或卡片的设置").font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}

// MARK: - Multi-selection inspector

private struct MultiSelectionInspectorView: View {
    @Binding var workflow: Workflow
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var cardClipboard = CardClipboard.shared

    private var selectedNodes: [WorkflowNode] {
        workflow.nodes.filter { model.selectedNodeIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.20)).frame(width: 38, height: 38)
                        Image(systemName: "square.on.square").font(.system(size: 17, weight: .semibold)).foregroundColor(.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已选 \(selectedNodes.count) 张卡片").font(.system(size: 14, weight: .semibold))
                        Text("在「\(workflow.name)」中").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                }
                Text("可以一起拖动、复制、剪切、创建副本或删除。按 ⌘C 复制后切换到另一个 workflow，再按 ⌘V 粘贴，就能把不同 flow 的片段整合起来；粘贴时会保留选中卡片之间的内部连线，并自动复制这些卡片引用的包内脚本/资源（连线的传入来源与键值参数会随内部连线一起复制）。")
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { model.copySelectedNodes() } label: { Label("复制 ⌘C", systemImage: "doc.on.doc") }
                    Button { model.cutSelectedNodes() } label: { Label("剪切 ⌘X", systemImage: "scissors") }
                    Button { model.duplicateSelectedNodes() } label: { Label("副本 ⌘D", systemImage: "plus.square.on.square") }
                }
                HStack(spacing: 8) {
                    Button { model.pasteNodes() } label: {
                        Label(cardClipboard.payload.map { "粘贴 \($0.nodes.count) 张卡片 ⌘V" } ?? "粘贴 ⌘V", systemImage: "doc.on.clipboard")
                    }
                    .disabled(cardClipboard.payload == nil)
                    Button(role: .destructive) { model.deleteSelectedNodes() } label: { Label("删除 ⌫", systemImage: "trash") }
                }
                if let payload = cardClipboard.payload {
                    Text("剪贴板：\(payload.nodes.count) 张卡片 · \(payload.edges.count) 条内部连线 · 来自「\(payload.sourceWorkflowName)」" + (payload.resources.isEmpty ? "" : " · \(payload.resources.count) 个包内资源"))
                        .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text("已选卡片").font(.system(size: 13, weight: .semibold))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(selectedNodes) { node in
                        HStack(spacing: 6) {
                            Image(systemName: node.displayIcon)
                                .font(.system(size: 11)).foregroundColor(Color(nsColor: node.kind.category.tint)).frame(width: 16)
                            Text(node.displayTitle).font(.caption).lineLimit(1)
                            Spacer()
                            Text(node.kind.title).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                Button("取消选择") { model.clearSelection() }
                    .font(.caption)
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Workflow inspector (no node selected)

private struct WorkflowInspectorView: View {
    @Binding var workflow: Workflow
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var cardClipboard = CardClipboard.shared

    var body: some View {
        let _ = model.bundleRevision
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Workflow 设置").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Toggle("启用", isOn: $workflow.enabled).toggleStyle(.switch).controlSize(.small)
                }
                if let payload = cardClipboard.payload {
                    Button {
                        model.pasteNodes()
                    } label: {
                        Label("粘贴 \(payload.nodes.count) 张卡片到当前 workflow（来自「\(payload.sourceWorkflowName)」）", systemImage: "doc.on.clipboard")
                            .font(.caption)
                    }
                    .help("⌘V：保留复制卡片之间的连线，并带上它们引用的包内脚本/资源")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("名称").font(.caption).foregroundColor(.secondary)
                    TextField("workflow 名称", text: $workflow.name).textFieldStyle(.roundedBorder)
                    Text("简介").font(.caption).foregroundColor(.secondary)
                    TextField("显示在快捷动作副标题里", text: $workflow.summary).textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SF Symbol 图标").font(.caption).foregroundColor(.secondary)
                            TextField("icon", text: $workflow.iconSymbol).textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("颜色").font(.caption).foregroundColor(.secondary)
                            Picker("", selection: $workflow.colorName) {
                                ForEach(Workflow.colorNames, id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().frame(width: 100)
                        }
                    }
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("分类").font(.caption).foregroundColor(.secondary)
                            TextField("分类", text: $workflow.category).textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("排序").font(.caption).foregroundColor(.secondary)
                            Text("#\(workflow.sortOrder + 1)").font(.system(size: 12, design: .monospaced)).padding(.top, 4)
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("自定义图标").font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 10) {
                        if let icon = model.iconImage(for: workflow.id) {
                            Image(nsImage: icon).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 9))
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9).fill(workflow.swiftUIColor.opacity(0.18)).frame(width: 42, height: 42)
                                Image(systemName: workflow.iconSymbol).font(.system(size: 18, weight: .semibold)).foregroundColor(workflow.swiftUIColor)
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Button("选择图标图片…") { model.chooseIconImage() }
                            if model.iconImage(for: workflow.id) != nil {
                                Button("移除自定义图标") { model.removeCustomIcon() }.font(.caption)
                            }
                            Text("保存在包内 icon.png（256px）").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("资源包").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("添加资源…") { model.chooseResources() }.font(.caption)
                        Button("显示包") { model.revealBundle() }.font(.caption)
                    }
                    Text("\(WorkflowStore.bundleExtension) · \(workflow.nodes.count) 张卡片 · \(workflow.edges.count) 条连线")
                        .font(.caption).foregroundColor(.secondary)
                    Text(model.packagePath)
                        .font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                    if model.resources.isEmpty {
                        Text("还没有资源文件。scripts/、resources/、bin/ 里的文件会跟着 workflow 包一起导出；脚本卡片可以引用包内 scripts/foo.sh 或 bin/tool。")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.resources, id: \.self) { path in
                                HStack(spacing: 6) {
                                    Image(systemName: resourceIcon(path)).foregroundColor(.accentColor).font(.system(size: 11))
                                    Text(path).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("固定环境变量（整个 flow 通用）").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("编辑环境变量…") { model.editEnvironment() }.font(.caption)
                    }
                    if workflow.env.isEmpty {
                        Text("这个 workflow 还没有固定环境变量。点「编辑环境变量…」添加任意多个 KEY = VALUE；该 flow 内所有脚本都能用 $KEY 读取。单条线专用参数请点击连线中间的按钮设置。")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(workflow.env) { variable in
                                HStack(spacing: 6) {
                                    Image(systemName: "key.fill").font(.system(size: 10)).foregroundColor(.accentColor)
                                    Text(variable.key.isEmpty ? "（未命名）" : variable.key)
                                        .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                                    Spacer()
                                    Image(systemName: variable.exportValue ? "square.and.arrow.up" : "lock.fill")
                                        .font(.system(size: 10)).foregroundColor(.secondary)
                                    Text(variable.exportValue ? "导出包含值" : "导出不含值")
                                        .font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                    }
                    Text("优先级：连线键值参数 > workflow 固定环境变量 > 系统环境变量；NICIAS_* 为保留变量，始终最高。")
                        .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("怎么搭流程").font(.system(size: 12, weight: .semibold))
                    Text("1. 点上方「添加卡片」，只有四个大类：热键触发 / 关键词触发 / 脚本执行 / 结果。")
                    Text("2. 把卡片从左到右连起来：从右侧圆点拖到下一张卡片左侧圆点。")
                    Text("3. 点击连线中间的 + / 结按钮，可以设置这条线传入「上个卡片生成的内容 / 剪贴板 / macOS 选中文字 / 固定文本 / 空」，还可以附加任意键值对参数，脚本里用 $KEY 读取。")
                    Text("4. 每张卡片都可以单独设置 icon；触发器的 icon 也会显示在唤出的面板输入框前面。")
                }
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func resourceIcon(_ path: String) -> String {
        if path.hasPrefix("bin/") { return "gearshape.2.fill" }
        if path.hasPrefix("scripts/") { return "terminal.fill" }
        let ext = (path as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "heic", "icns"].contains(ext) { return "photo.fill" }
        return "doc.fill"
    }
}

// MARK: - Edge inspector (connection selected)

private struct EdgeInspectorView: View {
    @Binding var edge: WorkflowEdge
    @Binding var workflow: Workflow
    @ObservedObject var model: WorkbenchModel

    private var sourceNode: WorkflowNode? { workflow.node(edge.fromNodeID) }
    private var sourceTitle: String { sourceNode?.displayTitle ?? "未知卡片" }
    private var targetTitle: String { workflow.node(edge.toNodeID)?.displayTitle ?? "未知卡片" }
    private var sourceProducesContent: Bool { sourceNode?.producesTriggerContent ?? true }
    private var availableSources: [EdgeInputSource] {
        EdgeInputSource.allCases.filter { $0 != .upstream || sourceProducesContent }
    }
    private var sourceNeedsInputWarning: Bool {
        guard let node = sourceNode else { return false }
        return node.kind.isTrigger && !sourceProducesContent
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.16)).frame(width: 38, height: 38)
                        Image(systemName: edge.hasCustomSettings ? "slider.horizontal.3" : "plus")
                            .font(.system(size: 16, weight: .semibold)).foregroundColor(.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("连线设置").font(.system(size: 13, weight: .semibold))
                        Text("\(sourceTitle) → \(targetTitle)").font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button(role: .destructive) { model.deleteSelectedEdge() } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("删除这条连线（也可以按 Delete）")
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("传入下一张卡片的内容").font(.system(size: 13, weight: .semibold))
                    Picker("传入来源", selection: Binding<EdgeInputSource>(
                        get: {
                            let current = edge.inputSourceKind
                            if !sourceProducesContent && current == .upstream { return EdgeInputSource.empty }
                            return current
                        },
                        set: { edge.inputSource = $0.rawValue }
                    )) {
                        ForEach(availableSources) { source in
                            Text(source.title).tag(source)
                        }
                    }
                    if sourceNeedsInputWarning {
                        Text("「\(sourceTitle)」是直接触发的全局热键，本身不生成内容，所以不能选「上个卡片生成的内容」。请选择剪贴板 / 剪贴板图片 / 选中文字 / 固定文本，或者改用「唤出对话框」或「关键词」触发卡片。")
                            .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(edge.inputSourceKind.detail)
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        if sourceNode?.kind == .triggerPrompt {
                            Text("当前来源是「唤出对话框」：选「上个卡片生成的内容」会传面板里输入的文字。")
                                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if edge.inputSourceKind == .fixedText {
                        Text("固定文本").font(.caption).foregroundColor(.secondary)
                        TextField("这条线始终传入这段文本", text: $edge.fixedText, axis: .vertical)
                            .lineLimit(2...6)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("键值参数").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button {
                            edge.params.append(EdgeParam())
                        } label: {
                            Label("添加参数", systemImage: "plus.circle")
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    Text("走这条线时设置的参数会沿路径一直传给后面的脚本，并会穿透截图、读取剪贴板等不消费参数的卡片；脚本里用 $KEY 或 $K 的 JSON 读取。后面连线再次设置同名键时，以更靠后的值为准。")
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    if edge.params.isEmpty {
                        Text("还没有参数。点「添加参数」自由增加任意多个键值对。")
                            .font(.caption2).foregroundColor(.secondary)
                    } else {
                        ForEach($edge.params) { $param in
                            HStack(spacing: 6) {
                                TextField("KEY", text: $param.key)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                                Text("=").foregroundColor(.secondary)
                                TextField("VALUE", text: $param.value)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                                Button {
                                    edge.params.removeAll { $0.id == param.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("删除这个参数")
                            }
                        }
                    }
                    Text("NICIAS_INPUT / NICIAS_QUERY / NICIAS_SELECTION / NICIAS_CLIPBOARD / NICIAS_WORKFLOW / NICIAS_BUNDLE / NICIAS_PARAMS 为保留变量；同名键会被保留变量覆盖。")
                        .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Button(role: .destructive) {
                    model.deleteSelectedEdge()
                } label: {
                    Label("删除这条连线", systemImage: "trash")
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
