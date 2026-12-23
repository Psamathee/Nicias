import Foundation
import AppKit

// MARK: - Bundle helpers

func resolveBundleRelativePath(_ relativePath: String, in bundleURL: URL) throws -> URL {
    let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
        throw AppError("请填写包内相对路径（例如 scripts/foo.sh 或 bin/tool）")
    }
    let base = bundleURL.standardizedFileURL
    let candidate = base.appendingPathComponent(trimmed).standardizedFileURL
    let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
    guard candidate.path.hasPrefix(prefix) else {
        throw AppError("资源路径不能离开 workflow 包：\(relativePath)")
    }
    return candidate
}

// MARK: - Modular workflow package storage (.nicias bundles)

final class WorkflowStore {
    static let shared = WorkflowStore(directory: defaultDirectory())
    static let bundleExtension = "nicias"
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static func defaultDirectory() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let custom = env["NICIAS_WORKFLOWS_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Nicias/Workflows", isDirectory: true)
    }

    private var markerURL: URL { directory.appendingPathComponent(".seeded-graph") }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func packageURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(Self.bundleExtension)", isDirectory: true)
    }

    func bundleURL(for id: UUID) -> URL {
        packageURL(for: id)
    }

    func iconURL(for id: UUID) -> URL? {
        let url = packageURL(for: id).appendingPathComponent("icon.png")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func bundleIcon(for id: UUID) -> NSImage? {
        guard let url = iconURL(for: id) else { return nil }
        return NSImage(contentsOf: url)
    }

    private func ensureBundleDirs(_ package: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        for sub in ["scripts", "resources", "bin"] {
            try fm.createDirectory(at: package.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    // MARK: Load / save

    /// Loads workflows stored as .nicias bundles. There is no auto-seeding: a fresh or
    /// cleared store stays empty until the user explicitly imports a .nicias package.
    func loadOrSeed() -> [Workflow] {
        loadFiles()
    }

    func loadFiles() -> [Workflow] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var result: [Workflow] = []
        for url in urls where url.pathExtension.lowercased() == Self.bundleExtension {
            let jsonURL = url.appendingPathComponent("workflow.json")
            guard let data = try? Data(contentsOf: jsonURL),
                  let workflow = try? Self.decoder().decode(Workflow.self, from: data) else { continue }
            result.append(workflow)
        }
        return result.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func saveAll(_ workflows: [Workflow]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let keep = Set(workflows.map { "\($0.id.uuidString).\(Self.bundleExtension)" })
        if let existing = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in existing where url.pathExtension.lowercased() == Self.bundleExtension && !keep.contains(url.lastPathComponent) {
                try? fm.removeItem(at: url)
            }
        }
        for workflow in workflows {
            let package = packageURL(for: workflow.id)
            try ensureBundleDirs(package)
            let data = try Self.encoder().encode(workflow)
            try data.write(to: package.appendingPathComponent("workflow.json"), options: .atomic)
        }
        if !fm.fileExists(atPath: markerURL.path) {
            try Data("1".utf8).write(to: markerURL)
        }
    }

    // MARK: Import / export

    /// Exports a single-file `.nicias` package (a zip archive containing workflow.json,
    /// optional icon and bundle resources). Environment values marked not-to-export are
    /// cleared only in the exported copy.
    func exportWorkflow(_ workflow: Workflow, to url: URL) throws {
        let fm = FileManager.default
        let source = packageURL(for: workflow.id)
        try ensureBundleDirs(source)
        let data = try Self.encoder().encode(workflow)
        try data.write(to: source.appendingPathComponent("workflow.json"), options: .atomic)
        var destination = url
        if destination.pathExtension.lowercased() != Self.bundleExtension {
            destination = destination.appendingPathExtension(Self.bundleExtension)
        }

        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("nicias-export-\(UUID().uuidString)", isDirectory: true)
        let payload = stagingRoot.appendingPathComponent("\(workflow.id.uuidString).\(Self.bundleExtension)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        try fm.copyItem(at: source, to: payload)
        let exportedData = try Self.encoder().encode(workflow.sanitizedForExport())
        try exportedData.write(to: payload.appendingPathComponent("workflow.json"), options: .atomic)

        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", payload.path, destination.path])
        applyDocumentIcon(to: destination)
    }

    /// Finder otherwise keeps showing the old generic archive icon for overwritten paths
    /// or until its icon cache refreshes; embedding the custom icon per exported file makes
    /// the scroll/workflow icon appear immediately.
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

    /// Imports a `.nicias` single-file package (zip archive) or a legacy `.nicias` folder.
    func importPackage(from url: URL) throws -> Workflow {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw AppError("文件不存在：\(url.lastPathComponent)")
        }
        var packageRoot = url
        var unpackedTemp: URL?
        defer { if let temp = unpackedTemp { try? fm.removeItem(at: temp) } }

        if !isDirectory.boolValue {
            let unpacked = fm.temporaryDirectory.appendingPathComponent("nicias-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
            unpackedTemp = unpacked
            do {
                try runDitto(["-x", "-k", url.path, unpacked.path])
            } catch {
                throw AppError("无法解压 .nicias 包：\(error.localizedDescription)")
            }
            guard let json = findWorkflowJSON(in: unpacked) else {
                throw AppError("不是有效的 workflow 包：压缩包里缺少 workflow.json")
            }
            packageRoot = json.deletingLastPathComponent()
        }

        let jsonURL = packageRoot.appendingPathComponent("workflow.json")
        guard fm.fileExists(atPath: jsonURL.path) else {
            throw AppError("不是有效的 workflow 包：缺少 workflow.json")
        }
        let data = try Data(contentsOf: jsonURL)
        var workflow = try Self.decoder().decode(Workflow.self, from: data)
        workflow.id = UUID()
        workflow.createdAt = Date()
        workflow.updatedAt = Date()
        // Node IDs only need to be unique inside this workflow; keep them so edges stay valid.
        let destination = packageURL(for: workflow.id)
        try ensureBundleDirs(destination)
        for item in ["icon.png", "scripts", "resources", "bin"] {
            let src = packageRoot.appendingPathComponent(item)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = destination.appendingPathComponent(item)
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
        }
        let out = try Self.encoder().encode(workflow)
        try out.write(to: destination.appendingPathComponent("workflow.json"), options: .atomic)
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
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw AppError(message.isEmpty ? "ditto 退出码 \(process.terminationStatus)" : message)
        }
    }

    // MARK: Bundle resources

    /// Copies bundle-relative files from one workflow package to another.
    /// Returns a map of source-relative path → destination-relative path. Identical existing
    /// files are reused; colliding files with different contents are saved as `name-2.ext` etc.
    func copyResources(from sourceID: UUID, relativePaths: [String], to destinationID: UUID) -> [String: String] {
        let fm = FileManager.default
        let source = packageURL(for: sourceID)
        let destination = packageURL(for: destinationID)
        try? ensureBundleDirs(destination)
        var mapping: [String: String] = [:]
        for rel in relativePaths {
            guard let src = try? resolveBundleRelativePath(rel, in: source), fm.fileExists(atPath: src.path),
                  let dst = try? resolveBundleRelativePath(rel, in: destination) else { continue }
            var targetRel = rel
            var targetURL = dst
            if fm.fileExists(atPath: dst.path) {
                if fm.contentsEqual(atPath: src.path, andPath: dst.path) {
                    mapping[rel] = rel
                    continue
                }
                let ns = rel as NSString
                let dir = ns.deletingLastPathComponent
                let file = ns.lastPathComponent as NSString
                let ext = file.pathExtension
                let stem = file.deletingPathExtension
                var counter = 2
                var reused = false
                while fm.fileExists(atPath: targetURL.path) {
                    let name = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
                    let candidateRel = dir.isEmpty ? name : "\(dir)/\(name)"
                    guard let candidateURL = try? resolveBundleRelativePath(candidateRel, in: destination) else { break }
                    targetRel = candidateRel
                    targetURL = candidateURL
                    if fm.contentsEqual(atPath: src.path, andPath: targetURL.path) {
                        reused = true
                        break
                    }
                    counter += 1
                }
                if reused {
                    mapping[rel] = targetRel
                    continue
                }
            }
            guard !fm.fileExists(atPath: targetURL.path) else { continue }
            do {
                try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: targetURL)
                mapping[rel] = targetRel
            } catch {
                continue
            }
        }
        return mapping
    }

    func copyBundleResources(from sourceID: UUID, to destinationID: UUID) {
        let fm = FileManager.default
        let source = packageURL(for: sourceID)
        let destination = packageURL(for: destinationID)
        try? ensureBundleDirs(destination)
        for item in ["icon.png", "scripts", "resources", "bin"] {
            let src = source.appendingPathComponent(item)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = destination.appendingPathComponent(item)
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try? fm.copyItem(at: src, to: dst)
        }
    }

    func setBundleIcon(for id: UUID, from source: URL) throws {
        guard let image = NSImage(contentsOf: source) else {
            throw AppError("无法读取图片：\(source.lastPathComponent)")
        }
        let original = image.size
        guard original.width > 0, original.height > 0 else {
            throw AppError("图片尺寸无效")
        }
        let maxSide: CGFloat = 256
        let scale = min(1, maxSide / max(original.width, original.height))
        let newSize = NSSize(width: max(1, (original.width * scale).rounded()), height: max(1, (original.height * scale).rounded()))
        let resized = NSImage(size: newSize)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: newSize), from: .zero, operation: .copy, fraction: 1)
        resized.unlockFocus()
        guard let png = ImageTool.pngData(from: resized) else {
            throw AppError("无法转换图标为 PNG")
        }
        let package = packageURL(for: id)
        try ensureBundleDirs(package)
        try png.write(to: package.appendingPathComponent("icon.png"), options: .atomic)
    }

    func removeBundleIcon(for id: UUID) {
        try? FileManager.default.removeItem(at: packageURL(for: id).appendingPathComponent("icon.png"))
    }

    func addResource(to id: UUID, from source: URL) throws -> String {
        let fm = FileManager.default
        let package = packageURL(for: id)
        try ensureBundleDirs(package)
        let scriptExts: Set<String> = ["sh", "zsh", "bash", "py", "rb", "js", "ts", "go", "rs", "pl", "applescript", "scpt"]
        let sub: String
        if fm.isExecutableFile(atPath: source.path) {
            sub = "bin"
        } else if scriptExts.contains(source.pathExtension.lowercased()) {
            sub = "scripts"
        } else {
            sub = "resources"
        }
        let dir = package.appendingPathComponent(sub, isDirectory: true)
        let ext = source.pathExtension
        let baseName = source.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "/", with: "-")
        var name = source.lastPathComponent
        var dest = dir.appendingPathComponent(name)
        var counter = 2
        while fm.fileExists(atPath: dest.path) {
            name = ext.isEmpty ? "\(baseName)-\(counter)" : "\(baseName)-\(counter).\(ext)"
            dest = dir.appendingPathComponent(name)
            counter += 1
        }
        try fm.copyItem(at: source, to: dest)
        return "\(sub)/\(name)"
    }

    func resourceFiles(for id: UUID) -> [String] {
        let fm = FileManager.default
        let package = packageURL(for: id)
        var out: [String] = []
        let prefix = package.standardizedFileURL.path + "/"
        for sub in ["scripts", "resources", "bin"] {
            let dir = package.appendingPathComponent(sub, isDirectory: true)
            guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let path = url.standardizedFileURL.path
                if path.hasPrefix(prefix) { out.append(String(path.dropFirst(prefix.count))) }
            }
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func readResource(workflowID: UUID, relativePath: String, maxBytes: Int = 300_000) -> String? {
        guard let url = try? resolveBundleRelativePath(relativePath, in: packageURL(for: workflowID)),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func writeResource(workflowID: UUID, relativePath: String, text: String) throws {
        let fm = FileManager.default
        let url = try resolveBundleRelativePath(relativePath, in: packageURL(for: workflowID))
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}

// MARK: - Graph execution engine

struct WorkflowPayload {
    var text: String = ""
    var imageData: Data? = nil
    var items: [ResultItem]? = nil
    /// Key-value parameters collected from connection lines along the current path.
    var vars: [String: String] = [:]
}

struct WorkflowRunResult {
    let items: [ResultItem]
    let wantsPalette: Bool
    let finalText: String
    let didSideEffect: Bool
}

final class GraphRunContext {
    let workflow: Workflow
    let bundleURL: URL
    let config: AppConfig
    let triggerID: UUID
    let initialText: String
    let paletteExpected: Bool
    let providers: TriggerInputProviders
    var visited = Set<UUID>()
    var results: [ResultItem] = []
    var wantsPalette = false
    var didSideEffect = false
    var didCopy = false
    var finalText = ""
    var lastSelection = ""
    var lastClipboard = ""

    init(workflow: Workflow, bundleURL: URL, config: AppConfig, triggerID: UUID, initialText: String,
         providers: TriggerInputProviders = .live) {
        self.workflow = workflow
        self.bundleURL = bundleURL
        self.config = config
        self.triggerID = triggerID
        self.initialText = initialText
        self.paletteExpected = workflow.hasPaletteOutput(from: triggerID)
        self.providers = providers
        self.finalText = initialText
    }
}

private final class DataBox {
    var data = Data()
}

/// Injectable system input for tests; production uses the live pasteboard / selection readers.
struct TriggerInputProviders {
    var clipboard: () -> String
    var selection: () -> String?
    var isLive: Bool
    var clipboardImage: () -> Data? = { ImageTool.clipboardImageData() }
    /// Returns the path of a temp PNG produced by the screenshot action (nil = cancelled).
    var screenshotFile: () async throws -> String? = {
        guard let url = try await ScreenshotCapture.captureSelectionFile() else { return nil }
        return url.path
    }
    /// Tests inject a fake screenshot path and bypass the macOS screen-recording check.
    var screenshotIsStub: Bool = false
    /// Clipboard writer for the「复制到剪贴板」card (tests inject a capture closure).
    var writeClipboard: (String) -> Void = { ClipboardHelper.copy($0) }
    /// Apple Music action executor (tests inject a recorder instead of driving Music.app).
    var appleMusicPerform: (AppleMusicAction) async throws -> String = { try await AppleMusicController.perform($0) }

    static let live = TriggerInputProviders(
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

enum WorkflowEngine {
    static func run(workflow: Workflow, triggerNodeID: UUID, initialText: String, config: AppConfig,
                    bundleURL: URL, providers: TriggerInputProviders = .live) async throws -> WorkflowRunResult {
        guard let trigger = workflow.node(triggerNodeID), trigger.kind.isTrigger else {
            let message = "找不到触发卡片"
            NiciasLog.shared.error("✗ 运行 workflow「\(workflow.name)」失败：\(message)")
            throw AppError(message)
        }
        let inputPreview = initialText.isEmpty ? "（空）" : snippet(initialText, limit: 90)
        NiciasLog.shared.info("▶ 运行 workflow「\(workflow.name)」· 触发「\(trigger.displayTitle)」· 输入：\(inputPreview)")
        do {
            guard trigger.enabled else {
                throw AppError("触发卡片「\(trigger.displayTitle)」已停用")
            }
            let edges = workflow.outgoingEdges(from: triggerNodeID)
            guard !edges.isEmpty else {
                throw AppError("触发卡片「\(trigger.displayTitle)」还没有连线到任何卡片")
            }

            let inputSource = trigger.inputSourceKind
            let isTypedTrigger = trigger.kind == .triggerKeyword || trigger.kind == .triggerDefault

            // Palette input debounce is handled by the palette dialog itself; all other
            // trigger delays wait here before reading input / starting downstream cards.
            if inputSource != .paletteInput && trigger.delay > 0 {
                let seconds = max(0, min(trigger.delay, 600))
                if seconds > 0 {
                    NiciasLog.shared.debug("  ⏳ 触发延迟 \(String(format: "%.2g", seconds)) 秒")
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                }
            }

            var resolvedText = ""
            var startImageData: Data?
            var startClipboard = ""
            var startSelection = ""
            switch inputSource {
            case .none:
                resolvedText = isTypedTrigger ? initialText : ""
            case .clipboard:
                let clip = providers.clipboard()
                startClipboard = clip
                let trimmed = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    resolvedText = trimmed
                } else if let image = providers.clipboardImage() {
                    startImageData = image
                } else {
                    throw AppError("剪贴板里没有文本或图片")
                }
            case .selection:
                if providers.isLive && !Permissions.accessibility {
                    throw AppError("读取选中文本需要「辅助功能」权限。请到 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias，然后重试。", permission: .accessibility)
                }
                guard let selected = providers.selection() else {
                    throw AppError("未检测到选中文本。请先在任意应用中选中文字，然后重试。")
                }
                let line = oneLine(selected)
                guard !line.isEmpty else { throw AppError("未检测到选中文本") }
                startSelection = line
                resolvedText = line
            case .paletteInput:
                resolvedText = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let ctx = GraphRunContext(workflow: workflow, bundleURL: bundleURL, config: config,
                                      triggerID: triggerNodeID, initialText: resolvedText, providers: providers)
            ctx.lastClipboard = startClipboard
            ctx.lastSelection = startSelection
            let payload = WorkflowPayload(text: resolvedText, imageData: startImageData)
            let sourceNote = inputSource == .none ? "" : " · 输入来源=\(inputSource.title)" + (inputSource == .paletteInput && trigger.delay > 0 ? " · 防抖 \(String(format: "%.2g", trigger.delay))s" : "")
            NiciasLog.shared.debug("  bundle: \(bundleURL.path) · paletteExpected=\(ctx.paletteExpected)\(sourceNote)")
            for edge in edges {
                let edgePayload = try payloadForEdge(edge, from: payload, ctx: ctx)
                try await execute(nodeID: edge.toNodeID, payload: edgePayload, ctx: ctx)
            }
            if !ctx.wantsPalette && !ctx.didSideEffect {
                throw AppError("流程跑完了，但没有连接到「结果输出到面板」或复制/通知/朗读/打开链接等动作卡片。")
            }
            let result = WorkflowRunResult(items: ctx.results, wantsPalette: ctx.wantsPalette, finalText: ctx.finalText, didSideEffect: ctx.didSideEffect)
            let outcome: String
            if result.wantsPalette {
                outcome = "面板结果 \(result.items.count) 条（\(result.items.prefix(2).map { snippet($0.title, limit: 26) }.joined(separator: " | "))）"
            } else {
                outcome = "后台动作完成" + (result.finalText.isEmpty ? "" : " · 文本：\(snippet(result.finalText, limit: 70))")
            }
            NiciasLog.shared.info("✓ 完成「\(workflow.name)」：\(outcome) · 执行 \(ctx.visited.count) 张卡片")
            return result
        } catch {
            NiciasLog.shared.error("✗ 运行 workflow「\(workflow.name)」失败：\(error.localizedDescription)")
            throw error
        }
    }

    private static func describe(_ payload: WorkflowPayload) -> String {
        if let image = payload.imageData {
            return "图片 \(image.count) 字节"
        }
        if let items = payload.items, !items.isEmpty {
            return "\(items.count) 条结果 · \(snippet(items[0].title, limit: 60))"
        }
        return payload.text.isEmpty ? "（空）" : snippet(payload.text, limit: 70)
    }

    private static func execute(nodeID: UUID, payload: WorkflowPayload, ctx: GraphRunContext) async throws {
        guard !ctx.visited.contains(nodeID) else {
            NiciasLog.shared.debug("  ↷ 跳过已执行卡片 \(nodeID.uuidString.prefix(6))（避免重复/环路）")
            return
        }
        guard let node = ctx.workflow.node(nodeID) else { return }
        ctx.visited.insert(nodeID)
        let outgoing = ctx.workflow.outgoingEdges(from: nodeID)
        guard node.enabled else {
            NiciasLog.shared.debug("  ⏭ 跳过停用卡片 [\(node.kind.title)] \(node.displayTitle)，载荷原样传递")
            for edge in outgoing {
                let edgePayload = try payloadForEdge(edge, from: payload, ctx: ctx)
                try await execute(nodeID: edge.toNodeID, payload: edgePayload, ctx: ctx)
            }
            return
        }
        if node.delay > 0 {
            let seconds = max(0, min(node.delay, 600))
            if seconds > 0 {
                NiciasLog.shared.debug("  ⏳ 延迟 \(String(format: "%.2g", seconds)) 秒后执行 [\(node.kind.title)] \(node.displayTitle)")
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
        NiciasLog.shared.debug("  → [\(node.kind.title)] \(node.displayTitle) 输入：\(describe(payload))")
        if let output = try await process(node: node, payload: payload, ctx: ctx) {
            ctx.finalText = output.text
            NiciasLog.shared.debug("  ← [\(node.kind.title)] \(node.displayTitle) 输出：\(describe(output))")
            for edge in outgoing {
                let edgePayload = try payloadForEdge(edge, from: output, ctx: ctx)
                try await execute(nodeID: edge.toNodeID, payload: edgePayload, ctx: ctx)
            }
        } else {
            NiciasLog.shared.debug("  ■ [\(node.kind.title)] \(node.displayTitle) 终止分支")
        }
    }

    // MARK: Edge input / parameters

    private static func payloadForEdge(_ edge: WorkflowEdge, from payload: WorkflowPayload, ctx: GraphRunContext) throws -> WorkflowPayload {
        var out = payload
        switch edge.inputSourceKind {
        case .upstream:
            break
        case .clipboard:
            let clip = ctx.providers.clipboard()
            ctx.lastClipboard = clip
            let trimmed = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                out.text = trimmed
                out.imageData = nil
            } else if let image = ctx.providers.clipboardImage() {
                out.text = ""
                out.imageData = image
            } else {
                throw AppError("连线输入来源是剪贴板，但剪贴板里没有文本或图片")
            }
            out.items = nil
        case .clipboardImage:
            guard let image = ctx.providers.clipboardImage() else {
                throw AppError("连线输入来源是剪贴板图片，但剪贴板里没有图片")
            }
            out.text = ""
            out.imageData = image
            out.items = nil
        case .selection:
            if ctx.providers.isLive && !Permissions.accessibility {
                throw AppError("读取选中文本需要「辅助功能」权限。请到 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias，然后重试。", permission: .accessibility)
            }
            guard let selected = ctx.providers.selection() else {
                throw AppError("连线输入来源是选中文字，但当前没有检测到选中文本。请先在任意应用中选中文字，然后重试。")
            }
            let line = oneLine(selected)
            guard !line.isEmpty else { throw AppError("未检测到选中文本") }
            ctx.lastSelection = line
            out.text = line
            out.imageData = nil
            out.items = nil
        case .fixedText:
            out.text = edge.fixedText
            out.imageData = nil
            out.items = nil
        case .empty:
            out.text = ""
            out.imageData = nil
            out.items = nil
        }
        var merged = out.vars
        for (key, value) in edge.effectiveParams {
            merged[key] = value
        }
        out.vars = merged
        let fromTitle = ctx.workflow.node(edge.fromNodeID)?.displayTitle ?? "?"
        let toTitle = ctx.workflow.node(edge.toNodeID)?.displayTitle ?? "?"
        let paramNote = edge.effectiveParams.isEmpty ? "" : " · 参数 \(edge.effectiveParams.count) 个"
        NiciasLog.shared.debug("  ↔ 连线 \(fromTitle) → \(toTitle) · 传入=\(edge.inputSourceKind.title)\(paramNote)")
        return out
    }

    // MARK: Node processors

    private static func process(node: WorkflowNode, payload: WorkflowPayload, ctx: GraphRunContext) async throws -> WorkflowPayload? {
        var out = payload
        let text = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch node.kind {
        case .triggerKeyword, .triggerHotkey, .triggerDoubleTap, .triggerPrompt, .triggerQuick, .triggerDefault:
            return payload

        case .screenshot:
            if !ctx.providers.screenshotIsStub && !Permissions.screenRecording {
                throw AppError("截图需要「屏幕录制」权限。请到 系统设置 → 隐私与安全性 → 屏幕与系统音频录制 中打开 Nicias；授权后请退出并重新打开 Nicias。", permission: .screenRecording)
            }
            guard let path = try await ctx.providers.screenshotFile(), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CancellationError()
            }
            // The action outputs a temp file path string (not image bytes) so downstream
            // scripts receive it via $A. `out` starts as a copy of `payload`, keeping all
            // accumulated edge params in `out.vars` for pass-through.
            out.text = path.trimmingCharacters(in: .whitespacesAndNewlines)
            out.imageData = nil
            out.items = nil
            return out

        case .appleMusic:
            let action = node.appleMusicAction
            let detail = try await ctx.providers.appleMusicPerform(action)
            ctx.didSideEffect = true
            let note = detail.isEmpty ? action.title : "\(action.title)（\(detail)）"
            NiciasLog.shared.info("♪ Apple Music：\(note)")
            // Pure side-effect action: keep upstream payload and edge vars untouched so it
            // can sit between cards or chain with other Apple Music actions.
            return payload

        case .shell:
            guard !node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !node.file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("脚本卡片为空：请填写内联脚本")
            }
            let output = try await runShellNode(node: node, payload: payload, ctx: ctx)
            out.text = output
            out.imageData = nil
            out.items = nil
            return out

        case .scriptFile:
            let filePath = node.file.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !filePath.isEmpty else {
                throw AppError("请填写 workflow 包内的脚本或可执行文件路径（例如 scripts/foo.sh 或 bin/tool）")
            }
            let output = try await runShellNode(node: node, payload: payload, ctx: ctx)
            out.text = output
            out.imageData = nil
            out.items = nil
            return out

        case .copyToClipboard:
            let copied: String
            if node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copied = payload.text
            } else {
                copied = renderTemplate(node.value, currentText: payload.text, ctx: ctx)
            }
            guard !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("复制卡片没有可复制的内容")
            }
            ctx.providers.writeClipboard(copied)
            ctx.didCopy = true
            ctx.didSideEffect = true
            let pasted = !ctx.paletteExpected && ctx.config.autoPaste && Permissions.accessibility
            if pasted { AutoPaste.paste() }
            HUDController.shared.show(symbol: "checkmark.circle.fill", title: pasted ? "已复制并粘贴" : "已复制",
                                      message: snippet(copied), tint: .systemGreen, duration: 2.6)
            guard node.passThrough else {
                // Explicitly terminal: copy finished, do not run downstream cards.
                return nil
            }
            // The output of this card is exactly the text that was copied (template applied
            // if configured); continue passing it downstream along with edge params.
            out.text = copied
            out.imageData = nil
            out.items = nil
            return out

        case .showNotification:
            let title = node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ctx.workflow.name : renderTemplate(node.value, currentText: payload.text, ctx: ctx)
            let message = node.value2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? snippet(payload.text, limit: 90) : renderTemplate(node.value2, currentText: payload.text, ctx: ctx)
            HUDController.shared.show(symbol: ctx.workflow.iconSymbol, title: title, message: message,
                                      tint: ctx.workflow.tint, duration: 2.8)
            ctx.didSideEffect = true
            return payload

        case .speak:
            let spoken = node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? payload.text : renderTemplate(node.value, currentText: payload.text, ctx: ctx)
            guard !spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("朗读卡片没有可朗读的内容")
            }
            SpeechService.shared.speak(spoken)
            ctx.didSideEffect = true
            return payload

        case .openURL:
            let rendered = renderTemplate(node.value, currentText: payload.text, ctx: ctx).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: rendered), url.scheme != nil else {
                throw AppError("URL 无效：\(rendered)")
            }
            NSWorkspace.shared.open(url)
            ctx.didSideEffect = true
            return payload

        case .outputPalette:
            ctx.wantsPalette = true
            if let items = payload.items, !items.isEmpty {
                ctx.results.append(contentsOf: items)
            } else if !text.isEmpty {
                if let jsonItems = jsonResultItems(from: payload.text, ctx: ctx) {
                    if jsonItems.isEmpty {
                        ctx.results.append(.error("JSON 没有可显示的条目", "上游脚本返回了空数组或空对象"))
                    } else {
                        ctx.results.append(contentsOf: jsonItems)
                    }
                } else {
                    let item = makeTextItem(payload.text, subtitle: ctx.workflow.name, icon: ctx.workflow.iconSymbol,
                                            tint: ctx.workflow.tint, ctx: ctx)
                    ctx.results.append(item)
                }
            } else {
                ctx.results.append(.error("结果输出没有内容", "上游卡片没有产生文本或结果，请检查连线"))
            }
            return nil
        }
    }

    // MARK: JSON → palette rows

    private static func jsonResultItems(from text: String, ctx: GraphRunContext) -> [ResultItem]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[" else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        guard value is [Any] || value is [String: Any] else { return nil }
        return itemsFromJSONValue(value, ctx: ctx)
    }

    private static func itemsFromJSONValue(_ value: Any, ctx: GraphRunContext) -> [ResultItem]? {
        if let array = value as? [Any] {
            return jsonArrayItems(array, ctx: ctx)
        }
        guard let dict = value as? [String: Any] else { return nil }
        // Envelope objects such as {"items": [...]} or {"results": [...]}
        for key in ["items", "results", "entries", "data", "list", "rows", "suggestions", "translations", "definitions", "records"] {
            if let array = dict[key] as? [Any] { return jsonArrayItems(array, ctx: ctx) }
            if let nested = dict[key] as? [String: Any], let nestedItems = itemsFromJSONValue(nested, ctx: ctx) { return nestedItems }
        }
        let titleKeys: Set<String> = ["title", "name", "word", "term", "headword", "key", "label", "text", "query", "expression", "phrase", "lemma"]
        let lowerKeys = Set(dict.keys.map { $0.lowercased() })
        if !lowerKeys.isDisjoint(with: titleKeys) {
            return [jsonObjectItem(dict, fallbackTitle: ctx.workflow.name, ctx: ctx)]
        }
        // A plain key → value object renders one row per key.
        var out: [ResultItem] = []
        for key in dict.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard let raw = dict[key] else { continue }
            let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            out.append(jsonTextItem(text, titleOverride: key, subtitle: "JSON", detail: prettyJSON(raw), ctx: ctx))
        }
        return out
    }

    private static func jsonArrayItems(_ array: [Any], ctx: GraphRunContext) -> [ResultItem] {
        var out: [ResultItem] = []
        for (index, element) in array.enumerated() {
            switch element {
            case let dict as [String: Any]:
                out.append(jsonObjectItem(dict, fallbackTitle: "条目 \(index + 1)", ctx: ctx))
            case let nested as [Any]:
                let text = nested.map { jsonDisplayString($0) }.joined(separator: " · ")
                if !text.isEmpty {
                    out.append(jsonTextItem(text, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: prettyJSON(nested), ctx: ctx))
                }
            case let string as String:
                if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(jsonTextItem(string, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: string, ctx: ctx))
                }
            case let number as NSNumber:
                out.append(jsonTextItem(number.stringValue, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: number.stringValue, ctx: ctx))
            default:
                break
            }
        }
        return out
    }

    private static func paletteColor(named raw: String) -> NSColor? {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.hasPrefix("system") { key.removeFirst(6) }
        switch key {
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "orange": return .systemOrange
        case "green": return .systemGreen
        case "teal": return .systemTeal
        case "indigo": return .systemIndigo
        case "pink": return .systemPink
        case "red": return .systemRed
        case "yellow": return .systemYellow
        case "gray", "grey": return .systemGray
        case "brown": return .systemBrown
        case "mint": return .systemMint
        case "cyan": return .systemCyan
        default: return nil
        }
    }

    private static func jsonObjectItem(_ object: [String: Any], fallbackTitle: String, ctx: GraphRunContext) -> ResultItem {
        let titleKeys = ["title", "name", "word", "term", "headword", "key", "label", "text", "query", "expression", "phrase", "lemma"]
        let subtitle2Keys = ["subtitle2", "subtitle_2", "subtitle_right", "right_subtitle", "subtitleright", "subtitle_r", "caption"]
        let styleKeys = ["font", "font_family", "fontfamily", "title_font", "titlefont", "weight", "font_weight", "fontweight", "title_weight", "titleweight", "italic", "title_italic", "titleitalic", "title_icon", "titleicon", "heading_icon", "headingicon"]
        let promptTokenKeys = ["prompt_tokens", "input_tokens", "promptTokens", "inputTokens", "tokens_in", "upload_tokens", "upstream_tokens"]
        let completionTokenKeys = ["completion_tokens", "output_tokens", "completionTokens", "outputTokens", "tokens_out", "download_tokens", "downstream_tokens"]
        let totalTokenKeys = ["total_tokens", "totalTokens", "tokens"]
        let tokenKeys = promptTokenKeys + completionTokenKeys + totalTokenKeys
        let visualKeys = ["tint", "color", "row_tint", "rowColor", "preview_html", "previewHTML", "html",
                          "preview_base_url", "previewBaseURL", "children", "valid",
                          "header_style", "headerStyle", "minimal_header", "minimalHeader",
                          "children_style", "childrenStyle", "child_style", "childStyle", "large_children", "largeChildren"]
        let subtitleKeys = ["subtitle", "subtitle1", "subtitle_1", "subtitle_left", "translation", "definition", "meaning", "description", "desc", "gloss", "explanation", "value", "content", "snippet", "summary", "phonetic", "pronunciation"]
        let argKeys = ["arg", "translation", "definition", "meaning", "value", "url", "link", "content", "text"]

        func firstString(_ keys: [String]) -> String? {
            for key in keys {
                if let raw = object[key] {
                    let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return text }
                }
            }
            return nil
        }

        func firstInt(_ keys: [String], in dict: [String: Any]) -> Int? {
            for key in keys {
                guard let raw = dict[key] else { continue }
                if let n = raw as? NSNumber { return n.intValue }
                if let s = raw as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
            }
            return nil
        }
        let usageDict = object["usage"] as? [String: Any] ?? [:]
        let promptTokens = firstInt(promptTokenKeys, in: usageDict) ?? firstInt(promptTokenKeys, in: object)
        let completionTokens = firstInt(completionTokenKeys, in: usageDict) ?? firstInt(completionTokenKeys, in: object)
        let totalTokens = firstInt(totalTokenKeys, in: usageDict) ?? firstInt(totalTokenKeys, in: object)
        let usageText: String = {
            if let p = promptTokens, let c = completionTokens { return "↑ \(p) · ↓ \(c) tokens" }
            if let t = totalTokens { return "\(t) tokens" }
            return ""
        }()

        let title = firstString(titleKeys) ?? fallbackTitle
        let arg = firstString(argKeys) ?? title
        let explicitSubtitle2 = firstString(subtitle2Keys) ?? ""
        let subtitle2 = explicitSubtitle2.isEmpty ? usageText : explicitSubtitle2
        var subtitleParts: [String] = []
        for key in subtitleKeys {
            guard let raw = object[key] else { continue }
            let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != title, !subtitleParts.contains(text) { subtitleParts.append(text) }
        }
        if subtitleParts.isEmpty {
            let used = Set(titleKeys + subtitleKeys + argKeys + subtitle2Keys + styleKeys + tokenKeys + visualKeys + ["usage"])
            for key in object.keys.sorted() where !used.contains(key) {
                guard let raw = object[key] else { continue }
                if raw is [String: Any] || raw is [Any] { continue }
                let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { subtitleParts.append("\(key): \(text)") }
            }
        }
        let subtitle = subtitleParts.joined(separator: " · ")
        var item = jsonTextItem(title, titleOverride: title, subtitle: subtitle, detail: prettyJSON(object), ctx: ctx, argOverride: arg)
        if subtitle.isEmpty && !subtitle2.isEmpty {
            // JSON supplied only subtitle2 / token usage; don't inject the workflow name as subtitle1.
            item.subtitle = ""
            item.previewHTML = HTMLTemplate.simple(title: oneLine(title), subtitle: "", body: prettyJSON(object))
        }
        item.subtitle2 = subtitle2
        if let raw = object["tint"] ?? object["color"] ?? object["row_tint"] ?? object["rowColor"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = paletteColor(named: value) {
                item.tint = color
                item.rowTint = color
            }
        }
        if let raw = object["preview_html"] ?? object["previewHTML"] ?? object["html"],
           let html = raw as? String, !html.isEmpty {
            item.previewHTML = html
        }
        if let raw = object["preview_base_url"] ?? object["previewBaseURL"],
           let value = raw as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            item.previewBaseURL = url
        }
        if let rawChildren = object["children"] as? [Any] {
            item.children = jsonArrayItems(rawChildren, ctx: ctx)
        }
        if let raw = object["valid"] {
            if let b = raw as? Bool {
                item.valid = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.valid = !(s == "false" || s == "0" || s == "no")
            }
        }
        if let raw = object["header_style"] ?? object["headerStyle"] ?? object["minimal_header"] ?? object["minimalHeader"] {
            if let b = raw as? Bool {
                item.minimalHeader = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.minimalHeader = (s == "minimal" || s == "compact" || s == "plain")
            }
        }
        if let raw = object["children_style"] ?? object["childrenStyle"] ?? object["child_style"] ?? object["childStyle"] ?? object["large_children"] ?? object["largeChildren"] {
            if let b = raw as? Bool {
                item.largeChildren = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.largeChildren = (s == "large" || s == "focus" || s == "definition" || s == "prominent")
            }
        }
        if let raw = object["font"] ?? object["font_family"] ?? object["fontFamily"] ?? object["title_font"] ?? object["titleFont"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleFontName = value }
        }
        if let raw = object["weight"] ?? object["font_weight"] ?? object["fontWeight"] ?? object["title_weight"] ?? object["titleWeight"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleWeight = value }
        }
        if let raw = object["italic"] ?? object["title_italic"] ?? object["titleItalic"] {
            if let b = raw as? Bool { item.titleItalic = b }
            else { let s = jsonDisplayString(raw).lowercased(); item.titleItalic = (s == "true" || s == "1" || s == "yes") }
        }
        if let raw = object["title_icon"] ?? object["titleIcon"] ?? object["heading_icon"] ?? object["headingIcon"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleIcon = value }
        }
        return item
    }

    private static func jsonTextItem(_ text: String, titleOverride: String?, subtitle: String, detail: String,
                                     ctx: GraphRunContext, argOverride: String? = nil) -> ResultItem {
        let title = titleOverride ?? snippet(text, limit: 160)
        let arg = argOverride ?? text
        let iconFile = WorkflowStore.shared.iconURL(for: ctx.workflow.id)?.path
        let sub = subtitle.isEmpty ? ctx.workflow.name : subtitle
        return ResultItem(
            title: title,
            subtitle: sub,
            arg: arg,
            previewHTML: HTMLTemplate.simple(title: oneLine(title), subtitle: sub, body: detail),
            icon: ctx.workflow.iconSymbol,
            iconPath: iconFile,
            tint: ctx.workflow.tint,
            speakText: arg,
            audio: AudioRequest(text: arg, language: containsHan(arg) ? "zh" : "en")
        )
    }

    private static func jsonDisplayString(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        case let array as [Any]:
            return array.map { jsonDisplayString($0) }.joined(separator: "、")
        case let dict as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]),
               let text = String(data: data, encoding: .utf8) { return text }
            return String(describing: dict)
        default:
            return String(describing: value)
        }
    }

    private static func prettyJSON(_ value: Any) -> String {
        if (value is [String: Any] || value is [Any]),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let text = String(data: data, encoding: .utf8) { return text }
        return jsonDisplayString(value)
    }

    private static func makeTextItem(_ text: String, subtitle: String, icon: String, tint: NSColor, ctx: GraphRunContext) -> ResultItem {
        let iconFile = WorkflowStore.shared.iconURL(for: ctx.workflow.id)?.path
        return ResultItem(
            title: text,
            subtitle: subtitle,
            arg: text,
            previewHTML: HTMLTemplate.simple(title: oneLine(text), subtitle: subtitle, body: text),
            icon: icon,
            iconPath: iconFile,
            tint: tint,
            speakText: text,
            audio: AudioRequest(text: text, language: containsHan(text) ? "zh" : "en")
        )
    }

    // MARK: Templates

    static func strictEncode(_ s: String, allowSlash: Bool) -> String {
        var allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        if allowSlash { allowed.insert(charactersIn: "/") }
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func renderTemplate(_ template: String, currentText: String, ctx: GraphRunContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: Date())
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: Date())
        let clipboard = ctx.lastClipboard.isEmpty ? ClipboardHelper.pasteboardString() : ctx.lastClipboard
        let values: [String: String] = [
            "input": currentText,
            "query": ctx.initialText,
            "selection": ctx.lastSelection,
            "clipboard": clipboard,
            "workflow": ctx.workflow.name,
            "bundle": ctx.bundleURL.path,
            "date": date,
            "time": time
        ]
        let ns = template as NSString
        let re = try! NSRegularExpression(pattern: "\\{([a-zA-Z_]+)(?:\\|(url|urlquery))?\\}")
        let matches = re.matches(in: template, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return template }
        let result = NSMutableString(string: template)
        for m in matches.reversed() {
            let name = ns.substring(with: m.range(at: 1))
            guard var value = values[name] else { continue }
            if m.range(at: 2).location != NSNotFound {
                let filter = ns.substring(with: m.range(at: 2))
                if filter == "url" { value = strictEncode(value, allowSlash: true) }
                if filter == "urlquery" { value = strictEncode(value, allowSlash: false) }
            }
            result.replaceCharacters(in: m.range, with: value)
        }
        return result as String
    }

    // MARK: Shell

    private static func runShellNode(node: WorkflowNode, payload: WorkflowPayload, ctx: GraphRunContext) async throws -> String {
        var env = ProcessInfo.processInfo.environment

        // 1) Workflow-wide fixed environment variables.
        for variable in ctx.workflow.env {
            let key = variable.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { env[key] = variable.value }
        }
        // 2) Edge key-value parameters (override workflow env along this path).
        for (key, value) in payload.vars {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty { env[trimmedKey] = value }
        }

        // 3) Materialize the incoming payload as a temp file so scripts can accept it as
        //    a file argument or read it from NICIAS_INPUT_FILE (text -> .txt, image -> .png).
        var inputTempDir: URL?
        defer { if let dir = inputTempDir { try? FileManager.default.removeItem(at: dir) } }
        var inputFile = ""
        let inputType: String
        if let imageData = payload.imageData {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-input-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("input.png")
            try imageData.write(to: fileURL, options: .atomic)
            inputTempDir = dir
            inputFile = fileURL.path
            inputType = "image"
        } else if !payload.text.isEmpty {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-input-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("input.txt")
            try Data(payload.text.utf8).write(to: fileURL, options: .atomic)
            inputTempDir = dir
            inputFile = fileURL.path
            inputType = "text"
        } else {
            inputType = "empty"
        }

        // 4) Reserved NICIAS_* variables always win over user variables.
        let paramsJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: payload.vars, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            paramsJSON = json
        } else {
            paramsJSON = "{}"
        }
        env["NICIAS_INPUT"] = payload.text
        env["NICIAS_INPUT_FILE"] = inputFile
        env["NICIAS_INPUT_TYPE"] = inputType
        env["NICIAS_QUERY"] = ctx.initialText
        env["NICIAS_SELECTION"] = ctx.lastSelection
        env["NICIAS_CLIPBOARD"] = ctx.lastClipboard.isEmpty ? ClipboardHelper.pasteboardString() : ctx.lastClipboard
        env["NICIAS_WORKFLOW"] = ctx.workflow.name
        env["NICIAS_BUNDLE"] = ctx.bundleURL.path
        env["NICIAS_PARAMS"] = paramsJSON
        // Short command-line shorthands:
        //   $A = incoming content (text, or temp PNG path when the payload is an image)
        //   $K = JSON dict of edge key-value parameters accumulated on this path ("{}" if none)
        env["A"] = payload.imageData != nil ? inputFile : payload.text
        env["K"] = paramsJSON

        let filePath = node.file.trimmingCharacters(in: .whitespacesAndNewlines)
        let executable: URL
        let arguments: [String]
        if node.kind == .scriptFile || !filePath.isEmpty {
            let url = try resolveBundleRelativePath(filePath, in: ctx.bundleURL)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw AppError("包内脚本/程序不存在：\(filePath)")
            }
            if FileManager.default.isExecutableFile(atPath: url.path) {
                executable = url
                arguments = []
            } else {
                switch url.pathExtension.lowercased() {
                case "py":
                    executable = URL(fileURLWithPath: "/usr/bin/python3")
                case "rb":
                    executable = URL(fileURLWithPath: "/usr/bin/ruby")
                default:
                    executable = URL(fileURLWithPath: "/bin/zsh")
                }
                arguments = [url.path]
            }
        } else {
            // Script cards are command lines run in the workflow bundle directory, so
            // commands like `python3 ./scripts/foo.py` or `./bin/tool` work directly.
            executable = URL(fileURLWithPath: "/bin/zsh")
            arguments = ["-lc", node.value]
        }
        let source = (node.kind == .scriptFile || !filePath.isEmpty) ? "命令/包内文件 \(filePath)" : "命令行（\(node.value.count) 字符）"
        let workflowEnvCount = ctx.workflow.env.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let paramCount = payload.vars.keys.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        NiciasLog.shared.debug("  Shell 执行：\(source) · workflow 环境变量 \(workflowEnvCount) 个 · 连线键值参数 \(paramCount) 个 · 工作目录 \(ctx.bundleURL.path) · 图片临时文件 \(inputFile.isEmpty ? "无" : inputFile)")
        let output = try await runProcess(executable: executable, arguments: arguments, environment: env,
                                          currentDirectory: ctx.bundleURL, timeout: 120)
        NiciasLog.shared.debug("  Shell 完成：输出 \(output.isEmpty ? "（空）" : snippet(output, limit: 90))")
        return output
    }

    private static func runProcess(executable: URL, arguments: [String], environment: [String: String],
                                   currentDirectory: URL? = nil, timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.executableURL = executable
                task.arguments = arguments
                task.environment = environment
                if let currentDirectory = currentDirectory {
                    task.currentDirectoryURL = currentDirectory
                }
                let outPipe = Pipe()
                let errPipe = Pipe()
                task.standardOutput = outPipe
                task.standardError = errPipe
                task.standardInput = FileHandle.nullDevice
                do {
                    try task.run()
                } catch {
                    continuation.resume(throwing: AppError("无法启动脚本：\(error.localizedDescription)"))
                    return
                }
                let outBox = DataBox()
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let timedOut = DataBox()
                let timer = DispatchWorkItem {
                    if task.isRunning {
                        timedOut.data = Data([1])
                        task.terminate()
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                group.wait()
                timer.cancel()
                task.waitUntilExit()
                let out = String(data: outBox.data, encoding: .utf8) ?? ""
                let err = String(data: errBox.data, encoding: .utf8) ?? ""
                if task.terminationStatus != 0 || !timedOut.data.isEmpty {
                    let suffix = timedOut.data.isEmpty ? "" : "，超时"
                    continuation.resume(throwing: AppError("脚本执行失败（退出码 \(task.terminationStatus)\(suffix)）：\(snippet(err, limit: 180))"))
                } else {
                    continuation.resume(returning: out.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
    }
}
