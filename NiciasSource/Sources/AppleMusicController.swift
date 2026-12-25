import AppKit

/// Music is a single player. Commands arriving during queue creation must observe the
/// new album, even if the panel has already closed or another workflow is running.
@MainActor
final class AppleMusicController {
    typealias Runner = @MainActor (String, [String]) async throws -> String
    private static let shared = AppleMusicController(run: runOsascript)
    private let run: Runner
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private struct Session {
        let album: String
        let paths: [String]
        var directIndex: Int
        var mode: String { directIndex == 0 ? "queue" : "direct" }

        mutating func confirm(_ result: String) throws {
            if result == "queue" {
                directIndex = 0
            } else if result.hasPrefix("direct:"), let index = Int(result.dropFirst(7)),
                      index > 0, index <= paths.count {
                directIndex = index
            } else {
                throw AppError("音乐没有确认播放位置")
            }
        }
    }
    private var session: Session?

    init(run: @escaping Runner) { self.run = run }

    private func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { busy = false }
        else { waiting.removeFirst().resume() }
    }

    static func perform(_ action: AppleMusicAction) async throws -> String {
        let result = try await shared.command(action)
        switch result {
        case "first": showNotice("已经是专辑第一首")
        case "last": showNotice("已经是专辑最后一首")
        case "direct": showNotice("音乐未能建立完整列表，可用 Nicias 快捷键切歌")
        default: break
        }
        return result
    }

    static func play(queue: [URL], startIndex: Int, album: String) async throws {
        guard queue.indices.contains(startIndex) else { throw AppError("选中的歌曲已不在队列中") }
        let selected = queue[startIndex]
        guard FileManager.default.fileExists(atPath: selected.path) else {
            throw AppError("找不到音乐文件：\(selected.lastPathComponent)")
        }
        if try await shared.select(queue: queue, startIndex: startIndex, album: album) == "direct" {
            showNotice("音乐未能建立完整列表，可用 Nicias 快捷键切歌")
        }
    }

    private static func showNotice(_ note: String) {
        HUDController.shared.show(symbol: "music.note", title: "音乐库", message: note,
                                  tint: .systemPink, duration: 2.4)
    }

    func select(queue: [URL], startIndex: Int, album: String) async throws -> String {
        guard queue.indices.contains(startIndex) else { throw AppError("选中的歌曲已不在队列中") }
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        let paths = queue.map { $0.path }
        var next = Session(album: album, paths: paths, directIndex: 0)
        let result = try await run(MusicQueueScript.source, [String(startIndex + 1), album, "select", "0"] + paths)
        try next.confirm(result)
        session = next
        return next.mode
    }

    func command(_ action: AppleMusicAction) async throws -> String {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard var active = session, action == .nextTrack || action == .previousTrack else {
            let result = try await run(action.applescript, [])
            if action == .stop { session = nil }
            return result
        }
        let direction = action == .nextTrack ? "next" : "previous"
        let result = try await run(MusicQueueScript.source, [direction, active.album, active.mode, String(active.directIndex)] + active.paths)
        switch result {
        case "external":
            session = nil
            return ""
        case "first", "last": return result
        default:
            let previousMode = active.mode
            try active.confirm(result)
            session = active
            return previousMode == active.mode ? "" : active.mode
        }
    }

    private static func runOsascript(_ script: String, _ arguments: [String]) async throws -> String {
        let result = try await WorkflowProcess.capture(executable: URL(fileURLWithPath: "/usr/bin/osascript"),
                                                       arguments: ["-e", script] + arguments)
        guard result.exitCode == 0 else {
            let error = [result.stderr, result.stdout].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = error.lowercased()
            if error.contains("-1743") || error.contains("-10004") || lower.contains("not authorized") ||
                lower.contains("not allowed") || error.contains("不允许") {
                throw AppError("需要自动化权限：请到 系统设置 → 隐私与安全性 → 自动化 中允许 Nicias 控制「音乐」，然后重试。", permission: .musicAutomation)
            }
            throw AppError(error.isEmpty ? "音乐控制失败（\(result.exitCode)）" : snippet(error, limit: 150))
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
