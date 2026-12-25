import AppKit
import UniformTypeIdentifiers

extension WorkbenchModel {
    // MARK: Bundle info / resources

    func refreshBundleInfo() {
        guard let id = selectedID else {
            resources = []
            packagePath = ""
            return
        }
        resources = store.resourceFiles(for: id)
        packagePath = store.packageURL(for: id).path
    }

    func iconImage(for workflowID: UUID) -> NSImage? {
        store.bundleIcon(for: workflowID)
    }

    func chooseIconImage() {
        guard let id = selectedID else { return }
        guard flushPendingChanges() else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 workflow 图标图片"
        panel.message = "图片会被缩放为 256px PNG，保存在 workflow 包的 icon.png"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.setBundleIcon(for: id, from: url)
            bundleRevision += 1
            status = "已更新 workflow 图标（保存在包内 icon.png）"
        } catch {
            status = "设置图标失败：\(error.localizedDescription)"
        }
    }

    func removeCustomIcon() {
        guard let id = selectedID else { return }
        store.removeBundleIcon(for: id)
        bundleRevision += 1
        status = "已移除自定义图标，恢复使用 SF Symbol"
    }

    func chooseResources() {
        guard let id = selectedID else { return }
        guard flushPendingChanges() else { return }
        let panel = NSOpenPanel()
        panel.title = "添加资源到 workflow 包"
        panel.message = "脚本（.sh/.zsh/.py 等）放入 scripts/，可执行文件放入 bin/，其他文件放入 resources/"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var added: [String] = []
        var errors: [String] = []
        for url in panel.urls {
            do {
                added.append(try store.addResource(to: id, from: url))
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        refreshBundleInfo()
        bundleRevision += 1
        if !added.isEmpty {
            status = "已添加资源：" + added.joined(separator: "、") + (errors.isEmpty ? "" : "；失败：" + errors.joined(separator: "；"))
        } else if !errors.isEmpty {
            status = "添加资源失败：" + errors.joined(separator: "；")
        }
    }

    func revealBundle() {
        guard let id = selectedID else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.packageURL(for: id)])
    }

    // MARK: Import / export

    func chooseImportFiles() {
        let panel = NSOpenPanel()
        panel.title = "导入 workflow"
        panel.message = "选择 .nicias 单文件包（也兼容之前导出的 .nicias 文件夹）"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        // Intentionally do not restrict allowedContentTypes: legacy exports are folders with
        // a .nicias extension whose dynamic UTI is not reliably selectable when filtered.
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        importFiles(panel.urls)
    }

    static func importCandidates(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { url in
            url.isFileURL && (url.host?.isEmpty != false || url.host == "localhost") &&
            url.pathExtension.lowercased() == WorkflowStore.bundleExtension &&
            seen.insert(url.standardizedFileURL.path).inserted
        }
    }

    func importFiles(_ urls: [URL]) {
        let candidates = Self.importCandidates(urls)
        guard !candidates.isEmpty else { return }
        importQueue.append(candidates)
        guard importTask == nil else { return }
        importTask = Task {
            defer {
                importQueue.removeAll()
                importProgress = nil
                importTask = nil
            }
            while !importQueue.isEmpty && !Task.isCancelled {
                let batch = importQueue.removeFirst()
                let consent = BuildConsent(batch)
                await install(batch, approveRust: consent.confirm)
            }
        }
    }

    @MainActor private final class BuildConsent {
        let files: [URL]
        var decision: Bool?
        init(_ files: [URL]) { self.files = files }

        func confirm() -> Bool {
            if let decision { return decision }
            let alert = NSAlert()
            alert.messageText = "信任本批工作流并在本机编译？"
            alert.informativeText = "将使用本机 rustc 编译包内 Rust 源码。请仅允许已核实来源的工作流。编译不会运行生成的程序。\n\n"
                + files.map(\.lastPathComponent).joined(separator: "\n")
            alert.addButton(withTitle: "信任并编译")
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            NSApp.activate(ignoringOtherApps: true)
            let allowed = alert.runModal() == .alertFirstButtonReturn
            decision = allowed
            return allowed
        }
    }

    func install(_ urls: [URL], approveRust: @escaping @MainActor @Sendable () -> Bool) async {
        guard flushPendingChanges() else { return }
        var imported = 0
        var errors: [String] = []
        for (index, url) in urls.enumerated() {
            if Task.isCancelled { return }
            let label = "\(index + 1)/\(urls.count) · \(url.lastPathComponent)"
            importProgress = "正在导入 \(label)"
            do {
                var workflow = try await store.prepareImport(from: url) { [weak self] in
                    guard !Task.isCancelled, approveRust() else { return false }
                    self?.importProgress = "正在编译 \(label)"
                    return true
                }
                // Re-read the list after the await: edits made during compilation win.
                workflow.sortOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
                workflow.updatedAt = Date()
                if Task.isCancelled || !commitList(workflows + [workflow], selecting: workflow.id) {
                    try FileManager.default.removeItem(at: store.packageURL(for: workflow.id))
                    return
                }
                imported += 1
            } catch is CancellationError {
                status = "已取消后续导入，已安装 \(imported) 个工作流"
                return
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        status = "已导入 \(imported) 个工作流"
        if !errors.isEmpty { status += "；失败：" + errors.joined(separator: "；") }
    }

    func exportSelected() {
        guard let id = selectedID, let workflow = workflows.first(where: { $0.id == id }) else { return }
        guard flushPendingChanges() else { return }
        let panel = NSSavePanel()
        panel.title = "导出 workflow 资源包"
        panel.nameFieldStringValue = workflow.name.replacingOccurrences(of: "/", with: "-") + "." + WorkflowStore.bundleExtension
        panel.allowsOtherFileTypes = true
        if let type = UTType(filenameExtension: WorkflowStore.bundleExtension) { panel.allowedContentTypes = [type] }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportWorkflow(workflow, to: url)
            status = "已导出单文件 .nicias 包：\(url.lastPathComponent)"
        } catch {
            status = "导出失败：\(error.localizedDescription)"
        }
    }
}
