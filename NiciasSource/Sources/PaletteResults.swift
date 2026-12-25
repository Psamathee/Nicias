import AppKit
import QuartzCore

extension PaletteController {
    private func rowMetrics(for row: Int, width: CGFloat) -> PaletteRowMetrics {
        let state = expansionState(for: row)
        return layoutCache.metrics(row: row, item: results[row], width: width, expanded: state.expanded,
                                   count: state.children.count, loading: state.loading, message: state.message)
    }

    func rowHeight(for row: Int, width: CGFloat) -> CGFloat {
        guard results.indices.contains(row) else { return ResultRowLayout.minimumRowHeight }
        return rowMetrics(for: row, width: width).cellHeight
    }

    func updatePanelFrame(animated: Bool = true) {
        let vf = (anchorScreen ?? screenForMouse())?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let previewExtra: CGFloat = previewVisible ? previewWidth : 0
        let maxTotal = max(360, vf.width - 24)
        let maxExpandedLeft = baseLeftWidth * maxWidthExpansionFactor
        let targetLeft: CGFloat
        if previewVisible {
            let availableLeft = max(300, maxTotal - previewWidth)
            targetLeft = max(300, min(previewLeftWidth, availableLeft))
        } else {
            let maxLeft = min(maxExpandedLeft, max(300, maxTotal))
            let measured = layoutCache.preferredWidth(for: results, limit: maxExpandedLeft)
            targetLeft = min(maxLeft, max(baseLeftWidth, measured))
        }
        let widthChanged = leftColumnWidth != targetLeft
        leftColumnWidth = targetLeft

        let visibleCount = max(1, min(max(results.count, 1), maxVisibleRows))
        let desiredContentHeight = (0..<visibleCount).reduce(CGFloat(0)) { partial, row in
            partial + rowHeight(for: row, width: targetLeft)
        }
        let maxPanelHeight = max(180, anchorTop - vf.minY - 8)
        let chrome = headerHeight + 1 + 8 + footerHeight
        let availableContentHeight = max(ResultRowLayout.minimumRowHeight, maxPanelHeight - chrome)
        let contentHeight = max(ResultRowLayout.minimumRowHeight, min(desiredContentHeight, availableContentHeight))
        var height = chrome + contentHeight
        if previewVisible {
            let previewLimit = min(maxPanelHeight, previewMaxHeight)
            let previewDesired = max(previewMinHeight, previewContentHeight)
            height = max(height, min(previewDesired, previewLimit))
            height = min(height, maxPanelHeight)
        }
        let width = targetLeft + previewExtra
        let x = max(vf.minX + 8, min(anchorCenterX - width / 2, vf.maxX - width - 8))
        let y = max(vf.minY + 8, anchorTop - height)
        let target = NSRect(x: x, y: y, width: width, height: height)

        if let column = tableView.tableColumns.first { column.width = targetLeft }
        if widthChanged && !results.isEmpty {
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<results.count))
        }
        let needsResize = abs(panel.frame.width - target.width) > 0.5 ||
            abs(panel.frame.height - target.height) > 0.5 ||
            abs(panel.frame.origin.x - target.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - target.origin.y) > 0.5
        if panel.isVisible && animated && needsResize {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.leftColumnWidthConstraint.constant = targetLeft
                self.panel.animator().setFrame(target, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in self?.panel.contentView?.layoutSubtreeIfNeeded() }
            })
        } else {
            leftColumnWidthConstraint.constant = targetLeft
            panel.setFrame(target, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    func apply(items: [ResultItem], loading: Bool, selecting row: Int = 0) {
        clearExpansionState()
        layoutCache.reset()
        results = items.isEmpty
            ? [ResultItem(title: "没有结果", subtitle: "可在设置中调整默认结果", icon: "magnifyingglass",
                          tint: .secondaryLabelColor, defaultAction: .none, valid: false)]
            : items
        if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        let targetRow = max(0, min(row, results.count - 1))
        selectedIndex = targetRow
        updatingTable = true
        tableView.reloadData()
        if !results.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
            tableView.scrollRowToVisible(targetRow)
        }
        updatingTable = false
        updateFooter()
        updatePanelFrame()
        lastPreviewItemID = nil
        refreshPreviewIfVisible()
    }

    private func staticChildrenVisible(for row: Int) -> Bool {
        guard results.indices.contains(row) else { return false }
        let item = results[row]
        guard !item.children.isEmpty else { return false }
        return !item.childrenInitiallyCollapsed || expandedCollapsedGroups.contains(item.id)
    }

    func visibleChildren(for row: Int) -> [ResultItem]? {
        guard results.indices.contains(row) else { return nil }
        if expandedRow == row { return expandedChildren }
        if staticChildrenVisible(for: row) { return results[row].children }
        return nil
    }

    func expansionState(for row: Int) -> (expanded: Bool, children: [ResultItem], loading: Bool, message: String?, selectedChild: Int?) {
        if expandedRow == row {
            return (true, expandedChildren, expandedChildrenLoading, expandedChildMessage, selectedChildIndex)
        }
        if staticChildrenVisible(for: row) {
            return (true, results[row].children, false, nil, selectedIndex == row ? selectedChildIndex : nil)
        }
        return (false, [], false, nil, nil)
    }

    private func configureCell(_ cell: ResultCellView, row: Int) {
        guard results.indices.contains(row) else { return }
        let state = expansionState(for: row)
        cell.configure(results[row], selected: row == selectedIndex,
                       expanded: state.expanded, childItems: state.children,
                       childLoading: state.loading, childMessage: state.message,
                       selectedChildIndex: state.selectedChild,
                       measurement: (leftColumnWidth, rowMetrics(for: row, width: leftColumnWidth)))
    }

    func updateCellSelection() {
        tableView.enumerateAvailableRowViews { rowView, row in
            guard self.results.indices.contains(row),
                  let cell = rowView.view(atColumn: 0) as? ResultCellView else { return }
            cell.updateSelection(selected: row == self.selectedIndex, child: self.expansionState(for: row).selectedChild)
        }
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView.view(atColumn: 0) as? ResultCellView)?.releaseContent()
    }

    func refreshFooterKeys() {
        var keywords = triggerIndex.orderedKeywords
        if config.builtIns.fileSearchEnabled && !keywords.contains(where: { $0.lowercased() == "find" }) { keywords.append("find") }
        footerKeys.stringValue = keywords.isEmpty ? "" : "关键字：" + keywords.joined(separator: " · ")
    }

    var activeItem: ResultItem? {
        guard results.indices.contains(selectedIndex) else { return nil }
        if let ci = selectedChildIndex, let children = visibleChildren(for: selectedIndex),
           children.indices.contains(ci) {
            return children[ci]
        }
        return results[selectedIndex]
    }

    func updateFooter() {
        refreshFooterKeys()
        if musicMode {
            if musicLibraryLoading {
                footerHint.stringValue = "正在读取音乐库…"
                footerKeys.stringValue = "Apple Music"
            } else if musicCatalog.isEmpty {
                footerHint.stringValue = "没有在 ~/Music 找到本地歌曲"
                footerKeys.stringValue = "Apple Music"
            } else {
                var hint = "↑↓ 选择   ↵ 播放   Esc 关闭"
                if results.indices.contains(selectedIndex) {
                    let item = results[selectedIndex]
                    if selectedChildIndex != nil {
                        hint = "↑↓ 选择歌曲   ↵ 播放   Esc 关闭"
                    } else if !item.children.isEmpty {
                        if item.childrenInitiallyCollapsed {
                            if expandedCollapsedGroups.contains(item.id) {
                                hint = "⇧ 收起专辑   ↓ / ↵ 进入歌曲   Esc 关闭"
                            } else {
                                hint = "⇧ / ↵ 展开全部歌曲   Esc 关闭"
                            }
                        } else {
                            hint = "↓ / ↵ 进入匹配歌曲   Esc 关闭"
                        }
                    }
                }
                footerHint.stringValue = hint
                let searching = !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if searching {
                    if musicMatchedAlbumCount > musicAlbums.count {
                        footerKeys.stringValue = "匹配 \(musicMatchedAlbumCount) 张专辑 · 显示前 \(musicAlbums.count) 张"
                    } else if musicMatchedAlbumCount == 0 {
                        footerKeys.stringValue = "音乐库 \(musicTotalAlbumCount) 张专辑 · \(musicTotalTrackCount) 首"
                    } else {
                        footerKeys.stringValue = "\(musicMatchedAlbumCount) 张专辑 · \(musicMatchedTrackCount) 首歌曲"
                    }
                } else if musicTotalAlbumCount > musicAlbums.count {
                    footerKeys.stringValue = "音乐库 \(musicTotalAlbumCount) 张专辑 · 显示前 \(musicAlbums.count) 张"
                } else {
                    footerKeys.stringValue = "音乐库 \(musicTotalAlbumCount) 张专辑 · \(musicTotalTrackCount) 首"
                }
            }
            return
        }
        if let session = inputSession {
            let trimmed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if inputPending {
                footerHint.stringValue = session.delay > 0
                    ? "停止输入 \(delayLabel(session.delay)) 秒后自动运行 · ↵ 立即运行 · Esc 取消"
                    : "按 ↵ 运行「\(session.workflow.name)」 · Esc 取消"
                return
            }
            if trimmed.isEmpty || (results.count == 1 && results.first?.title.hasPrefix("输入内容") == true) {
                footerHint.stringValue = session.delay > 0
                    ? "输入内容，停顿 \(delayLabel(session.delay)) 秒后自动运行 · Esc 取消"
                    : "输入内容后按 ↵ 运行 · Esc 取消"
                return
            }
        }
        guard let item = activeItem else {
            footerHint.stringValue = ""
            return
        }
        let dynamicExpanded = (expandedRow == selectedIndex)
        let staticChildren = results.indices.contains(selectedIndex) ? results[selectedIndex].children : []
        let visible = dynamicExpanded ? expandedChildren : staticChildren
        let hasVisibleChildren = dynamicExpanded || !staticChildren.isEmpty
        let isStaticGroupParent = !dynamicExpanded && !staticChildren.isEmpty && selectedChildIndex == nil
        let isFileSearchItem: Bool = {
            if results.indices.contains(selectedIndex),
               let cmd = results[selectedIndex].command,
               case .expandFileSearch = cmd { return true }
            return false
        }()
        var parts: [String]
        if hasVisibleChildren {
            if dynamicExpanded && expandedChildrenLoading {
                parts = ["正在查找本地文件…", "⇧ 收起"]
            } else if !visible.isEmpty {
                if selectedChildIndex == nil {
                    parts = ["↓ 进入子条目"]
                    if dynamicExpanded && isFileSearchItem { parts.append("⇧ 收起文件列表") }
                } else {
                    parts = ["↑↓ 选择子条目"]
                    if dynamicExpanded && isFileSearchItem { parts.append("⇧ 收起文件列表") }
                }
            } else if isFileSearchItem {
                parts = ["↑↓ 选择", "⇧ 收起文件列表"]
            } else {
                parts = ["↑↓ 选择", "⇧ 收起完整内容"]
            }
        } else {
            parts = ["↑↓ 选择"]
        }
        if isStaticGroupParent {
            parts.append("↵ 进入子条目")
        } else if let cmd = item.command {
            switch cmd {
            case .openSettings:
                parts.append("↵ 打开设置")
            case .openURL:
                parts.append("↵ 打开网址")
            case .revealFile:
                parts.append("↵ 在 Finder 中显示")
            case .expandFileSearch:
                if !hasVisibleChildren { parts.append("⇧ / ↵ 展开文件列表") }
            default:
                parts.append("↵ 执行")
            }
        } else if item.defaultAction == .speak && item.valid {
            parts.append("↵ 朗读")
        } else if item.defaultAction == .copy && item.valid {
            parts.append("↵ 复制")
        }
        if !isStaticGroupParent {
            if item.command == nil, selectedChildIndex != nil, item.previewHTML != nil {
                parts.append("⇧ 预览")
            } else if item.command == nil, item.arg != nil || item.previewHTML != nil {
                parts.append("⇧↵ 预览")
            }
        }
        if item.valid && !hasVisibleChildren && !isFileSearchItem {
            parts.append("⇧ 展开")
        }
        if item.valid && !isStaticGroupParent {
            if item.defaultAction == .speak || item.arg != nil { parts.append("⌘↵ 朗读") }
            if item.audio != nil { parts.append("⌥↵ 发音") }
        }
        footerHint.stringValue = parts.joined(separator: "   ")
    }

    func refreshRows(_ rows: Set<Int>) {
        let valid = rows.filter { results.indices.contains($0) }
        guard !valid.isEmpty else { return }
        updatingTable = true
        for row in valid {
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
            tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }
        if results.indices.contains(selectedIndex) {
            tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
        }
        updatingTable = false
        updateCellSelection()
        updateFooter()
        updatePanelFrame()
        refreshPreviewIfVisible()
    }

    func selectRow(_ row: Int) {
        guard results.indices.contains(row) else { return }
        selectedIndex = row
        selectedChildIndex = nil
        updatingTable = true
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        updatingTable = false
        tableView.scrollRowToVisible(row)
        updateCellSelection()
        updateFooter()
        refreshPreviewIfVisible()
    }

    // MARK: NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("ResultCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? ResultCellView) ?? ResultCellView(identifier: id)
        configureCell(cell, row: row)
        return cell
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard results.indices.contains(row) else { return ResultRowLayout.minimumRowHeight }
        let width = leftColumnWidth > 0 ? leftColumnWidth : (tableView.tableColumns.first?.width ?? baseLeftWidth)
        return rowHeight(for: row, width: width)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingTable else { return }
        let row = tableView.selectedRow
        if row >= 0 && row < results.count {
            if selectedIndex != row {
                selectedIndex = row
                selectedChildIndex = nil
                if expandedRow != nil {
                    collapseExpansion()
                } else {
                    updateCellSelection()
                    updateFooter()
                    refreshPreviewIfVisible()
                }
            } else {
                updateCellSelection()
                updateFooter()
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.panel.isVisible else { return }
            self.ensureSearchFocus()
        }
    }
}
