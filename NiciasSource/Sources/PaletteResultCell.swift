import AppKit

private final class ChildRowView: NSView {
    private let background = NSView()
    private let iconBox = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let large: Bool
    private let separatedStyle: Bool

    override var isFlipped: Bool { true }

    init(large: Bool = false, separated: Bool = false) {
        self.large = large
        self.separatedStyle = separated
        super.init(frame: .zero)
        background.wantsLayer = true
        background.layer?.cornerRadius = large ? 9 : 7
        addSubview(background)

        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 6
        iconBox.layer?.masksToBounds = true
        addSubview(iconBox)

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iconView)

        titleLabel.font = large ? .systemFont(ofSize: 15, weight: .semibold) : .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(titleLabel)

        subtitleLabel.font = large ? .systemFont(ofSize: 12.5) : .systemFont(ofSize: 10.5)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(large ? 0.60 : 0.48)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.cell?.truncatesLastVisibleLine = true
        addSubview(subtitleLabel)
        iconBox.isHidden = large
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ item: ResultItem, selected: Bool) {
        iconBox.isHidden = large
        if !large {
            if let fileURL = item.fileURL {
                iconView.image = NSWorkspace.shared.icon(forFile: fileURL.path)
                iconView.contentTintColor = nil
                iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            } else if let customPath = item.iconPath, let customImage = NSImage(contentsOfFile: customPath) {
                iconView.image = customImage
                iconView.contentTintColor = nil
                iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                let img = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
                    ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
                iconView.image = img?.withSymbolConfiguration(cfg)
                iconView.contentTintColor = item.tint
                iconBox.layer?.backgroundColor = item.tint.withAlphaComponent(0.18).cgColor
            }
        }
        titleLabel.stringValue = oneLine(item.title).isEmpty ? " " : oneLine(item.title)
        subtitleLabel.stringValue = oneLine(item.subtitle)
        updateSelection(item, selected: selected)
        toolTip = [oneLine(item.title), oneLine(item.subtitle)].filter { !$0.isEmpty }.joined(separator: "\n")
        needsLayout = true
    }

    func updateSelection(_ item: ResultItem, selected: Bool) {
        if let tint = item.rowTint {
            background.layer?.backgroundColor = tint.withAlphaComponent(selected ? 0.36 : 0.10).cgColor
            background.layer?.borderWidth = selected ? 1 : 0
            background.layer?.borderColor = tint.withAlphaComponent(0.60).cgColor
        } else if separatedStyle {
            background.layer?.backgroundColor = (selected
                ? NSColor.controlAccentColor.withAlphaComponent(0.34)
                : NSColor.white.withAlphaComponent(0.085)).cgColor
            background.layer?.borderWidth = selected ? 1 : 0
            background.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        } else {
            background.layer?.backgroundColor = (selected
                ? NSColor.controlAccentColor.withAlphaComponent(0.36)
                : NSColor.white.withAlphaComponent(0.045)).cgColor
            background.layer?.borderWidth = 0
        }
        titleLabel.textColor = selected ? .white : NSColor.white.withAlphaComponent(item.valid ? (large ? 0.96 : 0.9) : 0.6)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(selected ? 0.78 : (item.valid ? (large ? 0.60 : 0.48) : 0.36))
    }

    override func layout() {
        super.layout()
        background.frame = bounds.insetBy(dx: 4, dy: large ? 2 : 1)
        if large {
            iconBox.isHidden = true
            let textX: CGFloat = 14
            let textW = max(40, bounds.width - textX - 14)
            titleLabel.frame = CGRect(x: textX, y: 5, width: textW, height: 21)
            subtitleLabel.frame = CGRect(x: textX, y: 27, width: textW, height: 18)
            return
        }
        let boxSize: CGFloat = 24
        iconBox.frame = CGRect(x: 12, y: (bounds.height - boxSize) / 2, width: boxSize, height: boxSize)
        iconView.frame = iconBox.bounds.insetBy(dx: 4, dy: 4)
        let textX = iconBox.frame.maxX + 8
        let textW = max(20, bounds.width - textX - 14)
        titleLabel.frame = CGRect(x: textX, y: 2, width: textW, height: 16)
        subtitleLabel.frame = CGRect(x: textX, y: 18, width: textW, height: 14)
    }
}

final class ResultCellView: NSTableCellView {
    private let selectionView = NSView()
    private let iconBox = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitle1Label = NSTextField(labelWithString: "")
    private let subtitle2Label = NSTextField(labelWithString: "")
    private let childMessageLabel = NSTextField(labelWithString: "")
    private var childViews: [ChildRowView] = []

    private var item: ResultItem?
    private var selected = false
    private var expanded = false
    private var childLoading = false
    private var childMessage: String?
    private var childItems: [ResultItem] = []
    private var selectedChildIndex: Int?
    private var measurement: (width: CGFloat, value: PaletteRowMetrics)?

    override var isFlipped: Bool { true }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        selectionView.wantsLayer = true
        selectionView.layer?.cornerRadius = 10
        selectionView.layer?.borderWidth = 1
        addSubview(selectionView)

        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 9
        iconBox.layer?.masksToBounds = true
        addSubview(iconBox)

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconBox.addSubview(iconView)

        for label in [titleLabel, subtitle1Label, subtitle2Label, childMessageLabel] {
            label.isEditable = false
            label.isSelectable = false
            label.isBordered = false
            label.drawsBackground = false
            label.cell?.isScrollable = false
            label.cell?.wraps = true
            label.usesSingleLineMode = false
            label.translatesAutoresizingMaskIntoConstraints = true
            addSubview(label)
        }
        titleLabel.alignment = .left
        subtitle1Label.alignment = .left
        subtitle2Label.alignment = .right
        childMessageLabel.alignment = .left
        childMessageLabel.font = .systemFont(ofSize: 11.5)
        childMessageLabel.textColor = NSColor.white.withAlphaComponent(0.5)
    }

    func configure(_ item: ResultItem, selected: Bool, expanded: Bool = false,
                   childItems: [ResultItem] = [], childLoading: Bool = false,
                   childMessage: String? = nil, selectedChildIndex: Int? = nil,
                   measurement: (width: CGFloat, value: PaletteRowMetrics)? = nil) {
        let rebuild = childViews.count != childItems.count || self.item?.largeChildren != item.largeChildren
            || self.item?.separatedChildrenStyle != item.separatedChildrenStyle
        self.measurement = measurement
        self.item = item
        self.selected = selected
        self.expanded = expanded
        self.childItems = childItems
        self.childLoading = childLoading
        self.childMessage = childMessage
        self.selectedChildIndex = selectedChildIndex

        iconBox.isHidden = item.minimalHeader
        if !item.minimalHeader {
            if let fileURL = item.fileURL {
                iconView.image = NSWorkspace.shared.icon(forFile: fileURL.path)
                iconView.contentTintColor = nil
                iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            } else if let customPath = item.iconPath, let customImage = NSImage(contentsOfFile: customPath) {
                iconView.image = customImage
                iconView.contentTintColor = nil
                iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
            } else {
                let cfg = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
                let img = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
                    ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
                iconView.image = img?.withSymbolConfiguration(cfg)
                iconView.contentTintColor = item.tint
                iconBox.layer?.backgroundColor = item.tint.withAlphaComponent(0.18).cgColor
            }
        }

        if item.minimalHeader {
            titleLabel.attributedStringValue = ResultRowLayout.minimalHeaderAttributedString(item.title)
            titleLabel.maximumNumberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.cell?.wraps = false
            titleLabel.cell?.isScrollable = false
            titleLabel.cell?.truncatesLastVisibleLine = true
        } else {
            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.lineBreakMode = .byWordWrapping
            titleParagraph.lineSpacing = 1
            let attributedTitle = NSMutableAttributedString(attributedString: ResultTitleTypography.attributedTitle(for: item))
            if attributedTitle.length > 0 {
                attributedTitle.addAttribute(.paragraphStyle, value: titleParagraph, range: NSRange(location: 0, length: attributedTitle.length))
            }
            titleLabel.attributedStringValue = attributedTitle
            titleLabel.maximumNumberOfLines = expanded ? 0 : 2
            titleLabel.lineBreakMode = .byWordWrapping
            titleLabel.cell?.wraps = true
            titleLabel.cell?.truncatesLastVisibleLine = !expanded
        }

        if item.minimalHeader {
            subtitle1Label.attributedStringValue = NSAttributedString(string: "")
            subtitle1Label.isHidden = true
            subtitle2Label.attributedStringValue = NSAttributedString(string: "")
            subtitle2Label.isHidden = true
        } else {
            if item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subtitle1Label.attributedStringValue = NSAttributedString(string: "")
                subtitle1Label.isHidden = true
            } else {
                subtitle1Label.isHidden = false
                subtitle1Label.attributedStringValue = ResultRowLayout.subtitleAttributedString(item.subtitle, alignment: .left)
            }
            if item.subtitle2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                subtitle2Label.attributedStringValue = NSAttributedString(string: "")
                subtitle2Label.isHidden = true
            } else {
                subtitle2Label.isHidden = false
                subtitle2Label.attributedStringValue = ResultRowLayout.subtitleAttributedString(item.subtitle2, alignment: .right)
            }
            for label in [subtitle1Label, subtitle2Label] {
                label.maximumNumberOfLines = expanded ? 0 : 2
                label.lineBreakMode = .byWordWrapping
                label.cell?.wraps = true
                label.cell?.truncatesLastVisibleLine = !expanded
            }
        }

        childMessageLabel.stringValue = childMessage ?? ""
        toolTip = (item.minimalHeader
            ? [oneLine(item.title)]
            : [oneLine(item.title), oneLine(item.subtitle), oneLine(item.subtitle2)])
            .filter { !$0.isEmpty }.joined(separator: "\n")

        updateHighlight(item)
        if rebuild {
            childViews.forEach { $0.removeFromSuperview() }
            childViews = childItems.map { child in
                let view = ChildRowView(large: item.largeChildren, separated: item.separatedChildrenStyle)
                addSubview(view)
                return view
            }
        }
        for (index, view) in childViews.enumerated() where index < childItems.count {
            view.configure(childItems[index], selected: index == selectedChildIndex)
        }

        needsLayout = true
    }

    func updateSelection(selected: Bool, child: Int?) {
        guard let item, selected != self.selected || child != selectedChildIndex else { return }
        let previous = selectedChildIndex
        self.selected = selected
        selectedChildIndex = child
        updateHighlight(item)
        for index in [previous, child].compactMap({ $0 }) where childViews.indices.contains(index) {
            childViews[index].updateSelection(childItems[index], selected: index == child)
        }
    }

    private func updateHighlight(_ item: ResultItem) {
        if let tint = item.rowTint {
            selectionView.isHidden = false
            let alpha: CGFloat = selected ? 0.28 : (expanded ? 0.14 : 0.09)
            selectionView.layer?.backgroundColor = tint.withAlphaComponent(alpha).cgColor
            selectionView.layer?.borderColor = tint.withAlphaComponent(selected ? 0.60 : 0.24).cgColor
        } else if item.separatedChildrenStyle {
            selectionView.isHidden = !(selected || expanded)
            if selected {
                selectionView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.065).cgColor
                selectionView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.48).cgColor
            } else if expanded {
                selectionView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.028).cgColor
                selectionView.layer?.borderColor = NSColor.white.withAlphaComponent(0.07).cgColor
            } else {
                selectionView.layer?.backgroundColor = NSColor.clear.cgColor
                selectionView.layer?.borderColor = NSColor.clear.cgColor
            }
        } else {
            selectionView.isHidden = !(selected || expanded)
            selectionView.layer?.backgroundColor = ((selected || expanded)
                ? NSColor.controlAccentColor.withAlphaComponent(selected ? 0.30 : 0.22)
                : NSColor.clear).cgColor
            selectionView.layer?.borderColor = ((selected || expanded)
                ? NSColor.controlAccentColor.withAlphaComponent(selected ? 0.55 : 0.32)
                : NSColor.clear).cgColor
        }
    }

    func releaseContent() {
        item = nil
        childItems = []
        childViews.forEach { $0.removeFromSuperview() }
        childViews = []
        measurement = nil
        iconView.image = nil
        titleLabel.stringValue = ""
        subtitle1Label.stringValue = ""
        subtitle2Label.stringValue = ""
        childMessageLabel.stringValue = ""
        toolTip = nil
    }

    private var metrics: PaletteRowMetrics {
        let width = bounds.width > 0 ? bounds.width : 760
        guard let item = item else {
            return PaletteRowMetrics(cellHeight: ResultRowLayout.minimumRowHeight, titleHeight: 19,
                                     subtitle1Height: 0, subtitle2Height: 0, subtitleRowHeight: 0,
                                     childBlockHeight: 0, showChildMessage: false,
                                     childRowHeight: ResultRowLayout.childRowHeight,
                                     childSpacing: ResultRowLayout.childSpacing,
                                     childMessageHeight: ResultRowLayout.childMessageHeight)
        }
        if let measurement, measurement.width == width { return measurement.value }
        let value = ResultRowLayout.metrics(for: item, width: width, expanded: expanded,
                                       childCount: childItems.count, childLoading: childLoading,
                                       childMessage: childMessage)
        measurement = (width, value)
        return value
    }

    func childIndex(at point: NSPoint) -> Int? {
        childViews.firstIndex { $0.frame.contains(point) }
    }

    func childRect(at index: Int) -> NSRect? {
        guard childViews.indices.contains(index) else { return nil }
        return childViews[index].frame
    }

    override func layout() {
        super.layout()
        let m = metrics
        let minimal = item?.minimalHeader ?? false
        let largeChildren = item?.largeChildren ?? false
        let textX = minimal ? CGFloat(24) : ResultRowLayout.textLeading
        let textWidth = max(60, bounds.width - textX - ResultRowLayout.textTrailing)
        let top = ResultRowLayout.verticalInset + ResultRowLayout.contentTopPadding
        let headerHeight = m.titleHeight + (m.showsSubtitleRow ? 2 + m.subtitleRowHeight : 0)
        let iconY = top + max(0, (headerHeight - ResultRowLayout.iconSize) / 2)

        if (item?.separatedChildrenStyle ?? false) && m.childBlockHeight > 0 {
            // Keep the album/parent highlight around its own header so expanded song rows
            // have their own separate surfaces instead of one large blue block.
            let selectionEnd = top + headerHeight + 3
            selectionView.frame = CGRect(x: 8, y: ResultRowLayout.verticalInset,
                                         width: max(0, bounds.width - 16),
                                         height: max(ResultRowLayout.minimumRowHeight - ResultRowLayout.verticalInset * 2,
                                                    selectionEnd - ResultRowLayout.verticalInset))
        } else {
            selectionView.frame = bounds.insetBy(dx: 8, dy: ResultRowLayout.verticalInset)
        }
        iconBox.isHidden = minimal
        iconBox.frame = CGRect(x: ResultRowLayout.iconLeading, y: iconY,
                               width: ResultRowLayout.iconSize, height: ResultRowLayout.iconSize)
        iconView.frame = iconBox.bounds.insetBy(dx: 7, dy: 7)

        titleLabel.frame = CGRect(x: textX, y: top, width: textWidth, height: max(1, m.titleHeight))
        var y = top + m.titleHeight
        if m.showsSubtitleRow {
            y += 2
            let both = m.subtitle1Height > 0 && m.subtitle2Height > 0
            let columns = ResultRowLayout.subtitleColumns(for: textWidth)
            let leftWidth = both ? max(60, columns.left) : textWidth
            let rightWidth = both ? max(60, columns.right) : textWidth
            if m.subtitle1Height > 0 {
                subtitle1Label.frame = CGRect(x: textX, y: y, width: leftWidth, height: max(1, m.subtitle1Height))
            }
            if m.subtitle2Height > 0 {
                let x = both ? textX + leftWidth + columns.gap : textX
                // Bottom-align subtitle2 against the subtitle block so its last line lines
                // up with the last line of a multi-line subtitle1.
                let sub2Y = y + max(0, m.subtitleRowHeight - m.subtitle2Height)
                subtitle2Label.frame = CGRect(x: x, y: sub2Y, width: rightWidth, height: max(1, m.subtitle2Height))
            }
            y += m.subtitleRowHeight
        }
        childMessageLabel.isHidden = !m.showChildMessage
        let childX: CGFloat = largeChildren ? 14 : 20
        let childWidth = max(60, bounds.width - (largeChildren ? 28 : 38))
        if m.showChildMessage {
            childMessageLabel.frame = CGRect(x: childX, y: y + 6, width: max(60, bounds.width - childX - 18), height: max(1, m.childMessageHeight))
            y += 6 + m.childBlockHeight
        } else if m.childBlockHeight > 0 {
            y += 6
        }
        if !childViews.isEmpty {
            for (index, view) in childViews.enumerated() {
                let childY = y + CGFloat(index) * (m.childRowHeight + m.childSpacing)
                view.frame = CGRect(x: childX, y: childY, width: childWidth, height: m.childRowHeight)
            }
        }
    }
}
