import AppKit
import SwiftUI

// MARK: - Window controller

final class WorkbenchWindowController: NSWindowController, NSWindowDelegate, NSDraggingDestination {
    var onApply: (([Workflow]) -> [String])?
    var onTest: ((Workflow, String) -> Void)?
    var onExtract: (() -> Void)?
    var onClose: (() -> Void)?
    private var model: WorkbenchModel?
    private var keyMonitor: Any?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 840),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Nicias 工作台"
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("NiciasWorkbenchWindow")
        super.init(window: window)
        window.delegate = self
        window.registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(workflows: [Workflow]) {
        if model == nil { installModel(workflows) }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
    }

    private func installModel(_ workflows: [Workflow]) {
        let model = WorkbenchModel(workflows: workflows)
        model.onApply = { [weak self] list in self?.onApply?(list) ?? [] }
        model.onTest = { [weak self] workflow, input in self?.onTest?(workflow, input) }
        model.onExtract = { [weak self] in self?.onExtract?() }
        self.model = model
        window?.contentViewController = NSHostingController(rootView: WorkbenchView(model: model))
        window?.setContentSize(NSSize(width: 1440, height: 840))
        window?.title = "Nicias 工作台"
    }

    func importFiles(_ urls: [URL]) {
        model?.importFiles(urls)
    }

    // Finder provides a pasteboard item for each dragged file. Read the batch
    // synchronously before leaving the drag session and enqueue it only once.
    private func dropURLs(_ sender: NSDraggingInfo) -> [URL] {
        guard sender.draggingSourceOperationMask.contains(.copy),
              window?.attachedSheet == nil, model != nil else { return [] }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return WorkbenchModel.importCandidates(urls)
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let count = dropURLs(sender).count
        model?.dropCount = count
        guard count > 0 else { return [] }
        sender.numberOfValidItemsForDrop = count
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) { model?.dropCount = 0 }
    func draggingEnded(_ sender: NSDraggingInfo) { model?.dropCount = 0 }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !dropURLs(sender).isEmpty
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        model?.dropCount = 0
        let urls = dropURLs(sender)
        guard !urls.isEmpty, let model else { return false }
        model.importFiles(urls)
        return true
    }

    func stopImport() -> Task<Void, Never>? {
        model?.importTask?.cancel()
        return model?.importTask
    }

    func flushPendingChanges() -> Bool {
        model?.flushPendingChanges() ?? true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        flushPendingChanges()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let window = self.window, event.window === window,
                  window.attachedSheet == nil, let model = self.model else { return event }
            // Let text editors / fields handle their own copy, paste, cut, select all and delete.
            if window.firstResponder is NSTextView || window.firstResponder is NSTextField { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
                switch key {
                case "+", "=":
                    model.adjustCanvasZoom(by: 0.1)
                    return nil
                case "-", "_":
                    model.adjustCanvasZoom(by: -0.1)
                    return nil
                case "0":
                    model.resetCanvasZoom()
                    return nil
                default:
                    break
                }
            }
            if mods == [.command] {
                switch key {
                case "c":
                    if !model.selectedNodeIDs.isEmpty { model.copySelectedNodes(); return nil }
                case "x":
                    if !model.selectedNodeIDs.isEmpty { model.cutSelectedNodes(); return nil }
                case "v":
                    if CardClipboard.shared.payload != nil, model.selectedID != nil { model.pasteNodes(); return nil }
                case "d":
                    if !model.selectedNodeIDs.isEmpty { model.duplicateSelectedNodes(); return nil }
                case "a":
                    if let wf = model.workflows.first(where: { $0.id == model.selectedID }), !wf.nodes.isEmpty {
                        model.selectedEdgeID = nil
                        model.selectedNodeIDs = Set(wf.nodes.map { $0.id })
                        return nil
                    }
                default:
                    break
                }
            } else if mods.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
                if !model.selectedNodeIDs.isEmpty { model.deleteSelectedNodes(); return nil }
                if model.selectedEdgeID != nil { model.deleteSelectedEdge(); return nil }
            }
            return event
        }
    }

    func stopKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        model?.dropCount = 0
        stopKeyMonitor()
        onClose?()
    }

    isolated deinit {
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
    }
}
