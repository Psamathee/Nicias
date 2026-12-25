import Foundation
import AppKit

enum ParsedQuery: Equatable {
    case empty
    case command(PaletteCommand)
    case workflowQuery(workflowID: UUID, triggerID: UUID, input: String)
    case workflowHelp(workflowID: UUID, triggerID: UUID)
    case runWorkflowCommand(workflowID: UUID, triggerID: UUID, typedArgument: String)
    case defaultSearch(String)
    case fileSearch(String)
    case calculator(expression: String, result: String)
}

/// Rebuild only when workflows change. Preserve the first enabled match in display order.
struct PaletteTriggerIndex {
    private struct Match {
        let workflowID: UUID
        let triggerID: UUID
        let requiresArgument: Bool
        let showsResults: Bool

        func query(_ text: String) -> ParsedQuery {
            if showsResults {
                return .workflowQuery(workflowID: workflowID, triggerID: triggerID, input: text)
            }
            return .runWorkflowCommand(workflowID: workflowID, triggerID: triggerID, typedArgument: text)
        }
    }

    private var keywords: [String: Match] = [:]
    private var fallback: Match?
    private(set) var orderedKeywords: [String] = []

    init(_ workflows: [Workflow]) {
        for workflow in workflows where workflow.enabled {
            let graph = WorkflowGraph(workflow)
            for node in workflow.nodes where node.enabled {
                if node.kind == .triggerKeyword {
                    let keyword = node.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = keyword.lowercased()
                    guard !key.isEmpty, keywords[key] == nil else { continue }
                    orderedKeywords.append(keyword)
                    keywords[key] = Match(workflowID: workflow.id, triggerID: node.id,
                                          requiresArgument: node.requiresArgument,
                                          showsResults: graph.hasPaletteOutput(from: node.id))
                } else if node.kind == .triggerDefault && fallback == nil {
                    fallback = Match(workflowID: workflow.id, triggerID: node.id, requiresArgument: true,
                                     showsResults: graph.hasPaletteOutput(from: node.id))
                }
            }
        }
    }

    func keyword(_ key: String, argument: String) -> ParsedQuery? {
        guard let match = keywords[key] else { return nil }
        if match.requiresArgument && argument.isEmpty {
            return .workflowHelp(workflowID: match.workflowID, triggerID: match.triggerID)
        }
        return match.query(match.requiresArgument ? argument : "")
    }

    func defaultQuery(_ text: String) -> ParsedQuery? { fallback?.query(text) }
}

@MainActor
enum QueryEngine {
    // MARK: Parsing

    static func parse(_ raw: String, config: AppConfig, workflows: [Workflow] = []) -> ParsedQuery {
        parse(raw, index: PaletteTriggerIndex(workflows), config: config)
    }

    static func parse(_ raw: String, index: PaletteTriggerIndex, config: AppConfig = AppConfig()) -> ParsedQuery {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed == "settings" || trimmed == "设置" { return .command(.openSettings) }
        if trimmed == "workbench" || trimmed == "工作台" || trimmed == "wb" { return .command(.openWorkbench) }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace || $0.isNewline })
        let first = parts.count > 0 ? String(parts[0]).lowercased() : ""
        let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        // Built-in file search prefix: find <keyword>
        if config.builtIns.fileSearchEnabled && first == "find" { return .fileSearch(rest) }

        if let match = index.keyword(first, argument: rest) { return match }

        // Built-in calculator: after explicit workflow keywords, before default fallback
        // trigger cards, so arithmetic still works when a fallback lookup flow is installed.
        if config.builtIns.calculatorEnabled && Calculator.looksLikeMath(trimmed) {
            if let result = Calculator.result(for: trimmed) {
                return .calculator(expression: Calculator.displayExpression(trimmed), result: result)
            }
            // Incomplete / invalid arithmetic (for example `1+` while typing): stay on
            // the harmless default search rows instead of firing a fallback workflow.
            return .defaultSearch(trimmed)
        }

        return index.defaultQuery(trimmed) ?? .defaultSearch(trimmed)
    }

    // MARK: Default search suggestions

    static func defaultSearchItems(for rawQuery: String, config: AppConfig) -> [ResultItem] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = snippet(query, limit: 60)
        return config.builtIns.results.compactMap { row in
            guard row.enabled else { return nil }
            switch row.kind {
            case .files:
                guard config.builtIns.fileSearchEnabled else { return nil }
                return ResultItem(title: "在 Mac 上查找「\(shown)」",
                                  subtitle: "用 Spotlight 查找本地文件 · 按 ⇧ 或 ↵ 展开文件列表",
                                  icon: "folder", tint: .systemOrange, defaultAction: .none,
                                  command: .expandFileSearch(query))
            case .web:
                guard !row.displayName.isEmpty, let url = row.url(for: query) else { return nil }
                let bing = row.template == SearchPreset.bing.template
                return ResultItem(title: "使用 \(row.displayName) 搜索「\(shown)」",
                                  subtitle: "在默认浏览器中打开 · \(url.host ?? row.displayName)",
                                  icon: bing ? "globe" : "magnifyingglass.circle.fill",
                                  tint: bing ? .systemTeal : .systemBlue, defaultAction: .none,
                                  command: .openURL(url))
            }
        }
    }

    // MARK: Quick commands

    static func makeCommandItem(_ command: PaletteCommand, config: AppConfig) -> ResultItem {
        switch command {
        case .openSettings:
            return ResultItem(title: "打开设置", subtitle: "快捷键、自动粘贴、开机自启动与权限", icon: "gearshape.fill", tint: .systemGray, defaultAction: .none, command: .openSettings)
        case .openWorkbench:
            return ResultItem(title: "打开工作台", subtitle: "模块化编辑 workflow、动作步骤和触发方式", icon: "square.stack.3d.up.fill", tint: .systemIndigo, defaultAction: .none, command: .openWorkbench)
        case .runWorkflow, .runQuickWorkflow:
            return ResultItem(title: "运行工作流", subtitle: "", icon: "square.stack.3d.up.fill", tint: .systemIndigo, defaultAction: .none, command: command)
        case .openURL, .revealFile, .expandFileSearch, .playMusic:
            return ResultItem(title: "命令", subtitle: "", icon: "command", tint: .systemGray, defaultAction: .none, command: command)
        }
    }

    private static func expandTriggerPaletteText(_ raw: String, keyword: String, workflow: Workflow) -> String {
        raw.replacingOccurrences(of: "{keyword}", with: keyword)
            .replacingOccurrences(of: "{workflow}", with: workflow.name)
            .replacingOccurrences(of: "{summary}", with: workflow.summary)
    }

    /// Builds a palette row for a keyword / fallback trigger using its editable appearance:
    /// title (also the card name), value = subtitle1, value2 = subtitle2, iconSymbol = icon.
    private static func triggerPaletteItem(workflow: Workflow, trigger: WorkflowNode,
                                           defaultTitle: String, defaultSubtitle: String,
                                           valid: Bool = true, command: PaletteCommand? = nil) -> ResultItem {
        let titleRaw = trigger.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub1Raw = trigger.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub2Raw = trigger.value2.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titleRaw.isEmpty ? defaultTitle : expandTriggerPaletteText(titleRaw, keyword: trigger.keyword, workflow: workflow)
        let subtitle = sub1Raw.isEmpty ? defaultSubtitle : expandTriggerPaletteText(sub1Raw, keyword: trigger.keyword, workflow: workflow)
        let subtitle2 = sub2Raw.isEmpty ? "" : expandTriggerPaletteText(sub2Raw, keyword: trigger.keyword, workflow: workflow)
        let customIcon = trigger.iconSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomIcon = !customIcon.isEmpty && SystemSymbols.image(customIcon) != nil
        let icon = hasCustomIcon ? customIcon : workflow.iconSymbol
        let iconPath = hasCustomIcon ? nil : WorkflowStore.shared.iconURL(for: workflow.id)?.path
        var item = ResultItem(
            title: title,
            subtitle: subtitle,
            icon: icon,
            iconPath: iconPath,
            tint: workflow.tint,
            defaultAction: .none,
            command: command,
            valid: valid
        )
        item.subtitle2 = subtitle2
        return item
    }

    static func workflowCommandItem(workflow: Workflow, trigger: WorkflowNode, typedArgument: String) -> ResultItem {
        let detail = trigger.kind.summary(for: trigger)
        return triggerPaletteItem(
            workflow: workflow, trigger: trigger,
            defaultTitle: "执行：\(workflow.name)",
            defaultSubtitle: "\(detail) · 后台运行流程",
            valid: true,
            command: .runWorkflow(workflowID: workflow.id, triggerID: trigger.id, typedArgument: typedArgument)
        )
    }

    // MARK: Execution

    static func errorItem(for error: Error) -> ResultItem {
        if let appError = error as? AppError {
            let title = appError.permission != nil ? "需要权限" : "操作未完成"
            return .error(title, appError.message, opensSettings: appError.opensSettings || appError.permission != nil)
        }
        return .error("操作未完成", error.localizedDescription)
    }

    static func calculatorItem(expression: String, result: String) -> ResultItem {
        let shownExpression = snippet(expression, limit: 80)
        return ResultItem(
            title: result,
            subtitle: "计算器 · \(shownExpression)",
            arg: result,
            previewHTML: HTMLTemplate.simple(title: "\(shownExpression) = \(result)",
                                             subtitle: "计算器",
                                             body: "结果：\(result)"),
            icon: "plus.forwardslash.minus",
            tint: .systemGreen,
            defaultAction: .copy,
            valid: true,
            speakText: result
        )
    }

    /// These suggestions involve no asynchronous work or external actions.
    static func suggestions(for parsed: ParsedQuery, config: AppConfig, workflows: [Workflow]) -> [ResultItem]? {
        switch parsed {
        case .empty:
            // Initial palette has only the dialog and the "open workbench" entry.
            return [makeCommandItem(.openWorkbench, config: config)]
        case .defaultSearch(let query):
            return defaultSearchItems(for: query, config: config)
        case .calculator(let expression, let result):
            return [calculatorItem(expression: expression, result: result)] +
                defaultSearchItems(for: expression, config: config)
        case .command(let command):
            return [makeCommandItem(command, config: config)]
        case .workflowHelp(let workflowID, let triggerID):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  let node = workflow.node(triggerID) else {
                return [.error("工作流不存在", "可能已在工作台里被删除")]
            }
            let example = "\(node.keyword) 内容"
            let linked = !workflow.outgoingEdges(from: node.id).isEmpty
            let note = linked ? workflow.summary : "这个触发卡片还没有连线到任何动作卡片"
            return [triggerPaletteItem(
                workflow: workflow, trigger: node,
                defaultTitle: "\(node.keyword) — \(workflow.name)",
                defaultSubtitle: "输入内容，例如：\(example)\(note.isEmpty ? "" : " · \(note)")",
                valid: false
            )]
        case .runWorkflowCommand(let workflowID, let triggerID, let typedArgument):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  let node = workflow.node(triggerID) else {
                return [.error("工作流不存在", "可能已在工作台里被删除")]
            }
            return [workflowCommandItem(workflow: workflow, trigger: node, typedArgument: typedArgument)]
        case .fileSearch, .workflowQuery:
            return nil
        }
    }

    static func execute(_ parsed: ParsedQuery, config: AppConfig, workflows: [Workflow] = []) async throws -> [ResultItem] {
        try Task.checkCancellation()
        switch parsed {
        case .fileSearch(let query):
            return await FileSearchService.searchItems(query)
        case .workflowQuery(let workflowID, let triggerID, let inputText):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else {
                return [.error("工作流不存在", "可能已在工作台里被删除")]
            }
            let result = try await WorkflowEngine.run(
                workflow: workflow, triggerNodeID: triggerID, initialText: inputText, config: config,
                bundleURL: WorkflowStore.shared.bundleURL(for: workflow.id)
            )
            if result.wantsPalette && !result.items.isEmpty { return result.items }
            if !result.finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return [ResultItem(
                    title: snippet(result.finalText, limit: 160),
                    subtitle: workflow.name,
                    arg: result.finalText,
                    previewHTML: HTMLTemplate.simple(title: oneLine(result.finalText), subtitle: workflow.name, body: result.finalText),
                    icon: workflow.iconSymbol,
                    iconPath: WorkflowStore.shared.iconURL(for: workflow.id)?.path,
                    tint: workflow.tint,
                    speakText: result.finalText,
                    audio: AudioRequest(text: result.finalText, language: containsHan(result.finalText) ? "zh" : "en")
                )]
            }
            return [.error("工作流没有输出", "请在工作台检查连线和结果输出卡片")]
        default:
            return suggestions(for: parsed, config: config, workflows: workflows) ?? []
        }
    }
}
