import AppKit
import WebKit
import QuartzCore

final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct PaletteInputSession {
    let workflow: Workflow
    let triggerID: UUID
    let delay: TimeInterval
    let providers: TriggerInputProviders
}

@MainActor
final class PaletteController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate, WKNavigationDelegate {
    var onCommand: ((PaletteCommand) -> Void)?
    var config: AppConfig
    private(set) var workflows: [Workflow]
    private(set) var triggerIndex: PaletteTriggerIndex

    let panel = PalettePanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    private let effect = NSVisualEffectView()
    private let searchBar = NSView()
    private let searchIcon = NSImageView()
    let searchField = NSTextField()
    let spinner = NSProgressIndicator()
    let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let footerBar = NSView()
    let footerHint = NSTextField(labelWithString: "")
    let footerKeys = NSTextField(labelWithString: "")
    let previewContainer = NSView()
    var webView: WKWebView?
    var previewNavigation: WKNavigation?
    var previewMeasurement: Task<Void, Never>?
    let layoutCache = PaletteLayoutCache()
    let musicPreview = MusicPreviewView()
    var previewWidthConstraint: NSLayoutConstraint!

    var results: [ResultItem] = []
    var selectedIndex: Int = 0
    let query = PaletteRequest()
    var updatingTable = false
    private var isHiding = false
    var previewVisible = false
    var lastPreviewItemID: String?
    var anchorCenterX: CGFloat = 0
    var anchorTop: CGFloat = 0
    var anchorScreen: NSScreen?
    private weak var previousApp: NSRunningApplication?
    private var keepAppActive = false

    var inputSession: PaletteInputSession?
    var inputPending = false

    // Inline row expansion state (Shift toggle): full text or file-search child items.
    let expansionRequest = PaletteRequest()
    var expandedRow: Int?
    var expandedFileQuery: String?
    var expandedChildren: [ResultItem] = []
    var expandedChildrenLoading = false
    var expandedChildMessage: String?
    var selectedChildIndex: Int?
    /// Static child groups marked `childrenInitiallyCollapsed` that the user has expanded.
    var expandedCollapsedGroups: Set<String> = []
    private var shiftMonitor: Any?
    private var shiftChordMonitor: Any?
    private var shiftKeyWasDown = false
    private var shiftChordUsed = true

    private let leftColumn = NSView()
    var leftColumnWidthConstraint: NSLayoutConstraint!
    let baseLeftWidth: CGFloat = 760
    let previewWidth: CGFloat = 520
    let previewLeftWidth: CGFloat = 500
    let previewMinHeight: CGFloat = 480
    let previewMaxHeight: CGFloat = 780
    var previewContentHeight: CGFloat = 0
    var leftColumnWidth: CGFloat = 760
    let musicPreviewHeight: CGFloat = 660
    let maxMusicAlbums = 200

    // Music library mode (Ctrl+Cmd+Return)
    var musicMode = false
    var musicLibraryLoading = false
    var musicCatalog: [MusicAlbum] = []
    var musicAlbums: [MusicAlbumResult] = []
    var musicMatchedAlbumCount = 0
    var musicMatchedTrackCount = 0
    var musicTotalAlbumCount = 0
    var musicTotalTrackCount = 0
    var musicLoadTask: Task<Void, Never>?
    var musicArtworkTask: Task<Void, Never>?
    var musicArtworkGeneration = 0
    let maxVisibleRows = 7
    let maxWidthExpansionFactor: CGFloat = 1.20
    let headerHeight: CGFloat = 62
    let footerHeight: CGFloat = 36
    private let defaultPlaceholder = "输入关键词或工作流命令…"
    private let defaultSearchSymbol = "magnifyingglass"

    var isVisible: Bool { panel.isVisible }
    var isMusicLibraryActive: Bool { musicMode && panel.isVisible }

    init(config: AppConfig, workflows: [Workflow] = []) {
        self.config = config
        self.workflows = workflows
        triggerIndex = PaletteTriggerIndex(workflows)
        super.init()
        setupPanel()
        setupContent()
        refreshFooterKeys()
    }

    isolated deinit {
        previewMeasurement?.cancel()
        musicLoadTask?.cancel()
        musicArtworkTask?.cancel()
        removeShiftMonitors()
    }

    private func removeShiftMonitors() {
        if let monitor = shiftMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = shiftChordMonitor { NSEvent.removeMonitor(monitor) }
        shiftMonitor = nil
        shiftChordMonitor = nil
    }

    private func installShiftMonitor() {
        shiftKeyWasDown = NSEvent.modifierFlags.contains(.shift)
        shiftChordUsed = true
        guard shiftMonitor == nil else { return }
        shiftMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self = self else { return event }
            let shiftDown = event.modifierFlags.contains(.shift)
            if shiftDown && !self.shiftKeyWasDown {
                let others = event.modifierFlags.intersection([.command, .option, .control])
                // Only a standalone Shift press toggles the highlighted row. If Shift is
                // combined with a key/click (uppercase typing, selection, Shift+Return),
                // wait for release and skip the toggle.
                self.shiftChordUsed = !others.isEmpty || !(self.panel.isVisible && self.panel.isKeyWindow)
            } else if !shiftDown && self.shiftKeyWasDown {
                if !self.shiftChordUsed && self.panel.isVisible && self.panel.isKeyWindow {
                    self.handleShiftPressed()
                }
                self.shiftChordUsed = true
            }
            self.shiftKeyWasDown = shiftDown
            return event
        }
        shiftChordMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self = self else { return event }
            if self.shiftKeyWasDown || event.modifierFlags.contains(.shift) {
                self.shiftChordUsed = true
            }
            return event
        }
    }

    func scrollSelectedChildIntoView() {
        guard results.indices.contains(selectedIndex), let index = selectedChildIndex,
              let cell = tableView.view(atColumn: 0, row: selectedIndex, makeIfNecessary: false) as? ResultCellView,
              let childRect = cell.childRect(at: index) else { return }
        let rectInTable = cell.convert(childRect, to: tableView).insetBy(dx: 0, dy: -3)
        tableView.scrollToVisible(rectInTable)
    }

    func setSearchIcon(symbol: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 21, weight: .medium)
        let name = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "搜索")
            ?? NSImage(systemSymbolName: defaultSearchSymbol, accessibilityDescription: "搜索")
        searchIcon.image = image?.withSymbolConfiguration(cfg)
    }

    func setSearchPlaceholder(_ text: String) {
        searchField.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.32),
                .font: NSFont.systemFont(ofSize: 25, weight: .regular)
            ]
        )
    }

    private func setupPanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
    }

    private func setupContent() {
        effect.translatesAutoresizingMaskIntoConstraints = false
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        panel.contentView = effect

        // Left column
        leftColumn.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(leftColumn)

        searchBar.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(searchBar)

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        setSearchIcon(symbol: defaultSearchSymbol)
        searchIcon.contentTintColor = NSColor.white.withAlphaComponent(0.55)
        searchIcon.imageScaling = .scaleProportionallyUpOrDown
        searchBar.addSubview(searchIcon)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 25, weight: .regular)
        searchField.textColor = .white
        searchField.usesSingleLineMode = true
        searchField.cell?.isScrollable = true
        searchField.cell?.wraps = false
        searchField.cell?.lineBreakMode = .byTruncatingTail
        setSearchPlaceholder(defaultPlaceholder)
        searchField.delegate = self
        searchBar.addSubview(searchField)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        searchBar.addSubview(spinner)

        let headerLine = NSView()
        headerLine.translatesAutoresizingMaskIntoConstraints = false
        headerLine.wantsLayer = true
        headerLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        leftColumn.addSubview(headerLine)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .automatic
        leftColumn.addSubview(scrollView)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        column.width = baseLeftWidth
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.rowHeight = ResultRowLayout.minimumRowHeight
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.focusRingType = .none
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.action = #selector(tableSingleClicked(_:))
        tableView.doubleAction = #selector(tableDoubleClicked(_:))
        tableView.frame = NSRect(x: 0, y: 0, width: baseLeftWidth, height: 100)
        tableView.autoresizingMask = [.width]
        scrollView.documentView = tableView

        footerBar.translatesAutoresizingMaskIntoConstraints = false
        leftColumn.addSubview(footerBar)

        let footerLine = NSView()
        footerLine.translatesAutoresizingMaskIntoConstraints = false
        footerLine.wantsLayer = true
        footerLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        footerBar.addSubview(footerLine)

        footerHint.translatesAutoresizingMaskIntoConstraints = false
        footerHint.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerHint.textColor = NSColor.white.withAlphaComponent(0.62)
        footerHint.lineBreakMode = .byTruncatingTail
        footerHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footerBar.addSubview(footerHint)

        footerKeys.translatesAutoresizingMaskIntoConstraints = false
        footerKeys.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerKeys.textColor = NSColor.white.withAlphaComponent(0.36)
        footerKeys.stringValue = ""
        footerKeys.lineBreakMode = .byTruncatingTail
        footerKeys.setContentCompressionResistancePriority(.required, for: .horizontal)
        footerBar.addSubview(footerKeys)

        // Preview column (unified dark translucent panel look)
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.isHidden = true
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.10).cgColor
        effect.addSubview(previewContainer)

        let previewLine = NSView()
        previewLine.translatesAutoresizingMaskIntoConstraints = false
        previewLine.wantsLayer = true
        previewLine.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        previewContainer.addSubview(previewLine)

        musicPreview.translatesAutoresizingMaskIntoConstraints = false
        musicPreview.isHidden = true
        previewContainer.addSubview(musicPreview)

        previewWidthConstraint = previewContainer.widthAnchor.constraint(equalToConstant: 0)
        leftColumnWidthConstraint = leftColumn.widthAnchor.constraint(equalToConstant: baseLeftWidth)
        NSLayoutConstraint.activate([
            leftColumn.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            leftColumn.topAnchor.constraint(equalTo: effect.topAnchor),
            leftColumn.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            leftColumnWidthConstraint,

            previewContainer.leadingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            previewContainer.topAnchor.constraint(equalTo: effect.topAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            previewContainer.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            previewWidthConstraint,

            searchBar.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            searchBar.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            searchBar.topAnchor.constraint(equalTo: leftColumn.topAnchor),
            searchBar.heightAnchor.constraint(equalToConstant: headerHeight),

            searchIcon.leadingAnchor.constraint(equalTo: searchBar.leadingAnchor, constant: 20),
            searchIcon.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 24),
            searchIcon.heightAnchor.constraint(equalToConstant: 24),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 12),
            searchField.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -12),
            searchField.heightAnchor.constraint(equalToConstant: 34),

            spinner.trailingAnchor.constraint(equalTo: searchBar.trailingAnchor, constant: -20),
            spinner.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16),

            headerLine.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            headerLine.topAnchor.constraint(equalTo: searchBar.bottomAnchor),
            headerLine.heightAnchor.constraint(equalToConstant: 1),

            scrollView.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: headerLine.bottomAnchor, constant: 4),
            scrollView.bottomAnchor.constraint(equalTo: footerBar.topAnchor, constant: -4),

            footerBar.leadingAnchor.constraint(equalTo: leftColumn.leadingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: leftColumn.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: leftColumn.bottomAnchor),
            footerBar.heightAnchor.constraint(equalToConstant: footerHeight),

            footerLine.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor),
            footerLine.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor),
            footerLine.topAnchor.constraint(equalTo: footerBar.topAnchor),
            footerLine.heightAnchor.constraint(equalToConstant: 1),

            footerHint.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor, constant: 16),
            footerHint.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            footerKeys.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor, constant: -16),
            footerKeys.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            footerHint.trailingAnchor.constraint(lessThanOrEqualTo: footerKeys.leadingAnchor, constant: -8),

            previewLine.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewLine.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewLine.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            previewLine.widthAnchor.constraint(equalToConstant: 1),

            musicPreview.leadingAnchor.constraint(equalTo: previewLine.trailingAnchor),
            musicPreview.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            musicPreview.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            musicPreview.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor)
        ])
    }

    // MARK: Show / hide

    func screenForMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    }

    func clearExpansionState() {
        expansionRequest.cancel()
        expandedRow = nil
        expandedFileQuery = nil
        expandedChildren = []
        expandedChildrenLoading = false
        expandedChildMessage = nil
        selectedChildIndex = nil
        expandedCollapsedGroups.removeAll()
    }

    /// Invalidate every old result before a different mode can present or accept input.
    private func resetPresentation() {
        query.cancel()
        resetMusicMode()
        clearExpansionState()
        closePreview(updateFrame: false)
        spinner.stopAnimation(nil)
        updatingTable = true
        results = []
        selectedIndex = 0
        layoutCache.reset()
        tableView.reloadData()
        updatingTable = false
    }

    func presentPanel(text: String) {
        resetPresentation()
        installShiftMonitor()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
            keepAppActive = false
        } else {
            keepAppActive = NSApp.windows.contains { $0 !== panel && $0.isVisible && $0.styleMask.contains(.titled) }
        }
        searchField.stringValue = text
        setSearchPlaceholder(defaultPlaceholder)
        setSearchIcon(symbol: defaultSearchSymbol)
        leftColumnWidth = baseLeftWidth
        leftColumnWidthConstraint.constant = baseLeftWidth
        if let column = tableView.tableColumns.first { column.width = baseLeftWidth }
        let screen = screenForMouse()
        anchorScreen = screen
        if let vf = screen?.visibleFrame {
            anchorCenterX = vf.midX
            let topMargin = max(64, vf.height * 0.13)
            anchorTop = vf.maxY - topMargin
        }
        updatePanelFrame(animated: false)
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        if let editor = searchField.currentEditor() {
            editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    func shutdown() -> [Task<Void, Never>] {
        let pending = query.shutdown() + expansionRequest.shutdown()
            + [musicLoadTask, musicArtworkTask, previewMeasurement].compactMap { $0 }
        removeShiftMonitors()
        panel.delegate = nil
        onCommand = nil
        resetPresentation()
        inputSession = nil
        inputPending = false
        panel.orderOut(nil)
        return pending
    }

    func hide() {
        guard panel.isVisible else { return }
        removeShiftMonitors()
        resetPresentation()
        searchField.stringValue = ""
        shiftKeyWasDown = false
        inputSession = nil
        inputPending = false
        isHiding = true
        panel.orderOut(nil)
        isHiding = false
        // Return focus to the app (or Nicias window) that was active before the palette.
        if keepAppActive {
            for window in NSApp.windows where window !== panel && window.isVisible && window.styleMask.contains(.titled) {
                window.makeKeyAndOrderFront(nil)
                break
            }
        } else if let prev = previousApp, !prev.isTerminated, prev.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            prev.activate(options: [.activateIgnoringOtherApps])
        } else {
            NSApp.hide(nil)
        }
    }

    func updateConfig(_ newConfig: AppConfig) {
        config = newConfig
        refreshFooterKeys()
        if musicMode && !newConfig.builtIns.musicEnabled {
            hide()
        } else if panel.isVisible && !musicMode && inputSession == nil {
            scheduleQuery()
        }
    }

    func updateWorkflows(_ newWorkflows: [Workflow]) {
        workflows = newWorkflows
        triggerIndex = PaletteTriggerIndex(newWorkflows)
        refreshFooterKeys()
        if panel.isVisible { scheduleQuery() }
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !self.isHiding && self.panel.isVisible && !self.panel.isKeyWindow {
                self.hide()
            }
        }
    }
}
