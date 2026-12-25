import SwiftUI

// MARK: - Graph canvas

private final class CanvasInteractionState: ObservableObject {
    @Published var dragOffsets: [UUID: CGSize] = [:]
    @Published var connectingFrom: UUID?
    @Published var connectPoint: CGPoint = .zero
    var hoverPoint: CGPoint = .zero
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

struct GraphCanvasView: View {
    let workflow: Workflow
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

    private struct Connection: Identifiable {
        let edge: WorkflowEdge
        let wire: WorkbenchWire
        let color: Color
        var id: UUID { edge.id }
    }

    private var connections: [Connection] {
        let nodes = Dictionary(workflow.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return workflow.edges.compactMap { edge in
            guard let source = nodes[edge.fromNodeID], let target = nodes[edge.toNodeID],
                  source.kind.hasOutput, target.kind.hasInput else { return nil }
            let color = Color(nsColor: source.kind.category.tint).opacity(source.enabled && target.enabled ? 0.85 : 0.35)
            return Connection(edge: edge, wire: WorkbenchWire(from: outPoint(source), to: inPoint(target)), color: color)
        }
    }

    private func nearestEdge(at point: CGPoint, in links: [Connection]) -> WorkflowEdge? {
        var best: (WorkflowEdge, CGFloat)?
        for link in links {
            let distance = link.wire.distance(to: point)
            if distance <= 12 && distance < (best?.1 ?? .infinity) { best = (link.edge, distance) }
        }
        return best?.0
    }

    private func drawWire(_ context: inout GraphicsContext, _ wire: WorkbenchWire, color: Color, dashed: Bool) {
        let to = wire.to
        var path = Path()
        path.move(to: wire.from)
        path.addCurve(to: to, control1: wire.c1, control2: wire.c2)
        let style = StrokeStyle(lineWidth: dashed ? 2.2 : 2.6, lineCap: .round, dash: dashed ? [6, 5] : [])
        context.stroke(path, with: .color(color), style: style)
        let angle = atan2(to.y - wire.c2.y, to.x - wire.c2.x)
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
        let links = connections
        let targetID = nearestTargetID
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
                    for link in links {
                        let color = model.selectedEdgeID == link.id ? Color.accentColor : link.color
                        drawWire(&context, link.wire, color: color, dashed: false)
                    }
                    if let sourceID = interaction.connectingFrom, let source = workflow.node(sourceID) {
                        let wire = WorkbenchWire(from: outPoint(source), to: interaction.connectPoint)
                        drawWire(&context, wire, color: .accentColor, dashed: true)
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
                        if let edge = nearestEdge(at: location, in: links) {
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

                ForEach(links) { link in
                    EdgeEditButton(edge: link.edge, selected: model.selectedEdgeID == link.id) {
                        model.selectEdge(link.id)
                    }
                    .position(link.wire.point(at: 0.5))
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
                        isConnectTarget: targetID == node.id,
                        onSelect: {
                            let flags = NSEvent.modifierFlags
                            model.selectNode(node.id, additive: flags.contains(.shift) || flags.contains(.command))
                        },
                        onDragChanged: { translation in
                            if !model.selectedNodeIDs.contains(node.id) {
                                model.selectNode(node.id, additive: false)
                            }
                            interaction.dragOffsets = WorkbenchDrag.offsets(nodes: workflow.nodes,
                                selected: model.selectedNodeIDs, translation: translation)
                        },
                        onDragEnded: { translation in
                            let offsets = WorkbenchDrag.offsets(nodes: workflow.nodes,
                                selected: model.selectedNodeIDs, translation: translation)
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
