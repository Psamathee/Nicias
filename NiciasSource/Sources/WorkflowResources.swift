import AppKit
import ImageIO

/// Stable editor identity, even if two workflows have the same relative path.
struct WorkflowResourceID: Hashable, Sendable {
    let workflowID: UUID
    let relativePath: String

    init(workflowID: UUID, relativePath: String) {
        self.workflowID = workflowID
        let path = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.relativePath = (path as NSString).standardizingPath
    }

    func url(in store: WorkflowStore) throws -> URL {
        let bundle = store.packageURL(for: workflowID)
        let url = try resolveBundleRelativePath(relativePath, in: bundle)
        let metadata = bundle.appendingPathComponent("workflow.json").standardizedFileURL
        guard url.path.caseInsensitiveCompare(metadata.path) != .orderedSame else {
            throw AppError("工作流配置不能在脚本编辑器中修改")
        }
        return url
    }
}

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

extension WorkflowStore {
    static func iconURL(in bundle: URL) -> URL? {
        let url = bundle.appendingPathComponent("icon.png")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func iconURL(for id: UUID) -> URL? {
        Self.iconURL(in: packageURL(for: id))
    }

    func bundleIcon(for id: UUID) -> NSImage? {
        guard let url = iconURL(for: id) else { return nil }
        return NSImage(contentsOf: url)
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

    /// Publish only a complete resource tree, never overwrite an existing package.
    func copyBundleResources(from source: URL, to destinationID: UUID) throws {
        let fm = FileManager.default
        let staging = directory.appendingPathComponent(".import-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        for item in ["icon.png", "scripts", "resources", "bin"] {
            let src = source.appendingPathComponent(item)
            guard fm.fileExists(atPath: src.path) else { continue }
            try fm.copyItem(at: src, to: staging.appendingPathComponent(item))
        }
        try ensureBundleDirs(staging)
        try fm.moveItem(at: staging, to: packageURL(for: destinationID))
    }

    func setBundleIcon(for id: UUID, from source: URL) throws {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil) else {
            throw AppError("无法读取图片：\(source.lastPathComponent)")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary),
              let png = NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:]) else {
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
        if source.lastPathComponent == "rust-build.json" || source.pathExtension.lowercased() == "rs" {
            sub = "scripts"
        } else if fm.isExecutableFile(atPath: source.path) {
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
