import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var config = AppConfig()
    var workflows: [Workflow] = []
    var statusItem: NSStatusItem!
    var palette: PaletteController!
    var settingsController: SettingsWindowController?
    var workbenchController: WorkbenchWindowController?
    let background = AppTasks()
    let doubleTapWatch = DoubleTapWatch()
    var doubleTapTargets: [DoubleTapKey: HotkeyTarget] = [:]
    private let terminationWait = TerminationWait()
    private var didFinishLaunchingSetup = false
    private var pendingOpenURLs: [URL] = []

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !didFinishLaunchingSetup else { return }
        installMainMenu()
        config = ConfigStore.load()
        var loadErrors: [String] = []
        workflows = WorkflowStore.shared.loadFiles { message in
            loadErrors.append(message)
            NiciasLog.shared.warn(message)
        }
        LaunchAtLogin.syncIfEnabled()

        setupStatusItem()
        palette = PaletteController(config: config, workflows: workflows)
        palette.onCommand = { [weak self] command in self?.handle(command: command) }

        HotKeyManager.shared.onPress = { [weak self] in self?.handleHotkey($0) }
        DoubleTapMonitor.shared.onDoubleTap = { [weak self] key in
            guard let self, let target = self.doubleTapTargets[key] else { return }
            self.handleHotkey(target)
        }
        let hotkeyErrors = registerHotkeys()
        let startupWarnings = loadErrors + hotkeyErrors
        // Welcome toast
        background.run(after: .milliseconds(450)) { [weak self] in
            guard let self = self else { return }
            let hk = self.config.mainHotkey?.display ?? "未设置快捷键"
            HUDController.shared.show(title: "Nicias 已就绪",
                                      message: "\(hk) 唤出面板 · 输入 wb / 工作台 编辑 workflow",
                                      duration: 3.8)
            if !startupWarnings.isEmpty {
                self.background.run(after: .seconds(4)) {
                    HUDController.shared.show(symbol: "exclamationmark.triangle.fill",
                                              title: "Nicias 启动提示",
                                              message: startupWarnings.joined(separator: "；"),
                                              tint: .systemOrange, duration: 5.0)
                }
            }
        }

        handleLaunchArguments()
        didFinishLaunchingSetup = true
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            openWorkflowFiles(urls)
        }
    }

    /// Finder / Dock / `open` sends `.nicias` documents here.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !background.stopped else { return }
        guard didFinishLaunchingSetup else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        openWorkflowFiles(urls)
    }

    private func openWorkflowFiles(_ urls: [URL]) {
        let candidates = urls.filter { $0.pathExtension.lowercased() == WorkflowStore.bundleExtension }
        guard !candidates.isEmpty else { return }

        showWorkbench()
        workbenchController?.importFiles(candidates)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !background.stopped else { return .terminateLater }
        if workbenchController?.flushPendingChanges() == false {
            let alert = NSAlert()
            alert.messageText = "工作流保存失败"
            alert.informativeText = "退出会丢失尚未保存的修改。可以返回工作台查看错误并重试。"
            alert.addButton(withTitle: "返回工作台")
            alert.addButton(withTitle: "放弃未保存的修改并退出")
            guard alert.runModal() == .alertSecondButtonReturn else {
                showWorkbench()
                return .terminateCancel
            }
        }
        let pending = shutdown()
        guard !pending.isEmpty else { return .terminateNow }
        terminationWait.start(pending) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func shutdown() -> [Task<Void, Never>] {
        guard !background.stopped else { return [] }
        var pending = background.shutdown()
        doubleTapWatch.update(needed: false)
        DoubleTapMonitor.shared.onDoubleTap = nil
        HotKeyManager.shared.shutdown()
        if let task = workbenchController?.stopImport() { pending.append(task) }
        workbenchController?.stopKeyMonitor()
        if let palette { pending += palette.shutdown() }
        pending += AudioService.shared.shutdown()
        AutoPaste.cancelPending()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        return pending
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = shutdown()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard didFinishLaunchingSetup, !background.stopped else { return }
        doubleTapWatch.refresh()
        settingsController?.refreshPermissionsIfVisible()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        guard args.contains(where: { $0.hasPrefix("--show-") }) else { return }
        background.run(after: .milliseconds(500)) { [weak self] in
            guard let self = self else { return }
            if args.contains("--show-workbench") {
                self.showWorkbench()
            } else if args.contains("--show-settings") {
                self.showSettings()
            } else if let idx = args.firstIndex(of: "--show-music") {
                var query = ""
                if idx + 1 < args.count, !args[idx + 1].hasPrefix("--") {
                    query = args[idx + 1]
                }
                self.palette.showMusicLibrary(query: query)
            } else if let idx = args.firstIndex(of: "--show-palette") {
                var prefill: String?
                if idx + 1 < args.count, !args[idx + 1].hasPrefix("--") {
                    prefill = args[idx + 1]
                }
                self.palette.show(prefill: prefill)
            }
        }
    }
}
