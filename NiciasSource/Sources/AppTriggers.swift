import AppKit

extension AppDelegate {
    func registerHotkeys() -> [String] {
        let plan = HotKeyPlan(config: config, workflows: workflows)
        let previouslyNeeded = !doubleTapTargets.isEmpty
        if doubleTapTargets != plan.doubleTaps { DoubleTapMonitor.shared.resetGesture() }
        doubleTapTargets = plan.doubleTaps
        doubleTapWatch.update(needed: !doubleTapTargets.isEmpty)
        if !previouslyNeeded && !doubleTapTargets.isEmpty {
            background.run(after: .seconds(1)) { [weak self] in
                guard let self, !self.doubleTapTargets.isEmpty, !Permissions.accessibility else { return }
                PermissionGuide.shared.offer(.accessibility)
            }
        }
        return HotKeyManager.shared.apply(plan)
    }

    func handleHotkey(_ target: HotkeyTarget) {
        guard !background.stopped else { return }
        switch target {
        case .palette:
            if palette.isVisible { palette.hide() } else { palette.show() }
        case .musicLibrary:
            if palette.isMusicLibraryActive { palette.hide() } else { palette.showMusicLibrary() }
        case .workflow(let workflowID, let triggerID):
            guard let workflow = workflows.first(where: { $0.id == workflowID && $0.enabled }),
                  let trigger = workflow.node(triggerID), trigger.enabled else { return }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: "")
        }
    }

    private func workflowDisplayText(_ workflow: Workflow, trigger: WorkflowNode, initialText: String) -> String {
        let prefix: String
        if trigger.kind == .triggerKeyword, !trigger.keyword.isEmpty {
            prefix = trigger.keyword
        } else if trigger.kind == .triggerDefault {
            prefix = workflow.primaryKeyword ?? workflow.name
        } else {
            // Hotkey / double-tap / quick actions open the palette without prefix text.
            prefix = ""
        }
        if !initialText.isEmpty {
            return prefix.isEmpty ? snippet(initialText, limit: 36) : prefix + " " + snippet(initialText, limit: 36)
        }
        return prefix
    }

    private func runWorkflowFromTrigger(workflow: Workflow, triggerID: UUID, initialText: String) {
        guard workflow.enabled, let trigger = workflow.node(triggerID), trigger.enabled, trigger.kind.isTrigger else { return }
        let required = WorkflowGraph(workflow).requirements(from: triggerID)
        if required.selection && !Permissions.accessibility {
            PermissionGuide.shared.offer(.accessibility)
            return
        }
        if required.screenshot && !Permissions.screenRecording {
            PermissionGuide.shared.offer(.screenRecording)
            return
        }

        // Important: capture the selected text NOW, while the user's previous app is still
        // frontmost. Once the palette panel activates, AX focus / Cmd+C would target Nicias
        // itself instead of the app the user selected text in.
        var capturedSelection: String?
        if required.selection {
            capturedSelection = SelectionReader.selectedText()
            let length = capturedSelection?.count ?? 0
            NiciasLog.shared.debug("选中文本捕获：\(capturedSelection == nil ? "失败" : "成功（\(length) 字符）")")
        }
        let providers = TriggerInputProviders(
            clipboard: { ClipboardHelper.pasteboardString() },
            selection: { capturedSelection },
            isLive: false,
            clipboardImage: { ImageTool.clipboardImageData() }
        )

        // Hotkey / double-tap / prompt trigger configured as "input in palette": open a
        // prefix-less input dialog and run once the user pauses typing.
        if trigger.inputSourceKind == .paletteInput {
            palette.showInputDialog(workflow: workflow, triggerID: triggerID, delay: trigger.delay, providers: providers)
            return
        }
        let display = workflowDisplayText(workflow, trigger: trigger, initialText: initialText)
        executeWorkflow(workflow, triggerID: triggerID, input: initialText, display: display,
                        providers: providers, showsPalette: required.palette, notifyCancellation: true)
    }

    func runWorkflowTest(workflow: Workflow, testInput: String) {
        let triggers = workflow.triggerNodes
        guard let trigger = triggers.first(where: { $0.kind == .triggerKeyword || $0.kind == .triggerDefault }) ?? triggers.first else {
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "无法测试「\(workflow.name)」",
                                      message: "工作流里还没有启用的触发卡片", tint: .systemOrange)
            return
        }
        let usesTypedInput = trigger.kind == .triggerKeyword || trigger.kind == .triggerDefault || trigger.inputSourceKind == .paletteInput
        let initial = usesTypedInput ? testInput : ""
        let display = workflowDisplayText(workflow, trigger: trigger, initialText: initial.isEmpty ? "测试" : initial)
        executeWorkflow(workflow, triggerID: trigger.id, input: initial, display: display,
                        providers: .live, showsPalette: workflow.hasPaletteOutput(from: trigger.id), notifyCancellation: false)
    }

    private func executeWorkflow(_ workflow: Workflow, triggerID: UUID, input: String, display: String,
                                 providers: TriggerInputProviders, showsPalette: Bool, notifyCancellation: Bool) {
        guard !background.stopped else { return }
        if showsPalette {
            palette.showWorkflow(workflow: workflow, triggerID: triggerID, initialText: input,
                                 displayText: display, providers: providers)
            return
        }
        background.run { [weak self, config] in
            do {
                let result = try await WorkflowEngine.run(
                    workflow: workflow, triggerNodeID: triggerID, initialText: input,
                    config: config, bundleURL: WorkflowStore.shared.bundleURL(for: workflow.id),
                    providers: providers
                )
                guard !Task.isCancelled else { return }
                if result.wantsPalette && !result.items.isEmpty {
                    self?.palette.showPrepared(items: result.items, displayText: display)
                }
            } catch is CancellationError {
                if notifyCancellation && !Task.isCancelled {
                    HUDController.shared.show(symbol: "xmark.circle.fill", title: "已取消", message: "", tint: .systemGray, duration: 1.2)
                }
            } catch {
                if !Task.isCancelled { self?.handleWorkflowError(error, workflowName: workflow.name) }
            }
        }
    }

    private func handleWorkflowError(_ error: Error, workflowName: String) {
        if let appError = error as? AppError, let permission = appError.permission {
            PermissionGuide.shared.offer(permission)
            return
        }
        if let appError = error as? AppError, appError.opensSettings {
            presentAlert(title: "无法运行「\(workflowName)」", message: appError.message, actionTitle: "打开设置") { [weak self] in
                self?.showSettings()
            }
        } else {
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "「\(workflowName)」未完成",
                                      message: error.localizedDescription, tint: .systemOrange, duration: 3.8)
        }
    }

    // MARK: Commands from palette

    func handle(command: PaletteCommand) {
        switch command {
        case .openSettings:
            showSettings()
        case .openWorkbench:
            showWorkbench()
        case .runQuickWorkflow(let workflowID, let triggerID):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else {
                HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流不存在",
                                          message: "可能已在工作台里被修改或删除", tint: .systemOrange)
                return
            }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: "")
        case .runWorkflow(let workflowID, let triggerID, let typedArgument):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else {
                HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流不存在",
                                          message: "可能已在工作台里被修改或删除", tint: .systemOrange)
                return
            }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: typedArgument)
        case .openURL(let url):
            openInDefaultBrowser(url)
        case .revealFile(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .expandFileSearch:
            break // handled inside PaletteController (in-place expansion)
        case .playMusic(let queue, let startIndex, let album):
            background.run {
                do {
                    try await AppleMusicController.play(queue: queue, startIndex: startIndex, album: album)
                } catch {
                    guard !Task.isCancelled else { return }
                    if let kind = (error as? AppError)?.permission {
                        PermissionGuide.shared.offer(kind)
                        return
                    }
                    HUDController.shared.show(symbol: "music.note", title: "无法播放歌曲",
                                              message: error.localizedDescription, tint: .systemOrange, duration: 3.8)
                }
            }
        }
    }

    private func openInDefaultBrowser(_ url: URL) {
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = true
        if let browserURL = NSWorkspace.shared.urlForApplication(toOpen: url) {
            NSWorkspace.shared.open([url], withApplicationAt: browserURL, configuration: openConfig) { _, error in
                if let error = error {
                    Task { @MainActor in
                        NiciasLog.shared.warn("通过默认浏览器打开失败，改用系统打开：\(error.localizedDescription)")
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
