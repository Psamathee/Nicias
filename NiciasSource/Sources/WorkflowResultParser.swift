import AppKit

/// Converts the output of one palette card without accessing the workflow store or UI.
struct WorkflowResultParser: Sendable {
    let name: String
    let iconSymbol: String
    let tint: NSColor
    let iconPath: String?

    @concurrent
    func parse(_ text: String) async throws -> [ResultItem] {
        try Task.checkCancellation()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [.error("结果输出没有内容", "上游卡片没有产生文本或结果，请检查连线")]
        }
        let parsed = jsonResultItems(from: trimmed)
        try Task.checkCancellation()
        guard let parsed else {
            return [jsonTextItem(text, titleOverride: text, subtitle: name, detail: text)]
        }
        return parsed.isEmpty ? [.error("JSON 没有可显示的条目", "上游脚本返回了空数组或空对象")] : parsed
    }

    private func jsonResultItems(from trimmed: String) -> [ResultItem]? {
        guard let first = trimmed.first, first == "{" || first == "[" else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        guard value is [Any] || value is [String: Any] else { return nil }
        return itemsFromJSONValue(value)
    }

    private func itemsFromJSONValue(_ value: Any) -> [ResultItem]? {
        if let array = value as? [Any] {
            return jsonArrayItems(array)
        }
        guard let dict = value as? [String: Any] else { return nil }
        // Envelope objects such as {"items": [...]} or {"results": [...]}
        for key in ["items", "results", "entries", "data", "list", "rows", "suggestions", "translations", "definitions", "records"] {
            if let array = dict[key] as? [Any] { return jsonArrayItems(array) }
            if let nested = dict[key] as? [String: Any], let nestedItems = itemsFromJSONValue(nested) { return nestedItems }
        }
        let titleKeys: Set<String> = ["title", "name", "word", "term", "headword", "key", "label", "text", "query", "expression", "phrase", "lemma"]
        let lowerKeys = Set(dict.keys.map { $0.lowercased() })
        if !lowerKeys.isDisjoint(with: titleKeys) {
            return [jsonObjectItem(dict, fallbackTitle: name)]
        }
        // A plain key → value object renders one row per key.
        var out: [ResultItem] = []
        for key in dict.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            if Task.isCancelled { break }
            guard let raw = dict[key] else { continue }
            let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            out.append(jsonTextItem(text, titleOverride: key, subtitle: "JSON", detail: prettyJSON(raw)))
        }
        return out
    }

    private func jsonArrayItems(_ array: [Any]) -> [ResultItem] {
        var out: [ResultItem] = []
        for (index, element) in array.enumerated() {
            if Task.isCancelled { break }
            switch element {
            case let dict as [String: Any]:
                out.append(jsonObjectItem(dict, fallbackTitle: "条目 \(index + 1)"))
            case let nested as [Any]:
                let text = nested.map { jsonDisplayString($0) }.joined(separator: " · ")
                if !text.isEmpty {
                    out.append(jsonTextItem(text, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: prettyJSON(nested)))
                }
            case let string as String:
                if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(jsonTextItem(string, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: string))
                }
            case let number as NSNumber:
                out.append(jsonTextItem(number.stringValue, titleOverride: nil, subtitle: "JSON #\(index + 1)", detail: number.stringValue))
            default:
                break
            }
        }
        return out
    }

    private func paletteColor(named raw: String) -> NSColor? {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.hasPrefix("system") { key.removeFirst(6) }
        switch key {
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "orange": return .systemOrange
        case "green": return .systemGreen
        case "teal": return .systemTeal
        case "indigo": return .systemIndigo
        case "pink": return .systemPink
        case "red": return .systemRed
        case "yellow": return .systemYellow
        case "gray", "grey": return .systemGray
        case "brown": return .systemBrown
        case "mint": return .systemMint
        case "cyan": return .systemCyan
        default: return nil
        }
    }

    private func jsonObjectItem(_ object: [String: Any], fallbackTitle: String) -> ResultItem {
        let titleKeys = ["title", "name", "word", "term", "headword", "key", "label", "text", "query", "expression", "phrase", "lemma"]
        let subtitle2Keys = ["subtitle2", "subtitle_2", "subtitle_right", "right_subtitle", "subtitleright", "subtitle_r", "caption"]
        let styleKeys = ["font", "font_family", "fontfamily", "title_font", "titlefont", "weight", "font_weight", "fontweight", "title_weight", "titleweight", "italic", "title_italic", "titleitalic", "title_icon", "titleicon", "heading_icon", "headingicon"]
        let promptTokenKeys = ["prompt_tokens", "input_tokens", "promptTokens", "inputTokens", "tokens_in", "upload_tokens", "upstream_tokens"]
        let completionTokenKeys = ["completion_tokens", "output_tokens", "completionTokens", "outputTokens", "tokens_out", "download_tokens", "downstream_tokens"]
        let totalTokenKeys = ["total_tokens", "totalTokens", "tokens"]
        let tokenKeys = promptTokenKeys + completionTokenKeys + totalTokenKeys
        let visualKeys = ["tint", "color", "row_tint", "rowColor", "preview_html", "previewHTML", "html",
                          "preview_base_url", "previewBaseURL", "children", "valid",
                          "header_style", "headerStyle", "minimal_header", "minimalHeader",
                          "children_style", "childrenStyle", "child_style", "childStyle", "large_children", "largeChildren"]
        let subtitleKeys = ["subtitle", "subtitle1", "subtitle_1", "subtitle_left", "translation", "definition", "meaning", "description", "desc", "gloss", "explanation", "value", "content", "snippet", "summary", "phonetic", "pronunciation"]
        let argKeys = ["arg", "translation", "definition", "meaning", "value", "url", "link", "content", "text"]

        func firstString(_ keys: [String]) -> String? {
            for key in keys {
                if let raw = object[key] {
                    let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return text }
                }
            }
            return nil
        }

        func firstInt(_ keys: [String], in dict: [String: Any]) -> Int? {
            for key in keys {
                if Task.isCancelled { break }
            guard let raw = dict[key] else { continue }
                if let n = raw as? NSNumber { return n.intValue }
                if let s = raw as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
            }
            return nil
        }
        let usageDict = object["usage"] as? [String: Any] ?? [:]
        let promptTokens = firstInt(promptTokenKeys, in: usageDict) ?? firstInt(promptTokenKeys, in: object)
        let completionTokens = firstInt(completionTokenKeys, in: usageDict) ?? firstInt(completionTokenKeys, in: object)
        let totalTokens = firstInt(totalTokenKeys, in: usageDict) ?? firstInt(totalTokenKeys, in: object)
        let usageText: String = {
            if let p = promptTokens, let c = completionTokens { return "↑ \(p) · ↓ \(c) tokens" }
            if let t = totalTokens { return "\(t) tokens" }
            return ""
        }()

        let title = firstString(titleKeys) ?? fallbackTitle
        let arg = firstString(argKeys) ?? title
        let explicitSubtitle2 = firstString(subtitle2Keys) ?? ""
        let subtitle2 = explicitSubtitle2.isEmpty ? usageText : explicitSubtitle2
        var subtitleParts: [String] = []
        for key in subtitleKeys {
            guard let raw = object[key] else { continue }
            let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != title, !subtitleParts.contains(text) { subtitleParts.append(text) }
        }
        if subtitleParts.isEmpty {
            let used = Set(titleKeys + subtitleKeys + argKeys + subtitle2Keys + styleKeys + tokenKeys + visualKeys + ["usage"])
            for key in object.keys.sorted() where !used.contains(key) {
                guard let raw = object[key] else { continue }
                if raw is [String: Any] || raw is [Any] { continue }
                let text = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { subtitleParts.append("\(key): \(text)") }
            }
        }
        let subtitle = subtitleParts.joined(separator: " · ")
        let detail = prettyJSON(object)
        var item = jsonTextItem(title, titleOverride: title, subtitle: subtitle, detail: detail, argOverride: arg)
        if subtitle.isEmpty && !subtitle2.isEmpty {
            // JSON supplied only subtitle2 / token usage; don't inject the workflow name as subtitle1.
            item.subtitle = ""
            item.previewHTML = HTMLTemplate.simple(title: oneLine(title), subtitle: "", body: detail)
        }
        item.subtitle2 = subtitle2
        if let raw = object["tint"] ?? object["color"] ?? object["row_tint"] ?? object["rowColor"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = paletteColor(named: value) {
                item.tint = color
                item.rowTint = color
            }
        }
        if let raw = object["preview_html"] ?? object["previewHTML"] ?? object["html"],
           let html = raw as? String, !html.isEmpty {
            item.previewHTML = html
        }
        if let raw = object["preview_base_url"] ?? object["previewBaseURL"],
           let value = raw as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            item.previewBaseURL = url
        }
        if let rawChildren = object["children"] as? [Any] {
            item.children = jsonArrayItems(rawChildren)
        }
        if let raw = object["valid"] {
            if let b = raw as? Bool {
                item.valid = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.valid = !(s == "false" || s == "0" || s == "no")
            }
        }
        if let raw = object["header_style"] ?? object["headerStyle"] ?? object["minimal_header"] ?? object["minimalHeader"] {
            if let b = raw as? Bool {
                item.minimalHeader = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.minimalHeader = (s == "minimal" || s == "compact" || s == "plain")
            }
        }
        if let raw = object["children_style"] ?? object["childrenStyle"] ?? object["child_style"] ?? object["childStyle"] ?? object["large_children"] ?? object["largeChildren"] {
            if let b = raw as? Bool {
                item.largeChildren = b
            } else {
                let s = jsonDisplayString(raw).lowercased()
                item.largeChildren = (s == "large" || s == "focus" || s == "definition" || s == "prominent")
            }
        }
        if let raw = object["font"] ?? object["font_family"] ?? object["fontFamily"] ?? object["title_font"] ?? object["titleFont"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleFontName = value }
        }
        if let raw = object["weight"] ?? object["font_weight"] ?? object["fontWeight"] ?? object["title_weight"] ?? object["titleWeight"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleWeight = value }
        }
        if let raw = object["italic"] ?? object["title_italic"] ?? object["titleItalic"] {
            if let b = raw as? Bool { item.titleItalic = b }
            else { let s = jsonDisplayString(raw).lowercased(); item.titleItalic = (s == "true" || s == "1" || s == "yes") }
        }
        if let raw = object["title_icon"] ?? object["titleIcon"] ?? object["heading_icon"] ?? object["headingIcon"] {
            let value = jsonDisplayString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { item.titleIcon = value }
        }
        return item
    }

    private func jsonTextItem(_ text: String, titleOverride: String?, subtitle: String, detail: String,
                              argOverride: String? = nil) -> ResultItem {
        let title = titleOverride ?? snippet(text, limit: 160)
        let arg = argOverride ?? text
        let sub = subtitle.isEmpty ? name : subtitle
        return ResultItem(
            title: title,
            subtitle: sub,
            arg: arg,
            previewHTML: HTMLTemplate.simple(title: oneLine(title), subtitle: sub, body: detail),
            icon: iconSymbol,
            iconPath: iconPath,
            tint: tint,
            speakText: arg,
            audio: AudioRequest(text: arg, language: containsHan(arg) ? "zh" : "en")
        )
    }

    private func jsonDisplayString(_ value: Any) -> String {
        switch value {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        case let array as [Any]:
            return array.map { jsonDisplayString($0) }.joined(separator: "、")
        case let dict as [String: Any]:
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]),
               let text = String(data: data, encoding: .utf8) { return text }
            return String(describing: dict)
        default:
            return String(describing: value)
        }
    }

    private func prettyJSON(_ value: Any) -> String {
        if (value is [String: Any] || value is [Any]),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let text = String(data: data, encoding: .utf8) { return text }
        return jsonDisplayString(value)
    }
}
