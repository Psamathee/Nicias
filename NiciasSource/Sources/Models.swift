import AppKit
import Carbon

// MARK: - Errors

enum PermissionKind {
    case accessibility
    case screenRecording
    case musicAutomation
}

struct AppError: LocalizedError {
    let message: String
    let opensSettings: Bool
    let permission: PermissionKind?

    init(_ message: String, opensSettings: Bool = false, permission: PermissionKind? = nil) {
        self.message = message
        self.opensSettings = opensSettings
        self.permission = permission
    }

    var errorDescription: String? { message }
}

// MARK: - Hotkeys

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String

    var display: String {
        var out = ""
        if modifiers & UInt32(controlKey) != 0 { out += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { out += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { out += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { out += "⌘" }
        return out + label
    }

    static let mainPalette = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "Space")
    static let musicLibrary = KeyCombo(keyCode: UInt32(kVK_Return), modifiers: UInt32(controlKey | cmdKey), label: "↩")
}

// MARK: - Configuration

struct AppConfig: Codable, Equatable {
    var mainHotkey: KeyCombo? = .mainPalette
    var autoPaste: Bool = false
    var builtIns = BuiltInSettings()
}

// Older versions omitted a cleared main shortcut and had no built-in settings.
extension AppConfig {
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        mainHotkey = try data.decodeIfPresent(KeyCombo.self, forKey: .mainHotkey)
        autoPaste = try data.decodeIfPresent(Bool.self, forKey: .autoPaste) ?? false
        builtIns = try data.decodeIfPresent(BuiltInSettings.self, forKey: .builtIns) ?? BuiltInSettings()
    }
}

/// Resolving an SF Symbol can start an AppKit session. Command-line tests supply
/// an in-memory catalog scoped to their task so they can run without a window server.
enum SystemSymbols {
    @TaskLocal static var image: @MainActor @Sendable (String) -> NSImage? = {
        NSImage(systemSymbolName: $0, accessibilityDescription: nil)
    }
}

// MARK: - Palette results

enum PaletteCommand: Equatable {
    case openSettings
    case openWorkbench
    case runWorkflow(workflowID: UUID, triggerID: UUID, typedArgument: String)
    case runQuickWorkflow(workflowID: UUID, triggerID: UUID)
    case openURL(URL)
    case revealFile(URL)
    case expandFileSearch(String)
    /// Plays one album queue starting at `startIndex`; Music's next/previous follow the
    /// album track order.
    case playMusic(queue: [URL], startIndex: Int, album: String)
}

enum DefaultAction: Equatable {
    case copy
    case speak
    case none
}

struct AudioRequest: Equatable {
    let text: String
    let language: String // "en" or "zh"
}

struct ResultItem: Sendable {
    var id: String = UUID().uuidString
    var title: String
    var subtitle: String = ""
    var arg: String? = nil
    var previewHTML: String? = nil
    var previewBaseURL: URL? = nil
    var icon: String = "doc.text"
    var iconPath: String? = nil
    var tint: NSColor = .systemBlue
    var defaultAction: DefaultAction = .copy
    var command: PaletteCommand? = nil
    var valid: Bool = true
    var speakText: String? = nil
    var audio: AudioRequest? = nil
    var quicklookURL: URL? = nil
    /// When set, the palette uses the macOS Finder icon for this local file/folder.
    var fileURL: URL? = nil
    /// Secondary bottom-right subtitle (subtitle1 is `subtitle`).
    var subtitle2: String = ""
    /// Optional rich title controls (inline markup also supported in `title`).
    var titleFontName: String? = nil
    var titleWeight: String? = nil
    var titleItalic: Bool = false
    var titleIcon: String? = nil
    /// Inline expanded child items (e.g. file search results / dictionary word entries).
    var children: [ResultItem] = []
    /// Optional grouped row tint (dictionary group colors); when set the row paints a
    /// subtle tinted rounded background even while unselected.
    var rowTint: NSColor? = nil
    /// Group presentation flags: minimal header (tiny muted title only, no icon/subtitles)
    /// and large child rows (bigger fonts/taller rows, no child icons).
    var minimalHeader: Bool = false
    var largeChildren: Bool = false
    /// When true, grouped children start hidden and are revealed by Shift / Enter.
    var childrenInitiallyCollapsed: Bool = false
    /// Music album groups / similar rows: parent header gets a subtle surface close to the
    /// panel background, while child rows draw their own slightly lifted surface.
    var separatedChildrenStyle: Bool = false

    static func error(_ title: String, _ message: String, opensSettings: Bool = false) -> ResultItem {
        ResultItem(
            title: title,
            subtitle: message,
            icon: "exclamationmark.triangle.fill",
            tint: .systemOrange,
            defaultAction: .none,
            command: opensSettings ? .openSettings : nil,
            valid: false
        )
    }

    static func loading(_ title: String = "正在处理…", subtitle: String = "") -> ResultItem {
        ResultItem(
            title: title,
            subtitle: subtitle,
            icon: "hourglass",
            tint: .systemGray,
            defaultAction: .none,
            valid: false
        )
    }
}

// MARK: - Small text helpers

func oneLine(_ s: String) -> String {
    s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func snippet(_ s: String, limit: Int = 90) -> String {
    let line = oneLine(s)
    if line.count <= limit { return line }
    return String(line.prefix(limit)) + "…"
}

func containsHan(_ s: String) -> Bool {
    s.range(of: "\\p{Han}", options: .regularExpression) != nil
}
