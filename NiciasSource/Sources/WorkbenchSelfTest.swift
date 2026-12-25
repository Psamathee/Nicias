import SwiftUI

extension SelfTest {
    static func testWorkbenchEditing() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-editor-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkflowStore(directory: root)
        do {
            let first = root.appendingPathComponent("Capture and OCR.nicias")
            let second = root.appendingPathComponent("Assistant.NICIAS")
            let mixed = [first, root.appendingPathComponent("other.png"), second, first,
                         URL(string: "https://example.org/untrusted.nicias")!]
            check(WorkbenchModel.importCandidates(mixed) == [first, second],
                  "批量拖入按原顺序过滤非本地文件、无关扩展名和重复项")
            check(WorkbenchModel.importCandidates([first]) == [first] &&
                  WorkbenchModel.importCandidates([]).isEmpty, "单个归档与空拖放")
            // Simulate a Finder batch while a second drop arrives during import.
            let source = WorkflowStore(directory: root.appendingPathComponent("source"))
            let target = WorkflowStore(directory: root.appendingPathComponent("target"))
            let demo = [Workflow(name: "One"), Workflow(name: "Two")]
            try source.saveChanges(demo)
            try source.exportWorkflow(demo[0], to: first)
            try source.exportWorkflow(demo[1], to: second)
            let importer = WorkbenchModel(workflows: [], store: target)
            importer.importFiles(mixed)
            importer.importFiles([second])
            await importer.importTask?.value
            check(importer.workflows.map(\.name) == ["One", "Two", "Two"] &&
                  target.loadFiles().map(\.id) == importer.workflows.map(\.id) &&
                  importer.selectedID == importer.workflows.last?.id && importer.importProgress == nil,
                  "混合批量拖入与后续单个拖入按队列安装，选中末项")
            check(FileManager.default.fileExists(atPath: first.path) &&
                  FileManager.default.fileExists(atPath: second.path), "拖入后保留原始归档")
            try testWorkbenchBindings(store)
            try await testWorkbenchAutosave(store)
            try testWorkbenchRollback(store)
            testCanvasGeometry()
        } catch {
            check(false, "工作台编辑测试", error.localizedDescription)
        }
    }

    private static func testWorkbenchBindings(_ store: WorkflowStore) throws {
        let node = WorkflowNode.processor(.shell, value: "before", x: 30, y: 50)
        let output = WorkflowNode.output(x: 260, y: 50)
        let edge = WorkflowEdge(fromNodeID: node.id, toNodeID: output.id)
        // Imported packages may contain identical node and edge IDs.
        let a = Workflow(name: "A", nodes: [node, output], edges: [edge])
        let b = Workflow(name: "B", nodes: [node, output], edges: [edge])
        try store.saveChanges([a, b])
        let model = WorkbenchModel(workflows: [a, b], store: store)
        model.addEdge(workflowID: a.id, from: node.id, to: output.id)
        check(!model.hasPendingChanges, "拒绝重复连线时不触发保存")
        model.selectNode(node.id, additive: false)
        let oldNode = model.selectedNodeBinding
        model.selectEdge(edge.id)
        let oldEdge = model.selectedEdgeBinding
        model.editEnvironment()
        model.selectedID = b.id
        check(model.selectedNodeIDs.isEmpty && model.selectedEdgeID == nil && model.environmentTarget?.id == a.id,
              "切换工作流清空画布选择，环境变量窗口保留原目标")
        model.moveSelected(by: -1)
        oldNode?.wrappedValue.value = "after"
        oldEdge?.wrappedValue.fixedText = "edge"
        let edited = model.workflows.first { $0.id == a.id }
        let untouched = model.workflows.first { $0.id == b.id }
        check(edited?.node(node.id)?.value == "after" && edited?.edges.first?.fixedText == "edge" &&
              untouched?.node(node.id)?.value == "before" && untouched?.edges.first?.fixedText == "",
              "重排和切换后检查器仍按工作流、卡片和连线 ID 回写")
        model.selectedID = a.id
        model.deleteSelected { _, _ in false }
        check(model.selectedID == a.id && FileManager.default.fileExists(atPath: store.packageURL(for: a.id).path),
              "取消删除保留工作台条目和原目录")
        model.deleteSelected { workflow, url in workflow.id == a.id && url == store.packageURL(for: a.id) }
        check(!model.hasPendingChanges && model.selectedID == b.id &&
              !FileManager.default.fileExists(atPath: store.packageURL(for: a.id).path),
              "确认删除后立即提交，保留相邻工作流")
        oldNode?.wrappedValue.value = "late"
        oldEdge?.wrappedValue.fixedText = "late"
        model.editResource(WorkflowResourceID(workflowID: a.id, relativePath: "scripts/old"), text: "late")
        check(!model.hasPendingChanges && !FileManager.default.fileExists(atPath: store.packageURL(for: a.id).path),
              "删除工作流后迟到的编辑事件不会重建资源包")
    }

    private static func testWorkbenchAutosave(_ store: WorkflowStore) async throws {
        let a = Workflow(name: "First")
        let b = Workflow(name: "Second")
        try store.saveChanges([a, b])
        let path = "scripts/shared.sh"
        let fileA = WorkflowResourceID(workflowID: a.id, relativePath: path)
        let fileB = WorkflowResourceID(workflowID: b.id, relativePath: path)
        try store.writeResource(workflowID: a.id, relativePath: path, text: "old")
        try store.writeResource(workflowID: b.id, relativePath: path, text: "other")
        let url = try fileA.url(in: store)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let model = WorkbenchModel(workflows: [a, b], store: store, saveDelay: .milliseconds(30))
        var applied = 0
        model.onApply = { _ in applied += 1; return [] }
        model.selectedWorkflowBinding?.wrappedValue.name = "temporary"
        model.selectedWorkflowBinding?.wrappedValue.name = a.name
        model.editResource(fileA, text: "temporary")
        model.editResource(fileA, text: "old")
        try await Task.sleep(for: .milliseconds(80))
        check(!model.hasPendingChanges && applied == 0, "自动保存前恢复配置和脚本原值会取消排队写入")
        model.selectedID = b.id
        for value in 1...20 { model.editResource(fileA, text: "edit-\(value)") }
        model.editResource(fileB, text: "B")
        check(model.readResource(fileA) == "edit-20" && store.readResource(workflowID: a.id, relativePath: path) == "old",
              "连续输入先更新草稿，保存前不逐字写入磁盘")
        for _ in 0..<100 where applied == 0 { try await Task.sleep(for: .milliseconds(10)) }
        check(applied == 1 && !model.hasPendingChanges &&
              store.readResource(workflowID: a.id, relativePath: path) == "edit-20" &&
              store.readResource(workflowID: b.id, relativePath: path) == "B",
              "两个工作流的同名脚本独立自动保存，连续编辑只生效一次")
        check(FileManager.default.isExecutableFile(atPath: url.path), "编辑脚本后保留执行权限")
        var tested: String?
        model.onTest = { workflow, _ in tested = store.readResource(workflowID: workflow.id, relativePath: path) }
        model.editResource(fileB, text: "latest")
        model.testSelected()
        check(tested == "latest" && applied == 2, "测试运行前提交尚在排队的脚本")
        model.editResource(fileA, text: "close")
        let flushed = model.flushPendingChanges() && model.flushPendingChanges()
        try await Task.sleep(for: .milliseconds(80))
        check(flushed && applied == 3 && store.readResource(workflowID: a.id, relativePath: path) == "close",
              "关闭和退出连续刷新时不会重复提交或遗留自动保存任务")
    }

    private static func testWorkbenchRollback(_ store: WorkflowStore) throws {
        let workflow = Workflow(name: "Original")
        try store.saveChanges([workflow])
        let dir = store.packageURL(for: workflow.id)
        let metadata = dir.appendingPathComponent("workflow.json")
        let original = try Data(contentsOf: metadata)
        let blocker = dir.appendingPathComponent("scripts/blocked")
        try Data().write(to: blocker)
        let file = WorkflowResourceID(workflowID: workflow.id, relativePath: "scripts/blocked/test.sh")
        let model = WorkbenchModel(workflows: [workflow], store: store)
        model.selectedWorkflowBinding?.wrappedValue.name = "Updated"
        model.editResource(file, text: "draft")
        var tested = false
        model.onTest = { _, _ in tested = true }
        model.testSelected()
        let restored = try Data(contentsOf: metadata)
        check(restored == original && model.saveError != nil && !tested && model.hasPendingChanges &&
              model.readResource(file) == "draft", "脚本写入失败时回滚配置、保留草稿并阻止测试运行")
        try FileManager.default.removeItem(at: blocker)
        check(model.flushPendingChanges() && !model.hasPendingChanges &&
              store.loadFiles().first(where: { $0.id == workflow.id })?.name == "Updated" &&
              store.readResource(workflowID: workflow.id, relativePath: file.relativePath) == "draft",
              "修复目录后可一并重试配置和脚本")
        let current = try Data(contentsOf: metadata)
        try WorkflowStore.encoder().encode(Workflow(name: "Other")).write(to: metadata)
        model.deleteSelected { _, _ in true }
        check(model.selectedID == workflow.id && model.workflows.count == 1 && model.saveError != nil &&
              FileManager.default.fileExists(atPath: metadata.path), "目录标识变化时删除失败且不从列表移除")
        try current.write(to: metadata)
        let reserved = WorkflowResourceID(workflowID: workflow.id, relativePath: "./workflow.json")
        check(model.readResource(reserved) == nil, "脚本编辑器不将工作流配置当作脚本")
    }

    private static func testCanvasGeometry() {
        let a = WorkflowNode.processor(.shell, x: 20, y: 100)
        let b = WorkflowNode.output(x: 350, y: 250)
        let offsets = WorkbenchDrag.offsets(nodes: [a, b], selected: [a.id, b.id],
                                            translation: CGSize(width: -900, height: 3000))
        check(offsets[a.id] == offsets[b.id] && offsets[a.id] == CGSize(width: -20, height: canvasHeight - cardHeight - 250),
              "多选拖到画布边界时保持相对间距")
        let wire = WorkbenchWire(from: CGPoint(x: 400, y: 50), to: CGPoint(x: 80, y: 250))
        let mid = wire.point(at: 0.5)
        check(mid == CGPoint(x: 240, y: 150) && wire.distance(to: mid) < 0.001 && wire.distance(to: .zero) > 12,
              "反向连线的绘制中点、编辑按钮和点击区域一致")
    }
}
