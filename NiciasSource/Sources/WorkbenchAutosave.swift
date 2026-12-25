import Foundation

/// Owned by one editor. Keep the last committed snapshot until every write succeeds.
@MainActor
final class WorkbenchAutosave {
    private var saved: [Workflow]
    private struct Draft {
        let original: String?
        var text: String
    }
    private var drafts: [WorkflowResourceID: Draft] = [:]
    private var scheduled: Task<Void, Never>?
    private let delay: Duration

    init(workflows: [Workflow], delay: Duration) {
        saved = workflows
        self.delay = delay
    }

    func hasChanges(_ workflows: [Workflow]) -> Bool {
        !drafts.isEmpty || saved != workflows
    }

    func draft(for file: WorkflowResourceID) -> String? { drafts[file]?.text }

    func timestamp(for edited: Workflow) -> Date {
        guard let original = saved.first(where: { $0.id == edited.id }) else { return Date() }
        var candidate = edited
        candidate.updatedAt = original.updatedAt
        return candidate == original ? original.updatedAt : Date()
    }

    func edit(_ file: WorkflowResourceID, text: String, in store: WorkflowStore) {
        let draft = drafts[file] ?? Draft(original: store.readResource(workflowID: file.workflowID,
                                                                       relativePath: file.relativePath), text: text)
        drafts[file] = draft.original == text ? nil : Draft(original: draft.original, text: text)
    }

    func cancel() {
        scheduled?.cancel()
        scheduled = nil
    }

    func schedule(_ save: @escaping @MainActor () -> Void) {
        cancel()
        scheduled = Task { [delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            save()
        }
    }

    func commit(_ workflows: [Workflow], to store: WorkflowStore, deleting deleted: Set<UUID> = []) throws {
        cancel()
        let resources = drafts.filter { !deleted.contains($0.key.workflowID) }.mapValues(\.text)
        try store.saveChanges(workflows, since: saved, deleting: deleted, resources: resources)
        saved = workflows
        drafts.removeAll()
    }

    isolated deinit { scheduled?.cancel() }
}
