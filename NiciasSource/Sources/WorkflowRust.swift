import Foundation

/// A manifest opts a package into source distribution. Never interpret package
/// data as a command, compiler option, working directory or executable path.
struct WorkflowRust: Sendable {
    static let manifest = "scripts/rust-build.json"
    let targets: [String: [String]]

    static func read(in package: URL) throws -> Self? {
        let fm = FileManager.default
        let file = package.appendingPathComponent(manifest)
        guard fm.fileExists(atPath: file.path) else { return nil }
        for path in ["scripts", "bin"] {
            let url = package.appendingPathComponent(path)
            guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw AppError("源码包必须使用真实目录：\(path)")
            }
        }
        let attrs = try fm.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int, size <= 16_384,
              let plan = try? JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: file)),
              !plan.isEmpty, plan.values.reduce(0, { $0 + $1.count }) <= 32 else {
            throw AppError("scripts/rust-build.json 无效。请声明 1 至 32 个输出文件。")
        }
        func valid(_ name: String) -> Bool {
            name.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_-]{0,99}\z"#, options: .regularExpression) != nil
        }
        var seen = Set<String>()
        for (source, outputs) in plan {
            guard source.hasSuffix(".rs"), valid(String(source.dropLast(3))), !outputs.isEmpty else {
                throw AppError("Rust 清单仅支持 scripts 下的 .rs 文件和非空输出列表")
            }
            let src = package.appendingPathComponent("scripts/\(source)")
            guard (try? fm.attributesOfItem(atPath: src.path)[.type] as? FileAttributeType) == .typeRegular else {
                throw AppError("缺少源码或不是普通文件：scripts/\(source)")
            }
            for output in outputs {
                guard valid(output), seen.insert(output.lowercased()).inserted else {
                    throw AppError("Rust 输出名无效或重复：\(output)")
                }
            }
        }
        return Self(targets: plan)
    }

    static var compiler: URL? {
        let fm = FileManager.default
        let paths = ["/opt/homebrew/bin/rustc", "/usr/local/bin/rustc",
                     fm.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/rustc").path]
        return paths.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// The entire bin directory is generated for Rust source packages.
    func build(in package: URL) async throws {
        let fm = FileManager.default
        let bin = package.appendingPathComponent("bin", isDirectory: true)
        guard try fm.contentsOfDirectory(atPath: bin.path).allSatisfy({ $0 == ".DS_Store" }) else {
            throw AppError("源码包的 bin 必须为空，请从工作台重新导出源码包。")
        }
        guard let compiler = Self.compiler else {
            throw AppError("未找到 rustc。请安装 Rust 和 Xcode 命令行工具后重新导入。")
        }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "HOME": fm.homeDirectoryForCurrentUser.path,
                           "TMPDIR": fm.temporaryDirectory.path]
        for source in targets.keys.sorted() {
            try Task.checkCancellation()
            guard let names = targets[source], let first = names.first else { continue }
            let output = bin.appendingPathComponent(first)
            let result = try await WorkflowProcess.capture(executable: compiler,
                arguments: ["--edition", "2021", "-O", "--crate-type", "bin",
                            "--crate-name", "nicias_tool", package.appendingPathComponent("scripts/\(source)").path,
                            "-o", output.path],
                environment: environment, currentDirectory: fm.temporaryDirectory, timeout: 120)
            guard result.exitCode == 0, fm.isExecutableFile(atPath: output.path) else {
                throw AppError("编译 \(source) 失败：\(snippet(result.stderr, limit: 400))")
            }
            for name in names.dropFirst() {
                try fm.copyItem(at: output, to: bin.appendingPathComponent(name))
            }
        }
    }
}
