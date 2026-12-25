import AppKit
import Combine

// MARK: - Model

@MainActor
final class WorkbenchModel: ObservableObject {
    @Published var workflows: [Workflow] = [] {
        didSet {
            if !isLoading && oldValue != workflows {
                scheduleSave()
            }
        }
    }
    @Published var selectedID: UUID? {
        didSet {
            if oldValue != selectedID {
                selectedNodeIDs = []
                selectedEdgeID = nil
                refreshBundleInfo()
            }
        }
    }
    @Published var selectedNodeIDs: Set<UUID> = []
    @Published var selectedEdgeID: UUID?
    @Published var canvasZoom: CGFloat = 1.0
    var selectedNodeID: UUID? {
        get { selectedNodeIDs.count == 1 ? selectedNodeIDs.first : nil }
        set {
            selectedNodeIDs = newValue.map { [$0] } ?? []
            if newValue != nil { selectedEdgeID = nil }
        }
    }
    static let minCanvasZoom: CGFloat = 0.4
    static let maxCanvasZoom: CGFloat = 2.0
    @Published var status: String = "修改会自动保存并生效"
    @Published var testInput: String = ""
    @Published var resources: [String] = []
    @Published var packagePath: String = ""
    @Published var bundleRevision = 0
    @Published var environmentTarget: Workflow?
    @Published var terminalExpanded = true

    @Published var dropCount = 0
    @Published var importProgress: String?
    var importTask: Task<Void, Never>?
    var importQueue: [[URL]] = []

    var onApply: (([Workflow]) -> [String])?
    var onTest: ((Workflow, String) -> Void)?
    var onExtract: (() -> Void)?

    private let autosave: WorkbenchAutosave
    @Published private(set) var saveError: String?
    private var isLoading = false
    let store: WorkflowStore

    var hasPendingChanges: Bool { autosave.hasChanges(workflows) }

    init(workflows: [Workflow], store: WorkflowStore = .shared, saveDelay: Duration = .milliseconds(550)) {
        self.store = store
        autosave = WorkbenchAutosave(workflows: workflows, delay: saveDelay)
        isLoading = true
        self.workflows = workflows
        self.selectedID = workflows.first?.id
        isLoading = false
        refreshBundleInfo()
    }

    func mutateWorkflow(_ id: UUID, _ body: (inout Workflow) -> Void) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        var workflow = workflows[index]
        body(&workflow)
        guard workflow != workflows[index] else { return }
        workflow.updatedAt = autosave.timestamp(for: workflow)
        workflows[index] = workflow
    }

    func editEnvironment() {
        environmentTarget = workflows.first { $0.id == selectedID }
    }

    @discardableResult
    func applyWorkflowEnv(workflowID: UUID, rows: [WorkflowEnvVar]) -> Bool {
        guard workflows.contains(where: { $0.id == workflowID }) else {
            status = "工作流已移除，无法保存变量"
            return false
        }
        let cleaned: [WorkflowEnvVar] = rows.compactMap { row in
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return nil }
            var copy = row
            copy.key = key
            return copy
        }
        mutateWorkflow(workflowID) { $0.env = cleaned }
        guard saveNow(manual: true) else { return false }
        let name = workflows.first(where: { $0.id == workflowID })?.name ?? ""
        let hidden = cleaned.filter { !$0.exportValue }.count
        NiciasLog.shared.info("已保存 workflow「\(name)」固定环境变量：\(cleaned.count) 项（\(hidden) 项导出时不含值；该 flow 所有脚本可见）")
        return true
    }

    // MARK: Persistence

    private func scheduleSave() {
        guard hasPendingChanges else {
            autosave.cancel()
            saveError = nil
            status = "没有待保存的修改"
            return
        }
        status = "正在保存…"
        autosave.schedule { [weak self] in self?.saveNow(manual: false) }
    }

    func readResource(_ file: WorkflowResourceID) -> String? {
        guard (try? file.url(in: store)) != nil else { return nil }
        return autosave.draft(for: file) ?? store.readResource(workflowID: file.workflowID, relativePath: file.relativePath)
    }

    func editResource(_ file: WorkflowResourceID, text: String) {
        guard workflows.contains(where: { $0.id == file.workflowID }) else { return }
        guard (try? file.url(in: store)) != nil else { return }
        autosave.edit(file, text: text, in: store)
        scheduleSave()
    }

    @discardableResult
    func saveNow(manual: Bool) -> Bool {
        do {
            try autosave.commit(workflows, to: store)
        } catch {
            reportSaveFailure(error)
            return false
        }
        saveError = nil
        let warnings = onApply?(workflows) ?? []
        if warnings.isEmpty {
            status = manual ? "已保存并生效 ✓" : "已自动保存并生效"
        } else {
            status = "已保存，但有提示：" + warnings.joined(separator: "；")
        }
        refreshBundleInfo()
        return true
    }

    private func reportSaveFailure(_ error: Error) {
        status = "保存失败，修改已保留，请重试：\(error.localizedDescription)"
        saveError = status
        NiciasLog.shared.error(status)
    }

    func flushPendingChanges() -> Bool {
        !hasPendingChanges || saveNow(manual: false)
    }

    // MARK: Workflow list

    func addWorkflow() {
        let nextOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
        let workflow = Workflow(
            name: "新工作流", iconSymbol: "square.stack.3d.up.fill", colorName: "blue",
            summary: "描述这个 workflow 做什么", category: "自定义",
            nodes: [], edges: [], sortOrder: nextOrder
        )
        workflows.append(workflow)
        selectedID = workflow.id
    }

    func duplicateSelected() {
        guard let id = selectedID, let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        guard flushPendingChanges() else { return }
        var copy = workflows[index].duplicated()
        copy.sortOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
        do {
            try store.copyBundleResources(from: store.packageURL(for: id), to: copy.id)
        } catch {
            status = "复制工作流失败：\(error.localizedDescription)"
            return
        }
        workflows.append(copy)
        selectedID = copy.id
        bundleRevision += 1
    }

    func moveSelected(by delta: Int) {
        guard let id = selectedID, let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard workflows.indices.contains(target) else { return }
        var list = workflows
        list.swapAt(index, target)
        for i in list.indices { list[i].sortOrder = i }
        workflows = list
    }

    /// Publish structural changes to the UI only after the disk commit succeeds.
    @discardableResult
    func commitList(_ list: [Workflow], selecting selection: UUID?, deleting: Set<UUID> = []) -> Bool {
        do {
            try autosave.commit(list, to: store, deleting: deleting)
        } catch {
            reportSaveFailure(error)
            return false
        }
        isLoading = true
        workflows = list
        selectedID = selection
        isLoading = false
        saveError = nil
        bundleRevision += 1
        let warnings = onApply?(list) ?? []
        if !warnings.isEmpty { status = warnings.joined(separator: "；") }
        return true
    }

    func deleteSelected(confirm: @MainActor (Workflow, URL) -> Bool = WorkbenchModel.confirmRemoval) {
        guard let id = selectedID, let workflow = workflows.first(where: { $0.id == id }),
              confirm(workflow, store.packageURL(for: id)),
              let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        var list = workflows
        list.remove(at: index)
        let next = list.isEmpty ? nil : list[min(index, list.count - 1)].id
        guard commitList(list, selecting: next, deleting: [id]) else {
            status = "删除失败，工作流仍在列表中。\(saveError ?? "")"
            saveError = status
            return
        }
        if environmentTarget?.id == id { environmentTarget = nil }
        status = "已删除本机工作流「\(workflow.name)」"
    }

    private static func confirmRemoval(_ workflow: Workflow, at url: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除「\(workflow.name)」？"
        alert.informativeText = "将永久删除本机安装目录及其中的脚本、程序、资源和配置。原始导入包不受影响。此操作无法撤销。\n\n\(url.path)"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        let remove = alert.addButton(withTitle: "删除")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        return alert.runModal() == .alertSecondButtonReturn
    }

    func testSelected() {
        guard let id = selectedID, let workflow = workflows.first(where: { $0.id == id }) else { return }
        guard flushPendingChanges() else { return }
        onTest?(workflow, testInput)
        status = "已发送测试运行：\(workflow.name)"
    }

}
