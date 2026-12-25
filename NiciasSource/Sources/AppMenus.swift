import AppKit
import Carbon
import UniformTypeIdentifiers

extension AppDelegate {
    // MARK: Menu bar

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(named: "NiciasMenuTemplate")
                ?? NSImage(systemSymbolName: "command", accessibilityDescription: "Nicias")
            img?.accessibilityDescription = "Nicias"
            img?.size = NSSize(width: 18, height: 18)
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.toolTip = "Nicias — \(config.mainHotkey?.display ?? "未设置") 唤出"
        }
        rebuildMenu()
    }

    func updateStatusTooltip() {
        statusItem.button?.toolTip = "Nicias — \(config.mainHotkey?.display ?? "未设置") 唤出"
    }

    func rebuildMenu() {
        let menu = NSMenu()
        let mainHK = config.mainHotkey.map { "（\($0.display)）" } ?? ""
        let openItem = NSMenuItem(title: "打开 Nicias\(mainHK)", action: #selector(menuOpenPalette), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        if config.builtIns.musicEnabled {
            let suffix = config.builtIns.musicHotkey.map { "（\($0.display)）" } ?? ""
            let musicItem = NSMenuItem(title: "音乐库\(suffix)", action: #selector(menuOpenMusicLibrary), keyEquivalent: "")
            musicItem.target = self
            menu.addItem(musicItem)
        }

        let wbItem = NSMenuItem(title: "工作台…", action: #selector(openWorkbenchFromMenu), keyEquivalent: "")
        wbItem.target = self
        menu.addItem(wbItem)

        let extractItem = NSMenuItem(title: "解压 .nicias 归档…", action: #selector(menuExtractNicias), keyEquivalent: "")
        extractItem.target = self
        menu.addItem(extractItem)

        let quickItem = NSMenuItem(title: "快捷运行", action: nil, keyEquivalent: "")
        let quickMenu = NSMenu(title: "快捷运行")
        let enabled = workflows.filter { $0.enabled }.sorted { $0.sortOrder < $1.sortOrder }
        for workflow in enabled {
            for node in workflow.quickNodes {
                let label = node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "快捷动作" : node.title
                let title = "\(workflow.name)（\(label)）"
                let item = NSMenuItem(title: title, action: #selector(menuQuickItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = HotkeyTarget.workflow(workflowID: workflow.id, triggerID: node.id)
                quickMenu.addItem(item)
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

    func installMainMenu() {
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
        guard !background.stopped else { return }
        palette.show()
    }

    @objc private func menuOpenMusicLibrary() {
        guard !background.stopped else { return }
        palette.showMusicLibrary()
    }

    @objc private func menuExtractNicias() {
        extractNiciasArchives()
    }

    func extractNiciasArchives() {
        guard !background.stopped else { return }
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
        PermissionGuide.shared.manage(.screenRecording, granted: Permissions.screenRecording)
    }

    @objc private func menuOpenAccessibility() {
        PermissionGuide.shared.manage(.accessibility, granted: Permissions.accessibility)
    }

    @objc private func menuQuickItem(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? HotkeyTarget else { return }
        handleHotkey(target)
    }
}
