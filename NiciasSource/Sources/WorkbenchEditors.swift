import SwiftUI

@MainActor
private final class ResourceTextDraft: ObservableObject {
    @Published var text: String?
}

struct BundleResourceTextEditor: View {
    @ObservedObject var model: WorkbenchModel
    let file: WorkflowResourceID
    @StateObject private var draft = ResourceTextDraft()

    // Loading a different file must never feed a change back into the save queue.
    private var content: Binding<String> {
        Binding(get: { draft.text ?? "" }, set: { value in
            guard draft.text != value else { return }
            draft.text = value
            model.editResource(file, text: value)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("包内文件内容（修改会自动保存）").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("重新载入") { load() }.font(.caption)
            }
            if draft.text != nil {
                TextEditor(text: content)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 130)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
            } else {
                Text("无法以文本编辑：文件不存在，或不是 UTF-8 文本文件。").font(.caption).foregroundColor(.secondary)
            }
        }
        .onAppear { load() }
    }

    private func load() {
        draft.text = model.readResource(file)
    }
}

// MARK: - Per-workflow environment editor sheet

@MainActor
final class WorkflowEnvEditorModel: ObservableObject {
    @Published var rows: [WorkflowEnvVar]
    @Published var revealValues = false
    @Published var status: String

    init(rows: [WorkflowEnvVar], workflowName: String) {
        self.rows = rows
        self.status = "变量只保存在「\(workflowName)」的 workflow.json 内，该 flow 所有脚本可见"
    }
}

struct WorkflowEnvironmentEditorView: View {
    @ObservedObject var workbench: WorkbenchModel
    let workflow: Workflow
    let onClose: () -> Void
    @StateObject private var editor: WorkflowEnvEditorModel

    init(workbench: WorkbenchModel, workflow: Workflow, onClose: @escaping () -> Void) {
        self.workbench = workbench
        self.workflow = workflow
        self.onClose = onClose
        _editor = StateObject(wrappedValue: WorkflowEnvEditorModel(rows: workflow.env, workflowName: workflow.name))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("固定环境变量 · 「\(workflow.name)」").font(.system(size: 16, weight: .semibold))
                    Text("这一整套 flow 的固定键值对；内部所有脚本卡片都能直接读取（如 $API_KEY）。单条连线专用参数请在连线上设置。")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Toggle("显示变量值", isOn: $editor.revealValues).toggleStyle(.checkbox)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("变量名").font(.caption).foregroundColor(.secondary).frame(width: 170, alignment: .leading)
                        Text("值").font(.caption).foregroundColor(.secondary)
                        Spacer(minLength: 8)
                        Text("导出时带上值").font(.caption).foregroundColor(.secondary).frame(width: 140, alignment: .leading)
                        Spacer().frame(width: 22)
                    }
                    .padding(.horizontal, 4)
                    if editor.rows.isEmpty {
                        Text("还没有变量。点击下面「添加变量」可以无限添加，例如 API_KEY、API_BASE、TOKEN 等；脚本里用 $API_KEY 读取。")
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach($editor.rows) { $row in
                        let id = row.id
                        HStack(spacing: 8) {
                            TextField("变量名，如 API_KEY", text: $row.key)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 170)
                            if editor.revealValues {
                                TextField("值", text: $row.value).textFieldStyle(.roundedBorder)
                            } else {
                                SecureField("值", text: $row.value).textFieldStyle(.roundedBorder)
                            }
                            Toggle("导出值", isOn: $row.exportValue)
                                .toggleStyle(.checkbox)
                                .frame(width: 140, alignment: .leading)
                                .help("勾选：导出 .nicias 包时把值一起写入；不勾选：导出时只保留变量名，值会被清空")
                            Button {
                                editor.rows.removeAll { $0.id == id }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("删除这个变量")
                        }
                    }
                    Button {
                        editor.rows.append(WorkflowEnvVar())
                    } label: {
                        Label("添加变量", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("说明").font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
                        Text("• 变量保存在当前 workflow 的 workflow.json 的 env 字段里（仅本机明文），注入这个 workflow 内所有脚本卡片。\n• 连线上的键值参数会覆盖同名 workflow 变量；NICIAS_* 保留变量始终最高优先级。\n• 导出 .nicias 包时，未勾选「导出值」的变量只保留变量名、值清空；接收方导入后可重新填写。\n• 脚本读取文本：$NICIAS_INPUT；读取图片/二进制：$NICIAS_INPUT_FILE（临时文件路径）。")
                            .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            Divider()
            HStack(spacing: 10) {
                Text(editor.status)
                    .font(.caption).foregroundColor(.secondary).lineLimit(2).truncationMode(.middle)
                Spacer()
                Button("关闭") { onClose() }
                Button("保存并关闭") {
                    if workbench.applyWorkflowEnv(workflowID: workflow.id, rows: editor.rows) {
                        onClose()
                    } else {
                        editor.status = workbench.status
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 700, height: 560)
    }
}
