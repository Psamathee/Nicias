import AppKit

extension WorkflowStore {
    // MARK: Import / export

    /// Exports a single-file `.nicias` package (a zip archive containing workflow.json,
    /// optional icon and bundle resources). Environment values marked not-to-export are
    /// cleared only in the exported copy.
    func exportWorkflow(_ workflow: Workflow, to url: URL) throws {
        let fm = FileManager.default
        let source = packageURL(for: workflow.id)
        try ensureBundleDirs(source)
        var destination = url
        if destination.pathExtension.lowercased() != Self.bundleExtension {
            destination = destination.appendingPathExtension(Self.bundleExtension)
        }

        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("nicias-export-\(UUID().uuidString)", isDirectory: true)
        let payload = stagingRoot.appendingPathComponent("\(workflow.id.uuidString).\(Self.bundleExtension)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        try fm.copyItem(at: source, to: payload)
        if let plan = try WorkflowRust.read(in: payload) {
            let bin = payload.appendingPathComponent("bin")
            let generated = Set(plan.targets.values.joined())
            let files = try fm.contentsOfDirectory(atPath: bin.path)
            guard files.allSatisfy({ generated.contains($0) || $0 == ".DS_Store" }) else {
                throw AppError("bin 中有编译清单未声明的文件，请先移到 resources 或更新清单。")
            }
            try fm.removeItem(at: bin)
        }
        let exportedData = try Self.encoder().encode(workflow.sanitizedForExport())
        try exportedData.write(to: payload.appendingPathComponent("workflow.json"), options: .atomic)

        let archive = stagingRoot.appendingPathComponent("export.zip")
        try runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", payload.path, archive.path])
        if fm.fileExists(atPath: destination.path) {
            guard try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw AppError("导出目标不是普通文件，已保留原有内容")
            }
            _ = try fm.replaceItemAt(destination, withItemAt: archive)
        } else {
            try fm.moveItem(at: archive, to: destination)
        }
        applyDocumentIcon(to: destination)
    }

    /// Finder otherwise keeps showing the old generic archive icon for overwritten paths
    /// or until its icon cache refreshes; embedding the custom icon per exported file makes
    /// the document icon appear immediately.
    private func applyDocumentIcon(to url: URL) {
        guard let iconURL = Bundle.main.url(forResource: "NiciasWorkflow", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL) else { return }
        NSWorkspace.shared.setIcon(icon, forFile: url.path, options: [])
    }

    /// Extracts a single-file `.nicias` zip archive into a visible folder next to the archive
    /// (or into `destinationDirectory`). The archive's wrapper folder is flattened so the
    /// result is `<name>/workflow.json + icon.png + scripts/ + resources/ + bin/`.
    func extractPackage(from url: URL, into destinationDirectory: URL? = nil) throws -> URL {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError("文件不存在：\(url.lastPathComponent)")
        }
        guard !isDirectory.boolValue else {
            throw AppError("这是一个文件夹形式的 .nicias 包，本身已经解压，无需再解压")
        }
        let unpacked = fm.temporaryDirectory.appendingPathComponent("nicias-extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: unpacked) }
        do {
            try runDitto(["-x", "-k", url.path, unpacked.path])
        } catch {
            throw AppError("无法解压 .nicias 包：\(error.localizedDescription)")
        }
        guard let json = findWorkflowJSON(in: unpacked) else {
            throw AppError("不是有效的 .nicias 归档：压缩包里缺少 workflow.json")
        }
        let packageRoot = json.deletingLastPathComponent()
        let parent = destinationDirectory ?? url.deletingLastPathComponent()
        let rawName = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = rawName.isEmpty ? "Nicias 归档" : rawName
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let target = uniqueDirectoryURL(in: parent, baseName: baseName)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        do {
            let items = try fm.contentsOfDirectory(at: packageRoot, includingPropertiesForKeys: nil, options: [])
            for item in items {
                let dst = target.appendingPathComponent(item.lastPathComponent)
                try fm.moveItem(at: item, to: dst)
            }
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
        return target
    }

    private func uniqueDirectoryURL(in parent: URL, baseName: String) -> URL {
        let fm = FileManager.default
        var candidate = parent.appendingPathComponent(baseName, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(baseName)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    /// Prepare resources for a new ID. Only saveChanges publishes workflow.json,
    /// after the caller has assigned the final sort order and trigger configuration.
    @concurrent
    func prepareImport(from url: URL,
                       approveRust: @MainActor @Sendable () -> Bool = { false }) async throws -> Workflow {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError("文件不存在：\(url.lastPathComponent)")
        }
        // Compile in an unpublished package on the store volume. A final rename
        // preserves the exact files, with no separate execution directory.
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent(".import-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let root: URL
        if isDirectory.boolValue {
            root = staging
            for name in ["workflow.json", "scripts", "resources", "icon.png", "bin"] {
                let source = url.appendingPathComponent(name)
                if fm.fileExists(atPath: source.path) {
                    try fm.copyItem(at: source, to: root.appendingPathComponent(name))
                }
            }
        } else {
            do {
                try runDitto(["-x", "-k", url.path, staging.path])
            } catch {
                throw AppError("无法解压 .nicias 包：\(error.localizedDescription)")
            }
            guard let json = findWorkflowJSON(in: staging) else {
                throw AppError("不是有效的 workflow 包：压缩包里缺少 workflow.json")
            }
            root = json.deletingLastPathComponent()
        }
        let json = root.appendingPathComponent("workflow.json")
        let workflow = try importedMetadata(in: root)
        try ensureBundleDirs(root)
        if let plan = try WorkflowRust.read(in: root) {
            guard await approveRust() else { throw CancellationError() }
            try await plan.build(in: root)
        }
        try Task.checkCancellation()
        // The archive metadata has its old ID. The caller commits the final
        // metadata with saveChanges after assigning trigger settings and order.
        try fm.removeItem(at: json)
        try fm.moveItem(at: root, to: packageURL(for: workflow.id))
        return workflow
    }

    private func importedMetadata(in root: URL) throws -> Workflow {
        let json = root.appendingPathComponent("workflow.json")
        guard FileManager.default.fileExists(atPath: json.path),
              try json.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw AppError("不是有效的 workflow 包：缺少 workflow.json")
        }
        var workflow = try Self.decoder().decode(Workflow.self, from: Data(contentsOf: json))
        // Preserve the node IDs referenced by the edges inside this workflow.
        workflow.id = UUID()
        workflow.createdAt = Date()
        workflow.updatedAt = workflow.createdAt
        return workflow
    }

    private func findWorkflowJSON(in directory: URL) -> URL? {
        let fm = FileManager.default
        let direct = directory.appendingPathComponent("workflow.json")
        if fm.fileExists(atPath: direct.path) { return direct }
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator {
            guard url.lastPathComponent == "workflow.json" else { continue }
            if url.pathComponents.contains("__MACOSX") { continue }
            return url
        }
        return nil
    }

    private func runDitto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw AppError("无法启动 ditto：\(error.localizedDescription)")
        }
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw AppError(message.isEmpty ? "ditto 退出码 \(process.terminationStatus)" : message)
        }
    }
}
