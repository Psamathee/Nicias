import Foundation

struct WorkflowTemplate {
    let input: String
    let query: String
    let selection: String
    let clipboard: String
    let workflow: String
    let bundle: String

    private static let placeholder = try! NSRegularExpression(pattern: "\\{([a-zA-Z_]+)(?:\\|(url|urlquery))?\\}")

    private func strictEncode(_ s: String, allowSlash: Bool) -> String {
        var allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        if allowSlash { allowed.insert(charactersIn: "/") }
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func render(_ template: String) -> String {
        let ns = template as NSString
        let matches = Self.placeholder.matches(in: template, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return template }
        var values = [
            "input": input, "query": query, "selection": selection,
            "clipboard": clipboard, "workflow": workflow, "bundle": bundle
        ]
        if template.contains("{date") || template.contains("{time") {
            let now = Date()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            values["date"] = formatter.string(from: now)
            formatter.dateFormat = "HH:mm"
            values["time"] = formatter.string(from: now)
        }
        let result = NSMutableString(string: template)
        for m in matches.reversed() {
            let name = ns.substring(with: m.range(at: 1))
            guard var value = values[name] else { continue }
            if m.range(at: 2).location != NSNotFound {
                let filter = ns.substring(with: m.range(at: 2))
                if filter == "url" { value = strictEncode(value, allowSlash: true) }
                if filter == "urlquery" { value = strictEncode(value, allowSlash: false) }
            }
            result.replaceCharacters(in: m.range, with: value)
        }
        return result as String
    }
}
