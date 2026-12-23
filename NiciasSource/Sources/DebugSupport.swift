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
        if Thread.isMainThread { entries.removeAll() } else { DispatchQueue.main.async { self.entries.removeAll() } }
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
        let work = {
            self.entries.append(entry)
            if self.entries.count > self.maxEntries {
                self.entries.removeFirst(self.entries.count - self.maxEntries)
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
        if level != .debug || debugEnabled {
            fputs("[Nicias][\(level.rawValue)] \(message)\n", stderr)
        }
    }
}
