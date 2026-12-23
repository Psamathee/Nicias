import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

// MARK: - Card clipboard

struct CardClipboardPayload {
    var nodes: [WorkflowNode]
    var edges: [WorkflowEdge]
    var sourceWorkflowID: UUID
    var sourceWorkflowName: String
    var resources: [String]
}

final class CardClipboard: ObservableObject {
    static let shared = CardClipboard()
    @Published var payload: CardClipboardPayload?

    private init() {}

    var count: Int { payload?.nodes.count ?? 0 }
}

// MARK: - Model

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
    @Published var showEnvironmentEditor = false
    @Published var terminalExpanded = true

    var onApply: (([Workflow]) -> [String])?
    var onTest: ((Workflow, String) -> Void)?
    var onExtract: (() -> Void)?

    private var saveWork: DispatchWorkItem?
    private var isLoading = false
    private let store: WorkflowStore

    init(workflows: [Workflow], store: WorkflowStore = .shared) {
        self.store = store
        isLoading = true
        self.workflows = workflows
        self.selectedID = workflows.first?.id
        isLoading = false
        refreshBundleInfo()
    }

    func applyWorkflowEnv(workflowID: UUID, rows: [WorkflowEnvVar]) {
        let cleaned: [WorkflowEnvVar] = rows.compactMap { row in
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return nil }
            var copy = row
            copy.key = key
            return copy
        }
        mutateWorkflow(workflowID) { $0.env = cleaned }
        saveNow(manual: true)
        let name = workflows.first(where: { $0.id == workflowID })?.name ?? ""
        let hidden = cleaned.filter { !$0.exportValue }.count
        NiciasLog.shared.info("已保存 workflow「\(name)」固定环境变量：\(cleaned.count) 项（\(hidden) 项导出时不含值；该 flow 所有脚本可见）")
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveWork?.cancel()
        status = "正在保存…"
        let work = DispatchWorkItem { [weak self] in self?.saveNow(manual: false) }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    func saveNow(manual: Bool) {
        saveWork?.cancel()
        saveWork = nil
        let errors = onApply?(workflows) ?? []
        if errors.isEmpty {
            status = manual ? "已保存并生效 ✓" : "已自动保存并生效"
        } else {
            status = "已保存，但有提示：" + errors.joined(separator: "；")
        }
        refreshBundleInfo()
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
        saveNow(manual: false)
        var copy = workflows[index].duplicated()
        copy.sortOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
        store.copyBundleResources(from: id, to: copy.id)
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

    func deleteSelected() {
        guard let id = selectedID else { return }
        let index = workflows.firstIndex(where: { $0.id == id }) ?? 0
        workflows.removeAll { $0.id == id }
        if workflows.isEmpty {
            selectedID = nil
        } else {
            selectedID = workflows[min(index, workflows.count - 1)].id
        }
    }

    // MARK: Bundle info / resources

    func refreshBundleInfo() {
        guard let id = selectedID else {
            resources = []
            packagePath = ""
            return
        }
        resources = store.resourceFiles(for: id)
        packagePath = store.packageURL(for: id).path
    }

    func iconImage(for workflowID: UUID) -> NSImage? {
        store.bundleIcon(for: workflowID)
    }

    func readResource(relativePath: String) -> String? {
        guard let id = selectedID else { return nil }
        return store.readResource(workflowID: id, relativePath: relativePath)
    }

    func writeResource(relativePath: String, text: String) {
        guard let id = selectedID else { return }
        try? store.writeResource(workflowID: id, relativePath: relativePath, text: text)
    }

    func chooseIconImage() {
        guard let id = selectedID else { return }
        saveNow(manual: false)
        let panel = NSOpenPanel()
        panel.title = "选择 workflow 图标图片"
        panel.message = "图片会被缩放为 256px PNG，保存在 workflow 包的 icon.png"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.setBundleIcon(for: id, from: url)
            bundleRevision += 1
            status = "已更新 workflow 图标（保存在包内 icon.png）"
        } catch {
            status = "设置图标失败：\(error.localizedDescription)"
        }
    }

    func removeCustomIcon() {
        guard let id = selectedID else { return }
        store.removeBundleIcon(for: id)
        bundleRevision += 1
        status = "已移除自定义图标，恢复使用 SF Symbol"
    }

    func chooseResources() {
        guard let id = selectedID else { return }
        saveNow(manual: false)
        let panel = NSOpenPanel()
        panel.title = "添加资源到 workflow 包"
        panel.message = "脚本（.sh/.zsh/.py 等）放入 scripts/，可执行文件放入 bin/，其他文件放入 resources/"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var added: [String] = []
        var errors: [String] = []
        for url in panel.urls {
            do {
                added.append(try store.addResource(to: id, from: url))
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        refreshBundleInfo()
        bundleRevision += 1
        if !added.isEmpty {
            status = "已添加资源：" + added.joined(separator: "、") + (errors.isEmpty ? "" : "；失败：" + errors.joined(separator: "；"))
        } else if !errors.isEmpty {
            status = "添加资源失败：" + errors.joined(separator: "；")
        }
    }

    func revealBundle() {
        guard let id = selectedID else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.packageURL(for: id)])
    }

    // MARK: Import / export

    func chooseImportFiles() {
        let panel = NSOpenPanel()
        panel.title = "导入 workflow"
        panel.message = "选择 .nicias 单文件包（也兼容之前导出的 .nicias 文件夹）"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        // Intentionally do not restrict allowedContentTypes: legacy exports are folders with
        // a .nicias extension whose dynamic UTI is not reliably selectable when filtered.
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var nextOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
        var importedCount = 0
        var errors: [String] = []
        for url in panel.urls {
            let ext = url.pathExtension.lowercased()
            do {
                guard ext == WorkflowStore.bundleExtension else { continue }
                var imported: [Workflow] = []
                imported = [try store.importPackage(from: url)]
                for var workflow in imported {
                    workflow.sortOrder = nextOrder
                    workflow.updatedAt = Date()
                    nextOrder += 1
                    workflows.append(workflow)
                    selectedID = workflow.id
                    importedCount += 1
                }
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        saveWork?.cancel()
        saveNow(manual: false)
        bundleRevision += 1
        if importedCount == 0 && errors.isEmpty { return }
        var message = "已导入 \(importedCount) 个 workflow，请检查卡片和连线"
        if !errors.isEmpty { message += "；失败：" + errors.joined(separator: "；") }
        status = message
    }

    func exportSelected() {
        guard let id = selectedID, let workflow = workflows.first(where: { $0.id == id }) else { return }
        saveNow(manual: false)
        let panel = NSSavePanel()
        panel.title = "导出 workflow 资源包"
        panel.nameFieldStringValue = workflow.name.replacingOccurrences(of: "/", with: "-") + "." + WorkflowStore.bundleExtension
        panel.allowsOtherFileTypes = true
        if let type = UTType(filenameExtension: WorkflowStore.bundleExtension) { panel.allowedContentTypes = [type] }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportWorkflow(workflow, to: url)
            status = "已导出单文件 .nicias 包：\(url.lastPathComponent)（含 workflow.json、icon 与 scripts/resources/bin）"
        } catch {
            status = "导出失败：\(error.localizedDescription)"
        }
    }

    func testSelected() {
        guard let id = selectedID, let workflow = workflows.first(where: { $0.id == id }) else { return }
        onTest?(workflow, testInput)
        status = "已发送测试运行：\(workflow.name)"
    }

    // MARK: Graph mutations

    static func makeNode(kind: NodeKind, x: Double, y: Double) -> WorkflowNode {
        switch kind {
        case .openURL:
            return WorkflowNode.action(.openURL, value: "https://www.google.com/search?q={input|urlquery}", x: x, y: y)
        case .triggerHotkey:
            return WorkflowNode.hotkey(nil, x: x, y: y)
        case .triggerPrompt:
            return WorkflowNode.prompt(x: x, y: y)
        case .triggerKeyword:
            return WorkflowNode.keyword("", x: x, y: y)
        case .appleMusic:
            var node = WorkflowNode(kind: .appleMusic, x: x, y: y)
            node.option = AppleMusicAction.playPause.rawValue
            return node
        default:
            return WorkflowNode(kind: kind, x: x, y: y)
        }
    }

    private func mutateWorkflow(_ id: UUID, _ body: (inout Workflow) -> Void) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        var workflow = workflows[index]
        body(&workflow)
        workflow.updatedAt = Date()
        workflows[index] = workflow
    }

    func addNode(kind: NodeKind, option: String = "", at point: CGPoint? = nil) {
        guard let id = selectedID else { return }
        guard let workflow = workflows.first(where: { $0.id == id }) else { return }
        let existing = workflow.nodes
        var x = 60.0
        var y = 60.0
        if let point = point {
            x = Double(point.x) - Double(cardWidth / 2)
            y = Double(point.y) - Double(cardHeight / 2)
        } else if let selID = selectedNodeID, let sel = existing.first(where: { $0.id == selID }) {
            x = sel.x + 240
            y = sel.y
        } else if let maxX = existing.map({ $0.x }).max() {
            x = maxX + 240
            y = 60
        }
        if x > Double(canvasWidth - cardWidth - 20) || x < 0 {
            x = 60 + Double(existing.count % 5) * 230
            y = 800 + Double(existing.count % 3) * 110
        }
        x = min(max(8, x), Double(canvasWidth - cardWidth - 8))
        y = min(max(30, y), Double(canvasHeight - cardHeight - 16))
        var node = Self.makeNode(kind: kind, x: x, y: y)
        if !option.isEmpty { node.option = option }
        mutateWorkflow(id) { $0.nodes.append(node) }
        selectedNodeID = node.id
        NiciasLog.shared.debug("新建卡片 [\(kind.title)] 于 (\(Int(x)), \(Int(y)))")
    }

    // MARK: Selection & multi-card clipboard

    func selectNode(_ nodeID: UUID, additive: Bool) {
        selectedEdgeID = nil
        if additive {
            if selectedNodeIDs.contains(nodeID) {
                selectedNodeIDs.remove(nodeID)
            } else {
                selectedNodeIDs.insert(nodeID)
            }
        } else {
            selectedNodeIDs = [nodeID]
        }
    }

    func selectEdge(_ edgeID: UUID) {
        selectedEdgeID = edgeID
        selectedNodeIDs = []
    }

    func setSelection(_ ids: Set<UUID>, additive: Bool) {
        selectedEdgeID = nil
        if additive { selectedNodeIDs.formUnion(ids) } else { selectedNodeIDs = ids }
    }

    func clearSelection() {
        selectedNodeIDs = []
        selectedEdgeID = nil
    }

    func adjustCanvasZoom(by delta: CGFloat) {
        setCanvasZoom(canvasZoom + delta)
    }

    func setCanvasZoom(_ value: CGFloat) {
        canvasZoom = min(max(value, Self.minCanvasZoom), Self.maxCanvasZoom)
    }

    func resetCanvasZoom() {
        canvasZoom = 1.0
    }

    func ensureSelected(_ nodeID: UUID) {
        selectedEdgeID = nil
        if !selectedNodeIDs.contains(nodeID) { selectedNodeIDs = [nodeID] }
    }

    private func payloadForSelection(in workflow: Workflow) -> CardClipboardPayload? {
        let chosen = workflow.nodes.filter { selectedNodeIDs.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        let ids = Set(chosen.map { $0.id })
        let edges = workflow.edges.filter { ids.contains($0.fromNodeID) && ids.contains($0.toNodeID) }
        let bundle = store.bundleURL(for: workflow.id)
        var resources: [String] = []
        for node in chosen where !node.file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let rel = node.file.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !resources.contains(rel) else { continue }
            if let url = try? resolveBundleRelativePath(rel, in: bundle), FileManager.default.fileExists(atPath: url.path) {
                resources.append(rel)
            } else {
                NiciasLog.shared.warn("复制卡片：包内资源不存在，粘贴到其它 workflow 时不会带上 \(rel)")
            }
        }
        return CardClipboardPayload(nodes: chosen, edges: edges, sourceWorkflowID: workflow.id,
                                    sourceWorkflowName: workflow.name, resources: resources)
    }

    func copySelectedNodes() {
        guard let wid = selectedID, let workflow = workflows.first(where: { $0.id == wid }),
              let payload = payloadForSelection(in: workflow) else { return }
        CardClipboard.shared.payload = payload
        NiciasLog.shared.info("已复制 \(payload.nodes.count) 张卡片、\(payload.edges.count) 条内部连线（来自「\(workflow.name)」）\(payload.resources.isEmpty ? "" : "，含 \(payload.resources.count) 个包内资源")；切换到其它 workflow 后可按 ⌘V 粘贴")
    }

    func cutSelectedNodes() {
        copySelectedNodes()
        guard CardClipboard.shared.payload != nil else { return }
        deleteSelectedNodes()
    }

    @discardableResult
    private func insertPayload(_ payload: CardClipboardPayload, into workflowID: UUID, at point: CGPoint?, forceOffset: Bool) -> [UUID] {
        guard let target = workflows.first(where: { $0.id == workflowID }), !payload.nodes.isEmpty else { return [] }
        let minX = payload.nodes.map { $0.x }.min() ?? 0
        let minY = payload.nodes.map { $0.y }.min() ?? 0
        let maxX = payload.nodes.map { $0.x + Double(cardWidth) }.max() ?? Double(cardWidth)
        let maxY = payload.nodes.map { $0.y + Double(cardHeight) }.max() ?? Double(cardHeight)
        let bboxW = maxX - minX
        let bboxH = maxY - minY
        let maxOriginX = Double(canvasWidth - cardWidth - 8)
        let maxOriginY = Double(canvasHeight - cardHeight - 8)

        var targetX: Double
        var targetY: Double
        if let point = point {
            targetX = Double(point.x) - bboxW / 2
            targetY = Double(point.y) - bboxH / 2
        } else if !forceOffset && payload.sourceWorkflowID != workflowID && !target.nodes.isEmpty {
            // Prefer placing the pasted group in free space to the right, then below.
            let rightMost = (target.nodes.map { $0.x + Double(cardWidth) }.max() ?? 0) + 60
            let bottomMost = (target.nodes.map { $0.y + Double(cardHeight) }.max() ?? 0) + 60
            if rightMost + bboxW <= Double(canvasWidth - 24) {
                targetX = rightMost
                targetY = 40
            } else if bottomMost + bboxH <= Double(canvasHeight - 24) {
                targetX = 40
                targetY = bottomMost
            } else {
                targetX = 60 + Double(target.nodes.count % 5) * 40
                targetY = 60 + Double(target.nodes.count % 4) * 40
            }
        } else {
            targetX = minX + 44
            targetY = minY + 44
        }
        targetX = min(max(0, targetX), maxOriginX)
        targetY = min(max(0, targetY), maxOriginY)

        var idMap: [UUID: UUID] = [:]
        var newNodes: [WorkflowNode] = []
        for old in payload.nodes {
            var node = old
            let newID = UUID()
            idMap[old.id] = newID
            node.id = newID
            node.x = min(max(0, targetX + (old.x - minX)), maxOriginX)
            node.y = min(max(0, targetY + (old.y - minY)), maxOriginY)
            newNodes.append(node)
        }
        var newEdges: [WorkflowEdge] = []
        for oldEdge in payload.edges {
            guard let from = idMap[oldEdge.fromNodeID], let to = idMap[oldEdge.toNodeID] else { continue }
            var edge = oldEdge
            edge.id = UUID()
            edge.fromNodeID = from
            edge.toNodeID = to
            edge.params = oldEdge.params.map { param in
                var p = param
                p.id = UUID()
                return p
            }
            newEdges.append(edge)
        }
        if payload.sourceWorkflowID != workflowID && !payload.resources.isEmpty {
            let mapping = store.copyResources(from: payload.sourceWorkflowID, relativePaths: payload.resources, to: workflowID)
            if mapping.count < payload.resources.count {
                NiciasLog.shared.warn("粘贴卡片：有 \(payload.resources.count - mapping.count) 个包内资源未能复制（源 workflow 可能已删除或资源路径无效）")
            }
            for index in newNodes.indices {
                let rel = newNodes[index].file.trimmingCharacters(in: .whitespacesAndNewlines)
                if let mapped = mapping[rel] {
                    newNodes[index].file = mapped
                }
            }
        }
        let newIDs = newNodes.map { $0.id }
        mutateWorkflow(workflowID) { wf in
            wf.nodes.append(contentsOf: newNodes)
            wf.edges.append(contentsOf: newEdges)
        }
        selectedNodeIDs = Set(newIDs)
        selectedEdgeID = nil
        NiciasLog.shared.info("已粘贴 \(newNodes.count) 张卡片、\(newEdges.count) 条内部连线到「\(target.name)」（来自「\(payload.sourceWorkflowName)」）")
        return newIDs
    }

    func pasteNodes(at point: CGPoint? = nil) {
        guard let wid = selectedID, let payload = CardClipboard.shared.payload else { return }
        insertPayload(payload, into: wid, at: point, forceOffset: false)
    }

    func duplicateSelectedNodes() {
        guard let wid = selectedID, let workflow = workflows.first(where: { $0.id == wid }),
              let payload = payloadForSelection(in: workflow) else { return }
        insertPayload(payload, into: wid, at: nil, forceOffset: true)
    }

    func deleteSelectedNodes() {
        guard let wid = selectedID, !selectedNodeIDs.isEmpty else { return }
        let ids = selectedNodeIDs
        mutateWorkflow(wid) { wf in
            wf.nodes.removeAll { ids.contains($0.id) }
            wf.edges.removeAll { ids.contains($0.fromNodeID) || ids.contains($0.toNodeID) }
        }
        selectedNodeIDs = []
        selectedEdgeID = nil
        NiciasLog.shared.debug("删除已选 \(ids.count) 张卡片及相连的连线")
    }

    func disconnectSelectedNodes() {
        guard let wid = selectedID, !selectedNodeIDs.isEmpty else { return }
        let ids = selectedNodeIDs
        mutateWorkflow(wid) { wf in
            wf.edges.removeAll { ids.contains($0.fromNodeID) || ids.contains($0.toNodeID) }
        }
        NiciasLog.shared.debug("断开已选 \(ids.count) 张卡片的所有连线")
    }

    func moveNodes(workflowID: UUID, offsets: [UUID: CGSize]) {
        guard !offsets.isEmpty else { return }
        mutateWorkflow(workflowID) { wf in
            for index in wf.nodes.indices {
                guard let off = offsets[wf.nodes[index].id] else { continue }
                wf.nodes[index].x = min(max(0, wf.nodes[index].x + Double(off.width)), Double(canvasWidth - cardWidth))
                wf.nodes[index].y = min(max(0, wf.nodes[index].y + Double(off.height)), Double(canvasHeight - cardHeight))
            }
        }
    }

    func updateNodePosition(workflowID: UUID, nodeID: UUID, x: Double, y: Double) {
        mutateWorkflow(workflowID) { wf in
            guard let index = wf.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
            wf.nodes[index].x = min(max(0, x), Double(canvasWidth - cardWidth))
            wf.nodes[index].y = min(max(0, y), Double(canvasHeight - cardHeight))
        }
    }

    func addEdge(workflowID: UUID, from: UUID, to: UUID) {
        var addedEdgeID: UUID?
        mutateWorkflow(workflowID) { wf in
            guard wf.canConnect(from: from, to: to) else { return }
            var edge = WorkflowEdge(fromNodeID: from, toNodeID: to)
            if let source = wf.node(from), !source.producesTriggerContent {
                edge.inputSource = EdgeInputSource.empty.rawValue
            }
            wf.edges.append(edge)
            addedEdgeID = edge.id
        }
        if let edgeID = addedEdgeID {
            selectEdge(edgeID)
            let fromTitle = workflows.first(where: { $0.id == workflowID })?.node(from)?.displayTitle ?? "?"
            let toTitle = workflows.first(where: { $0.id == workflowID })?.node(to)?.displayTitle ?? "?"
            NiciasLog.shared.debug("连线：\(fromTitle) → \(toTitle)，点击连线中间的按钮可设置传入来源和键值参数")
        }
    }

    func deleteSelectedEdge() {
        guard let wid = selectedID, let eid = selectedEdgeID else { return }
        mutateWorkflow(wid) { $0.edges.removeAll { $0.id == eid } }
        selectedEdgeID = nil
        NiciasLog.shared.debug("删除连线")
    }

    func removeEdge(workflowID: UUID, edgeID: UUID) {
        mutateWorkflow(workflowID) { $0.edges.removeAll { $0.id == edgeID } }
        if selectedEdgeID == edgeID { selectedEdgeID = nil }
    }

    func deleteNode(workflowID: UUID, nodeID: UUID) {
        let title = workflows.first(where: { $0.id == workflowID })?.node(nodeID)?.displayTitle ?? "?"
        mutateWorkflow(workflowID) { wf in
            wf.nodes.removeAll { $0.id == nodeID }
            wf.edges.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
        }
        selectedNodeIDs.remove(nodeID)
        if selectedEdgeID != nil { selectedEdgeID = nil }
        NiciasLog.shared.debug("删除卡片：\(title)")
    }

    func disconnectNode(workflowID: UUID, nodeID: UUID) {
        mutateWorkflow(workflowID) { wf in
            wf.edges.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
        }
    }
}

// MARK: - Canvas constants & helpers

let cardWidth: CGFloat = 170
let cardHeight: CGFloat = 74
let canvasWidth: CGFloat = 2800
let canvasHeight: CGFloat = 1800

extension Workflow {
    static let colorNames = ["blue", "purple", "green", "orange", "teal", "indigo", "pink", "cyan", "red", "gray"]

    var swiftUIColor: Color { Color(nsColor: tint) }
}

private struct EditorCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if let subtitle = subtitle {
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.16), lineWidth: 1))
    }
}

// MARK: - Node card

private struct PortDot: View {
    let color: Color
    let active: Bool

    var body: some View {
        ZStack {
            if active {
                Circle().stroke(color.opacity(0.45), lineWidth: 5).frame(width: 30, height: 30)
            }
            Circle().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 19, height: 19)
            Circle().fill(color).frame(width: 13, height: 13)
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).frame(width: 19, height: 19)
        }
        .frame(width: 34, height: 34)
        .contentShape(Rectangle())
    }
}

private struct NodeCardView: View {
    let node: WorkflowNode
    let selected: Bool
    let dragOffset: CGSize
    let isConnectSource: Bool
    let isConnectTarget: Bool
    let onSelect: () -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: (CGSize) -> Void
    let onPortDragChanged: (CGPoint) -> Void
    let onPortDragEnded: (CGPoint) -> Void
    let onCopy: () -> Void
    let onCut: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onDisconnectAll: () -> Void

    private var accent: Color { Color(nsColor: node.kind.category.tint) }

    var body: some View {
        let card = ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.05)))
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.18)).frame(width: 34, height: 34)
                    Image(systemName: node.displayIcon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(.primary)
                    Text(node.kind.summary(for: node))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isConnectTarget ? Color.green : (selected ? Color.accentColor : accent.opacity(0.38)),
                        lineWidth: selected || isConnectTarget ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(selected ? 0.26 : 0.16), radius: selected ? 9 : 4, x: 0, y: 2)
        .opacity(node.enabled ? 1 : 0.55)
        .onTapGesture { onSelect() }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
                .onChanged { value in onDragChanged(value.translation) }
                .onEnded { value in onDragEnded(value.translation) }
        )
        .contextMenu {
            Button("复制已选卡片  ⌘C") { onCopy() }
            Button("剪切已选卡片  ⌘X") { onCut() }
            Button("创建副本  ⌘D") { onDuplicate() }
            Divider()
            Button("断开已选卡片的所有连线") { onDisconnectAll() }
            Button("删除已选卡片  ⌫", role: .destructive) { onDelete() }
        }

        return card
            .overlay(alignment: .leading) {
                if node.kind.hasInput {
                    PortDot(color: isConnectTarget ? .green : Color(nsColor: .secondaryLabelColor), active: isConnectTarget)
                        .offset(x: -17)
                }
            }
            .overlay(alignment: .trailing) {
                if node.kind.hasOutput {
                    PortDot(color: isConnectSource ? .accentColor : accent, active: isConnectSource)
                        .offset(x: 17)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                                .onChanged { value in onPortDragChanged(value.location) }
                                .onEnded { value in onPortDragEnded(value.location) }
                        )
                        .help("按住拖到另一张卡片左侧圆点连线")
                }
            }
    }
}

// MARK: - Graph canvas

private final class CanvasInteractionState: ObservableObject {
    @Published var dragOffsets: [UUID: CGSize] = [:]
    @Published var connectingFrom: UUID?
    @Published var connectPoint: CGPoint = .zero
    @Published var hoverPoint: CGPoint = .zero
    @Published var marqueeStart: CGPoint?
    @Published var marqueeCurrent: CGPoint?
}

private struct EdgeEditButton: View {
    let edge: WorkflowEdge
    let selected: Bool
    let onTap: () -> Void

    private var tooltip: String {
        let paramCount = edge.effectiveParams.count
        return "编辑连线：传入 = \(edge.inputSourceKind.title)" + (paramCount > 0 ? " · \(paramCount) 个键值参数" : "")
    }

    var body: some View {
        Button(action: onTap) {
            Image(systemName: edge.hasCustomSettings ? "slider.horizontal.3" : "plus")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(selected ? .white : Color(nsColor: .labelColor))
                .frame(width: 22, height: 22)
                .background(Circle().fill(selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor)))
                .overlay(Circle().stroke(selected ? Color.white.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }
}

private struct GraphCanvasView: View {
    @Binding var workflow: Workflow
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var cardClipboard = CardClipboard.shared
    @StateObject private var interaction = CanvasInteractionState()

    private func offset(_ id: UUID) -> CGSize { interaction.dragOffsets[id] ?? .zero }

    private func outPoint(_ node: WorkflowNode) -> CGPoint {
        let o = offset(node.id)
        return CGPoint(x: node.x + Double(cardWidth) + o.width, y: node.y + Double(cardHeight / 2) + o.height)
    }

    private func inPoint(_ node: WorkflowNode) -> CGPoint {
        let o = offset(node.id)
        return CGPoint(x: node.x + o.width, y: node.y + Double(cardHeight / 2) + o.height)
    }

    private func targetAt(_ point: CGPoint) -> WorkflowNode? {
        var best: (WorkflowNode, CGFloat)?
        for node in workflow.nodes where node.kind.hasInput {
            let p = inPoint(node)
            let d = hypot(p.x - point.x, p.y - point.y)
            if d <= 36 && (best == nil || d < best!.1) { best = (node, d) }
        }
        return best?.0
    }

    private func wirePath(from: CGPoint, to: CGPoint) -> (Path, CGPoint) {
        let dx = max(60, abs(to.x - from.x) * 0.5)
        let c1 = CGPoint(x: from.x + dx, y: from.y)
        let c2 = CGPoint(x: to.x - dx, y: to.y)
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: c1, control2: c2)
        return (path, c2)
    }

    private func wireMidpoint(from: CGPoint, to: CGPoint) -> CGPoint {
        let dx = max(60, abs(to.x - from.x) * 0.5)
        let c1 = CGPoint(x: from.x + dx, y: from.y)
        let c2 = CGPoint(x: to.x - dx, y: to.y)
        return CGPoint(x: 0.125 * from.x + 0.375 * c1.x + 0.375 * c2.x + 0.125 * to.x,
                       y: 0.125 * from.y + 0.375 * c1.y + 0.375 * c2.y + 0.125 * to.y)
    }

    private func distanceToWire(_ point: CGPoint, from: CGPoint, to: CGPoint) -> CGFloat {
        let dx = max(60, abs(to.x - from.x) * 0.5)
        let c1 = CGPoint(x: from.x + dx, y: from.y)
        let c2 = CGPoint(x: to.x - dx, y: to.y)
        var prev = from
        var best = CGFloat.greatestFiniteMagnitude
        let steps = 28
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let u = 1 - t
            let x = u*u*u*from.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*to.x
            let y = u*u*u*from.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*to.y
            let cur = CGPoint(x: x, y: y)
            let vx = cur.x - prev.x
            let vy = cur.y - prev.y
            let len2 = vx*vx + vy*vy
            let proj: CGFloat
            if len2 <= 0.001 { proj = 0 } else {
                proj = max(0, min(1, ((point.x - prev.x)*vx + (point.y - prev.y)*vy) / len2))
            }
            let px = prev.x + proj*vx
            let py = prev.y + proj*vy
            best = min(best, hypot(point.x - px, point.y - py))
            prev = cur
        }
        return best
    }

    private func nearestEdge(at point: CGPoint) -> WorkflowEdge? {
        var best: (WorkflowEdge, CGFloat)?
        for edge in workflow.edges {
            guard let source = workflow.node(edge.fromNodeID), let target = workflow.node(edge.toNodeID),
                  source.kind.hasOutput, target.kind.hasInput else { continue }
            let d = distanceToWire(point, from: outPoint(source), to: inPoint(target))
            if d <= 12, best == nil || d < best!.1 { best = (edge, d) }
        }
        return best?.0
    }

    private func drawWire(_ context: inout GraphicsContext, from: CGPoint, to: CGPoint, color: Color, dashed: Bool) {
        let (path, control) = wirePath(from: from, to: to)
        let style = StrokeStyle(lineWidth: dashed ? 2.2 : 2.6, lineCap: .round, dash: dashed ? [6, 5] : [])
        context.stroke(path, with: .color(color), style: style)
        let angle = atan2(to.y - control.y, to.x - control.x)
        let size: CGFloat = 7
        var arrow = Path()
        arrow.move(to: to)
        arrow.addLine(to: CGPoint(x: to.x - size * cos(angle - 0.55), y: to.y - size * sin(angle - 0.55)))
        arrow.addLine(to: CGPoint(x: to.x - size * cos(angle + 0.55), y: to.y - size * sin(angle + 0.55)))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
    }

    private var nearestTargetID: UUID? {
        guard interaction.connectingFrom != nil else { return nil }
        return targetAt(interaction.connectPoint)?.id
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
              ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let step: CGFloat = 32
                    var grid = Path()
                    var x: CGFloat = 0
                    while x <= size.width {
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                        x += step
                    }
                    var y: CGFloat = 0
                    while y <= size.height {
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        y += step
                    }
                    context.stroke(grid, with: .color(Color(nsColor: .secondaryLabelColor).opacity(0.07)), lineWidth: 1)
                }
                .allowsHitTesting(false)

                Canvas { context, size in
                    for edge in workflow.edges {
                        guard let source = workflow.node(edge.fromNodeID), let target = workflow.node(edge.toNodeID),
                              source.kind.hasOutput, target.kind.hasInput else { continue }
                        let p0 = outPoint(source)
                        let p1 = inPoint(target)
                        let isSelected = model.selectedEdgeID == edge.id
                        let color = isSelected
                            ? Color.accentColor
                            : Color(nsColor: source.kind.category.tint).opacity(source.enabled && target.enabled ? 0.85 : 0.35)
                        drawWire(&context, from: p0, to: p1, color: color, dashed: false)
                    }
                    if let sourceID = interaction.connectingFrom, let source = workflow.node(sourceID) {
                        drawWire(&context, from: outPoint(source), to: interaction.connectPoint, color: .accentColor, dashed: true)
                    }
                }
                .allowsHitTesting(false)

                // Blank-canvas interaction layer: click to deselect, drag-hover tracking, right-click to add cards.
                Color.clear
                    .frame(width: canvasWidth, height: canvasHeight)
                    .contentShape(Rectangle())
                    .onContinuousHover(coordinateSpace: .named("canvas")) { phase in
                        if case .active(let point) = phase { interaction.hoverPoint = point }
                    }
                    .onTapGesture(coordinateSpace: .named("canvas")) { location in
                        if let edge = nearestEdge(at: location) {
                            model.selectEdge(edge.id)
                            NiciasLog.shared.debug("选中连线：\(edge.effectiveParams.count) 个键值参数 · 按 Delete 可删除")
                        } else {
                            model.clearSelection()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
                            .onChanged { value in
                                if interaction.marqueeStart == nil { interaction.marqueeStart = value.startLocation }
                                interaction.marqueeCurrent = value.location
                            }
                            .onEnded { value in
                                let start = interaction.marqueeStart ?? value.startLocation
                                let end = value.location
                                interaction.marqueeStart = nil
                                interaction.marqueeCurrent = nil
                                let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                                  width: abs(end.x - start.x), height: abs(end.y - start.y))
                                guard rect.width > 3 || rect.height > 3 else { return }
                                let hits = Set(workflow.nodes.filter { node in
                                    let o = offset(node.id)
                                    let card = CGRect(x: node.x + Double(o.width), y: node.y + Double(o.height),
                                                      width: Double(cardWidth), height: Double(cardHeight))
                                    return card.intersects(rect)
                                }.map { $0.id })
                                let additive = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command)
                                model.setSelection(hits, additive: additive)
                                NiciasLog.shared.debug("框选 \(hits.count) 张卡片\(additive ? "（追加）" : "")")
                            }
                    )
                    .contextMenu { canvasContextMenu }

                ForEach(workflow.edges) { edge in
                    if let source = workflow.node(edge.fromNodeID), let target = workflow.node(edge.toNodeID),
                       source.kind.hasOutput, target.kind.hasInput {
                        let mid = wireMidpoint(from: outPoint(source), to: inPoint(target))
                        EdgeEditButton(edge: edge, selected: model.selectedEdgeID == edge.id) {
                            model.selectEdge(edge.id)
                        }
                        .position(mid)
                    }
                }

                if workflow.nodes.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up").font(.system(size: 34)).foregroundColor(.secondary)
                        Text("这片空地是空的").font(.headline)
                        Text("从上方「+ 添加卡片」开始：先放一个触发卡片（热键触发 / 关键词触发），\n再放脚本执行卡片，最后放一个结果卡片，然后从卡片右侧圆点拖线连接。")
                            .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(width: canvasWidth, height: canvasHeight)
                    .allowsHitTesting(false)
                }

                ForEach(workflow.nodes) { node in
                    NodeCardView(
                        node: node,
                        selected: model.selectedNodeIDs.contains(node.id),
                        dragOffset: offset(node.id),
                        isConnectSource: interaction.connectingFrom == node.id,
                        isConnectTarget: nearestTargetID == node.id,
                        onSelect: {
                            let flags = NSEvent.modifierFlags
                            model.selectNode(node.id, additive: flags.contains(.shift) || flags.contains(.command))
                        },
                        onDragChanged: { translation in
                            if !model.selectedNodeIDs.contains(node.id) {
                                model.selectNode(node.id, additive: false)
                            }
                            let ids = model.selectedNodeIDs.isEmpty ? [node.id] : Array(model.selectedNodeIDs)
                            for id in ids { interaction.dragOffsets[id] = translation }
                        },
                        onDragEnded: { translation in
                            var offsets = interaction.dragOffsets
                            if offsets.isEmpty { offsets[node.id] = translation }
                            interaction.dragOffsets = [:]
                            model.moveNodes(workflowID: workflow.id, offsets: offsets)
                        },
                        onPortDragChanged: { point in
                            if interaction.connectingFrom == nil {
                                interaction.connectingFrom = node.id
                                model.selectNode(node.id, additive: false)
                            }
                            interaction.connectPoint = point
                        },
                        onPortDragEnded: { point in
                            let from = node.id
                            interaction.connectingFrom = nil
                            if let target = targetAt(point), workflow.canConnect(from: from, to: target.id) {
                                model.addEdge(workflowID: workflow.id, from: from, to: target.id)
                            } else {
                                NSSound.beep()
                            }
                        },
                        onCopy: {
                            model.ensureSelected(node.id)
                            model.copySelectedNodes()
                        },
                        onCut: {
                            model.ensureSelected(node.id)
                            model.cutSelectedNodes()
                        },
                        onDuplicate: {
                            model.ensureSelected(node.id)
                            model.duplicateSelectedNodes()
                        },
                        onDelete: {
                            model.ensureSelected(node.id)
                            model.deleteSelectedNodes()
                        },
                        onDisconnectAll: {
                            model.ensureSelected(node.id)
                            model.disconnectSelectedNodes()
                        }
                    )
                    .position(x: node.x + Double(cardWidth / 2) + offset(node.id).width,
                              y: node.y + Double(cardHeight / 2) + offset(node.id).height)
                }

                marqueeOverlay
              }
              .frame(width: canvasWidth, height: canvasHeight, alignment: .topLeading)
              .coordinateSpace(name: "canvas")
              .scaleEffect(model.canvasZoom, anchor: .topLeading)
            }
            .frame(width: canvasWidth * model.canvasZoom, height: canvasHeight * model.canvasZoom, alignment: .topLeading)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    @ViewBuilder
    private var marqueeOverlay: some View {
        if let start = interaction.marqueeStart, let current = interaction.marqueeCurrent {
            let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                              width: abs(current.x - start.x), height: abs(current.y - start.y))
            Rectangle()
                .fill(Color.accentColor.opacity(0.12))
                .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var canvasContextMenu: some View {
        if model.selectedEdgeID != nil {
            Button("删除已选连线  ⌫", role: .destructive) { model.deleteSelectedEdge() }
            Divider()
        }
        if let payload = cardClipboard.payload {
            Button("粘贴 \(payload.nodes.count) 张卡片到此处（来自「\(payload.sourceWorkflowName)」）") {
                model.pasteNodes(at: interaction.hoverPoint)
            }
            Divider()
        }
        if !model.selectedNodeIDs.isEmpty {
            Button("复制已选 \(model.selectedNodeIDs.count) 张卡片  ⌘C") { model.copySelectedNodes() }
            Button("剪切已选 \(model.selectedNodeIDs.count) 张卡片  ⌘X") { model.cutSelectedNodes() }
            Button("创建副本  ⌘D") { model.duplicateSelectedNodes() }
            Button("删除已选卡片  ⌫", role: .destructive) { model.deleteSelectedNodes() }
            Divider()
        } else {
            Button("全选卡片  ⌘A") { model.selectedEdgeID = nil; model.selectedNodeIDs = Set(workflow.nodes.map { $0.id }) }
                .disabled(workflow.nodes.isEmpty)
            Divider()
        }
        Menu("新建卡片") {
            ForEach(NodeCategory.allCases, id: \.self) { category in
                let kinds = NodeKind.catalogKinds.filter { $0.category == category }
                if !kinds.isEmpty {
                    Menu(category.title) {
                        ForEach(kinds) { kind in
                            if kind == .appleMusic {
                                Menu {
                                    ForEach(AppleMusicAction.allCases) { action in
                                        Button {
                                            model.addNode(kind: .appleMusic, option: action.rawValue, at: interaction.hoverPoint)
                                        } label: {
                                            Label(action.title, systemImage: action.icon)
                                        }
                                    }
                                } label: {
                                    Label(kind.title, systemImage: kind.icon)
                                }
                            } else {
                                Button {
                                    model.addNode(kind: kind, at: interaction.hoverPoint)
                                } label: {
                                    Label(kind.title, systemImage: kind.icon)
                                }
                            }
                        }
                    }
                }
            }
        }
        Button("取消选中卡片") { model.clearSelection() }
    }
}

// MARK: - Root view

struct WorkbenchView: View {
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var logStore = NiciasLog.shared
    @ObservedObject private var cardClipboard = CardClipboard.shared

    private var selectedWorkflowBinding: Binding<Workflow>? {
        guard let id = model.selectedID, model.workflows.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { model.workflows.first(where: { $0.id == id }) ?? Workflow(name: "") },
            set: { newValue in
                if let index = model.workflows.firstIndex(where: { $0.id == id }) {
                    model.workflows[index] = newValue
                }
            }
        )
    }

    private var selectedNodeBinding: Binding<WorkflowNode>? {
        guard model.selectedNodeIDs.count == 1, let wid = model.selectedID, let nid = model.selectedNodeIDs.first,
              let workflow = model.workflows.first(where: { $0.id == wid }),
              workflow.nodes.contains(where: { $0.id == nid }) else { return nil }
        return Binding(
            get: { model.workflows.first(where: { $0.id == wid })?.node(nid) ?? WorkflowNode(kind: .shell, x: 0, y: 0) },
            set: { newValue in
                guard let wi = model.workflows.firstIndex(where: { $0.id == wid }),
                      let ni = model.workflows[wi].nodes.firstIndex(where: { $0.id == nid }) else { return }
                model.workflows[wi].nodes[ni] = newValue
                model.workflows[wi].updatedAt = Date()
            }
        )
    }

    private var selectedEdgeBinding: Binding<WorkflowEdge>? {
        guard let wid = model.selectedID, let eid = model.selectedEdgeID,
              let workflow = model.workflows.first(where: { $0.id == wid }),
              workflow.edges.contains(where: { $0.id == eid }) else { return nil }
        return Binding(
            get: {
                model.workflows.first(where: { $0.id == wid })?.edges.first(where: { $0.id == eid })
                    ?? WorkflowEdge(fromNodeID: UUID(), toNodeID: UUID())
            },
            set: { newValue in
                guard let wi = model.workflows.firstIndex(where: { $0.id == wid }),
                      let ei = model.workflows[wi].edges.firstIndex(where: { $0.id == eid }) else { return }
                model.workflows[wi].edges[ei] = newValue
                model.workflows[wi].updatedAt = Date()
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 250)
                Divider()
                centerPane
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                inspectorPane
                    .frame(width: 340)
            }
            Divider()
            terminalPanel
            Divider()
            footer
        }
        .frame(minWidth: 1180, minHeight: 720)
        .sheet(isPresented: $model.showEnvironmentEditor) {
            if let binding = selectedWorkflowBinding {
                WorkflowEnvironmentEditorView(workbench: model, workflow: binding, onClose: { model.showEnvironmentEditor = false })
            } else {
                VStack(spacing: 12) {
                    Text("请先在左侧选择一个 workflow").font(.headline)
                    Button("关闭") { model.showEnvironmentEditor = false }
                }
                .padding(24)
                .frame(width: 320, height: 140)
            }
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
                    Text("新建一个空白 workflow，或导入 .nicias 资源包。")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach($model.workflows) { $workflow in
                            WorkflowRow(workflow: $workflow,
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
                Text("每个 workflow 是一个 .nicias 包：workflow.json + icon.png + scripts/ + resources/ + bin/")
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
        if let binding = selectedWorkflowBinding {
            VStack(spacing: 0) {
                canvasToolbar
                Divider()
                GraphCanvasView(workflow: binding, model: model)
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

    // MARK: Inspector

    @ViewBuilder
    private var inspectorPane: some View {
        if let edgeBinding = selectedEdgeBinding, let workflowBinding = selectedWorkflowBinding {
            EdgeInspectorView(edge: edgeBinding, workflow: workflowBinding, model: model)
        } else if model.selectedNodeIDs.count > 1, let workflowBinding = selectedWorkflowBinding {
            MultiSelectionInspectorView(workflow: workflowBinding, model: model)
        } else if let nodeBinding = selectedNodeBinding, let workflowBinding = selectedWorkflowBinding {
            NodeInspectorView(node: nodeBinding, workflow: workflowBinding, model: model)
        } else if let workflowBinding = selectedWorkflowBinding {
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

    private var terminalPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal.fill").foregroundColor(.green)
                Text("Terminal").font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text("调试与运行日志").font(.caption2).foregroundColor(.secondary)
                Spacer()
                Button {
                    logStore.debugEnabled.toggle()
                    logStore.info(logStore.debugEnabled ? "Debug 模式已开启（显示卡片级详细日志）" : "Debug 模式已关闭（只显示运行与错误日志）")
                } label: {
                    Label(logStore.debugEnabled ? "Debug：已开启" : "开启 Debug", systemImage: "ladybug.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .tint(logStore.debugEnabled ? .green : .accentColor)
                .help("开启后记录每张卡片的输入输出、Shell 命令、连线等详细日志")
                Button {
                    model.showEnvironmentEditor = true
                } label: {
                    Label("编辑环境变量", systemImage: "key.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(model.selectedID == nil)
                .help("编辑当前 workflow 的固定环境变量（整个 flow 内所有脚本都能读取；单条线参数请在连线上设置）")
                Button {
                    logStore.clear()
                } label: {
                    Label("清空", systemImage: "trash").font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Button {
                    model.terminalExpanded.toggle()
                } label: {
                    Image(systemName: model.terminalExpanded ? "chevron.down" : "chevron.up")
                }
                .buttonStyle(.borderless)
                .help(model.terminalExpanded ? "收起 Terminal" : "展开 Terminal")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: NSColor(calibratedWhite: 0.14, alpha: 1)))

            if model.terminalExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let visible = logStore.visibleEntries
                            if visible.isEmpty {
                                Text("暂无日志。触发 workflow 后会在这里显示运行日志；打开 Debug 可看到卡片级详细输出。")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.42))
                            }
                            ForEach(visible) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(entry.time).foregroundColor(.white.opacity(0.35))
                                    Text(entry.level.rawValue)
                                        .foregroundColor(levelColor(entry.level))
                                        .frame(width: 42, alignment: .leading)
                                    Text(entry.message)
                                        .foregroundColor(.white.opacity(0.88))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 128)
                    .background(Color(nsColor: NSColor(calibratedRed: 0.055, green: 0.065, blue: 0.085, alpha: 1)))
                    .onChange(of: logStore.entries.count) { _ in
                        if let last = logStore.visibleEntries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: NSColor(calibratedWhite: 0.10, alpha: 1)))
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
    }

    private func levelColor(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return .cyan
        case .info: return .green
        case .warn: return .yellow
        case .error: return .red
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(model.status)
                .font(.caption).foregroundColor(.secondary).lineLimit(2).truncationMode(.middle)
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
                        Button("编辑环境变量…") { model.showEnvironmentEditor = true }.font(.caption)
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

// MARK: - Node inspector (node selected)

private struct NodeInspectorView: View {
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
                Text("注意：它会优先于默认的 Bing / Google / 本地文件搜索；普通流程一般不需要添加它。")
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
                    BundleResourceTextEditor(model: model, workflowID: workflow.id, relativePath: node.file)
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
                        Button { workflow.edges.removeAll { $0.id == edge.id } } label: {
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
                        Button { workflow.edges.removeAll { $0.id == edge.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }.buttonStyle(.plain).help("断开这条连线")
                    }
                }
            }
        }
    }
}

// MARK: - Node icon picker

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

// MARK: - Bundle resource text editor

private final class BundleTextState: ObservableObject {
    @Published var text: String = ""
    @Published var loadedPath: String = ""
    @Published var isText = false
}

private struct BundleResourceTextEditor: View {
    @ObservedObject var model: WorkbenchModel
    let workflowID: UUID
    let relativePath: String
    @StateObject private var state = BundleTextState()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("包内文件内容（修改会直接写入资源包）").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("重新载入") { load() }.font(.caption)
            }
            if state.isText {
                TextEditor(text: $state.text)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 130)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
                    .onChange(of: state.text) { newValue in
                        if state.loadedPath == relativePath && state.isText {
                            model.writeResource(relativePath: relativePath, text: newValue)
                        }
                    }
            } else {
                Text("无法以文本编辑：文件不存在，或不是 UTF-8 文本文件。").font(.caption).foregroundColor(.secondary)
            }
        }
        .onAppear { load() }
        .onChange(of: relativePath) { _ in load() }
        .onChange(of: workflowID) { _ in load() }
    }

    private func load() {
        state.loadedPath = relativePath
        if let content = model.readResource(relativePath: relativePath) {
            state.text = content
            state.isText = true
        } else {
            state.text = ""
            state.isText = false
        }
    }
}

// MARK: - Per-workflow environment editor sheet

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
    @Binding var workflow: Workflow
    let onClose: () -> Void
    @StateObject private var editor: WorkflowEnvEditorModel

    init(workbench: WorkbenchModel, workflow: Binding<Workflow>, onClose: @escaping () -> Void) {
        self.workbench = workbench
        self._workflow = workflow
        self.onClose = onClose
        let current = workflow.wrappedValue
        _editor = StateObject(wrappedValue: WorkflowEnvEditorModel(rows: current.env, workflowName: current.name))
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
                    workbench.applyWorkflowEnv(workflowID: workflow.id, rows: editor.rows)
                    onClose()
                }
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 700, height: 560)
    }
}

// MARK: - Window controller

final class WorkbenchWindowController: NSWindowController, NSWindowDelegate {
    var onApply: (([Workflow]) -> [String])?
    var onTest: ((Workflow, String) -> Void)?
    var onExtract: (() -> Void)?
    var onClose: (() -> Void)?
    private var model: WorkbenchModel?
    private var keyMonitor: Any?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 840),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Nicias 工作台"
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("NiciasWorkbenchWindow")
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(workflows: [Workflow], selecting selectedWorkflowID: UUID? = nil) {
        let model = WorkbenchModel(workflows: workflows)
        if let selectedWorkflowID, model.workflows.contains(where: { $0.id == selectedWorkflowID }) {
            model.selectedID = selectedWorkflowID
        }
        model.onApply = { [weak self] list in self?.onApply?(list) ?? [] }
        model.onTest = { [weak self] workflow, input in self?.onTest?(workflow, input) }
        model.onExtract = { [weak self] in self?.onExtract?() }
        self.model = model
        window?.contentViewController = NSHostingController(rootView: WorkbenchView(model: model))
        window?.setContentSize(NSSize(width: 1440, height: 840))
        window?.title = "Nicias 工作台"
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
    }

    /// Saves any debounced workbench edits immediately so external actions (such as
    /// opening a `.nicias` from Finder) never race with an unsaved model.
    func flushPendingChanges() -> [Workflow]? {
        guard let model = model else { return nil }
        model.saveNow(manual: false)
        return model.workflows
    }

    private func installKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let window = self.window, event.window === window,
                  window.attachedSheet == nil, let model = self.model else { return event }
            // Let text editors / fields handle their own copy, paste, cut, select all and delete.
            if window.firstResponder is NSTextView || window.firstResponder is NSTextField { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
                switch key {
                case "+", "=":
                    model.adjustCanvasZoom(by: 0.1)
                    return nil
                case "-", "_":
                    model.adjustCanvasZoom(by: -0.1)
                    return nil
                case "0":
                    model.resetCanvasZoom()
                    return nil
                default:
                    break
                }
            }
            if mods == [.command] {
                switch key {
                case "c":
                    if !model.selectedNodeIDs.isEmpty { model.copySelectedNodes(); return nil }
                case "x":
                    if !model.selectedNodeIDs.isEmpty { model.cutSelectedNodes(); return nil }
                case "v":
                    if CardClipboard.shared.payload != nil, model.selectedID != nil { model.pasteNodes(); return nil }
                case "d":
                    if !model.selectedNodeIDs.isEmpty { model.duplicateSelectedNodes(); return nil }
                case "a":
                    if let wf = model.workflows.first(where: { $0.id == model.selectedID }), !wf.nodes.isEmpty {
                        model.selectedEdgeID = nil
                        model.selectedNodeIDs = Set(wf.nodes.map { $0.id })
                        return nil
                    }
                default:
                    break
                }
            } else if mods.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
                if !model.selectedNodeIDs.isEmpty { model.deleteSelectedNodes(); return nil }
                if model.selectedEdgeID != nil { model.deleteSelectedEdge(); return nil }
            }
            return event
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        model?.saveNow(manual: false)
        onClose?()
    }

    deinit {
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
    }
}
