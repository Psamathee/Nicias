import SwiftUI

extension Workflow {
    static let colorNames = ["blue", "purple", "green", "orange", "teal", "indigo", "pink", "cyan", "red", "gray"]

    var swiftUIColor: Color { Color(nsColor: tint) }
}

// MARK: - Root view

struct WorkbenchView: View {
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var cardClipboard = CardClipboard.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 250)
                Divider()
                centerPane
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                WorkbenchInspector(model: model)
                    .id(model.selectedID)
                    .frame(width: 340)
            }
            Divider()
            WorkbenchTerminal(model: model)
            Divider()
            footer
        }
        .frame(minWidth: 1180, minHeight: 720)
        .overlay {
            if model.dropCount > 0 {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5])))
                        .padding(9)
                    Label("松开以导入 \(model.dropCount) 个工作流", systemImage: "square.and.arrow.down")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 22).padding(.vertical, 16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(item: $model.environmentTarget) { target in
            WorkflowEnvironmentEditorView(workbench: model, workflow: target, onClose: { model.environmentTarget = nil })
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        _ = model.bundleRevision
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nicias 工作台").font(.system(size: 20, weight: .bold))
                let enabled = model.workflows.filter { $0.enabled }.count
                Text("\(enabled)/\(model.workflows.count) 个启用 · 改动自动保存并生效")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            Divider()

            if model.workflows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.slash").font(.system(size: 28)).foregroundColor(.secondary)
                    Text("还没有 workflow").font(.headline)
                    Text("新建工作流，或拖入一个或多个 .nicias 包。")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.workflows) { workflow in
                            WorkflowRow(workflow: model.workflowBinding(workflow),
                                        iconImage: model.iconImage(for: workflow.id),
                                        selected: model.selectedID == workflow.id) {
                                model.selectedID = workflow.id
                            }
                        }
                    }
                    .padding(8)
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: { model.addWorkflow() }) { Label("新建", systemImage: "plus") }
                    Button(action: { model.duplicateSelected() }) { Label("复制", systemImage: "plus.square.on.square") }
                        .disabled(model.selectedID == nil)
                    Spacer()
                }
                HStack(spacing: 8) {
                    Button(action: { model.chooseImportFiles() }) { Label("导入…", systemImage: "square.and.arrow.down") }
                        .disabled(model.importTask != nil)
                    Button(action: { model.exportSelected() }) { Label("导出…", systemImage: "square.and.arrow.up") }
                        .disabled(model.selectedID == nil)
                    Button(action: { model.onExtract?() }) { Label("解压…", systemImage: "archivebox") }
                        .help("解压 .nicias 单文件归档到同目录同名文件夹")
                    Spacer()
                }
                HStack(spacing: 8) {
                    Button(action: { model.moveSelected(by: -1) }) { Image(systemName: "arrow.up") }
                        .disabled(!canMove(-1)).help("上移（影响双击修饰键、关键字冲突与快捷动作顺序）")
                    Button(action: { model.moveSelected(by: 1) }) { Image(systemName: "arrow.down") }
                        .disabled(!canMove(1)).help("下移")
                    Spacer()
                    Button(role: .destructive, action: { model.deleteSelected() }) { Image(systemName: "trash") }
                        .disabled(model.selectedID == nil).help("删除选中的 workflow 及其资源包")
                }
                Text("可将一个或多个 .nicias 包拖入工作台。")
                    .font(.system(size: 10.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func canMove(_ delta: Int) -> Bool {
        guard let id = model.selectedID, let index = model.workflows.firstIndex(where: { $0.id == id }) else { return false }
        return model.workflows.indices.contains(index + delta)
    }

    // MARK: Center canvas

    @ViewBuilder
    private var centerPane: some View {
        if let binding = model.selectedWorkflowBinding {
            VStack(spacing: 0) {
                canvasToolbar
                Divider()
                GraphCanvasView(workflow: binding.wrappedValue, model: model)
                    .id(binding.wrappedValue.id)
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 4) {
                            Button { model.adjustCanvasZoom(by: -0.1) } label: {
                                Image(systemName: "minus").frame(width: 22, height: 22)
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.canvasZoom <= WorkbenchModel.minCanvasZoom + 0.001)
                            .help("缩小画布（⌘-）")
                            Button { model.resetCanvasZoom() } label: {
                                Text("\(Int((model.canvasZoom * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .frame(minWidth: 44)
                            }
                            .buttonStyle(.borderless)
                            .help("恢复 100%（⌘0）")
                            Button { model.adjustCanvasZoom(by: 0.1) } label: {
                                Image(systemName: "plus").frame(width: 22, height: 22)
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.canvasZoom >= WorkbenchModel.maxCanvasZoom - 0.001)
                            .help("放大画布（⌘+）")
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .padding(18)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Menu {
                            addCardMenuContent
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 46, height: 46)
                                .background(Circle().fill(Color.accentColor))
                                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                                .shadow(color: Color.black.opacity(0.30), radius: 6, x: 0, y: 2)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .padding(18)
                        .help("新建卡片（也可以在画布空白处右键）")
                    }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill").font(.system(size: 34)).foregroundColor(.secondary)
                Text("选择左侧的 workflow，或新建一个空白画布").font(.headline)
                Text("在工作台里可以自由拖动卡片、从右侧圆点拖线到下一张卡片的左侧圆点，组建任意长的流程。")
                    .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    @ViewBuilder
    private var addCardMenuContent: some View {
        ForEach(NodeCategory.allCases, id: \.self) { category in
            let kinds = NodeKind.catalogKinds.filter { $0.category == category }
            if !kinds.isEmpty {
                Section(category.title) {
                    ForEach(kinds) { kind in
                        if kind == .appleMusic {
                            Menu {
                                ForEach(AppleMusicAction.allCases) { action in
                                    Button {
                                        model.addNode(kind: .appleMusic, option: action.rawValue)
                                    } label: {
                                        Label(action.title, systemImage: action.icon)
                                    }
                                }
                            } label: {
                                Label(kind.title, systemImage: kind.icon)
                            }
                        } else {
                            Button {
                                model.addNode(kind: kind)
                            } label: {
                                Label(kind.title, systemImage: kind.icon)
                            }
                        }
                    }
                }
            }
        }
    }

    private var canvasToolbar: some View {
        HStack(spacing: 10) {
            Menu {
                addCardMenuContent
            } label: {
                Label("添加卡片", systemImage: "plus.circle.fill")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button { model.chooseResources() } label: { Label("添加资源…", systemImage: "paperclip") }
                .buttonStyle(.borderless)
                .help("把脚本/资源/可执行文件复制进当前 workflow 资源包")
            Divider().frame(height: 16)
            Button { model.copySelectedNodes() } label: { Label("复制", systemImage: "doc.on.doc") }
                .buttonStyle(.borderless)
                .disabled(model.selectedNodeIDs.isEmpty)
                .help("复制已选卡片和它们之间的连线（⌘C）；切换 workflow 后可以粘贴")
            Button { model.pasteNodes() } label: {
                Label(cardClipboard.count > 0 ? "粘贴 \(cardClipboard.count)" : "粘贴", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.borderless)
            .disabled(cardClipboard.payload == nil || model.selectedID == nil)
            .help(cardClipboard.payload.map { "粘贴 \($0.nodes.count) 张卡片到当前 workflow（⌘V，来自「\($0.sourceWorkflowName)」）" } ?? "剪贴板里还没有复制的卡片")
            Button { model.duplicateSelectedNodes() } label: { Label("副本", systemImage: "plus.square.on.square") }
                .buttonStyle(.borderless)
                .disabled(model.selectedNodeIDs.isEmpty)
                .help("在当前 workflow 里创建已选卡片的副本（⌘D）")
            Button { model.deleteSelectedNodes() } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(model.selectedNodeIDs.isEmpty)
                .help("删除已选卡片及相连的连线（⌫）")
            Spacer()
            if let workflow = model.workflows.first(where: { $0.id == model.selectedID }) {
                Text("\(workflow.nodes.count) 张卡片 · \(workflow.edges.count) 条连线" + (model.selectedNodeIDs.isEmpty ? "" : " · 已选 \(model.selectedNodeIDs.count)"))
                    .font(.caption).foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.importProgress != nil {
                ProgressView().controlSize(.small)
                Button("取消导入") { model.importTask?.cancel() }
            }
            Text(model.importProgress ?? model.saveError ?? model.status)
                .font(.caption).foregroundColor(model.saveError == nil ? .secondary : .red)
                .lineLimit(2).truncationMode(.middle).help(model.saveError ?? model.status)
            Spacer(minLength: 10)
            Text("测试输入").font(.caption).foregroundColor(.secondary)
            TextField("可选，例如 gospel", text: $model.testInput)
                .textFieldStyle(.roundedBorder).frame(width: 180)
            Button(action: { model.testSelected() }) { Label("测试运行", systemImage: "play.fill") }
                .disabled(model.selectedID == nil)
                .help("从当前 workflow 第一个可用触发卡片运行；关键字/默认回退触发会使用测试输入")
            Button(action: { model.saveNow(manual: true) }) { Label("保存并生效", systemImage: "checkmark.circle") }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Sidebar row

private struct WorkflowRow: View {
    @Binding var workflow: Workflow
    let iconImage: NSImage?
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let iconImage = iconImage {
                Image(nsImage: iconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .opacity(workflow.enabled ? 1 : 0.5)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(workflow.swiftUIColor.opacity(workflow.enabled ? 0.22 : 0.08))
                        .frame(width: 32, height: 32)
                    Image(systemName: workflow.iconSymbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(workflow.enabled ? workflow.swiftUIColor : .secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(workflow.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .foregroundColor(workflow.enabled ? .primary : .secondary)
                Text(workflow.triggerSummary)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                workflow.enabled.toggle()
            } label: {
                Image(systemName: workflow.enabled ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(workflow.enabled ? .accentColor : .secondary)
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .help(workflow.enabled ? "已启用，点击停用" : "已停用，点击启用")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Color.accentColor.opacity(0.20) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }
}
