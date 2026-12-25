import Foundation

struct WorkflowRunResult {
    let items: [ResultItem]
    let wantsPalette: Bool
    let finalText: String
    let didSideEffect: Bool
}

@MainActor
enum WorkflowEngine {
    static func run(workflow: Workflow, triggerNodeID: UUID, initialText: String, config: AppConfig,
                    bundleURL: URL, providers: TriggerInputProviders = .live) async throws -> WorkflowRunResult {
        try Task.checkCancellation()
        let graph = WorkflowGraph(workflow)
        guard let trigger = graph.nodes[triggerNodeID], trigger.kind.isTrigger else {
            let message = "找不到触发卡片"
            NiciasLog.shared.error("✗ 运行 workflow「\(workflow.name)」失败：\(message)")
            throw AppError(message)
        }
        NiciasLog.shared.info("▶ 运行 workflow「\(workflow.name)」· 触发「\(trigger.displayTitle)」")
        do {
            guard trigger.enabled else {
                throw AppError("触发卡片「\(trigger.displayTitle)」已停用")
            }
            guard let edges = graph.outgoing[triggerNodeID] else {
                throw AppError("触发卡片「\(trigger.displayTitle)」还没有连线到任何卡片")
            }

            // The palette dialog already debounces its own input.
            if trigger.inputSourceKind != .paletteInput { try await waitForDelay(of: trigger) }
            try Task.checkCancellation()
            let initial = try providers.initialPayload(for: trigger, typedText: initialText)
            NiciasLog.shared.debug("  工作目录 \(bundleURL.path) · 输入来源 \(trigger.inputSourceKind.title)")
            let executor = WorkflowNodeExecutor(workflow: workflow, bundleURL: bundleURL, config: config,
                                                query: initial.text, paletteExpected: graph.hasPaletteOutput(from: triggerNodeID),
                                                providers: providers)
            let result = try await traverse(graph, edges: edges, initial: initial, executor: executor)
            let outcome = result.wantsPalette ? "面板结果 \(result.items.count) 条" : "后台动作完成"
            NiciasLog.shared.info("✓ 完成「\(workflow.name)」：\(outcome)")
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            NiciasLog.shared.error("✗ 运行 workflow「\(workflow.name)」失败：\(error.localizedDescription)")
            throw error
        }
    }

    private static func traverse(_ graph: WorkflowGraph, edges: [WorkflowEdge], initial: WorkflowPayload,
                                 executor: WorkflowNodeExecutor) async throws -> WorkflowRunResult {
        var visited = Set<UUID>()
        var items: [ResultItem] = []
        var didSideEffect = false
        var finalText = initial.text

        // Reverse push preserves depth-first connection order. Resolve an edge only when
        // its target runs, so skipped joins never read the clipboard or request permissions.
        var pending = edges.reversed().map { ($0, initial) }
        while let (edge, upstream) = pending.popLast() {
            try Task.checkCancellation()
            guard let node = graph.nodes[edge.toNodeID], visited.insert(node.id).inserted else { continue }
            guard !node.kind.isTrigger else { continue }
            let input = try executor.providers.payload(for: edge, from: upstream)
            let output: WorkflowPayload
            if node.enabled {
                try await waitForDelay(of: node)
                if NiciasLog.shared.debugEnabled {
                    NiciasLog.shared.debug("  → [\(node.kind.title)] \(node.displayTitle) · \(edge.inputSourceKind.title) · 参数 \(input.vars.count) 个 · \(preview(input))")
                }
                switch try await executor.process(node, payload: input) {
                case .forward(let next):
                    output = next
                case .action(let next):
                    didSideEffect = true
                    guard let next else { continue }
                    output = next
                case .palette(let rows):
                    items.append(contentsOf: rows)
                    continue
                }
                finalText = output.text
                if NiciasLog.shared.debugEnabled {
                    NiciasLog.shared.debug("  ← \(node.displayTitle) · \(preview(output))")
                }
            } else {
                output = input
            }
            for next in (graph.outgoing[node.id] ?? []).reversed() {
                pending.append((next, output))
            }
        }
        try Task.checkCancellation()
        guard !items.isEmpty || didSideEffect else {
            throw AppError("流程跑完了，但没有连接到「结果输出到面板」或复制/通知/朗读/打开链接等动作卡片。")
        }
        return WorkflowRunResult(items: items, wantsPalette: !items.isEmpty, finalText: finalText, didSideEffect: didSideEffect)
    }

    private static func preview(_ payload: WorkflowPayload) -> String {
        if let data = payload.imageData { return "图片 \(data.count) 字节" }
        return payload.text.isEmpty ? "（空）" : snippet(payload.text, limit: 70)
    }

    private static func waitForDelay(of node: WorkflowNode) async throws {
        guard node.delay > 0 else { return }
        let seconds = min(node.delay, 600)
        NiciasLog.shared.debug("  ⏳ \(node.displayTitle) 延迟 \(String(format: "%.2g", seconds)) 秒")
        try await Task.sleep(for: .seconds(seconds))
    }
}
