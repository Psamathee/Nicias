import Foundation

/// Independent background actions can overlap. Once shutdown starts no new action is accepted.
@MainActor
final class AppTasks {
    private var active: [UUID: Task<Void, Never>] = [:]
    private(set) var stopped = false
    var count: Int { active.count }

    func run(after delay: Duration = .zero, _ operation: @escaping @MainActor () async -> Void) {
        guard !stopped else { return }
        let id = UUID()
        active[id] = Task { [weak self] in
            defer { self?.active[id] = nil }
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    func shutdown() -> [Task<Void, Never>] {
        stopped = true
        let pending = Array(active.values)
        active.removeAll()
        for task in pending { task.cancel() }
        return pending
    }

    isolated deinit { for task in active.values { task.cancel() } }
}

/// Reply to AppKit once. Leave room for process cleanup without letting an unresponsive
/// external service hold the app open indefinitely.
@MainActor
final class TerminationWait {
    private var completion: (() -> Void)?
    private var deadline: Task<Void, Never>?
    private var drain: Task<Void, Never>?

    func start(_ tasks: [Task<Void, Never>], timeout: Duration = .seconds(3), reply: @escaping () -> Void) {
        guard completion == nil else { return }
        completion = reply
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish()
        }
        drain = Task { [weak self] in
            for task in tasks {
                await task.value
                if Task.isCancelled { return }
            }
            self?.finish()
        }
    }

    private func finish() {
        let reply = completion
        completion = nil
        deadline?.cancel()
        deadline = nil
        drain?.cancel()
        drain = nil
        reply?()
    }
}
