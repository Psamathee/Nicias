import Foundation

struct BuiltInSettings: Codable, Equatable {
    var musicEnabled = true
    var musicHotkey: KeyCombo? = .musicLibrary
    var calculatorEnabled = true
    var fileSearchEnabled = true
    var results = SearchRow.defaults

    var activeMusicHotkey: KeyCombo? { musicEnabled ? musicHotkey : nil }

    func validate() throws {
        for (index, row) in results.enumerated() where row.enabled {
            if let error = row.validationMessage {
                throw AppError("默认结果第 \(index + 1) 行，\(error)")
            }
        }
    }

    mutating func move(_ id: UUID, by offset: Int) {
        guard let source = results.firstIndex(where: { $0.id == id }),
              results.indices.contains(source + offset) else { return }
        let row = results.remove(at: source)
        results.insert(row, at: source + offset)
    }
}

struct SearchRow: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case web, files }

    let id: UUID
    let kind: Kind
    var name: String
    var template: String
    var enabled: Bool

    init(id: UUID = UUID(), kind: Kind = .web, name: String = "", template: String = "", enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.name = name
        self.template = template
        self.enabled = enabled
    }

    static let defaults = [
        SearchPreset.bing.row(), SearchPreset.google.row(), SearchRow(kind: .files, name: "本地文件")
    ]

    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pattern: String { template.trimmingCharacters(in: .whitespacesAndNewlines) }

    var validationMessage: String? {
        guard kind == .web else { return nil }
        if displayName.isEmpty { return "请填写搜索名称" }
        if !pattern.contains("{query}") { return "请在网址中用 {query} 标记搜索词" }
        if url(for: "测试") == nil { return "请填写有效的 HTTP 或 HTTPS 搜索网址，搜索词应放在域名之后" }
        return nil
    }

    // Encode just the search text, preserving fixed parameters, path separators and fragments.
    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    func url(for query: String) -> URL? {
        let pattern = pattern
        guard kind == .web, let token = pattern.range(of: "{query}"),
              let schemeEnd = pattern.range(of: "://"),
              let boundary = pattern[schemeEnd.upperBound...].firstIndex(where: { "/?#".contains($0) }),
              boundary < token.lowerBound,
              let escaped = query.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
        let raw = pattern.replacingOccurrences(of: "{query}", with: escaped)
        guard !raw.contains("{"), !raw.contains("}"), !raw.contains("\\"),
              !raw.contains(where: \.isWhitespace),
              let parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }
}

enum SearchPreset: String, CaseIterable, Identifiable {
    case baidu = "百度"
    case bing = "Bing"
    case google = "Google"
    case duckDuckGo = "DuckDuckGo"
    var id: String { rawValue }

    var template: String {
        switch self {
        case .baidu: return "https://www.baidu.com/s?wd={query}"
        case .bing: return "https://www.bing.com/search?q={query}"
        case .google: return "https://www.google.com/search?q={query}"
        case .duckDuckGo: return "https://duckduckgo.com/?q={query}"
        }
    }

    func row(id: UUID = UUID(), enabled: Bool = true) -> SearchRow {
        SearchRow(id: id, name: rawValue, template: template, enabled: enabled)
    }
}
