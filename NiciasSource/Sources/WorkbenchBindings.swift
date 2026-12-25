import SwiftUI

/// Capture IDs, never array offsets or the current selection. A stale control can
/// still read its last value during teardown, but cannot recreate a deleted item.
@MainActor
extension WorkbenchModel {
    func workflowBinding(_ original: Workflow) -> Binding<Workflow> {
        let id = original.id
        return Binding(
            get: { self.workflows.first { $0.id == id } ?? original },
            set: { value in
                guard value.id == id else { return }
                self.mutateWorkflow(id) { $0 = value }
            }
        )
    }

    var selectedWorkflowBinding: Binding<Workflow>? {
        guard let workflow = workflows.first(where: { $0.id == selectedID }) else { return nil }
        return workflowBinding(workflow)
    }

    var selectedNodeBinding: Binding<WorkflowNode>? {
        binding(for: selectedNodeID, in: \.nodes)
    }

    var selectedEdgeBinding: Binding<WorkflowEdge>? {
        binding(for: selectedEdgeID, in: \.edges)
    }

    private func binding<Item: Identifiable>(for id: UUID?, in items: WritableKeyPath<Workflow, [Item]>)
        -> Binding<Item>? where Item.ID == UUID {
        guard let id, let owner = selectedID,
              let workflow = workflows.first(where: { $0.id == owner }),
              let original = workflow[keyPath: items].first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: {
                let current = self.workflows.first { $0.id == owner }
                return current?[keyPath: items].first { $0.id == id } ?? original
            },
            set: { value in
                guard value.id == id else { return }
                self.mutateWorkflow(owner) { workflow in
                    guard let index = workflow[keyPath: items].firstIndex(where: { $0.id == id }) else { return }
                    workflow[keyPath: items][index] = value
                }
            }
        )
    }
}
