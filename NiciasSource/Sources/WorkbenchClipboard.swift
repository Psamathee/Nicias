import Foundation
import Combine

// MARK: - Card clipboard

struct CardClipboardPayload {
    var nodes: [WorkflowNode]
    var edges: [WorkflowEdge]
    var sourceWorkflowID: UUID
    var sourceWorkflowName: String
    var resources: [String]
}

@MainActor
final class CardClipboard: ObservableObject {
    static let shared = CardClipboard()
    @Published var payload: CardClipboardPayload?

    private init() {}

    var count: Int { payload?.nodes.count ?? 0 }
}

extension WorkbenchModel {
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

    @discardableResult
    func copySelectedNodes() -> Bool {
        guard let wid = selectedID, let workflow = workflows.first(where: { $0.id == wid }),
              let payload = payloadForSelection(in: workflow) else { return false }
        CardClipboard.shared.payload = payload
        NiciasLog.shared.info("已复制 \(payload.nodes.count) 张卡片、\(payload.edges.count) 条内部连线（来自「\(workflow.name)」）\(payload.resources.isEmpty ? "" : "，含 \(payload.resources.count) 个包内资源")；切换到其它 workflow 后可按 ⌘V 粘贴")
        return true
    }

    func cutSelectedNodes() {
        guard copySelectedNodes() else { return }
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
            guard flushPendingChanges() else { return [] }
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

}
