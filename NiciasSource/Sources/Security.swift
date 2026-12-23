import Foundation

// MARK: - Config persistence

enum ConfigStore {
    private static let configKey = "NiciasConfigV2"

    /// Debug/testing escape hatch: keeps configuration in memory so development builds do
    /// not touch the user's saved preferences.
    static var memoryOnly: Bool {
        ProcessInfo.processInfo.environment["NICIAS_MEMORY_CONFIG"] == "1"
    }

    static func save(_ config: AppConfig) throws {
        if memoryOnly { return }
        let data = try JSONEncoder().encode(config)
        UserDefaults.standard.set(data, forKey: configKey)
    }

    static func load() -> AppConfig {
        if memoryOnly { return AppConfig() }
        guard let data = UserDefaults.standard.data(forKey: configKey),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return config
    }

    static func defaultWorkflowDirectory() -> URL {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            return bundle.deletingLastPathComponent()
        }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
