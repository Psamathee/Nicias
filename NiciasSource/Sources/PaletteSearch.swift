import AppKit

extension PaletteController {
    func show(prefill: String? = nil) {
        inputSession = nil
        inputPending = false
        let text = prefill ?? ""
        presentPanel(text: text)
        scheduleQuery()
    }

    /// Runs a workflow graph in the palette (used by hotkeys, double-tap, quick actions and tests).
    func showWorkflow(workflow: Workflow, triggerID: UUID, initialText: String, displayText: String,
                      providers: TriggerInputProviders = .live) {
        inputSession = nil
        inputPending = false
        presentPanel(text: displayText)
        if let trigger = workflow.node(triggerID) { setSearchIcon(symbol: trigger.displayIcon) }
        apply(items: [.loading("正在运行「\(workflow.name)」…", subtitle: displayText)], loading: true)
        runWorkflow(PaletteInputSession(workflow: workflow, triggerID: triggerID, delay: 0, providers: providers),
                    text: initialText, fromDialog: false)
    }

    func showPrepared(items: [ResultItem], displayText: String) {
        inputSession = nil
        inputPending = false
        presentPanel(text: displayText)
        apply(items: items, loading: false)
    }

    /// Opens a prefix-less input dialog for a workflow trigger. After the user stops typing
    /// for `delay` seconds (or presses Return when delay is 0 / while waiting), the typed
    /// text is passed to the workflow as its initial input.
    func showInputDialog(workflow: Workflow, triggerID: UUID, delay: TimeInterval,
                         providers: TriggerInputProviders = .live) {
        let session = PaletteInputSession(workflow: workflow, triggerID: triggerID, delay: min(600, max(0, delay)),
                                          providers: providers)
        inputSession = session
        inputPending = false
        presentPanel(text: "")
        if let trigger = workflow.node(triggerID) { setSearchIcon(symbol: trigger.displayIcon) }
        setSearchPlaceholder("输入…")
        apply(items: [inputHintItem(session)], loading: false)
    }

    func delayLabel(_ seconds: TimeInterval) -> String {
        String(format: "%.2g", max(0, seconds))
    }

    private func inputHintItem(_ session: PaletteInputSession) -> ResultItem {
        let iconFile = WorkflowStore.shared.iconURL(for: session.workflow.id)?.path
        let delayText = delayLabel(session.delay)
        let subtitle = session.delay > 0
            ? "输入内容，停止输入 \(delayText) 秒后自动运行「\(session.workflow.name)」"
            : "输入完成后按 ↵ 运行「\(session.workflow.name)」"
        return ResultItem(title: "输入内容…", subtitle: subtitle, icon: session.workflow.iconSymbol,
                          iconPath: iconFile, tint: session.workflow.tint, defaultAction: .none, valid: false)
    }

    private func scheduleInputRun(_ session: PaletteInputSession) {
        query.cancel()
        let raw = searchField.stringValue
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inputPending = false
            apply(items: [inputHintItem(session)], loading: false)
            return
        }
        inputPending = true
        if session.delay <= 0 {
            let item = ResultItem(title: "按 ↵ 运行「\(session.workflow.name)」",
                                  subtitle: "输入：\(snippet(trimmed, limit: 50))",
                                  icon: "return", tint: session.workflow.tint, defaultAction: .none, valid: false)
            apply(items: [item], loading: false)
            return
        }
        let delay = max(0.05, session.delay)
        let waitItem = ResultItem.loading("等待输入完成…", subtitle: "停止输入 \(delayLabel(delay)) 秒后自动运行「\(session.workflow.name)」")
        apply(items: [waitItem], loading: true)
        runWorkflow(session, text: trimmed, fromDialog: true, after: .seconds(delay))
    }

    func submitInputNow() {
        guard let session = inputSession else { return }
        let trimmed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { NSSound.beep(); return }
        inputPending = false
        apply(items: [ResultItem.loading("正在运行「\(session.workflow.name)」…", subtitle: snippet(trimmed, limit: 40))], loading: true)
        runWorkflow(session, text: trimmed, fromDialog: true)
    }

    private func runWorkflow(_ session: PaletteInputSession, text: String, fromDialog: Bool,
                             after delay: Duration = .zero) {
        query.start(after: delay, willStart: { [weak self] in
            self?.inputPending = false
        }, operation: { [config] in
            try await WorkflowEngine.run(
                workflow: session.workflow, triggerNodeID: session.triggerID, initialText: text,
                config: config, bundleURL: WorkflowStore.shared.bundleURL(for: session.workflow.id),
                providers: session.providers
            )
        }) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .success(let result):
                if fromDialog && !result.wantsPalette && result.didSideEffect {
                    self.hide()
                } else if result.items.isEmpty {
                    self.showQueryError(AppError("工作流没有面板结果"))
                } else {
                    self.apply(items: result.items, loading: false)
                }
            case .failure(let error):
                self.showQueryError(error)
            }
        }
    }

    private func showQueryError(_ error: Error) {
        if error is CancellationError {
            if let session = inputSession {
                apply(items: [inputHintItem(session)], loading: false)
            } else {
                apply(items: [.error("已取消", "可以重新输入查询")], loading: false)
            }
            return
        }
        if let kind = (error as? AppError)?.permission {
            hide()
            PermissionGuide.shared.offer(kind)
            return
        }
        NiciasLog.shared.error("面板查询失败：\(error.localizedDescription)")
        apply(items: [QueryEngine.errorItem(for: error)], loading: false)
    }

    func scheduleQuery() {
        if musicMode {
            filterMusic(searchField.stringValue)
            return
        }
        if let session = inputSession {
            scheduleInputRun(session)
            return
        }
        clearExpansionState()
        let raw = searchField.stringValue
        let parsed = QueryEngine.parse(raw, index: triggerIndex, config: config)
        if let items = QueryEngine.suggestions(for: parsed, config: config, workflows: workflows) {
            query.cancel()
            apply(items: items, loading: false)
            return
        }

        let fileSearch: Bool
        if case .fileSearch = parsed { fileSearch = true } else { fileSearch = false }
        let message = fileSearch ? "正在查找本地文件…" : "正在处理…"
        let waiting = ResultItem.loading(message, subtitle: oneLine(raw))
        // Keep the previous rows stable while typing, but never activate stale entries.
        if results.isEmpty { apply(items: [waiting], loading: true) }
        query.start(after: .milliseconds(fileSearch ? 180 : 220), willStart: { [weak self] in
            guard let self, self.results.first?.id != waiting.id else { return }
            self.apply(items: [waiting], loading: true)
        }, operation: { [config, workflows] in
            try await QueryEngine.execute(parsed, config: config, workflows: workflows)
        }) { [weak self] outcome in
            switch outcome {
            case .success(let items): self?.apply(items: items, loading: false)
            case .failure(let error): self?.showQueryError(error)
            }
        }
    }
}
