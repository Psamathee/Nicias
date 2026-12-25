import Foundation

enum WorkflowImportCLI {
    /// Replaces the active workflow store with the imported .nicias packages.
    /// The previous store directory is kept as a timestamped sibling backup.
    static func run(paths rawPaths: [String]) async -> Int32 {
        let trusted = rawPaths.contains("--trust-rust")
        let paths = rawPaths.filter { !$0.hasPrefix("--") }
        guard !paths.isEmpty else {
            print("用法：Nicias --import-nicias [--trust-rust] <a.nicias> <b.nicias> …")
            return 2
        }
        let fm = FileManager.default
        let store = WorkflowStore.shared
        let storeDir = store.directory
        let parent = storeDir.deletingLastPathComponent()
        try? fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var backup = parent.appendingPathComponent("Workflows-backup-\(stamp)", isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: backup.path) {
            backup = parent.appendingPathComponent("Workflows-backup-\(stamp)-\(suffix)", isDirectory: true)
            suffix += 1
        }

        var movedOldStore = false
        if fm.fileExists(atPath: storeDir.path) {
            do {
                try fm.moveItem(at: storeDir, to: backup)
                movedOldStore = true
                print("已备份旧 workflow 目录 → \(backup.path)（旧 flow 已作废，不再加载）")
            } catch {
                print("✗ 无法备份旧 workflow 目录：\(error.localizedDescription)")
                return 1
            }
        }
        do {
            try fm.createDirectory(at: storeDir, withIntermediateDirectories: true)
        } catch {
            print("✗ 无法创建 workflow 目录：\(error.localizedDescription)")
            if movedOldStore { try? fm.moveItem(at: backup, to: storeDir) }
            return 1
        }

        var imported: [Workflow] = []
        for path in paths {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
            print("导入 \(url.lastPathComponent) …")
            do {
                var workflow = try await store.prepareImport(from: url) { trusted }
                patchTriggerInputs(&workflow)
                imported.append(workflow)
                let kinds = workflow.nodes.filter { $0.kind.isTrigger }.map { $0.kind.title + "(" + $0.kind.summary(for: $0) + ")" }
                print("  ✓ \(workflow.name) · \(workflow.nodes.count) 张卡片 · \(workflow.edges.count) 条连线 · 触发：\(kinds.joined(separator: " / "))")
            } catch is CancellationError {
                print("  ✗ 未授权编译。仅对已核实的源码包使用 --trust-rust")
            } catch {
                print("  ✗ 导入失败：\(error.localizedDescription)")
            }
        }

        guard imported.count == paths.count else {
            try? fm.removeItem(at: storeDir)
            if movedOldStore { try? fm.moveItem(at: backup, to: storeDir) }
            print("导入未全部成功，已恢复原 workflow 目录")
            return 1
        }

        for index in imported.indices {
            imported[index].sortOrder = index
            imported[index].updatedAt = Date()
        }
        do {
            try store.saveChanges(imported)
        } catch {
            print("✗ 写入新 workflow 目录失败：\(error.localizedDescription)")
            try? fm.removeItem(at: storeDir)
            if movedOldStore { try? fm.moveItem(at: backup, to: storeDir) }
            print("已恢复原 workflow 目录")
            return 1
        }

        print("✓ 完成：当前共 \(imported.count) 个 .nicias workflow")
        return 0
    }

    /// Hotkey triggers wired directly to text-consuming cards have no input source;
    /// default them to a prefix-less palette input dialog with a 0.5 s debounce.
    private static func patchTriggerInputs(_ workflow: inout Workflow) {
        let textKinds: Set<NodeKind> = [.shell, .speak]
        for index in workflow.nodes.indices {
            let node = workflow.nodes[index]
            guard node.kind == .triggerHotkey, node.inputSourceKind == .none else { continue }
            let targets = workflow.outgoingEdges(from: node.id).compactMap { workflow.node($0.toNodeID) }
            guard !targets.isEmpty, targets.allSatisfy({ textKinds.contains($0.kind) }) else { continue }
            workflow.nodes[index].inputSource = TriggerInputSource.paletteInput.rawValue
            if workflow.nodes[index].delay <= 0 { workflow.nodes[index].delay = 0.5 }
            print("  · 快捷键 \(node.hotkey?.display ?? "（未设置）") 直接连到文本卡片：已设为「面板输入 + 0.5 秒防抖」")
        }
    }
}
