import Foundation

/// Immutable workflow settings shared by script cards. Each run owns its input directory.
struct WorkflowScriptRunner: Sendable {
    let bundleURL: URL
    let name: String
    let env: [WorkflowEnvVar]
    let query: String

    @concurrent
    func run(node: WorkflowNode, payload: WorkflowPayload, clipboard: String) async throws -> String {
        try Task.checkCancellation()
        let command = try command(for: node)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-input-\(UUID())", isDirectory: true)
        var file: URL?
        defer { if file != nil { try? FileManager.default.removeItem(at: dir) } }
        if payload.imageData != nil || !payload.text.isEmpty {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            let target = dir.appendingPathComponent(payload.imageData == nil ? "input.txt" : "input.png")
            file = target
            let data = payload.imageData ?? Data(payload.text.utf8)
            try data.write(to: target, options: .atomic)
        }
        let environment = environment(for: payload, inputFile: file?.path ?? "", clipboard: clipboard)
        try Task.checkCancellation()
        return try await WorkflowProcess.run(executable: command.executable, arguments: command.arguments,
                                             environment: environment, currentDirectory: bundleURL, timeout: 120)
    }

    private func command(for node: WorkflowNode) throws -> (executable: URL, arguments: [String]) {
        let path = node.file.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty {
            guard node.kind != .scriptFile else {
                throw AppError("请填写 workflow 包内的脚本或可执行文件路径（例如 scripts/foo.sh 或 bin/tool）")
            }
            guard !node.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppError("脚本卡片为空：请填写内联脚本")
            }
            return (URL(fileURLWithPath: "/bin/zsh"), ["-lc", node.value])
        }
        let url = try resolveBundleRelativePath(path, in: bundleURL)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AppError("包内脚本/程序不存在：\(path)")
        }
        if FileManager.default.isExecutableFile(atPath: url.path) { return (url, []) }
        let interpreter = switch url.pathExtension.lowercased() {
        case "py": "/usr/bin/python3"
        case "rb": "/usr/bin/ruby"
        default: "/bin/zsh"
        }
        return (URL(fileURLWithPath: interpreter), [url.path])
    }

    private func environment(for payload: WorkflowPayload, inputFile: String, clipboard: String) -> [String: String] {
        let inputType = payload.imageData != nil ? "image" : (payload.text.isEmpty ? "empty" : "text")
        var env = ProcessInfo.processInfo.environment

        // 1) Workflow-wide fixed environment variables.
        for variable in self.env {
            let key = variable.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { env[key] = variable.value }
        }
        // 2) Edge key-value parameters (override workflow env along this path).
        for (key, value) in payload.vars {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty { env[trimmedKey] = value }
        }

        // 3) Reserved NICIAS_* variables always win over user variables.
        let paramsJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: payload.vars, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            paramsJSON = json
        } else {
            paramsJSON = "{}"
        }
        env["NICIAS_INPUT"] = payload.text
        env["NICIAS_INPUT_FILE"] = inputFile
        env["NICIAS_INPUT_TYPE"] = inputType
        env["NICIAS_QUERY"] = query
        env["NICIAS_SELECTION"] = payload.selection
        env["NICIAS_CLIPBOARD"] = clipboard
        env["NICIAS_WORKFLOW"] = name
        env["NICIAS_BUNDLE"] = bundleURL.path
        env["NICIAS_PARAMS"] = paramsJSON
        // Short command-line shorthands:
        //   $A = incoming content (text, or temp PNG path when the payload is an image)
        //   $K = JSON dict of edge key-value parameters accumulated on this path ("{}" if none)
        env["A"] = payload.imageData != nil ? inputFile : payload.text
        env["K"] = paramsJSON
        return env
    }
}
