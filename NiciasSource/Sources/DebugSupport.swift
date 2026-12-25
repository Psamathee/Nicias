import Foundation
import Combine
import AppKit

// MARK: - Shared debug log (Terminal tray)

enum LogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

struct LogEntry: Identifiable {
    let id = UUID()
    let date: Date
    let time: String
    let level: LogLevel
    let message: String
}

@MainActor
final class NiciasLog: ObservableObject {
    static let shared = NiciasLog()
    @Published private(set) var entries: [LogEntry] = []
    @Published var debugEnabled: Bool {
        didSet {
            guard oldValue != debugEnabled else { return }
            UserDefaults.standard.set(debugEnabled, forKey: "NiciasDebugEnabled")
        }
    }

    private let formatter: DateFormatter
    private let maxEntries = 600

    private init() {
        debugEnabled = UserDefaults.standard.bool(forKey: "NiciasDebugEnabled")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        formatter = f
    }

    var visibleEntries: [LogEntry] {
        debugEnabled ? entries : entries.filter { $0.level != .debug }
    }

    func clear() {
        entries.removeAll()
    }

    func debug(_ message: String) {
        guard debugEnabled else { return }
        append(.debug, message)
    }

    func info(_ message: String) { append(.info, message) }
    func warn(_ message: String) { append(.warn, message) }
    func error(_ message: String) { append(.error, message) }

    private func append(_ level: LogLevel, _ message: String) {
        let now = Date()
        let entry = LogEntry(date: now, time: formatter.string(from: now), level: level, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        if level != .debug || debugEnabled {
            FileHandle.standardError.write(Data("[Nicias][\(level.rawValue)] \(message)\n".utf8))
        }
    }
}
