import Foundation

extension WorkbenchModel {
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

    // MARK: Selection & zoom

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
