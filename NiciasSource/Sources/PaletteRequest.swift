import Foundation

/// One replaceable operation. Late values and errors from a cancelled request are ignored,
/// even if the underlying provider does not implement cooperative cancellation.
@MainActor
final class PaletteRequest {
    private var task: Task<Void, Never>?
    // Replaced requests may still be reaping a child process.
    private var draining: [UInt64: Task<Void, Never>] = [:]
    private(set) var revision: UInt64 = 0
    var isPending: Bool { task != nil }

    func cancel() {
        revision &+= 1
        task?.cancel()
        task = nil
    }

    func shutdown() -> [Task<Void, Never>] {
        cancel()
        return Array(draining.values)
    }

    @discardableResult
    func start<Value>(after delay: Duration = .zero,
                      willStart: @escaping @MainActor () -> Void = {},
                      operation: @escaping @MainActor () async throws -> Value,
                      completion: @escaping @MainActor (Result<Value, Error>) -> Void) -> Task<Void, Never> {
        cancel()
        let ticket = revision
        let next = Task { [weak self] in
            defer { self?.draining[ticket] = nil }
            let result: Result<Value, Error>
            do {
                if delay > .zero { try await Task.sleep(for: delay) }
                guard self?.revision == ticket, !Task.isCancelled else { return }
                willStart()
                try Task.checkCancellation()
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            guard let self, self.revision == ticket, !Task.isCancelled else { return }
            self.task = nil
            completion(result)
        }
        draining[ticket] = next
        task = next
        return next
    }

    isolated deinit { task?.cancel() }
}
