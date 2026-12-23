import AppKit
import WebKit
import QuartzCore

final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Rich result row rendering

enum ResultTitleTypography {
    static func weightValue(_ raw: String?) -> NSFont.Weight {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ultralight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "regular", "normal": return .regular
        case "medium": return .medium
        case "semibold", "semi-bold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .semibold
        }
    }

    static func baseFont(for item: ResultItem, size: CGFloat) -> NSFont {
        var font: NSFont
        if let name = item.titleFontName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
           let named = NSFont(name: name, size: size) {
            font = named
        } else {
            font = NSFont.systemFont(ofSize: size, weight: weightValue(item.titleWeight))
        }
        if item.titleItalic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    static func inlineAttachment(name: String, pointSize: CGFloat, color: NSColor) -> NSTextAttachment? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: trimmed, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return nil
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(x: 0, y: -2, width: ceil(image.size.width), height: ceil(image.size.height))
        return attachment
    }

    /// Parses a small inline markup subset in titles:
    /// **bold**, *italic*, `code`, ~~strike~~, {icon:sf.symbol.name}, and backslash escapes.
    static func attributedTitle(for item: ResultItem, fontSize: CGFloat = 15.5) -> NSAttributedString {
        let color: NSColor = (item.valid || item.command != nil) ? .white : NSColor.white.withAlphaComponent(0.72)
        let baseFont = baseFont(for: item, size: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1

        func attributes(bold: Bool, italic: Bool, code: Bool, strike: Bool) -> [NSAttributedString.Key: Any] {
            var font = baseFont
            if code {
                font = NSFont.monospacedSystemFont(ofSize: max(9, fontSize - 1.5), weight: .regular)
            }
            if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
            if strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            return attrs
        }

        let output = NSMutableAttributedString()
        if let iconName = item.titleIcon, let attachment = inlineAttachment(name: iconName, pointSize: fontSize - 1, color: color) {
            output.append(NSAttributedString(attachment: attachment))
            output.append(NSAttributedString(string: "  ", attributes: attributes(bold: false, italic: false, code: false, strike: false)))
        }

        let raw = item.title
        var bold = false
        var italic = false
        var code = false
        var strike = false
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            output.append(NSAttributedString(string: buffer, attributes: attributes(bold: bold, italic: italic, code: code, strike: strike)))
            buffer.removeAll(keepingCapacity: true)
        }

        var index = raw.startIndex
        while index < raw.endIndex {
            let rest = raw[index...]
            if raw[index] == "\\" {
                let next = raw.index(after: index)
                if next < raw.endIndex {
                    buffer.append(raw[next])
                    index = raw.index(after: next)
                    continue
                }
            }
            if rest.hasPrefix("**") {
                flush()
                bold.toggle()
                index = raw.index(index, offsetBy: 2)
                continue
            }
            if rest.hasPrefix("~~") {
                flush()
                strike.toggle()
                index = raw.index(index, offsetBy: 2)
                continue
            }
            if rest.hasPrefix("*") {
                flush()
                italic.toggle()
                index = raw.index(after: index)
                continue
            }
            if rest.hasPrefix("`") {
                flush()
                code.toggle()
                index = raw.index(after: index)
                continue
            }
            if rest.hasPrefix("{icon:"), let close = rest.firstIndex(of: "}") {
                let nameStart = raw.index(index, offsetBy: 6)
                let name = String(raw[nameStart..<close])
                flush()
                if let attachment = inlineAttachment(name: name, pointSize: fontSize - 1, color: color) {
                    output.append(NSAttributedString(attachment: attachment))
                }
                index = raw.index(after: close)
                continue
            }
            buffer.append(raw[index])
            index = raw.index(after: index)
        }
        flush()
        return output
    }
}

struct PaletteRowMetrics {
    let cellHeight: CGFloat
    let titleHeight: CGFloat
    let subtitle1Height: CGFloat
    let subtitle2Height: CGFloat
    let subtitleRowHeight: CGFloat
    let childBlockHeight: CGFloat
    let showChildMessage: Bool
    let childRowHeight: CGFloat
    let childSpacing: CGFloat
    let childMessageHeight: CGFloat

    var showsSubtitleRow: Bool { subtitle1Height > 0 || subtitle2Height > 0 }
}

enum ResultRowLayout {
    static let verticalInset: CGFloat = 4
    static let contentTopPadding: CGFloat = 8
    static let contentBottomPadding: CGFloat = 8
    static let iconLeading: CGFloat = 18
    static let iconSize: CGFloat = 36
    static let textLeading: CGFloat = 66
    static let textTrailing: CGFloat = 18
    static let childRowHeight: CGFloat = 36
    static let childSpacing: CGFloat = 2
    static let largeChildRowHeight: CGFloat = 54
    static let largeChildSpacing: CGFloat = 4
    static let childMessageHeight: CGFloat = 30
    static let minimumRowHeight: CGFloat = 58

    static func minimalHeaderAttributedString(_ text: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.48),
            .kern: 0.3,
            .paragraphStyle: paragraph
        ])
    }

    static func subtitleAttributedString(_ text: String, alignment: NSTextAlignment, fontSize: CGFloat = 12,
                                         color: NSColor = NSColor.white.withAlphaComponent(0.56)) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }

    /// Horizontal split for subtitle1 / gap / subtitle2 when both subtitles are present.
    /// 65% : 10% : 25%.
    static func subtitleColumns(for textWidth: CGFloat) -> (left: CGFloat, gap: CGFloat, right: CGFloat) {
        let width = max(0, textWidth)
        let left = floor(width * 0.65)
        let gap = floor(width * 0.10)
        let right = max(0, width - left - gap)
        return (left, gap, right)
    }

    static func measureHeight(_ attributed: NSAttributedString, width: CGFloat, maxLines: Int) -> CGFloat {
        guard attributed.length > 0, width > 1 else { return 0 }
        let storage = NSTextStorage(attributedString: attributed)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = maxLines > 0 ? maxLines : 0
        container.lineBreakMode = .byWordWrapping
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let measured = ceil(manager.usedRect(for: container).height)
        guard measured > 0 else { return 0 }
        // TextKit's usedRect omits leading that NSTextFieldCell reserves per line;
        // without this slack the last wrapped line gets clipped or truncated away.
        return measured + 4
    }

    static func metrics(for item: ResultItem, width: CGFloat, expanded: Bool,
                        childCount: Int, childLoading: Bool, childMessage: String?) -> PaletteRowMetrics {
        let minimal = item.minimalHeader
        let largeChildren = item.largeChildren
        let textWidth = minimal
            ? max(60, width - 24 - textTrailing)
            : max(60, width - textLeading - textTrailing)
        let titleAttr: NSAttributedString = minimal
            ? minimalHeaderAttributedString(item.title)
            : ResultTitleTypography.attributedTitle(for: item)
        let titleHeight = max(1, measureHeight(titleAttr, width: textWidth, maxLines: minimal ? 1 : (expanded ? 0 : 2)))

        let sub1Text = minimal ? "" : item.subtitle
        let sub2Text = minimal ? "" : item.subtitle2
        let sub1Empty = sub1Text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sub2Empty = sub2Text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let both = !sub1Empty && !sub2Empty
        let columns = subtitleColumns(for: textWidth)
        let leftWidth = both ? max(60, columns.left) : textWidth
        let rightWidth = both ? max(60, columns.right) : textWidth
        let sub1Height: CGFloat = sub1Empty ? 0 : measureHeight(
            subtitleAttributedString(sub1Text, alignment: .left), width: leftWidth, maxLines: expanded ? 0 : 2)
        let sub2Height: CGFloat = sub2Empty ? 0 : measureHeight(
            subtitleAttributedString(sub2Text, alignment: .right), width: rightWidth, maxLines: expanded ? 0 : 2)
        let subtitleRowHeight = max(sub1Height, sub2Height)

        let effectiveChildRowHeight = largeChildren ? largeChildRowHeight : childRowHeight
        let effectiveChildSpacing = largeChildren ? largeChildSpacing : childSpacing
        var childBlockHeight: CGFloat = 0
        var showChildMessage = false
        if expanded {
            if childLoading {
                showChildMessage = true
                childBlockHeight = childMessageHeight
            } else if childCount > 0 {
                childBlockHeight = CGFloat(childCount) * effectiveChildRowHeight + CGFloat(max(0, childCount - 1)) * effectiveChildSpacing
            } else if let message = childMessage, !message.isEmpty {
                showChildMessage = true
                childBlockHeight = childMessageHeight
            }
        }

        var contentHeight = contentTopPadding + titleHeight
        if sub1Height > 0 || sub2Height > 0 { contentHeight += 2 + subtitleRowHeight }
        if childBlockHeight > 0 { contentHeight += 6 + childBlockHeight }
        contentHeight += contentBottomPadding
        let cellHeight = max(minimumRowHeight, ceil(contentHeight + verticalInset * 2))
        return PaletteRowMetrics(cellHeight: cellHeight, titleHeight: titleHeight,
                                 subtitle1Height: sub1Height, subtitle2Height: sub2Height,
                                 subtitleRowHeight: subtitleRowHeight, childBlockHeight: childBlockHeight,
                                 showChildMessage: showChildMessage, childRowHeight: effectiveChildRowHeight,
                                 childSpacing: effectiveChildSpacing, childMessageHeight: childMessageHeight)
    }
}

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
        toolTip = [oneLine(item.title), oneLine(item.subtitle)].filter { !$0.isEmpty }.joined(separator: "\n")
        needsLayout = true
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
    private var childSignature = ""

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
                   childMessage: String? = nil, selectedChildIndex: Int? = nil) {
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

        let newSignature = (item.largeChildren ? "L|" : "S|") + (item.separatedChildrenStyle ? "D|" : "N|") + childItems.map { "\($0.id):\($0.title):\($0.subtitle)" }.joined(separator: "|")
        if newSignature != childSignature {
            childSignature = newSignature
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
        return ResultRowLayout.metrics(for: item, width: width, expanded: expanded,
                                       childCount: childItems.count, childLoading: childLoading,
                                       childMessage: childMessage)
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

private struct PaletteInputSession {
    let id = UUID()
    let workflow: Workflow
    let triggerID: UUID
    let delay: TimeInterval
    let providers: TriggerInputProviders
}

final class PaletteController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate, WKNavigationDelegate {
    var onCommand: ((PaletteCommand) -> Void)?
    var config: AppConfig
    private var workflows: [Workflow] = []

    private let panel = PalettePanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    private let effect = NSVisualEffectView()
    private let searchBar = NSView()
    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let spinner = NSProgressIndicator()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let footerBar = NSView()
    private let footerHint = NSTextField(labelWithString: "")
    private let footerKeys = NSTextField(labelWithString: "")
    private let previewContainer = NSView()
    private var webView: WKWebView?
    private let musicPreview = MusicPreviewView()
    private var previewWidthConstraint: NSLayoutConstraint!

    private var results: [ResultItem] = []
    private var selectedIndex: Int = 0
    private var queryTask: Task<Void, Never>?
    private var generation = 0
    private var updatingTable = false
    private var isHiding = false
    private var previewVisible = false
    private var lastPreviewItemID: String?
    private var anchorCenterX: CGFloat = 0
    private var anchorTop: CGFloat = 0
    private var anchorScreen: NSScreen?
    private weak var previousApp: NSRunningApplication?
    private var keepAppActive = false

    private var inputSession: PaletteInputSession?
    private var inputPending = false

    // Inline row expansion state (Shift toggle): full text or file-search child items.
    private var expansionTask: Task<Void, Never>?
    private var expansionGeneration = 0
    private var expandedRow: Int?
    private var expandedFileQuery: String?
    private var expandedChildren: [ResultItem] = []
    private var expandedChildrenLoading = false
    private var expandedChildMessage: String?
    private var selectedChildIndex: Int?
    /// Static child groups marked `childrenInitiallyCollapsed` that the user has expanded.
    private var expandedCollapsedGroups: Set<String> = []
    private var shiftMonitor: Any?
    private var shiftChordMonitor: Any?
    private var shiftKeyWasDown = false
    private var shiftChordUsed = true

    private let leftColumn = NSView()
    private var leftColumnWidthConstraint: NSLayoutConstraint!
    private let baseLeftWidth: CGFloat = 760
    private let previewWidth: CGFloat = 520
    private let previewLeftWidth: CGFloat = 500
    private let previewMinHeight: CGFloat = 480
    private let previewMaxHeight: CGFloat = 780
    private var previewContentHeight: CGFloat = 0
    private var leftColumnWidth: CGFloat = 760
    private let musicPreviewHeight: CGFloat = 660
    private let maxMusicAlbums = 200

    // Music library mode (Ctrl+Cmd+Return)
    private var musicMode = false
    private var musicLibraryLoading = false
    private var musicAllTracks: [MusicTrack] = []
    private var musicAlbums: [MusicAlbumResult] = []
    private var musicMatchedAlbumCount = 0
    private var musicMatchedTrackCount = 0
    private var musicTotalAlbumCount = 0
    private var musicTotalTrackCount = 0
    private var musicLoadTask: Task<Void, Never>?
    private var musicArtworkTask: Task<Void, Never>?
    private var musicArtworkGeneration = 0
    private let maxVisibleRows = 7
    private let maxWidthExpansionFactor: CGFloat = 1.20
    private let headerHeight: CGFloat = 62
    private let footerHeight: CGFloat = 36
    private let defaultPlaceholder = "输入关键词搜索网页或本地文件…"
    private let defaultSearchSymbol = "magnifyingglass"

    var isVisible: Bool { panel.isVisible }
    var isMusicLibraryActive: Bool { musicMode && panel.isVisible }

    init(config: AppConfig, workflows: [Workflow] = []) {
        self.config = config
        self.workflows = workflows
        super.init()
        setupPanel()
        setupContent()
        refreshFooterKeys()
        installShiftMonitor()
    }

    deinit {
        if let monitor = shiftMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = shiftChordMonitor { NSEvent.removeMonitor(monitor) }
    }

    private func installShiftMonitor() {
        shiftKeyWasDown = NSEvent.modifierFlags.contains(.shift)
        shiftChordUsed = true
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

    private func scrollSelectedChildIntoView() {
        guard results.indices.contains(selectedIndex), let index = selectedChildIndex,
              let cell = tableView.view(atColumn: 0, row: selectedIndex, makeIfNecessary: false) as? ResultCellView,
              let childRect = cell.childRect(at: index) else { return }
        let rectInTable = cell.convert(childRect, to: tableView).insetBy(dx: 0, dy: -3)
        tableView.scrollToVisible(rectInTable)
    }

    private func setSearchIcon(symbol: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 21, weight: .medium)
        let name = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "搜索")
            ?? NSImage(systemSymbolName: defaultSearchSymbol, accessibilityDescription: "搜索")
        searchIcon.image = image?.withSymbolConfiguration(cfg)
    }

    private func setSearchPlaceholder(_ text: String) {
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

        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: webConfig)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.wantsLayer = true
        wv.layer?.backgroundColor = NSColor.clear.cgColor
        wv.underPageBackgroundColor = .clear
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = self
        previewContainer.addSubview(wv)
        webView = wv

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

            wv.leadingAnchor.constraint(equalTo: previewLine.trailingAnchor),
            wv.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            wv.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            wv.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

            musicPreview.leadingAnchor.constraint(equalTo: previewLine.trailingAnchor),
            musicPreview.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            musicPreview.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            musicPreview.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor)
        ])
    }

    // MARK: Show / hide

    private func screenForMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    }

    private func clearExpansionState(cancelTask: Bool = true) {
        if cancelTask {
            expansionTask?.cancel()
            expansionTask = nil
        }
        expandedRow = nil
        expandedFileQuery = nil
        expandedChildren = []
        expandedChildrenLoading = false
        expandedChildMessage = nil
        selectedChildIndex = nil
        expandedCollapsedGroups.removeAll()
    }

    private func resetMusicMode() {
        if musicMode { MusicArtworkCache.shared.purge() }
        musicLoadTask?.cancel()
        musicLoadTask = nil
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        musicArtworkGeneration += 1
        musicMode = false
        musicLibraryLoading = false
        musicAllTracks = []
        musicAlbums = []
        musicMatchedAlbumCount = 0
        musicMatchedTrackCount = 0
        musicTotalAlbumCount = 0
        musicTotalTrackCount = 0
        expandedCollapsedGroups.removeAll()
        musicPreview.isHidden = true
        musicPreview.configure(track: nil, artwork: nil)
    }

    private func presentPanel(text: String) {
        resetMusicMode()
        clearExpansionState()
        shiftKeyWasDown = NSEvent.modifierFlags.contains(.shift)
        shiftChordUsed = true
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
        closePreview(updateFrame: false)
        lastPreviewItemID = nil
        results = []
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

    func show(prefill: String? = nil) {
        inputSession = nil
        inputPending = false
        let text = prefill ?? ""
        presentPanel(text: text)
        if !text.isEmpty {
            apply(items: [ResultItem.loading("正在处理…", subtitle: oneLine(text))], loading: true)
        }
        scheduleQuery()
    }

    /// Runs a workflow graph in the palette (used by hotkeys, double-tap, quick actions and tests).
    func showWorkflow(workflow: Workflow, triggerID: UUID, initialText: String, displayText: String,
                      providers: TriggerInputProviders = .live) {
        inputSession = nil
        inputPending = false
        presentPanel(text: displayText)
        if let trigger = workflow.node(triggerID) { setSearchIcon(symbol: trigger.displayIcon) }
        queryTask?.cancel()
        generation += 1
        let gen = generation
        apply(items: [ResultItem.loading("正在运行「\(workflow.name)」…", subtitle: displayText)], loading: true)
        queryTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let result = try await WorkflowEngine.run(
                    workflow: workflow, triggerNodeID: triggerID, initialText: initialText,
                    config: self.config, bundleURL: WorkflowStore.shared.bundleURL(for: workflow.id),
                    providers: providers
                )
                guard !Task.isCancelled, self.generation == gen else { return }
                if result.items.isEmpty {
                    self.apply(items: [QueryEngine.errorItem(for: AppError("工作流没有面板结果", opensSettings: false))], loading: false)
                } else {
                    self.apply(items: result.items, loading: false)
                }
            } catch is CancellationError {
                return
            } catch {
                NiciasLog.shared.error("面板执行 workflow 失败：\(error.localizedDescription)")
                guard !Task.isCancelled, self.generation == gen else { return }
                self.apply(items: [QueryEngine.errorItem(for: error)], loading: false)
            }
        }
    }

    func showPrepared(items: [ResultItem], displayText: String) {
        inputSession = nil
        inputPending = false
        presentPanel(text: displayText)
        queryTask?.cancel()
        generation += 1
        apply(items: items, loading: false)
    }

    /// Opens the built-in Apple Music library (Ctrl+Cmd+Return). The library metadata is
    /// indexed once in memory; album artwork is loaded lazily for the highlighted song.
    func showMusicLibrary(query: String = "") {
        inputSession = nil
        inputPending = false
        presentPanel(text: query)
        musicMode = true
        musicLibraryLoading = true
        setSearchIcon(symbol: "music.note")
        setSearchPlaceholder("搜索歌曲、艺人或专辑…")
        previewVisible = true
        previewContainer.isHidden = false
        previewWidthConstraint.constant = previewWidth
        webView?.isHidden = true
        musicPreview.isHidden = false
        previewContentHeight = musicPreviewHeight
        if let column = tableView.tableColumns.first { column.width = previewLeftWidth }
        updatePanelFrame(animated: false)
        apply(items: [ResultItem.loading("正在读取音乐库…", subtitle: "扫描 Apple Music 本地媒体库")], loading: true)
        musicLoadTask?.cancel()
        musicLoadTask = Task { @MainActor [weak self] in
            let tracks = await MusicLibraryIndex.shared.tracks()
            guard let self = self, !Task.isCancelled, self.musicMode else { return }
            self.musicLibraryLoading = false
            self.musicAllTracks = tracks
            self.filterMusic(self.searchField.stringValue)
        }
    }

    /// Opens a prefix-less input dialog for a workflow trigger. After the user stops typing
    /// for `delay` seconds (or presses Return when delay is 0 / while waiting), the typed
    /// text is passed to the workflow as its initial input.
    func showInputDialog(workflow: Workflow, triggerID: UUID, delay: TimeInterval,
                         providers: TriggerInputProviders = .live) {
        let session = PaletteInputSession(workflow: workflow, triggerID: triggerID, delay: max(0, delay),
                                          providers: providers)
        inputSession = session
        inputPending = false
        presentPanel(text: "")
        if let trigger = workflow.node(triggerID) { setSearchIcon(symbol: trigger.displayIcon) }
        setSearchPlaceholder("输入…")
        queryTask?.cancel()
        queryTask = nil
        generation += 1
        apply(items: [inputHintItem(session)], loading: false)
    }

    private func delayLabel(_ seconds: TimeInterval) -> String {
        String(format: "%.2g", max(0, seconds))
    }

    private func inputHintItem(_ session: PaletteInputSession) -> ResultItem {
        let iconFile = WorkflowStore.shared.iconURL(for: session.workflow.id)?.path
        let delayText = delayLabel(session.delay)
        let subtitle = session.delay > 0
            ? "输入内容，停止输入 \(delayText) 秒后自动运行「\(session.workflow.name)」"
            : "输入完成后按 ↵ 运行「\(session.workflow.name)」"
        return ResultItem(title: "输入内容…", subtitle: subtitle, icon: session.workflow.iconSymbol,
                          iconPath: iconFile, tint: session.workflow.tint, defaultAction: .none, valid: false)
    }

    private func scheduleInputRun(_ session: PaletteInputSession) {
        queryTask?.cancel()
        queryTask = nil
        generation += 1
        let gen = generation
        let raw = searchField.stringValue
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inputPending = false
            apply(items: [inputHintItem(session)], loading: false)
            return
        }
        inputPending = true
        if session.delay <= 0 {
            let item = ResultItem(title: "按 ↵ 运行「\(session.workflow.name)」",
                                  subtitle: "输入：\(snippet(trimmed, limit: 50))",
                                  icon: "return", tint: session.workflow.tint, defaultAction: .none, valid: false)
            apply(items: [item], loading: false)
            return
        }
        let delay = max(0.05, session.delay)
        let waitItem = ResultItem.loading("等待输入完成…", subtitle: "停止输入 \(delayLabel(delay)) 秒后自动运行「\(session.workflow.name)」")
        apply(items: [waitItem], loading: true)
        queryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, let self = self, self.generation == gen,
                  self.inputSession?.id == session.id else { return }
            self.inputPending = false
            await self.executeInputWorkflow(session, text: trimmed, generation: gen)
        }
    }

    private func submitInputNow() {
        guard let session = inputSession else { return }
        let trimmed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { NSSound.beep(); return }
        queryTask?.cancel()
        queryTask = nil
        generation += 1
        let gen = generation
        inputPending = false
        apply(items: [ResultItem.loading("正在运行「\(session.workflow.name)」…", subtitle: snippet(trimmed, limit: 40))], loading: true)
        queryTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            await self.executeInputWorkflow(session, text: trimmed, generation: gen)
        }
    }

    @MainActor
    private func executeInputWorkflow(_ session: PaletteInputSession, text: String, generation gen: Int) async {
        do {
            let result = try await WorkflowEngine.run(
                workflow: session.workflow, triggerNodeID: session.triggerID, initialText: text,
                config: config, bundleURL: WorkflowStore.shared.bundleURL(for: session.workflow.id),
                providers: session.providers
            )
            guard !Task.isCancelled, self.generation == gen, self.inputSession?.id == session.id else { return }
            if result.wantsPalette {
                if result.items.isEmpty {
                    apply(items: [QueryEngine.errorItem(for: AppError("工作流没有面板结果", opensSettings: false))], loading: false)
                } else {
                    apply(items: result.items, loading: false)
                }
            } else if result.didSideEffect {
                hide()
            } else if !result.items.isEmpty {
                apply(items: result.items, loading: false)
            } else {
                apply(items: [QueryEngine.errorItem(for: AppError("工作流没有输出", opensSettings: false))], loading: false)
            }
        } catch is CancellationError {
            return
        } catch {
            NiciasLog.shared.error("输入框执行 workflow 失败：\(error.localizedDescription)")
            guard !Task.isCancelled, self.generation == gen, self.inputSession?.id == session.id else { return }
            apply(items: [QueryEngine.errorItem(for: error)], loading: false)
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        resetMusicMode()
        clearExpansionState()
        shiftKeyWasDown = false
        inputSession = nil
        inputPending = false
        isHiding = true
        queryTask?.cancel()
        queryTask = nil
        generation += 1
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
        if panel.isVisible { scheduleQuery() }
    }

    func updateWorkflows(_ newWorkflows: [Workflow]) {
        workflows = newWorkflows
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

    private func measuredLeftWidth() -> CGFloat {
        let subtitleFont = NSFont.systemFont(ofSize: 12)
        var maxText: CGFloat = 0
        for item in results {
            let titleAttr = ResultTitleTypography.attributedTitle(for: item)
            let titleWidth = titleAttr.boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).width
            let sub1Width = (item.subtitle as NSString).size(withAttributes: [.font: subtitleFont]).width
            let sub2Width = (item.subtitle2 as NSString).size(withAttributes: [.font: subtitleFont]).width
            maxText = max(maxText, ceil(titleWidth), ceil(sub1Width), ceil(sub2Width))
        }
        // 18 icon leading + 36 icon + 12 gap + 18 trailing padding + 12 scrollbar slack.
        return maxText + 96
    }

    private func rowHeight(for row: Int, width: CGFloat) -> CGFloat {
        guard results.indices.contains(row) else { return ResultRowLayout.minimumRowHeight }
        let state = expansionState(for: row)
        return ResultRowLayout.metrics(for: results[row], width: width, expanded: state.expanded,
                                       childCount: state.children.count, childLoading: state.loading,
                                       childMessage: state.message).cellHeight
    }

    private func updatePanelFrame(animated: Bool = true) {
        let vf = (anchorScreen ?? screenForMouse())?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let previewExtra: CGFloat = previewVisible ? previewWidth : 0
        let maxTotal = max(360, vf.width - 24)
        let maxExpandedLeft = baseLeftWidth * maxWidthExpansionFactor
        let measured = max(baseLeftWidth, measuredLeftWidth())
        let targetLeft: CGFloat
        if previewVisible {
            let availableLeft = max(300, maxTotal - previewWidth)
            targetLeft = max(300, min(previewLeftWidth, availableLeft))
        } else {
            let maxLeft = min(maxExpandedLeft, max(300, maxTotal))
            targetLeft = min(maxLeft, measured)
        }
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
        if !results.isEmpty {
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
                self?.panel.contentView?.layoutSubtreeIfNeeded()
            })
        } else {
            leftColumnWidthConstraint.constant = targetLeft
            panel.setFrame(target, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    // MARK: Querying

    private func scheduleQuery() {
        if musicMode {
            filterMusic(searchField.stringValue)
            return
        }
        if let session = inputSession {
            scheduleInputRun(session)
            return
        }
        clearExpansionState()
        queryTask?.cancel()
        generation += 1
        let gen = generation
        let raw = searchField.stringValue
        let parsed = QueryEngine.parse(raw, config: config, workflows: workflows)

        queryTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            switch parsed {
            case .empty, .command, .defaultSearch, .calculator:
                do {
                    let items = try await QueryEngine.execute(parsed, config: self.config, workflows: self.workflows)
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: items, loading: false)
                } catch is CancellationError {
                    return
                } catch {
                    NiciasLog.shared.error("面板查询失败「\(oneLine(raw))」：\(error.localizedDescription)")
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: [QueryEngine.errorItem(for: error)], loading: false)
                }
            case .fileSearch:
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled, self.generation == gen else { return }
                self.apply(items: [ResultItem.loading("正在查找本地文件…", subtitle: oneLine(raw))], loading: true)
                do {
                    let items = try await QueryEngine.execute(parsed, config: self.config, workflows: self.workflows)
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: items, loading: false)
                } catch is CancellationError {
                    return
                } catch {
                    NiciasLog.shared.error("文件搜索失败「\(oneLine(raw))」：\(error.localizedDescription)")
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: [QueryEngine.errorItem(for: error)], loading: false)
                }
            default:
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled, self.generation == gen else { return }
                self.apply(items: [ResultItem.loading("正在处理…", subtitle: oneLine(raw))], loading: true)
                do {
                    let items = try await QueryEngine.execute(parsed, config: self.config, workflows: self.workflows)
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: items, loading: false)
                } catch is CancellationError {
                    return
                } catch {
                    NiciasLog.shared.error("面板执行失败「\(oneLine(raw))」：\(error.localizedDescription)")
                    guard !Task.isCancelled, self.generation == gen else { return }
                    self.apply(items: [QueryEngine.errorItem(for: error)], loading: false)
                }
            }
        }
    }

    private var selectedMusicAlbum: MusicAlbum? {
        guard musicMode, results.indices.contains(selectedIndex),
              musicAlbums.indices.contains(selectedIndex) else { return nil }
        return musicAlbums[selectedIndex].album
    }

    private var selectedMusicTrack: MusicTrack? {
        guard musicMode, results.indices.contains(selectedIndex),
              musicAlbums.indices.contains(selectedIndex),
              let ci = selectedChildIndex,
              let visible = visibleChildren(for: selectedIndex),
              visible.indices.contains(ci),
              musicAlbums[selectedIndex].children.indices.contains(ci) else { return nil }
        return musicAlbums[selectedIndex].children[ci]
    }

    private func filterMusic(_ raw: String) {
        guard musicMode else { return }
        if musicLibraryLoading {
            apply(items: [ResultItem.loading("正在读取音乐库…", subtitle: "扫描 Apple Music 本地媒体库")], loading: true)
            return
        }
        if musicAllTracks.isEmpty {
            musicAlbums = []
            musicMatchedAlbumCount = 0
            musicMatchedTrackCount = 0
            musicTotalAlbumCount = 0
            musicTotalTrackCount = 0
            apply(items: [ResultItem(title: "没有找到音乐",
                                     subtitle: "~/Music 媒体目录里没有可播放的歌曲",
                                     icon: "music.note", tint: .systemGray,
                                     defaultAction: .none, valid: false)], loading: false)
            return
        }
        let search = MusicLibrarySearch.search(musicAllTracks, query: raw, limit: maxMusicAlbums)
        musicAlbums = search.albums
        musicMatchedAlbumCount = search.matchedAlbumCount
        musicMatchedTrackCount = search.matchedTrackCount
        musicTotalAlbumCount = search.totalAlbumCount
        musicTotalTrackCount = search.totalTrackCount
        expandedCollapsedGroups.removeAll()
        let items = musicAlbums.map { albumResult -> ResultItem in
            let album = albumResult.album
            let queueURLs = album.tracks.map { $0.url }
            let childItems = albumResult.children.map { track -> ResultItem in
                let durationText = MusicTrack.formatDuration(track.duration)
                let detail: String
                if let number = track.trackNumber {
                    detail = "第 \(number) 首 · \(durationText)"
                } else {
                    detail = "\(track.format.isEmpty ? "曲目" : track.format) · \(durationText)"
                }
                let startIndex = album.tracks.firstIndex(where: { $0.id == track.id }) ?? 0
                return ResultItem(
                    id: "music-song:\(track.id)",
                    title: track.title,
                    subtitle: detail,
                    icon: "music.note",
                    tint: .systemPink,
                    defaultAction: .none,
                    command: .playMusic(queue: queueURLs, startIndex: startIndex),
                    subtitle2: MusicTrack.formatDuration(track.duration)
                )
            }
            return ResultItem(
                id: "music-album:\(album.id)",
                title: album.title,
                subtitle: album.artist,
                icon: "opticaldisc.fill",
                tint: .systemPink,
                defaultAction: .none,
                subtitle2: "\(album.trackCount) 首 · \(MusicTrack.formatDuration(album.totalDuration))",
                children: childItems,
                childrenInitiallyCollapsed: albumResult.childrenInitiallyCollapsed,
                separatedChildrenStyle: true
            )
        }
        if items.isEmpty {
            apply(items: [ResultItem(title: "没有找到匹配的专辑或歌曲",
                                     subtitle: "试试歌名、艺人或专辑名",
                                     icon: "music.note", tint: .systemGray,
                                     defaultAction: .none, valid: false)], loading: false)
        } else {
            apply(items: items, loading: false)
        }
    }

    private func apply(items: [ResultItem], loading: Bool, selecting row: Int = 0) {
        clearExpansionState()
        results = items.isEmpty ? [ResultItem.loading("没有结果")] : items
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
        updateCellSelection()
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

    private func visibleChildren(for row: Int) -> [ResultItem]? {
        guard results.indices.contains(row) else { return nil }
        if expandedRow == row { return expandedChildren }
        if staticChildrenVisible(for: row) { return results[row].children }
        return nil
    }

    private func expansionState(for row: Int) -> (expanded: Bool, children: [ResultItem], loading: Bool, message: String?, selectedChild: Int?) {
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
                       selectedChildIndex: state.selectedChild)
    }

    private func updateCellSelection() {
        tableView.enumerateAvailableRowViews { rowView, row in
            if let cell = rowView.view(atColumn: 0) as? ResultCellView {
                self.configureCell(cell, row: row)
            }
        }
    }

    private func refreshFooterKeys() {
        var keywords: [String] = []
        for workflow in workflows where workflow.enabled {
            for node in workflow.nodes where node.enabled && node.kind == .triggerKeyword {
                let kw = node.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                if !kw.isEmpty && !keywords.contains(kw) { keywords.append(kw) }
            }
        }
        if !keywords.contains("find") { keywords.append("find") }
        footerKeys.stringValue = "关键字：" + keywords.joined(separator: " · ")
    }

    private var activeItem: ResultItem? {
        guard results.indices.contains(selectedIndex) else { return nil }
        if let ci = selectedChildIndex, let children = visibleChildren(for: selectedIndex),
           children.indices.contains(ci) {
            return children[ci]
        }
        return results[selectedIndex]
    }

    private func updateFooter() {
        refreshFooterKeys()
        if musicMode {
            if musicLibraryLoading {
                footerHint.stringValue = "正在读取音乐库…"
                footerKeys.stringValue = "Apple Music"
            } else if musicAllTracks.isEmpty {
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
        if !hasVisibleChildren && !isFileSearchItem {
            parts.append("⇧ 展开")
        }
        if item.valid && !isStaticGroupParent {
            if item.defaultAction == .speak || item.arg != nil { parts.append("⌘↵ 朗读") }
            if item.audio != nil { parts.append("⌥↵ 发音") }
        }
        footerHint.stringValue = parts.joined(separator: "   ")
    }

    private func refreshRows(_ rows: Set<Int>) {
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

    private func selectRow(_ row: Int) {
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

    private func collapseExpansion() {
        guard let row = expandedRow else {
            expansionTask?.cancel()
            expansionTask = nil
            expandedFileQuery = nil
            expandedChildren = []
            expandedChildrenLoading = false
            expandedChildMessage = nil
            selectedChildIndex = nil
            return
        }
        expansionTask?.cancel()
        expansionTask = nil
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

    private func handleShiftPressed() {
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
        expansionTask?.cancel()
        expansionTask = nil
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
            if config.autoPaste {
                AutoPaste.paste()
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
        expansionTask?.cancel()
        expansionTask = nil
        expandedRow = row
        expandedFileQuery = trimmed
        expandedChildren = []
        expandedChildrenLoading = true
        expandedChildMessage = "正在用 Spotlight 查找本地文件…"
        selectedChildIndex = nil
        expansionGeneration += 1
        let gen = expansionGeneration
        var rows: Set<Int> = [row]
        if let prev = previous, prev != row { rows.insert(prev) }
        refreshRows(rows)
        expansionTask = Task { @MainActor [weak self] in
            let hits = await FileSearchService.search(trimmed)
            guard !Task.isCancelled, let self = self, self.expansionGeneration == gen,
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

    @objc private func tableSingleClicked(_ sender: Any?) {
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

    @objc private func tableDoubleClicked(_ sender: Any?) {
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

    // MARK: Preview

    private func refreshMusicPreview() {
        guard musicMode, previewVisible else { return }
        musicArtworkGeneration += 1
        let gen = musicArtworkGeneration
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        guard let album = selectedMusicAlbum else {
            musicPreview.configure(track: nil, artwork: nil)
            return
        }
        if let track = selectedMusicTrack {
            if let cached = MusicArtworkCache.shared.cachedImage(for: track) {
                musicPreview.configure(track: track, artwork: cached)
                return
            }
            musicPreview.configure(track: track, artwork: nil)
            loadMusicArtwork(for: track, generation: gen) { [weak self] image in
                self?.musicPreview.setArtwork(image)
            }
            return
        }
        if let artTrack = album.artworkTrack {
            if let cached = MusicArtworkCache.shared.cachedImage(for: artTrack) {
                musicPreview.configure(album: album, artwork: cached)
                return
            }
            musicPreview.configure(album: album, artwork: nil)
            loadMusicArtwork(for: artTrack, generation: gen) { [weak self] image in
                self?.musicPreview.setArtwork(image)
            }
            return
        }
        musicPreview.configure(album: album, artwork: nil)
    }

    private func loadMusicArtwork(for track: MusicTrack, generation gen: Int,
                                  apply: @escaping @MainActor (NSImage?) -> Void) {
        musicArtworkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let image = await MusicArtworkCache.shared.artwork(for: track)
            guard let self = self, !Task.isCancelled, self.musicMode,
                  gen == self.musicArtworkGeneration,
                  self.selectedMusicAlbum?.id == track.albumKey else { return }
            apply(image)
        }
    }

    private func ensureSearchFocus() {
        if let editor = searchField.currentEditor(), panel.firstResponder === editor { return }
        panel.makeFirstResponder(searchField)
        if let editor = searchField.currentEditor() {
            let len = (searchField.stringValue as NSString).length
            editor.selectedRange = NSRange(location: len, length: 0)
        }
    }

    private func closePreview(updateFrame: Bool = true) {
        guard previewVisible else { return }
        previewVisible = false
        previewContentHeight = 0
        previewContainer.isHidden = true
        previewWidthConstraint.constant = 0
        webView?.isHidden = true
        musicPreview.isHidden = true
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        musicArtworkGeneration += 1
        lastPreviewItemID = nil
        if updateFrame { updatePanelFrame() }
    }

    private func togglePreview() {
        if musicMode { return }
        guard let item = activeItem else { return }
        guard item.command == nil, item.arg != nil || item.previewHTML != nil else {
            NSSound.beep()
            return
        }
        if previewVisible {
            closePreview()
            ensureSearchFocus()
            return
        }
        previewVisible = true
        previewContainer.isHidden = false
        previewWidthConstraint.constant = previewWidth
        musicPreview.isHidden = true
        webView?.isHidden = false
        updatePanelFrame()
        refreshPreviewIfVisible(force: true)
        ensureSearchFocus()
    }

    private func refreshPreviewIfVisible(force: Bool = false) {
        if musicMode {
            refreshMusicPreview()
            return
        }
        guard previewVisible, let item = activeItem else { return }
        if !force && lastPreviewItemID == item.id { return }
        lastPreviewItemID = item.id
        let html: String
        if item.command != nil || (!item.valid && item.arg == nil && item.previewHTML == nil) {
            html = HTMLTemplate.simple(title: item.title, subtitle: "提示", body: item.subtitle)
        } else {
            html = item.previewHTML ?? HTMLTemplate.simple(title: item.title, subtitle: item.subtitle, body: item.arg ?? item.title)
        }
        previewContentHeight = 0
        webView?.loadHTMLString(darkPreviewHTML(html), baseURL: item.previewBaseURL)
    }

    /// Applies the panel's unified translucent dark/white typography over dictionary HTML
    /// (which ships its own light-theme CSS) while keeping images and structure intact.
    private func darkPreviewHTML(_ html: String) -> String {
        let style = """
        <meta name="color-scheme" content="dark">
        <style id="nicias-preview-dark">
        html, body { background: transparent !important; color: #f5f5f7 !important; }
        html { color-scheme: dark; }
        body { -webkit-font-smoothing: antialiased; overflow-x: hidden; padding-bottom: 20px !important; }
        body, body * { color: #f5f5f7 !important; background-color: transparent !important; border-color: rgba(255,255,255,0.16) !important; }
        a { color: #7cc4ff !important; }
        img, video, svg, canvas { background: transparent !important; max-width: 100% !important; height: auto !important; }
        pre, code { background: rgba(255,255,255,0.08) !important; }
        table, th, td { border-color: rgba(255,255,255,0.16) !important; }
        ::selection { background: rgba(10,132,255,0.45); color: #ffffff; }
        </style>
        """
        let lower = html.lowercased()
        if let range = lower.range(of: "</head>") {
            let idx = html.index(html.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
            var out = html
            out.insert(contentsOf: style, at: idx)
            return out
        }
        if let range = lower.range(of: "</body>") {
            let idx = html.index(html.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
            var out = html
            out.insert(contentsOf: style, at: idx)
            return out
        }
        return style + html
    }

    private func measurePreviewHeight() {
        guard previewVisible, let webView = webView else { return }
        let js = """
        (function() {
          var b = document.body, h = document.documentElement;
          if (!b && !h) return 0;
          return Math.ceil(Math.max(
            b ? b.scrollHeight : 0,
            h ? h.scrollHeight : 0,
            b ? b.offsetHeight : 0,
            h ? h.offsetHeight : 0
          ));
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let self = self, self.previewVisible else { return }
                let measured = CGFloat((result as? NSNumber)?.doubleValue ?? 0)
                guard measured > 0, abs(measured - self.previewContentHeight) > 1 else { return }
                self.previewContentHeight = measured
                self.updatePanelFrame()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.measurePreviewHeight() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.measurePreviewHeight() }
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
                DispatchQueue.main.async { [weak self] in self?.submitInputNow() }
                return true
            }
            DispatchQueue.main.async { [weak self] in self?.activateSelected(flags: flags) }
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
