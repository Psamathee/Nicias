import AppKit
import Foundation
import Darwin

struct FileSearchHit {
    let url: URL
    let name: String
    let parentPath: String
    let isDirectory: Bool
    let modificationDate: Date?
}

/// Local file search backed by macOS Spotlight (`mdfind`):
/// filename/display-name matching in the user's home and Applications scopes, ranked locally.
enum FileSearchService {
    static let maxResults = 60
    private static let maxHomeCandidates = 220
    private static let maxAppCandidates = 80

    // Spotlight (mdfind / NSMetadataQuery) runs under Nicias's Files & Folders TCC
    // permission. Without touching a protected folder macOS never prompts, and
    // mdfind silently hides results in Documents/Desktop/Downloads. Probe once on
    // the first file search to trigger the system permission prompt.
    private static let accessProbeLock = NSLock()
    private static var accessProbeTask: Task<Bool, Never>?
    private static var protectedAccessDenied = false

    static func ensureProtectedScopeAccess() async -> Bool {
        let task: Task<Bool, Never> = {
            accessProbeLock.lock()
            defer { accessProbeLock.unlock() }
            if let existing = accessProbeTask { return existing }
            let created = Task.detached(priority: .userInitiated) { () -> Bool in
                let fm = FileManager.default
                var denied = false
                for name in ["Documents", "Desktop", "Downloads"] {
                    let path = fm.homeDirectoryForCurrentUser
                        .appendingPathComponent(name, isDirectory: true).path
                    errno = 0
                    if let handle = opendir(path) {
                        closedir(handle)
                    } else if errno != ENOENT {
                        denied = true
                    }
                }
                recordProtectedScope(denied: denied)
                return !denied
            }
            accessProbeTask = created
            return created
        }()
        return await task.value
    }

    private static func recordProtectedScope(denied: Bool) {
        accessProbeLock.lock()
        protectedAccessDenied = denied
        accessProbeLock.unlock()
    }

    static func hasProtectedScopeDenied() -> Bool {
        accessProbeLock.lock()
        defer { accessProbeLock.unlock() }
        return protectedAccessDenied
    }

    static func emptyResultMessage(for rawQuery: String) -> String {
        let shown = snippet(rawQuery, limit: 32)
        if hasProtectedScopeDenied() {
            return "没有找到匹配「\(shown)」的文件 · 如文件在“文稿 / 桌面 / 下载”，请到 系统设置 → 隐私与安全性 → 文件与文件夹 允许 Nicias 访问"
        }
        return "没有找到匹配「\(shown)」的本地文件"
    }

    static func tokenize(_ rawQuery: String) -> [String] {
        let edgeQuotes = CharacterSet(charactersIn: "\"'“”‘’「」『』")
        return rawQuery
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map { String($0).trimmingCharacters(in: edgeQuotes) }
            .filter { !$0.isEmpty }
    }

    /// Builds a Spotlight filename query where every whitespace-separated token must match
    /// either kMDItemFSName or kMDItemDisplayName (case/diacritic insensitive substring).
    static func spotlightExpression(for rawQuery: String) -> String? {
        let tokens = tokenize(rawQuery)
        guard !tokens.isEmpty else { return nil }
        let clauses = tokens.map { token -> String in
            let escaped = token
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "(kMDItemFSName == \"*\(escaped)*\"cd || kMDItemDisplayName == \"*\(escaped)*\"cd)"
        }
        return clauses.joined(separator: " && ")
    }

    static func searchScopes() -> [URL] {
        let fm = FileManager.default
        var scopes = [fm.homeDirectoryForCurrentUser]
        for path in ["/Applications", "/System/Applications"] where fm.fileExists(atPath: path) {
            scopes.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        return scopes
    }

    static func search(_ rawQuery: String, limit: Int = maxResults) async -> [FileSearchHit] {
        let tokens = tokenize(rawQuery)
        guard !tokens.isEmpty, let expression = spotlightExpression(for: rawQuery) else { return [] }
        _ = await ensureProtectedScopeAccess()
        var paths = Set<String>()
        let scopes = searchScopes()
        for (index, scope) in scopes.enumerated() {
            let maxLines = index == 0 ? maxHomeCandidates : maxAppCandidates
            let lines = await runMdfind(scope: scope.path, expression: expression, maxLines: maxLines)
            for line in lines { paths.insert(line) }
        }
        guard !paths.isEmpty else { return [] }
        let allPaths = Array(paths)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let hits = buildHits(paths: allPaths, tokens: tokens, limit: limit)
                continuation.resume(returning: hits)
            }
        }
    }

    static func searchItems(_ rawQuery: String) async -> [ResultItem] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [ResultItem(
                title: "find — 搜索本地文件",
                subtitle: "输入文件名关键词，例如：find report；也可以直接输入关键词后选第三项展开文件",
                icon: "folder",
                tint: .systemOrange,
                defaultAction: .none,
                valid: false
            )]
        }
        let hits = await search(trimmed)
        if hits.isEmpty {
            return [ResultItem(
                title: "没有找到「\(snippet(trimmed, limit: 40))」",
                subtitle: hasProtectedScopeDenied()
                    ? "Spotlight 未返回结果；请到 系统设置 → 隐私与安全性 → 文件与文件夹 中允许 Nicias 访问“文稿 / 桌面 / 下载”（或开启完全磁盘访问），然后重试"
                    : "Spotlight 没有返回匹配文件；试试更短的关键词，或确认 Spotlight 索引正常",
                icon: "questionmark.circle",
                tint: .systemGray,
                defaultAction: .none,
                valid: false
            )]
        }
        return hits.map { makeItem(for: $0) }
    }

    static func makeItem(for hit: FileSearchHit) -> ResultItem {
        let parent = hit.parentPath.isEmpty ? "/" : hit.parentPath
        return ResultItem(
            title: hit.name,
            subtitle: parent + (hit.isDirectory ? " · 文件夹" : ""),
            icon: hit.isDirectory ? "folder.fill" : "doc.fill",
            tint: .systemBlue,
            defaultAction: .none,
            command: .revealFile(hit.url),
            valid: true,
            fileURL: hit.url
        )
    }

    // MARK: mdfind runner

    private static func runMdfind(scope: String, expression: String, maxLines: Int) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
                process.arguments = ["-onlyin", scope, expression]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: [])
                    return
                }
                let handle = pipe.fileHandleForReading
                var data = Data()
                var lines: [String] = []
                while lines.count < maxLines {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    data.append(chunk)
                    while let newline = data.firstIndex(of: 0x0A) {
                        let lineData = data.subdata(in: data.startIndex..<newline)
                        data.removeSubrange(data.startIndex...newline)
                        guard let line = String(data: lineData, encoding: .utf8), !line.isEmpty else { continue }
                        lines.append(line)
                        if lines.count >= maxLines { break }
                    }
                }
                if process.isRunning { process.terminate() }
                process.waitUntilExit()
                continuation.resume(returning: lines)
            }
        }
    }

    // MARK: Candidate ranking

    static func buildHits(paths: [String], tokens: [String], limit: Int = maxResults) -> [FileSearchHit] {
        let fm = FileManager.default
        var seen = Set<String>()
        var hits: [FileSearchHit] = []
        for rawPath in paths {
            let path = (rawPath as NSString).standardizingPath
            guard seen.insert(path).inserted, fm.fileExists(atPath: path) else { continue }
            let url = URL(fileURLWithPath: path)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .isHiddenKey])
            let name = url.lastPathComponent
            let lowerName = name.lowercased()
            guard tokens.allSatisfy({ lowerName.contains($0.lowercased()) }) else { continue }
            let parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            let isPackage = values?.isPackage ?? false
            hits.append(FileSearchHit(url: url, name: name, parentPath: parent,
                                      isDirectory: (values?.isDirectory ?? false) && !isPackage,
                                      modificationDate: values?.contentModificationDate))
        }
        let sorted = hits.sorted { lhs, rhs in
            let ls = rankScore(lhs, tokens: tokens)
            let rs = rankScore(rhs, tokens: tokens)
            if abs(ls - rs) > 0.001 { return ls > rs }
            return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
        }
        return Array(sorted.prefix(limit))
    }

    static func rankScore(_ hit: FileSearchHit, tokens: [String]) -> Double {
        let name = hit.name.lowercased()
        let joined = tokens.joined(separator: " ").lowercased()
        var score = 0.0
        if name == joined { score += 2000 }
        else if name.hasPrefix(joined) { score += 850 }
        else if name.contains(joined) { score += 520 }
        if name.hasSuffix(joined) { score += 70 }
        let matched = tokens.reduce(0) { $0 + (name.contains($1.lowercased()) ? 1 : 0) }
        score += Double(matched) * 120
        score -= Double(min(name.count, 80)) * 1.5
        score -= Double(hit.url.pathComponents.count) * 12
        let path = hit.url.path
        if path.contains("/Library/Caches/") { score -= 360 }
        else if path.contains("/Library/") { score -= 120 }
        if path.contains("/node_modules/") || path.contains("/.git/") || path.contains("/go/pkg/") { score -= 240 }
        if hit.name.hasPrefix(".") { score -= 80 }
        if hit.isDirectory { score += 15 }
        if let date = hit.modificationDate {
            let ageDays = max(0, Date().timeIntervalSince(date) / 86_400)
            score += max(0, 60 - ageDays * 0.05)
        }
        return score
    }
}
