import AppKit

extension AppDelegate {
    // MARK: Settings

    func showSettings() {
        guard !background.stopped else { return }
        if settingsController == nil {
            let controller = SettingsWindowController()
            controller.onSave = { [weak self] newConfig in
                try self?.applyConfigFromSettings(newConfig) ?? []
            }
            controller.checkShortcuts = { [weak self] retry in
                guard let self, !self.background.stopped else { return [] }
                let manager = HotKeyManager.shared
                if retry { _ = manager.apply(HotKeyPlan(config: self.config, workflows: self.workflows)) }
                return manager.screenshotShortcuts(config: self.config, workflows: self.workflows)
            }
            settingsController = controller
        }
        settingsController?.show(config: config)
    }

    private func applyConfigFromSettings(_ newConfig: AppConfig) throws -> [String] {
        guard !background.stopped else { throw AppError("应用正在退出") }
        let errors = try HotKeyManager.shared.saveSettings(newConfig, replacing: config,
                                                          workflows: workflows, persist: ConfigStore.save)
        config = newConfig
        settingsController?.refreshPermissionsIfVisible()
        palette.updateConfig(newConfig)
        rebuildMenu()
        updateStatusTooltip()
        if errors.isEmpty {
            NiciasLog.shared.info("配置已保存")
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

    func showWorkbench() {
        guard !background.stopped else { return }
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
                    guard let self, !self.background.stopped,
                          self.workbenchController?.window?.isVisible != true else { return }
                    // Workbench closed: return to menu-bar-only mode (hide Dock icon).
                    NSApp.setActivationPolicy(.accessory)
                }
            }
            workbenchController = controller
        }
        if palette.isVisible { palette.hide() }
        // Show Nicias in the Dock while the workbench window is open.
        NSApp.setActivationPolicy(.regular)
        workbenchController?.show(workflows: workflows)
    }

    private func applyWorkflows(_ newWorkflows: [Workflow]) -> [String] {
        guard !background.stopped else { return [] }
        var errors: [String] = []
        workflows = newWorkflows.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        palette.updateWorkflows(workflows)
        errors.append(contentsOf: registerHotkeys())
        settingsController?.refreshPermissionsIfVisible()
        rebuildMenu()
        if !errors.isEmpty {
            NiciasLog.shared.warn("工作流保存提示：" + errors.joined(separator: "；"))
            HUDController.shared.show(symbol: "exclamationmark.triangle.fill", title: "工作流已保存，但有提示",
                                      message: errors.joined(separator: "；"), tint: .systemOrange, duration: 4.0)
        }
        return errors
    }
}
