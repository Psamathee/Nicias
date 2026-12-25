import AppKit

// MARK: - Rich result row rendering

@MainActor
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
        guard let image = SystemSymbols.image(trimmed)?.withSymbolConfiguration(config) else {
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

@MainActor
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
        manager.backgroundLayoutEnabled = false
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


/// One entry per row in the current result set. Resizing replaces the old measurement.
@MainActor
final class PaletteLayoutCache {
    private struct Measurement {
        let width: CGFloat
        let expanded: Bool
        let count: Int
        let loading: Bool
        let message: String?
        let metrics: PaletteRowMetrics
    }
    private var rows: [Int: Measurement] = [:]
    private var measuredWidth: CGFloat?

    func reset() {
        rows.removeAll()
        measuredWidth = nil
    }

    func preferredWidth(for results: [ResultItem], limit: CGFloat) -> CGFloat {
        if let measuredWidth { return measuredWidth }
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
            if maxText + 96 >= limit { break }
        }
        let width = min(limit, maxText + 96)
        measuredWidth = width
        return width
    }

    func metrics(row: Int, item: ResultItem, width: CGFloat, expanded: Bool,
                 count: Int, loading: Bool, message: String?) -> PaletteRowMetrics {
        if let cached = rows[row], cached.width == width, cached.expanded == expanded,
           cached.count == count, cached.loading == loading, cached.message == message {
            return cached.metrics
        }
        let value = ResultRowLayout.metrics(for: item, width: width, expanded: expanded,
                                            childCount: count, childLoading: loading, childMessage: message)
        rows[row] = Measurement(width: width, expanded: expanded, count: count,
                                loading: loading, message: message, metrics: value)
        return value
    }
}
