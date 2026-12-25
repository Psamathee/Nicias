import Foundation

extension SelfTest {
    static func testWorkflowComponents() async {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory.appendingPathComponent("nicias-components-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: bundle) }
        do {
            try fm.createDirectory(at: bundle, withIntermediateDirectories: false)
            try await testBranchInputs(in: bundle)
            try await testResultParsing()
            try await testScriptInputs(in: bundle)
            try await testInstalledScripts(in: bundle)
            try await testRustImport(in: bundle)
            try await testLongChain(in: bundle)
        } catch {
            check(false, "工作流组件测试", error.localizedDescription)
        }
    }

    private static func testBranchInputs(in bundle: URL) async throws {
        let icon = bundle.appendingPathComponent("icon.png")
        try makeTestIcon()?.write(to: icon)
        let trigger = WorkflowNode.defaultInput(x: 0, y: 0)
        var bridge = WorkflowNode.processor(.shell, value: "exit 1", x: 100, y: 0)
        bridge.enabled = false
        let script = #"printf '%s|%s|%s' "$A" "$NICIAS_SELECTION" "$NICIAS_CLIPBOARD""#
        let left = WorkflowNode.processor(.shell, value: script, x: 200, y: 0)
        let right = WorkflowNode.processor(.shell, value: script, x: 200, y: 100)
        let shared = WorkflowNode.output(x: 300, y: 0)
        let last = WorkflowNode.output(x: 300, y: 100)
        func link(_ a: WorkflowNode, _ b: WorkflowNode, _ source: EdgeInputSource = .upstream) -> WorkflowEdge {
            WorkflowEdge(fromNodeID: a.id, toNodeID: b.id, inputSource: source.rawValue)
        }
        let flow = Workflow(name: "branches", nodes: [trigger, bridge, left, right, shared, last], edges: [
            link(trigger, bridge, .selection), link(trigger, right), link(bridge, left, .clipboard),
            link(left, shared), link(right, shared, .selection), link(right, last)
        ])
        var reads = 0
        var selections = 0
        let providers = TriggerInputProviders(clipboard: {
            reads += 1
            return reads == 1 ? "first" : "second"
        }, selection: {
            selections += 1
            return selections == 1 ? "  selected  " : nil
        }, isLive: false)
        let result = try await WorkflowEngine.run(workflow: flow, triggerNodeID: trigger.id, initialText: "seed",
                                                  config: AppConfig(), bundleURL: bundle, providers: providers)
        check(result.items.compactMap(\.arg) == ["first|  selected  |first", "seed||second"],
              "分支按连线顺序执行，剪贴板与选区快照各自独立")
        check(reads == 2 && selections == 1, "汇合卡片只执行一次，跳过的连线不读取输入")
        check(result.items.count == 2 && result.items.allSatisfy { $0.iconPath == icon.path },
              "面板图标来自本次运行的工作流包")
    }

    private static func testResultParsing() async throws {
        let parser = WorkflowResultParser(name: "test", iconSymbol: "star", tint: .systemBlue, iconPath: nil)
        let raw = "  [broken JSON\n"
        let fallback = try await parser.parse(raw)
        check(fallback.first?.arg == raw && fallback.first?.title == raw, "无效 JSON 按原文显示并保留空白")
        let empty = try await parser.parse(" \n")
        let noRows = try await parser.parse("[]")
        check(empty.first?.valid == false && noRows.first?.valid == false && empty.first?.title != noRows.first?.title,
              "空文本与空 JSON 分别提示")
        let nested = try await parser.parse(#"{"data":{"results":[{"title":"组","children":[{"title":"项","arg":"值"}]}]}}"#)
        check(nested.first?.title == "组" && nested.first?.children.first?.arg == "值", "嵌套 JSON 结果保留子项")
        let template = WorkflowTemplate(input: "a/b c", query: "{input}", selection: "选中", clipboard: "📋",
                                        workflow: "flow", bundle: "/tmp")
        let value = template.render("{clipboard}{selection} {input|url} {input|urlquery} {query} {unknown}")
        check(value == "📋选中 a/b%20c a%2Fb%20c {input} {unknown}", "模板区分路径和查询编码，保留未知变量且只替换一轮")
    }

    private static func testScriptInputs(in bundle: URL) async throws {
        let runner = WorkflowScriptRunner(bundleURL: bundle, name: "test",
                                          env: [WorkflowEnvVar(key: "NICIAS_QUERY", value: "wrong")], query: "query")
        let payload = WorkflowPayload(text: "value", vars: ["A": "wrong", "NICIAS_INPUT": "wrong"])
        let script = #"printf '%s' "$NICIAS_INPUT_FILE" > path; printf '%s|%s|%s' "$NICIAS_QUERY" "$A" "$NICIAS_INPUT""#
        let node = WorkflowNode.processor(.shell, value: script, x: 0, y: 0)
        let output = try await runner.run(node: node, payload: payload, clipboard: "")
        check(output == "query|value|value", "脚本保留变量优先于工作流变量与连线参数")
        let marker = bundle.appendingPathComponent("path")
        func removed() throws -> Bool {
            let path = try String(contentsOf: marker, encoding: .utf8)
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
            return folder.lastPathComponent.hasPrefix("nicias-input-") && !FileManager.default.fileExists(atPath: folder.path)
        }
        check(try removed(), "脚本成功时清理输入临时目录")
        try FileManager.default.removeItem(at: marker)
        let failed = WorkflowNode.processor(.shell, value: script + "; exit 7", x: 0, y: 0)
        do {
            _ = try await runner.run(node: failed, payload: payload, clipboard: "")
            check(false, "非零退出码应返回错误")
        } catch {
            check(try removed(), "脚本失败时清理输入临时目录")
        }
    }

    private static func testInstalledScripts(in temp: URL) async throws {
        let fm = FileManager.default
        let store = WorkflowStore(directory: temp.appendingPathComponent("Workflow Library"))
        let tool = WorkflowNode.processor(.shell, value: "./bin/probe", x: 0, y: 0)
        let script = WorkflowNode.processor(.scriptFile, file: "scripts/from package.sh", x: 0, y: 1)
        let original = Workflow(name: "导入并直接执行", nodes: [tool, script])
        try store.saveChanges([original])
        let source = store.packageURL(for: original.id)
        let executable = source.appendingPathComponent("bin/probe")
        let probe = "#!/bin/sh\nprintf '%s\\n' \"$0\" \"$PWD\" \"$NICIAS_BUNDLE\"\n"
        try probe.write(to: executable, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try probe.write(to: source.appendingPathComponent(script.file), atomically: true, encoding: .utf8)
        try "original".write(to: source.appendingPathComponent("extra.txt"), atomically: true, encoding: .utf8)
        let archive = temp.appendingPathComponent("probe.nicias")
        try store.exportWorkflow(original, to: archive)
        let installed = try await store.prepareImport(from: archive)
        try store.saveChanges([installed])
        let root = store.packageURL(for: installed.id)
        let originalBytes = try Data(contentsOf: executable)
        check(try Data(contentsOf: root.appendingPathComponent("bin/probe")) == originalBytes &&
              fm.isExecutableFile(atPath: root.appendingPathComponent("bin/probe").path),
              "导入保留 bin 程序原始字节及执行权限")
        check(try String(contentsOf: root.appendingPathComponent("extra.txt"), encoding: .utf8) == "original",
              "整体移入归档目录，保留脚本依赖的包根文件")
        try fm.removeItem(at: archive)
        let runner = WorkflowScriptRunner(bundleURL: root, name: installed.name, env: [], query: "")
        func paths(_ node: WorkflowNode) async throws -> [String] {
            let output = try await runner.run(node: node, payload: WorkflowPayload(), clipboard: "")
            return output.split(separator: "\n").map {
                URL(fileURLWithPath: String($0), relativeTo: root).standardizedFileURL.resolvingSymlinksInPath().path
            }
        }
        let cwd = root.resolvingSymlinksInPath().path
        let binaryPaths = try await paths(tool)
        let scriptPaths = try await paths(script)
        check(binaryPaths == [cwd + "/bin/probe", cwd, cwd], "Shell 直接在已安装的包内运行 bin 程序")
        check(scriptPaths == [cwd + "/" + script.file, cwd, cwd], "脚本文件的路径和工作目录均指向已安装的包")
        try "printf changed".write(to: root.appendingPathComponent(script.file), atomically: true, encoding: .utf8)
        let changed = try await runner.run(node: script, payload: WorkflowPayload(), clipboard: "")
        check(changed == "changed", "在包内修改脚本后下次立即执行新内容")
        try Data("invalid archive".utf8).write(to: archive)
        do {
            _ = try await store.prepareImport(from: archive)
            check(false, "拒绝损坏的归档")
        } catch {
            let entries = try fm.contentsOfDirectory(atPath: store.directory.path)
            check(!entries.contains { $0.hasPrefix(".import-") } && entries.count == 2,
                  "导入成功和失败都不遗留暂存目录")
        }
    }

    private static func testRustImport(in temp: URL) async throws {
        let fm = FileManager.default
        let store = WorkflowStore(directory: temp.appendingPathComponent("rust-store"))
        let original = Workflow(name: "Rust test")
        try store.saveChanges([original])
        let base = store.packageURL(for: original.id)
        let manifest = base.appendingPathComponent(WorkflowRust.manifest)
        let source = base.appendingPathComponent("scripts/input.rs")
        let archive = temp.appendingPathComponent("Rust Test.nicias")
        let stale = base.appendingPathComponent("bin/first")
        try Data("stale".utf8).write(to: stale)
        try Data("fn main() { panic!() }".utf8).write(to: source)
        for invalid in [#"{"../input.rs":["first"]}"#, #"{"input.rs":["../first"]}"#,
                        #"{"input.rs":["first","FIRST"]}"#, #"{"missing.rs":["first"]}"#] {
            try Data(invalid.utf8).write(to: manifest)
            do {
                _ = try WorkflowRust.read(in: base)
                check(false, "拒绝无效编译清单", invalid)
            } catch { check(true, "拦截无效的 Rust 输入或输出") }
        }
        try Data(#"{"input.rs":["first","second"]}"#.utf8).write(to: manifest)
        try store.exportWorkflow(original, to: archive)
        let extracted = try store.extractPackage(from: archive)
        check(fm.fileExists(atPath: stale.path) &&
              !fm.fileExists(atPath: extracted.appendingPathComponent("bin").path) &&
              fm.fileExists(atPath: extracted.appendingPathComponent(WorkflowRust.manifest).path),
              "源码分发保留清单，导出不会删除本机程序或夹带 bin")
        do {
            _ = try await store.prepareImport(from: archive)
            check(false, "未批准时不能编译")
        } catch is CancellationError {
            check(true, "未批准源码包时直接取消")
        }
        if WorkflowRust.compiler != nil {
            let model = WorkbenchModel(workflows: [original], store: store)
            await model.install([archive], approveRust: { true })
            guard model.workflows.count == 2, let id = model.selectedID, id != original.id else {
                throw AppError("编译测试失败：\(model.status)")
            }
            let installed = store.packageURL(for: id)
            let first = installed.appendingPathComponent("bin/first")
            let second = installed.appendingPathComponent("bin/second")
            let equal = try Data(contentsOf: first) == Data(contentsOf: second)
            check(equal && fm.isExecutableFile(atPath: first.path) && fm.isExecutableFile(atPath: second.path),
                  "一份源码可以构建多个包内程序")
            model.deleteSelected { workflow, _ in workflow.id == id }
            check(!fm.fileExists(atPath: installed.path) && fm.fileExists(atPath: archive.path) &&
                  fm.fileExists(atPath: stale.path), "删除仅移除本次安装的目录")
            try Data("broken".utf8).write(to: source)
            try store.exportWorkflow(original, to: archive)
            await model.install([archive], approveRust: { true })
            check(model.workflows.count == 1 && model.status.contains("编译 input.rs 失败"), "编译失败保留现有工作流")
        }
        let left = try fm.contentsOfDirectory(atPath: store.directory.path)
        check(left == [base.lastPathComponent], "拒绝、取消或编译失败均无残留")
    }

    private static func testLongChain(in bundle: URL) async throws {
        let trigger = WorkflowNode.defaultInput(x: 0, y: 0)
        var nodes = [trigger]
        for _ in 0..<2000 {
            var bypass = WorkflowNode.processor(.shell, x: 0, y: 0)
            bypass.enabled = false
            nodes.append(bypass)
        }
        nodes.append(.output(x: 0, y: 0))
        let edges = zip(nodes, nodes.dropFirst()).map { WorkflowEdge(fromNodeID: $0.id, toNodeID: $1.id) }
        let flow = Workflow(name: "chain", nodes: nodes, edges: edges)
        let result = try await WorkflowEngine.run(workflow: flow, triggerNodeID: trigger.id, initialText: "pass",
                                                  config: AppConfig(), bundleURL: bundle)
        check(result.items.first?.arg == "pass" && result.finalText == "pass", "连续穿过 2000 张停用卡片，输入保持不变")
    }
}
