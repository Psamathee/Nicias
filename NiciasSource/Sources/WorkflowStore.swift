import Foundation

// MARK: - Modular workflow package storage (.nicias bundles)

final class WorkflowStore: Sendable {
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

    func ensureBundleDirs(_ package: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        for sub in ["scripts", "resources", "bin"] {
            try fm.createDirectory(at: package.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    // MARK: Load / save

    /// Unreadable packages remain on disk. Absence from this list never implies deletion.
    @MainActor
    func loadFiles(onError: (String) -> Void = { NiciasLog.shared.warn($0) }) -> [Workflow] {
        let fm = FileManager.default
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            onError("无法读取工作流目录：\(error.localizedDescription)")
            return []
        }
        var result: [Workflow] = []
        for url in urls where url.pathExtension.lowercased() == Self.bundleExtension {
            do {
                guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
                let data = try Data(contentsOf: url.appendingPathComponent("workflow.json"))
                let workflow = try Self.decoder().decode(Workflow.self, from: data)
                guard url.lastPathComponent == packageURL(for: workflow.id).lastPathComponent else {
                    throw AppError("目录名与工作流 ID 不一致")
                }
                result.append(workflow)
            } catch {
                onError("未加载 \(url.lastPathComponent)，原文件已保留：\(error.localizedDescription)")
            }
        }
        return result.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private struct Write {
        let url: URL
        let original: Data?
        let data: Data
        var permissions: Int?
        var isMetadata = false

        func restorePermissions() throws {
            if let permissions {
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
            }
        }
    }

    /// Only the workbench's explicit delete action supplies IDs. Never sweep the directory.
    func saveChanges(_ workflows: [Workflow], since previous: [Workflow] = [],
                     deleting deletedIDs: Set<UUID> = [],
                     resources: [WorkflowResourceID: String] = [:]) throws {
        let fm = FileManager.default
        let old = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(workflows.map(\.id))
        guard kept.count == workflows.count, kept.isDisjoint(with: deletedIDs) else {
            throw AppError("工作流 ID 重复或与删除列表冲突")
        }
        // Prepare every JSON before committing any edit. Preserve original bytes for rollback.
        var writes = try workflows.filter { old[$0.id] != $0 }.map { workflow in
            let package = packageURL(for: workflow.id)
            let json = package.appendingPathComponent("workflow.json")
            let original = fm.fileExists(atPath: json.path) ? try Data(contentsOf: json) : nil
            if let original {
                guard let saved = try? Self.decoder().decode(Workflow.self, from: original),
                      saved.id == workflow.id else {
                    throw AppError("无法读取 \(package.lastPathComponent)，已停止覆盖")
                }
            }
            return Write(url: json, original: original, data: try Self.encoder().encode(workflow), isMetadata: true)
        }
        // Prepare resource edits in the same transaction. Never target workflow.json
        // through the text editor or write a draft into a removed package.
        var targets = Set<URL>()
        for (file, text) in resources {
            let url = try file.url(in: self)
            guard kept.contains(file.workflowID), targets.insert(url).inserted else {
                throw AppError("资源文件目标无效或重复：\(file.relativePath)")
            }
            let exists = fm.fileExists(atPath: url.path)
            let original = exists ? try Data(contentsOf: url) : nil
            let bytes = Data(text.utf8)
            guard original != bytes else { continue }
            let mode = exists ? try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int : nil
            writes.append(Write(url: url, original: original, data: bytes, permissions: mode))
        }
        var committed = 0
        var moved: [(original: URL, temporary: URL)] = []
        let staging = directory.appendingPathComponent(".deleting-\(UUID().uuidString)", isDirectory: true)
        do {
            for write in writes {
                let parent = write.url.deletingLastPathComponent()
                if write.isMetadata {
                    try ensureBundleDirs(parent)
                } else {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try write.data.write(to: write.url, options: .atomic)
                committed += 1
                try write.restorePermissions()
            }
            for id in deletedIDs {
                let package = packageURL(for: id)
                guard fm.fileExists(atPath: package.path) else { continue }
                guard try fm.attributesOfItem(atPath: package.path)[.type] as? FileAttributeType == .typeDirectory else {
                    throw AppError("安装路径不是普通文件夹，已停止删除")
                }
                let metadata = package.appendingPathComponent("workflow.json")
                if fm.fileExists(atPath: metadata.path) {
                    guard let owner = try? Self.decoder().decode(Workflow.self, from: Data(contentsOf: metadata)),
                          owner.id == id else {
                        throw AppError("本机工作流标识已变化，已停止删除")
                    }
                }
                // Workbench deletes one confirmed package. This is the final
                // fallible operation, so propagate failure before updating the UI.
                if deletedIDs.count == 1 {
                    try fm.removeItem(at: package)
                    break
                }
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                let temporary = staging.appendingPathComponent(package.lastPathComponent)
                try fm.moveItem(at: package, to: temporary)
                moved.append((package, temporary))
            }
        } catch {
            var failures: [String] = []
            for entry in moved.reversed() {
                do { try fm.moveItem(at: entry.temporary, to: entry.original) }
                catch { failures.append(entry.temporary.path) }
            }
            for write in writes.prefix(committed).reversed() {
                do {
                    if let original = write.original {
                        try original.write(to: write.url, options: .atomic)
                        try write.restorePermissions()
                    } else {
                        try fm.removeItem(at: write.url)
                    }
                } catch { failures.append(write.url.path) }
            }
            if !failures.isEmpty {
                throw AppError("\(error.localizedDescription)；未能恢复：\(failures.joined(separator: "、"))")
            }
            if !moved.isEmpty { try? fm.removeItem(at: staging) }
            throw error
        }
        if !moved.isEmpty {
            do { try fm.removeItem(at: staging) }
            catch { Task { @MainActor in NiciasLog.shared.warn("无法清理已删除的工作流：\(staging.path)") } }
        }
    }
}
