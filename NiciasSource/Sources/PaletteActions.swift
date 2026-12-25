import AppKit

extension PaletteController {
    func collapseExpansion() {
        guard let row = expandedRow else {
            expansionRequest.cancel()
            expandedFileQuery = nil
            expandedChildren = []
            expandedChildrenLoading = false
            expandedChildMessage = nil
            selectedChildIndex = nil
            return
        }
        expansionRequest.cancel()
        expandedRow = nil
        expandedFileQuery = nil
        expandedChildren = []
        expandedChildrenLoading = false
        expandedChildMessage = nil
        selectedChildIndex = nil
        refreshRows([row])
        DispatchQueue.main.async { [weak self] in
            self?.tableView.scrollRowToVisible(row)
        }
    }

    func handleShiftPressed() {
        guard !self.query.isPending else { return }
        if musicMode {
            guard results.indices.contains(selectedIndex), selectedChildIndex == nil else { return }
            let item = results[selectedIndex]
            guard item.childrenInitiallyCollapsed, !item.children.isEmpty else { return }
            if expandedCollapsedGroups.contains(item.id) {
                expandedCollapsedGroups.remove(item.id)
            } else {
                expandedCollapsedGroups.insert(item.id)
            }
            let row = selectedIndex
            refreshRows([row])
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.results.indices.contains(row) else { return }
                self.tableView.scrollRowToVisible(row)
            }
            return
        }
        guard results.indices.contains(selectedIndex) else { return }
        let row = selectedIndex
        let dynamic = (expandedRow == row)

        if let ci = selectedChildIndex, let children = visibleChildren(for: row), children.indices.contains(ci) {
            let child = children[ci]
            if child.command == nil && child.previewHTML != nil {
                togglePreview()
                return
            }
            if dynamic, let parentCmd = results[row].command, case .expandFileSearch(let query) = parentCmd {
                toggleFileSearchExpansion(row: row, query: query)
                return
            }
            return
        }

        let item = results[row]
        if let cmd = item.command, case .expandFileSearch(let query) = cmd {
            toggleFileSearchExpansion(row: row, query: query)
            return
        }
        if !item.children.isEmpty {
            // Static dictionary groups are already expanded; Shift acts on the selected
            // child word, not the group header.
            return
        }
        if expandedRow == row {
            collapseExpansion()
            return
        }
        let previous = expandedRow
        expansionRequest.cancel()
        expandedRow = row
        expandedFileQuery = nil
        expandedChildren = []
        expandedChildrenLoading = false
        expandedChildMessage = nil
        selectedChildIndex = nil
        var rows: Set<Int> = [row]
        if let prev = previous, prev != row { rows.insert(prev) }
        refreshRows(rows)
    }

    private func moveSelection(_ delta: Int) {
        guard !self.query.isPending else { return }
        guard !results.isEmpty else { return }
        let row = selectedIndex
        let dynamic = (expandedRow == row)

        if dynamic && expandedChildrenLoading {
            if delta < 0 {
                collapseExpansion()
                if row > 0 { selectRow(row - 1) }
            }
            return
        }

        if dynamic && expandedChildren.isEmpty {
            // Text-only expansion or file search with no hits: fold it, then move normally.
            collapseExpansion()
        } else if let children = visibleChildren(for: row), !children.isEmpty {
            if let ci = selectedChildIndex {
                let next = ci + delta
                if next >= 0 && next < children.count {
                    selectedChildIndex = next
                    updateCellSelection()
                    updateFooter()
                    refreshPreviewIfVisible()
                    scrollSelectedChildIntoView()
                    return
                }
                if next < 0 {
                    selectedChildIndex = nil
                    updateCellSelection()
                    updateFooter()
                    refreshPreviewIfVisible()
                    return
                }
                if dynamic { collapseExpansion() }
                if row + 1 < results.count { selectRow(row + 1) }
                return
            } else {
                if delta > 0 {
                    selectedChildIndex = 0
                    updateCellSelection()
                    updateFooter()
                    refreshPreviewIfVisible()
                    scrollSelectedChildIntoView()
                    return
                }
                if dynamic { collapseExpansion() }
                if row > 0 { selectRow(row - 1) }
                return
            }
        }

        if expandedRow != nil { collapseExpansion() }
        let next = max(0, min(results.count - 1, selectedIndex + delta))
        guard next != selectedIndex else { return }
        selectRow(next)
    }

    // MARK: Activation

    private func activateSelected(flags: NSEvent.ModifierFlags) {
        guard !self.query.isPending else { return }
        guard results.indices.contains(selectedIndex) else { return }
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        let row = selectedIndex
        guard let item = activeItem else { return }

        if musicMode {
            if selectedChildIndex != nil {
                guard let cmd = item.command, case .playMusic = cmd else {
                    NSSound.beep()
                    return
                }
                hide()
                onCommand?(cmd)
                return
            }
            let parent = results[row]
            if parent.childrenInitiallyCollapsed && !parent.children.isEmpty {
                if !expandedCollapsedGroups.contains(parent.id) {
                    expandedCollapsedGroups.insert(parent.id)
                    selectedChildIndex = 0
                    refreshRows([row])
                    DispatchQueue.main.async { [weak self] in self?.scrollSelectedChildIntoView() }
                    return
                }
            }
            if let children = visibleChildren(for: row), !children.isEmpty {
                selectedChildIndex = 0
                updateCellSelection()
                updateFooter()
                refreshPreviewIfVisible()
                scrollSelectedChildIntoView()
                return
            }
            NSSound.beep()
            return
        }

        if selectedChildIndex == nil {
            let parent = results[row]
            if expandedRow != row, let children = visibleChildren(for: row), !children.isEmpty {
                selectedChildIndex = 0
                updateCellSelection()
                updateFooter()
                refreshPreviewIfVisible()
                scrollSelectedChildIntoView()
                return
            }
            if let cmd = parent.command, case .expandFileSearch(let query) = cmd {
                toggleFileSearchExpansion(row: row, query: query)
                return
            }
        }

        if flags.contains(.shift), item.command == nil, item.arg != nil || item.previewHTML != nil {
            togglePreview()
            return
        }
        if let cmd = item.command {
            hide()
            onCommand?(cmd)
            return
        }
        if flags.contains(.command) {
            guard item.valid || item.arg != nil else { NSSound.beep(); return }
            let text = item.speakText ?? item.arg ?? item.title
            hide()
            SpeechService.shared.speak(text)
            return
        }
        if flags.contains(.option) {
            guard item.valid || item.arg != nil else { NSSound.beep(); return }
            let req = item.audio ?? AudioRequest(text: item.arg ?? item.title,
                                                language: containsHan(item.arg ?? item.title) ? "zh" : "en")
            hide()
            AudioService.shared.playYoudaoVoice(req.text, language: req.language)
            return
        }
        if item.defaultAction == .speak && item.valid {
            let text = item.speakText ?? item.arg ?? item.title
            hide()
            SpeechService.shared.speak(text)
            return
        }
        if item.defaultAction == .copy && item.valid {
            let text = item.arg ?? item.title
            ClipboardHelper.copy(text)
            hide()
            if config.autoPaste && AutoPaste.paste() {
                HUDController.shared.show(symbol: "checkmark.circle.fill", title: "已复制并粘贴", message: snippet(text), tint: .systemGreen)
            } else {
                HUDController.shared.show(symbol: "checkmark.circle.fill", title: "已复制", message: snippet(text), tint: .systemGreen)
            }
            return
        }
        NSSound.beep()
    }

    private func toggleFileSearchExpansion(row: Int, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, results.indices.contains(row) else { return }
        if expandedRow == row && expandedFileQuery == trimmed {
            collapseExpansion()
            return
        }
        let previous = expandedRow
        expansionRequest.cancel()
        expandedRow = row
        expandedFileQuery = trimmed
        expandedChildren = []
        expandedChildrenLoading = true
        expandedChildMessage = "正在用 Spotlight 查找本地文件…"
        selectedChildIndex = nil
        var rows: Set<Int> = [row]
        if let prev = previous, prev != row { rows.insert(prev) }
        refreshRows(rows)
        expansionRequest.start(operation: {
            await FileSearchService.search(trimmed)
        }) { [weak self] result in
            guard let self, case .success(let hits) = result,
                  self.expandedRow == row, self.expandedFileQuery == trimmed else { return }
            self.expandedChildrenLoading = false
            if hits.isEmpty {
                self.expandedChildren = []
                self.expandedChildMessage = FileSearchService.emptyResultMessage(for: trimmed)
                self.selectedChildIndex = nil
            } else {
                self.expandedChildren = hits.map { FileSearchService.makeItem(for: $0) }
                self.expandedChildMessage = nil
                self.selectedChildIndex = 0
            }
            self.refreshRows([row])
            DispatchQueue.main.async { [weak self] in self?.scrollSelectedChildIntoView() }
        }
    }

    @objc func tableSingleClicked(_ sender: Any?) {
        guard !self.query.isPending else { return }
        let row = tableView.clickedRow
        guard row >= 0, results.indices.contains(row) else { return }

        if let event = NSApp.currentEvent,
           let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCellView {
            let state = expansionState(for: row)
            if state.expanded && !state.children.isEmpty {
                let point = cell.convert(event.locationInWindow, from: nil)
                if let childIndex = cell.childIndex(at: point), state.children.indices.contains(childIndex) {
                    if selectedIndex != row {
                        selectedIndex = row
                        updatingTable = true
                        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                        updatingTable = false
                    }
                    selectedChildIndex = childIndex
                    updateCellSelection()
                    updateFooter()
                    refreshPreviewIfVisible()
                    let child = state.children[childIndex]
                    if let cmd = child.command, case .revealFile = cmd {
                        activateSelected(flags: [])
                    }
                    return
                }
            }
        }

        if selectedIndex != row {
            selectedIndex = row
            selectedChildIndex = nil
            if expandedRow != nil {
                collapseExpansion()
            } else {
                updatingTable = true
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                updatingTable = false
                updateCellSelection()
                updateFooter()
                refreshPreviewIfVisible()
            }
        } else if expandedRow == row || !results[row].children.isEmpty {
            selectedChildIndex = nil
            updateCellSelection()
            updateFooter()
            refreshPreviewIfVisible()
        }

        guard let item = results[row] as ResultItem?, let cmd = item.command else { return }
        if case .revealFile(_) = cmd {
            activateSelected(flags: [])
        }
    }

    @objc func tableDoubleClicked(_ sender: Any?) {
        guard !self.query.isPending else { return }
        let row = tableView.clickedRow
        guard row >= 0 && row < results.count else { return }
        if let event = NSApp.currentEvent,
           let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCellView {
            let state = expansionState(for: row)
            if state.expanded && !state.children.isEmpty {
                let point = cell.convert(event.locationInWindow, from: nil)
                if let childIndex = cell.childIndex(at: point), state.children.indices.contains(childIndex) {
                    selectedIndex = row
                    selectedChildIndex = childIndex
                    updatingTable = true
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    updatingTable = false
                    updateCellSelection()
                    updateFooter()
                    activateSelected(flags: [])
                    return
                }
            }
        }
        selectedIndex = row
        selectedChildIndex = nil
        activateSelected(flags: [])
    }

    // MARK: NSTextFieldDelegate / key handling

    func controlTextDidChange(_ obj: Notification) {
        scheduleQuery()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let name = NSStringFromSelector(commandSelector)
        switch name {
        case "moveUp:":
            moveSelection(-1)
            return true
        case "moveDown:":
            moveSelection(1)
            return true
        case "insertNewline:", "insertNewlineIgnoringFieldEditor:", "insertLineBreak:":
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if inputSession != nil && inputPending {
                submitInputNow()
                return true
            }
            guard !query.isPending else { return true }
            let ticket = query.revision
            DispatchQueue.main.async { [weak self] in
                guard let self, self.query.revision == ticket, self.panel.isVisible else { return }
                self.activateSelected(flags: flags)
            }
            return true
        case "insertTab:":
            togglePreview()
            return true
        case "cancelOperation:":
            if previewVisible && !musicMode {
                closePreview()
                ensureSearchFocus()
            } else {
                hide()
            }
            return true
        default:
            return false
        }
    }
}
