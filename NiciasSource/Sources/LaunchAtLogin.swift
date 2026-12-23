import Foundation

/// Small login-item helper backed by a user LaunchAgent in ~/Library/LaunchAgents.
/// Works regardless of where Nicias.app lives (unlike SMAppService.mainApp, which can
/// reject apps outside /Applications or with an ad-hoc signature).
enum LaunchAtLogin {
    static let label = "local.nicias.Nicias.login"
    static let bundleIdentifier = "local.nicias.Nicias"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static var currentExecutablePath: String {
        if let url = Bundle.main.executableURL {
            return url.path
        }
        return CommandLine.arguments.first ?? "/Applications/Nicias.app/Contents/MacOS/Nicias"
    }

    static func makePlist(executablePath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [bundleIdentifier]
        ]
    }

    static func writePlist(to url: URL, executablePath: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: makePlist(executablePath: executablePath),
                                                      format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try writePlist(to: plistURL, executablePath: currentExecutablePath)
        } else if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    /// If the login item is enabled and the app was moved, keep the agent pointed at the
    /// current executable path.
    static func syncIfEnabled() {
        guard isEnabled else { return }
        try? writePlist(to: plistURL, executablePath: currentExecutablePath)
    }
}
