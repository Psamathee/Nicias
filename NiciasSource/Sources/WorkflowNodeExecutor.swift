import AppKit

@MainActor
struct WorkflowNodeExecutor {
    let workflow: Workflow
    let bundleURL: URL
    let config: AppConfig
    let query: String
    let paletteExpected: Bool
    let providers: TriggerInputProviders

    enum Outcome {
        case forward(WorkflowPayload)
        case action(WorkflowPayload?) // A terminal action has no downstream payload.
        case palette([ResultItem])
    }

    func process(_ node: WorkflowNode, payload: WorkflowPayload) async throws -> Outcome {
        try Task.checkCancellation()
        func render(_ template: String) -> String {
            let clipboard = template.contains("{clipboard") ? (payload.clipboard ?? providers.clipboard()) : ""
            return WorkflowTemplate(input: payload.text, query: query, selection: payload.selection,
                                    clipboard: clipboard, workflow: workflow.name, bundle: bundleURL.path).render(template)
        }

        switch node.kind {
        case .triggerKeyword, .triggerHotkey, .triggerDoubleTap, .triggerPrompt, .triggerQuick, .triggerDefault:
            return .forward(payload)

        case .screenshot:
            if !providers.screenshotIsStub && !Permissions.screenRecording {
                throw AppError("截图需要「屏幕录制」权限。请到 系统设置 → 隐私与安全性 → 屏幕与系统音频录制 中打开 Nicias；授权后请退出并重新打开 Nicias。", permission: .screenRecording)
            }
            guard let path = try await providers.screenshotFile(), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CancellationError()
            }
            return .forward(payload.replacingText(path.trimmingCharacters(in: .whitespacesAndNewlines)))

        case .appleMusic:
            let action = node.appleMusicAction
            let detail = try await providers.appleMusicPerform(action)
            let note = detail.isEmpty ? action.title : "\(action.title)（\(detail)）"
            NiciasLog.shared.info("♪ Apple Music：\(note)")
            return .action(payload)

        case .shell, .scriptFile:
            let runner = WorkflowScriptRunner(bundleURL: bundleURL, name: workflow.name, env: workflow.env, query: query)
            let output = try await runner.run(node: node, payload: payload, clipboard: payload.clipboard ?? providers.clipboard())
            return .forward(payload.replacingText(output))

        case .copyToClipboard:
            let copied: String
            if node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copied = payload.text
            } else {
                copied = render(node.value)
            }
            guard !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("复制卡片没有可复制的内容")
            }
            try Task.checkCancellation()
            providers.writeClipboard(copied)
            let pasted = !paletteExpected && config.autoPaste && AutoPaste.paste()
            HUDController.shared.show(symbol: "checkmark.circle.fill", title: pasted ? "已复制并粘贴" : "已复制",
                                      message: snippet(copied), tint: .systemGreen, duration: 2.6)
            return .action(node.passThrough ? payload.replacingText(copied) : nil)

        case .showNotification:
            let title = node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? workflow.name : render(node.value)
            let message = node.value2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? snippet(payload.text, limit: 90) : render(node.value2)
            try Task.checkCancellation()
            HUDController.shared.show(symbol: workflow.iconSymbol, title: title, message: message,
                                      tint: workflow.tint, duration: 2.8)
            return .action(payload)

        case .speak:
            let spoken = node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? payload.text : render(node.value)
            guard !spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("朗读卡片没有可朗读的内容")
            }
            try Task.checkCancellation()
            SpeechService.shared.speak(spoken)
            return .action(payload)

        case .openURL:
            let rendered = render(node.value).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: rendered), url.scheme != nil else {
                throw AppError("URL 无效：\(rendered)")
            }
            try Task.checkCancellation()
            NSWorkspace.shared.open(url)
            return .action(payload)

        case .outputPalette:
            let parser = WorkflowResultParser(name: workflow.name, iconSymbol: workflow.iconSymbol,
                                              tint: workflow.tint, iconPath: WorkflowStore.iconURL(in: bundleURL)?.path)
            return .palette(try await parser.parse(payload.text))
        }
    }
}
