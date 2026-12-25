import Foundation

/// Each branch carries its own input snapshots and connection parameters.
struct WorkflowPayload: Sendable {
    var text = ""
    var imageData: Data?
    var vars: [String: String] = [:]
    var selection = ""
    var clipboard: String?

    func replacingText(_ value: String) -> Self {
        var copy = self
        copy.text = value
        copy.imageData = nil
        return copy
    }
}

/// Injectable system input for tests; production uses the live pasteboard / selection readers.
struct TriggerInputProviders: Sendable {
    var clipboard: @MainActor () -> String
    var selection: @MainActor () -> String?
    var isLive: Bool
    var clipboardImage: @MainActor () -> Data? = { ImageTool.clipboardImageData() }
    /// Returns the path of a temp PNG produced by the screenshot action (nil = cancelled).
    var screenshotFile: @MainActor () async throws -> String? = {
        guard let url = try await ScreenshotCapture.captureSelectionFile() else { return nil }
        return url.path
    }
    /// Tests inject a fake screenshot path and bypass the macOS screen-recording check.
    var screenshotIsStub: Bool = false
    /// Clipboard writer for the「复制到剪贴板」card (tests inject a capture closure).
    var writeClipboard: @MainActor (String) -> Void = { ClipboardHelper.copy($0) }
    /// Apple Music action executor (tests inject a recorder instead of driving Music.app).
    var appleMusicPerform: @MainActor (AppleMusicAction) async throws -> String = { try await AppleMusicController.perform($0) }

    @TaskLocal static var live = TriggerInputProviders(
        clipboard: { ClipboardHelper.pasteboardString() },
        selection: { SelectionReader.selectedText() },
        isLive: true,
        clipboardImage: { ImageTool.clipboardImageData() },
        screenshotFile: {
            guard let url = try await ScreenshotCapture.captureSelectionFile() else { return nil }
            return url.path
        },
        screenshotIsStub: false,
        writeClipboard: { ClipboardHelper.copy($0) }
    )
}

@MainActor
extension TriggerInputProviders {
    func initialPayload(for trigger: WorkflowNode, typedText: String) throws -> WorkflowPayload {
        switch trigger.inputSourceKind {
        case .none:
            let typed = trigger.kind == .triggerKeyword || trigger.kind == .triggerDefault
            return WorkflowPayload(text: typed ? typedText : "")
        case .paletteInput:
            return WorkflowPayload(text: typedText.trimmingCharacters(in: .whitespacesAndNewlines))
        case .clipboard:
            return try readingClipboard(into: WorkflowPayload())
        case .selection:
            return try readingSelection(into: WorkflowPayload())
        }
    }

    func payload(for edge: WorkflowEdge, from upstream: WorkflowPayload) throws -> WorkflowPayload {
        var next = upstream
        switch edge.inputSourceKind {
        case .upstream:
            break
        case .clipboard:
            next = try readingClipboard(into: upstream)
        case .clipboardImage:
            guard let image = clipboardImage() else {
                throw AppError("连线输入来源是剪贴板图片，但剪贴板里没有图片")
            }
            next.text = ""
            next.imageData = image
            next.clipboard = ""
        case .selection:
            next = try readingSelection(into: upstream)
        case .fixedText:
            next = upstream.replacingText(edge.fixedText)
        case .empty:
            next = upstream.replacingText("")
        }
        for (key, value) in edge.effectiveParams { next.vars[key] = value }
        return next
    }

    private func readingClipboard(into upstream: WorkflowPayload) throws -> WorkflowPayload {
        let raw = clipboard()
        var next = upstream.replacingText(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        next.clipboard = raw
        if next.text.isEmpty {
            guard let image = clipboardImage() else { throw AppError("剪贴板里没有文本或图片") }
            next.imageData = image
        }
        return next
    }

    private func readingSelection(into upstream: WorkflowPayload) throws -> WorkflowPayload {
        if isLive && !Permissions.accessibility {
            throw AppError("读取选中文本需要「辅助功能」权限。请到 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias，然后重试。", permission: .accessibility)
        }
        guard let selected = selection(), !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError("未检测到选中文本。请先在任意应用中选中文字，然后重试。")
        }
        var next = upstream.replacingText(selected)
        next.selection = selected
        return next
    }
}
