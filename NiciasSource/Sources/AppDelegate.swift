import AppKit
import Carbon
import UniformTypeIdentifiers

private enum HotkeyTarget {
    case palette
    case musicLibrary
    case workflow(workflowID: UUID, triggerID: UUID)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config = AppConfig()
    private var workflows: [Workflow] = []
    private var statusItem: NSStatusItem!
    private var palette: PaletteController!
    private var settingsController: SettingsWindowController?
    private var workbenchController: WorkbenchWindowController?
    private var permissionTimer: Timer?
    private var hotkeyTargets: [UInt32: HotkeyTarget] = [:]
    private var menuQuickTargets: [Int: (workflowID: UUID, triggerID: UUID)] = [:]
    private var didRequestAccessibilityThisLaunch = false
    private var didRequestScreenRecordingThisLaunch = false
    private var didWarnDoubleTapStartFailure = false
    private var didFinishLaunchingSetup = false
    private var pendingOpenURLs: [URL] = []

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        config = ConfigStore.load()
        workflows = WorkflowStore.shared.loadOrSeed()
        LaunchAtLogin.syncIfEnabled()

        setupStatusItem()
        palette = PaletteController(config: config, workflows: workflows)
        palette.onCommand = { [weak self] command in self?.handle(command: command) }

        HotKeyManager.shared.onPress = { [weak self] slot in self?.handleHotkey(slot: slot) }
        DoubleTapMonitor.shared.onDoubleTap = { [weak self] key in self?.handleDoubleTap(key: key) }
        let hotkeyErrors = registerHotkeys()

        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.checkPermissionState()
        }
        if let timer = permissionTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
        checkPermissionState()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { return }
            if self.hasDoubleTapWorkflow() && !Permissions.accessibility
                && !self.didRequestAccessibilityThisLaunch
                && ProcessInfo.processInfo.environment["NICIAS_NO_PERMISSION_PROMPT"] != "1" {
                self.didRequestAccessibilityThisLaunch = true
                HUDController.shared.show(symbol: "hand.raised.fill",
                                          title: "双击触发需要辅助功能权限",
                                          message: "请在 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias；授权后会自动开始监听",
                                          tint: .systemOrange, duration: 4.6)
                _ = Permissions.requestAccessibility(prompt: true)
            }
        }

        // Welcome toast
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self = self else { return }
            let hk = self.config.mainHotkey?.display ?? "未设置快捷键"
            HUDController.shared.show(symbol: "scroll.fill",
                                      title: "Nicias 已就绪",
                                      message: "\(hk) 唤出面板 · 输入 wb / 工作台 编辑 workflow",
                                      tint: .systemBlue, duration: 3.8)
            if !hotkeyErrors.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    HUDController.shared.show(symbol: "exclamationmark.triangle.fill",
                                              title: "部分快捷键未注册",
                                              message: hotkeyErrors.joined(separator: "；"),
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
        guard didFinishLaunchingSetup else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        openWorkflowFiles(urls)
    }

    private func openWorkflowFiles(_ urls: [URL]) {
        let candidates = urls.filter { $0.pathExtension.lowercased() == WorkflowStore.bundleExtension }
        guard !candidates.isEmpty else { return }

        // Flush any pending debounced workbench edits before adding imported packages.
        if let pending = workbenchController?.flushPendingChanges() {
            workflows = pending
        }

        var nextOrder = (workflows.map { $0.sortOrder }.max() ?? -1) + 1
        var imported: [Workflow] = []
        var errors: [String] = []
        for url in candidates {
            do {
                let list = [try WorkflowStore.shared.importPackage(from: url)]
                for var workflow in list {
                    workflow.sortOrder = nextOrder
                    nextOrder += 1
                    workflow.updatedAt = Date()
                    imported.append(workflow)
                }
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        guard !imported.isEmpty else {
            let message = errors.isEmpty ? "没有可打开的 .nicias 文件" : errors.joined(separator: "；")
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "无法打开归档",
                                      message: message, tint: .systemOrange, duration: 4.5)
            return
        }

        let saveErrors = applyWorkflows(workflows + imported)
        showWorkbench(selecting: imported.last?.id)
        var message = "已导入 \(imported.count) 个 workflow"
        if !errors.isEmpty { message += "；" + errors.joined(separator: "；") }
        if !saveErrors.isEmpty { message += "；" + saveErrors.joined(separator: "；") }
        HUDController.shared.show(symbol: saveErrors.isEmpty && errors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                  title: saveErrors.isEmpty && errors.isEmpty ? "已打开 Nicias 归档" : "已导入归档，但有提示",
                                  message: message,
                                  tint: saveErrors.isEmpty && errors.isEmpty ? .systemGreen : .systemOrange,
                                  duration: 3.4)
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        HotKeyManager.shared.unregisterAll()
        DoubleTapMonitor.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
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

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "scroll.fill", accessibilityDescription: "Nicias")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.toolTip = "Nicias — \(config.mainHotkey?.display ?? "未设置") 唤出"
        }
        rebuildMenu()
    }

    private func updateStatusTooltip() {
        statusItem.button?.toolTip = "Nicias — \(config.mainHotkey?.display ?? "未设置") 唤出"
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menuQuickTargets.removeAll()
        let mainHK = config.mainHotkey.map { "（\($0.display)）" } ?? ""
        let openItem = NSMenuItem(title: "打开 Nicias\(mainHK)", action: #selector(menuOpenPalette), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        let musicItem = NSMenuItem(title: "音乐库（\(KeyCombo.musicLibrary.display)）", action: #selector(menuOpenMusicLibrary), keyEquivalent: "")
        musicItem.target = self
        menu.addItem(musicItem)

        let wbItem = NSMenuItem(title: "工作台…", action: #selector(openWorkbenchFromMenu), keyEquivalent: "")
        wbItem.target = self
        menu.addItem(wbItem)

        let extractItem = NSMenuItem(title: "解压 .nicias 归档…", action: #selector(menuExtractNicias), keyEquivalent: "")
        extractItem.target = self
        menu.addItem(extractItem)

        let quickItem = NSMenuItem(title: "快捷运行", action: nil, keyEquivalent: "")
        let quickMenu = NSMenu(title: "快捷运行")
        let enabled = workflows.filter { $0.enabled }.sorted { $0.sortOrder < $1.sortOrder }
        var tag = 2000
        for workflow in enabled {
            for node in workflow.quickNodes {
                let label = node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "快捷动作" : node.title
                let title = "\(workflow.name)（\(label)）"
                let item = NSMenuItem(title: title, action: #selector(menuQuickItem(_:)), keyEquivalent: "")
                item.target = self
                item.tag = tag
                quickMenu.addItem(item)
                menuQuickTargets[tag] = (workflow.id, node.id)
                tag += 1
            }
        }
        if quickMenu.items.isEmpty {
            let none = NSMenuItem(title: "没有启用的空面板快捷动作", action: nil, keyEquivalent: "")
            none.isEnabled = false
            quickMenu.addItem(none)
        }
        quickItem.submenu = quickMenu
        menu.addItem(quickItem)
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let screenPerm = NSMenuItem(title: "屏幕录制权限设置…", action: #selector(menuOpenScreenPermission), keyEquivalent: "")
        screenPerm.target = self
        menu.addItem(screenPerm)
        let axPerm = NSMenuItem(title: "辅助功能权限设置…", action: #selector(menuOpenAccessibility), keyEquivalent: "")
        axPerm.target = self
        menu.addItem(axPerm)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 Nicias", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: "Nicias")
        appMenu.addItem(withTitle: "关于 Nicias", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let wbItem = NSMenuItem(title: "工作台…", action: #selector(openWorkbenchFromMenu), keyEquivalent: "e")
        wbItem.target = self
        appMenu.addItem(wbItem)
        let extractItem = NSMenuItem(title: "解压 .nicias 归档…", action: #selector(menuExtractNicias), keyEquivalent: "")
        extractItem.target = self
        appMenu.addItem(extractItem)
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Nicias", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenPalette() {
        palette.show()
    }

    @objc private func menuOpenMusicLibrary() {
        palette.showMusicLibrary()
    }

    @objc private func menuExtractNicias() {
        extractNiciasArchives()
    }

    private func extractNiciasArchives() {
        let panel = NSOpenPanel()
        panel.title = "解压 .nicias 归档"
        panel.message = "选择要解压的 .nicias 单文件包（会解压到同目录下的同名文件夹）"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if let type = UTType(filenameExtension: WorkflowStore.bundleExtension) {
            panel.allowedContentTypes = [type]
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var extracted: [URL] = []
        var errors: [String] = []
        for url in panel.urls {
            do {
                extracted.append(try WorkflowStore.shared.extractPackage(from: url))
            } catch {
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        if !extracted.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(extracted)
        }
        if extracted.isEmpty {
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "无法解压归档",
                                      message: errors.isEmpty ? "没有可解压的文件" : errors.joined(separator: "；"),
                                      tint: .systemOrange, duration: 4.2)
        } else {
            var message = "已解压 \(extracted.count) 个归档到源文件旁的同名文件夹"
            if !errors.isEmpty { message += "；失败：" + errors.joined(separator: "；") }
            HUDController.shared.show(symbol: "archivebox.fill", title: "已解压 .nicias",
                                      message: message, tint: errors.isEmpty ? .systemGreen : .systemOrange,
                                      duration: 3.4)
        }
    }

    @objc private func openSettingsFromMenu() {
        showSettings()
    }

    @objc private func openWorkbenchFromMenu() {
        showWorkbench()
    }

    @objc private func menuOpenScreenPermission() {
        Permissions.openScreenRecordingSettings()
    }

    @objc private func menuOpenAccessibility() {
        Permissions.openAccessibilitySettings()
    }

    @objc private func menuQuickItem(_ sender: NSMenuItem) {
        guard let pair = menuQuickTargets[sender.tag],
              let workflow = workflows.first(where: { $0.id == pair.workflowID }),
              let node = workflow.node(pair.triggerID) else { return }
        runWorkflowFromTrigger(workflow: workflow, triggerID: node.id, initialText: "")
    }

    // MARK: Workflow triggers

    private func hasDoubleTapWorkflow() -> Bool {
        workflows.contains { workflow in
            workflow.enabled && workflow.nodes.contains { $0.enabled && $0.kind == .triggerDoubleTap }
        }
    }

    private func registerHotkeys() -> [String] {
        var registrations: [HotKeyRegistration] = []
        var targets: [UInt32: HotkeyTarget] = [:]
        var slot: UInt32 = 1
        if let combo = config.mainHotkey {
            registrations.append(HotKeyRegistration(slot: slot, combo: combo, label: "唤出主面板"))
            targets[slot] = .palette
            slot += 1
        }
        registrations.append(HotKeyRegistration(slot: slot, combo: .musicLibrary, label: "打开音乐库"))
        targets[slot] = .musicLibrary
        slot += 1
        let ordered = workflows.filter { $0.enabled }.sorted { $0.sortOrder < $1.sortOrder }
        for workflow in ordered {
            for node in workflow.nodes where node.enabled && (node.kind == .triggerHotkey || node.kind == .triggerPrompt) {
                guard let combo = node.hotkey else { continue }
                registrations.append(HotKeyRegistration(slot: slot, combo: combo, label: "工作流「\(workflow.name)」"))
                targets[slot] = .workflow(workflowID: workflow.id, triggerID: node.id)
                slot += 1
            }
        }
        hotkeyTargets = targets
        return HotKeyManager.shared.apply(registrations)
    }

    private func handleHotkey(slot: UInt32) {
        guard let target = hotkeyTargets[slot] else { return }
        switch target {
        case .palette:
            if palette.isVisible { palette.hide() } else { palette.show() }
        case .musicLibrary:
            if palette.isMusicLibraryActive { palette.hide() } else { palette.showMusicLibrary() }
        case .workflow(let workflowID, let triggerID):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else { return }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: "")
        }
    }

    private func handleDoubleTap(key: DoubleTapKey) {
        let ordered = workflows.filter { $0.enabled }.sorted { $0.sortOrder < $1.sortOrder }
        for workflow in ordered {
            if let trigger = workflow.nodes.first(where: { node in
                node.enabled && node.kind == .triggerDoubleTap && node.doubleTapKey.matches(key)
            }) {
                runWorkflowFromTrigger(workflow: workflow, triggerID: trigger.id, initialText: "")
                return
            }
        }
    }

    private func workflowDisplayText(_ workflow: Workflow, trigger: WorkflowNode, initialText: String) -> String {
        let prefix: String
        if trigger.kind == .triggerKeyword, !trigger.keyword.isEmpty {
            prefix = trigger.keyword
        } else if trigger.kind == .triggerDefault {
            prefix = workflow.primaryKeyword ?? workflow.name
        } else {
            // Hotkey / double-tap / quick actions open the palette without prefix text.
            prefix = ""
        }
        if !initialText.isEmpty {
            return prefix.isEmpty ? snippet(initialText, limit: 36) : prefix + " " + snippet(initialText, limit: 36)
        }
        return prefix
    }

    private func runWorkflowFromTrigger(workflow: Workflow, triggerID: UUID, initialText: String) {
        guard let trigger = workflow.node(triggerID), trigger.kind.isTrigger else { return }
        let reachable = workflow.reachableNodeIDs(from: triggerID)
        let pathNodes = reachable.union([triggerID])
        let usesSelectionEdge = workflow.edges.contains { edge in
            pathNodes.contains(edge.fromNodeID) && edge.inputSourceKind == .selection
        }
        let usesSelection = trigger.inputSourceKind == .selection || usesSelectionEdge
        let usesScreenshot = workflow.nodes.contains { reachable.contains($0.id) && $0.enabled && $0.kind == .screenshot }
        if usesSelection && !Permissions.accessibility {
            requestAccessibilityPermissionIfNeeded()
            return
        }
        if usesScreenshot && !Permissions.screenRecording {
            requestScreenRecordingPermissionIfNeeded()
            return
        }

        // Important: capture the selected text NOW, while the user's previous app is still
        // frontmost. Once the palette panel activates, AX focus / Cmd+C would target Nicias
        // itself instead of the app the user selected text in.
        var capturedSelection: String?
        if usesSelection {
            capturedSelection = SelectionReader.selectedText()
            let length = capturedSelection?.count ?? 0
            NiciasLog.shared.debug("选中文本捕获：\(capturedSelection == nil ? "失败" : "成功（\(length) 字符）")")
        }
        let providers = TriggerInputProviders(
            clipboard: { ClipboardHelper.pasteboardString() },
            selection: { capturedSelection },
            isLive: false,
            clipboardImage: { ImageTool.clipboardImageData() }
        )

        // Hotkey / double-tap / prompt trigger configured as "input in palette": open a
        // prefix-less input dialog and run once the user pauses typing.
        if trigger.inputSourceKind == .paletteInput {
            palette.showInputDialog(workflow: workflow, triggerID: triggerID, delay: trigger.delay, providers: providers)
            return
        }
        let display = workflowDisplayText(workflow, trigger: trigger, initialText: initialText)
        if workflow.hasPaletteOutput(from: triggerID) {
            palette.showWorkflow(workflow: workflow, triggerID: triggerID, initialText: initialText, displayText: display, providers: providers)
            return
        }
        Task { @MainActor in
            do {
                let result = try await WorkflowEngine.run(
                    workflow: workflow, triggerNodeID: triggerID, initialText: initialText,
                    config: self.config, bundleURL: WorkflowStore.shared.bundleURL(for: workflow.id),
                    providers: providers
                )
                if result.wantsPalette && !result.items.isEmpty {
                    self.palette.showPrepared(items: result.items, displayText: display)
                }
            } catch is CancellationError {
                HUDController.shared.show(symbol: "xmark.circle.fill", title: "已取消", message: "", tint: .systemGray, duration: 1.2)
            } catch {
                self.handleWorkflowError(error, workflowName: workflow.name)
            }
        }
    }

    private func handleWorkflowError(_ error: Error, workflowName: String) {
        if let appError = error as? AppError, let permission = appError.permission {
            switch permission {
            case .accessibility:
                requestAccessibilityPermissionIfNeeded()
            case .screenRecording:
                requestScreenRecordingPermissionIfNeeded()
            }
            return
        }
        if let appError = error as? AppError, appError.opensSettings {
            presentAlert(title: "无法运行「\(workflowName)」", message: appError.message, actionTitle: "打开设置") { [weak self] in
                self?.showSettings()
            }
        } else {
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "「\(workflowName)」未完成",
                                      message: error.localizedDescription, tint: .systemOrange, duration: 3.8)
        }
    }

    private func checkPermissionState() {
        if !Permissions.accessibility {
            if DoubleTapMonitor.shared.isRunning { DoubleTapMonitor.shared.stop() }
            return
        }
        if hasDoubleTapWorkflow() {
            if !DoubleTapMonitor.shared.isRunning {
                let started = DoubleTapMonitor.shared.start()
                if !started && !didWarnDoubleTapStartFailure {
                    didWarnDoubleTapStartFailure = true
                    NiciasLog.shared.error("双击修饰键监听启动失败：CGEvent tap 创建失败")
                    HUDController.shared.show(symbol: "exclamationmark.triangle.fill",
                                              title: "双击触发监听启动失败",
                                              message: "辅助功能权限可用但事件监听未创建；请退出后重新打开 Nicias.app",
                                              tint: .systemOrange, duration: 4.0)
                }
                if started {
                    NiciasLog.shared.info("✓ 双击修饰键监听已启动")
                }
            }
        } else if DoubleTapMonitor.shared.isRunning {
            DoubleTapMonitor.shared.stop()
        }
    }

    // MARK: Commands from palette

    private func handle(command: PaletteCommand) {
        switch command {
        case .openSettings:
            showSettings()
        case .openWorkbench:
            showWorkbench()
        case .runQuickWorkflow(let workflowID, let triggerID):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else {
                HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流不存在",
                                          message: "可能已在工作台里被修改或删除", tint: .systemOrange)
                return
            }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: "")
        case .runWorkflow(let workflowID, let triggerID, let typedArgument):
            guard let workflow = workflows.first(where: { $0.id == workflowID }),
                  workflow.node(triggerID) != nil else {
                HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流不存在",
                                          message: "可能已在工作台里被修改或删除", tint: .systemOrange)
                return
            }
            runWorkflowFromTrigger(workflow: workflow, triggerID: triggerID, initialText: typedArgument)
        case .openURL(let url):
            openInDefaultBrowser(url)
        case .revealFile(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .expandFileSearch:
            break // handled inside PaletteController (in-place expansion)
        case .playMusic(let queue, let startIndex):
            Task { @MainActor in
                do {
                    try await AppleMusicController.play(queue: queue, startIndex: startIndex)
                } catch {
                    HUDController.shared.show(symbol: "music.note", title: "无法播放歌曲",
                                              message: error.localizedDescription, tint: .systemOrange, duration: 3.8)
                }
            }
        }
    }

    private func openInDefaultBrowser(_ url: URL) {
        let openConfig = NSWorkspace.OpenConfiguration()
        openConfig.activates = true
        if let browserURL = NSWorkspace.shared.urlForApplication(toOpen: url) {
            NSWorkspace.shared.open([url], withApplicationAt: browserURL, configuration: openConfig) { _, error in
                if let error = error {
                    NiciasLog.shared.warn("通过默认浏览器打开失败，改用系统打开：\(error.localizedDescription)")
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                }
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Settings

    private func showSettings() {
        if settingsController == nil {
            let controller = SettingsWindowController()
            controller.onSave = { [weak self] newConfig in
                self?.applyConfigFromSettings(newConfig) ?? []
            }
            settingsController = controller
        }
        settingsController?.show(config: config)
    }

    private func applyConfigFromSettings(_ newConfig: AppConfig) -> [String] {
        var errors: [String] = []
        do {
            try ConfigStore.save(newConfig)
        } catch {
            errors.append("保存设置失败：\(error.localizedDescription)")
        }
        config = newConfig
        palette.updateConfig(newConfig)
        errors.append(contentsOf: registerHotkeys())
        checkPermissionState()
        rebuildMenu()
        updateStatusTooltip()
        if errors.isEmpty {
            NiciasLog.shared.info("配置已保存：快捷键已重新注册")
            HUDController.shared.show(symbol: "checkmark.circle.fill", title: "设置已保存",
                                      message: "快捷键与配置已更新", tint: .systemGreen, duration: 1.8)
        } else {
            NiciasLog.shared.warn("配置保存提示：" + errors.joined(separator: "；"))
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "部分设置未生效",
                                      message: errors.joined(separator: "；"), tint: .systemOrange, duration: 4.0)
        }
        return errors
    }

    // MARK: Workbench

    private func showWorkbench(selecting selectedWorkflowID: UUID? = nil) {
        if workbenchController == nil {
            let controller = WorkbenchWindowController()
            controller.onApply = { [weak self] newWorkflows in
                self?.applyWorkflows(newWorkflows) ?? []
            }
            controller.onTest = { [weak self] workflow, testInput in
                self?.runWorkflowTest(workflow: workflow, testInput: testInput)
            }
            controller.onExtract = { [weak self] in
                self?.extractNiciasArchives()
            }
            controller.onClose = { [weak self] in
                DispatchQueue.main.async {
                    guard self != nil else { return }
                    // Workbench closed: return to menu-bar-only mode (hide Dock icon).
                    NSApp.setActivationPolicy(.accessory)
                }
            }
            workbenchController = controller
        }
        if palette.isVisible { palette.hide() }
        // Show Nicias in the Dock while the workbench window is open.
        NSApp.setActivationPolicy(.regular)
        workbenchController?.show(workflows: workflows, selecting: selectedWorkflowID)
    }

    private func applyWorkflows(_ newWorkflows: [Workflow]) -> [String] {
        var errors: [String] = []
        do {
            try WorkflowStore.shared.saveAll(newWorkflows)
        } catch {
            errors.append("保存工作流失败：\(error.localizedDescription)")
        }
        workflows = newWorkflows.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        palette.updateWorkflows(workflows)
        errors.append(contentsOf: registerHotkeys())
        checkPermissionState()
        rebuildMenu()
        if !errors.isEmpty {
            NiciasLog.shared.warn("工作流保存提示：" + errors.joined(separator: "；"))
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流已保存，但有提示",
                                      message: errors.joined(separator: "；"), tint: .systemOrange, duration: 4.0)
        }
        return errors
    }

    private func runWorkflowTest(workflow: Workflow, testInput: String) {
        let triggers = workflow.triggerNodes
        guard let trigger = triggers.first(where: { $0.kind == .triggerKeyword || $0.kind == .triggerDefault }) ?? triggers.first else {
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "无法测试「\(workflow.name)」",
                                      message: "工作流里还没有启用的触发卡片", tint: .systemOrange)
            return
        }
        let usesTypedInput = trigger.kind == .triggerKeyword || trigger.kind == .triggerDefault || trigger.inputSourceKind == .paletteInput
        let initial = usesTypedInput ? testInput : ""
        let display = workflowDisplayText(workflow, trigger: trigger, initialText: initial.isEmpty ? "测试" : initial)
        if workflow.hasPaletteOutput(from: trigger.id) {
            palette.showWorkflow(workflow: workflow, triggerID: trigger.id, initialText: initial, displayText: display)
        } else {
            Task { @MainActor in
                do {
                    let result = try await WorkflowEngine.run(
                        workflow: workflow, triggerNodeID: trigger.id, initialText: initial,
                        config: self.config, bundleURL: WorkflowStore.shared.bundleURL(for: workflow.id)
                    )
                    if result.wantsPalette && !result.items.isEmpty {
                        self.palette.showPrepared(items: result.items, displayText: display)
                    }
                } catch is CancellationError {
                } catch {
                    self.handleWorkflowError(error, workflowName: workflow.name)
                }
            }
        }
    }

    // MARK: Alerts

    /// Requests Accessibility at most once per app launch and never forces System Settings
    /// open on every trigger. Avoids alert spam when a stale TCC entry exists after an
    /// ad-hoc rebuild; stale entries are cleared with `tccutil reset Accessibility`.
    private func requestAccessibilityPermissionIfNeeded() {
        if didRequestAccessibilityThisLaunch {
            if !Permissions.accessibility {
                HUDController.shared.show(symbol: "hand.raised.fill", title: "需要辅助功能权限",
                                          message: "请在 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias；当前实例缺少权限时，请退出后重新打开 Nicias.app",
                                          tint: .systemOrange, duration: 3.6)
            }
            return
        }
        didRequestAccessibilityThisLaunch = true
        if Permissions.requestAccessibility(prompt: true) {
            HUDController.shared.show(symbol: "checkmark.circle.fill", title: "已获得辅助功能权限",
                                      message: "再触发一次即可运行流程", tint: .systemGreen, duration: 2.4)
        } else {
            HUDController.shared.show(symbol: "hand.raised.fill", title: "需要辅助功能权限",
                                      message: "请在 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias；如果已勾选仍无效，请先退出所有旧实例再重新打开当前 Nicias.app",
                                      tint: .systemOrange, duration: 4.8)
        }
    }

    private func requestScreenRecordingPermissionIfNeeded() {
        if didRequestScreenRecordingThisLaunch {
            if !Permissions.screenRecording {
                HUDController.shared.show(symbol: "rectangle.dashed.badge.record", title: "需要屏幕录制权限",
                                          message: "请在 系统设置 → 隐私与安全性 → 屏幕与系统音频录制 中打开 Nicias",
                                          tint: .systemOrange, duration: 3.6)
            }
            return
        }
        didRequestScreenRecordingThisLaunch = true
        if !Permissions.requestScreenRecording() {
            HUDController.shared.show(symbol: "rectangle.dashed.badge.record", title: "需要屏幕录制权限",
                                      message: "请在 系统设置 → 隐私与安全性 → 屏幕与系统音频录制 中打开 Nicias；授权后请重新启动 Nicias",
                                      tint: .systemOrange, duration: 4.8)
        }
    }

    private func presentScreenRecordingAlert() {
        presentAlert(title: "需要屏幕录制权限",
                     message: "工作流里的截图动作需要截取你框选的屏幕区域。\n\n请在 系统设置 → 隐私与安全性 → 屏幕与系统音频录制 中打开 Nicias；授权后请退出并重新打开 Nicias。",
                     actionTitle: "打开系统设置") {
            Permissions.openScreenRecordingSettings()
        }
    }

    private func presentAccessibilityAlert() {
        presentAlert(title: "需要辅助功能权限",
                     message: "读取当前应用选中的文字需要「辅助功能」权限。\n\n请在 系统设置 → 隐私与安全性 → 辅助功能 中打开 Nicias，然后重试。",
                     actionTitle: "打开系统设置") {
            Permissions.openAccessibilitySettings()
        }
    }

    private func presentAlert(title: String, message: String, actionTitle: String, action: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            action()
        }
    }
}
