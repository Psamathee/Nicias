import AppKit
import ImageIO

@MainActor
enum SelfTest {
    static var failures = 0

    static func check(_ condition: Bool, _ name: String, _ detail: String = "") {
        if condition {
            print("  ✓ \(name)")
        } else {
            failures += 1
            print("  ✗ \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
    }

    private static func info(_ text: String) {
        print("  · \(text)")
    }

    private static func outcome<T>(_ operation: @MainActor () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await operation()) }
        catch { return .failure(error) }
    }

    static func makeTestIcon() -> Data? {
        guard let context = CGContext(data: nil, width: 512, height: 256, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 256))
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private static func checkBundledIcons() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let sizes = [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024]
        for (file, expected) in [("AppIcon.icns", sizes), ("NiciasWorkflow.icns", sizes),
                                 ("NiciasMenuTemplate.png", [18]), ("NiciasMenuTemplate@2x.png", [36])] {
            guard let url = Bundle.main.url(forResource: file, withExtension: nil),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                check(false, "读取图标 \(file)")
                continue
            }
            let widths = (0..<CGImageSourceGetCount(source)).map { index -> Int in
                guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                      image.width == image.height else { return 0 }
                return image.width
            }.sorted()
            check(widths == expected, "\(file) 各尺寸均可解码", "\(widths)")
        }
        check(NSImage(named: "NiciasMenuTemplate") != nil, "菜单栏图标可按资源名加载")
    }

    static func run(online: Bool) async {
        await SystemSymbols.$image.withValue({ name in
            guard ["book.fill", "viewfinder", "sparkles"].contains(name) else { return nil }
            return NSImage(size: NSSize(width: 16, height: 16))
        }) {
            let inputs = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false,
                                               clipboardImage: { nil }, writeClipboard: { _ in })
            await TriggerInputProviders.$live.withValue(inputs) {
                await runSuite(online: online)
            }
        }
    }

    private static func runSuite(online: Bool) async {
        failures = 0
        print("Nicias self-test")
        checkBundledIcons()
        let emptyConfig = AppConfig()
        let bundleStub = FileManager.default.temporaryDirectory

        // 1. Query parser, calculator, text helpers
        print("\n[1] 命令解析与计算器")
        check(QueryEngine.parse("", config: emptyConfig) == .empty, "空查询")
        check(QueryEngine.parse("settings", config: emptyConfig) == .command(.openSettings), "settings 命令")
        check(QueryEngine.parse("workbench", config: emptyConfig) == .command(.openWorkbench), "workbench 命令")
        check(QueryEngine.parse("find report", config: emptyConfig) == .fileSearch("report"), "find 前缀解析为本地文件搜索")
        check(QueryEngine.parse("find", config: emptyConfig) == .fileSearch(""), "find 无参数仍进入文件搜索帮助")
        check(QueryEngine.parse("hello world", config: emptyConfig) == .defaultSearch("hello world"), "任意输入解析为默认搜索")
        check(QueryEngine.parse("yd gospel", config: emptyConfig) == .defaultSearch("yd gospel"), "旧的 yd 关键字已移除，回到默认搜索")
        let onlyEn = Workflow(name: "只有 en", nodes: [WorkflowNode.keyword("en", x: 0, y: 0),
                                                       WorkflowNode.processor(.shell, value: "echo hi", x: 200, y: 0),
                                                       WorkflowNode.output(x: 400, y: 0)])
        check(QueryEngine.parse("en hello", config: emptyConfig, workflows: [onlyEn]) != .defaultSearch("en hello"),
              "workflow 关键字优先于默认搜索")
        check(QueryEngine.parse("find report", config: emptyConfig, workflows: [onlyEn]) == .fileSearch("report"),
              "find 是保留前缀，优先于 workflow 关键字")
        let defaultItems = QueryEngine.defaultSearchItems(for: "hello world", config: emptyConfig)
        check(defaultItems.count == 3 &&
              defaultItems[0].command == .openURL(URL(string: "https://www.bing.com/search?q=hello%20world")!) &&
              defaultItems[1].command == .openURL(URL(string: "https://www.google.com/search?q=hello%20world")!) &&
              defaultItems[2].command == .expandFileSearch("hello world"),
              "默认输入提供 Bing / Google / 本地文件三个待选框")
        check(HTMLTemplate.simple(title: "<a>", subtitle: "x", body: "&").contains("&lt;a&gt;") &&
              HTMLTemplate.simple(title: "a", subtitle: "s", body: "b").contains("&amp;") == false,
              "HTML 预览模板转义")

        check(Calculator.looksLikeMath("1+1") && Calculator.looksLikeMath("sqrt(16)") &&
              Calculator.looksLikeMath("=42") && Calculator.looksLikeMath("1+") &&
              !Calculator.looksLikeMath("hello world") && !Calculator.looksLikeMath("42") &&
              !Calculator.looksLikeMath("h2o") && !Calculator.looksLikeMath("find 1+1"),
              "计算器：表达式（含输入中的不完整算式）触发，普通单词 / 裸数字不抢占搜索")
        check(QueryEngine.parse("1+1", config: emptyConfig) == .calculator(expression: "1+1", result: "2") &&
              QueryEngine.parse("= 2*3", config: emptyConfig) == .calculator(expression: "2*3", result: "6") &&
              QueryEngine.parse("10/4", config: emptyConfig) == .calculator(expression: "10/4", result: "2.5") &&
              QueryEngine.parse("=42", config: emptyConfig) == .calculator(expression: "42", result: "42") &&
              QueryEngine.parse("find 1+1", config: emptyConfig) == .fileSearch("1+1"),
              "计算器：解析直接表达式与 = 强制计算，find 前缀仍优先")
        let calcFallbackTrigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let calcFallbackOut = WorkflowNode.output(x: 200, y: 0)
        let calcFallbackFlow = Workflow(name: "calc-fallback", nodes: [calcFallbackTrigger, calcFallbackOut],
                                        edges: [WorkflowEdge(fromNodeID: calcFallbackTrigger.id, toNodeID: calcFallbackOut.id)])
        check(QueryEngine.parse("gospel", config: emptyConfig, workflows: [calcFallbackFlow]) ==
              .workflowQuery(workflowID: calcFallbackFlow.id, triggerID: calcFallbackTrigger.id, input: "gospel") &&
              QueryEngine.parse("6*7", config: emptyConfig, workflows: [calcFallbackFlow]) ==
              .calculator(expression: "6*7", result: "42") &&
              QueryEngine.parse("1+", config: emptyConfig, workflows: [calcFallbackFlow]) == .defaultSearch("1+"),
              "计算器优先于默认回退 workflow；未完成算式不触发回退流程")
        check(Calculator.result(for: "1 + 2 * 3") == "7" &&
              Calculator.result(for: "(1+2)*3") == "9" &&
              Calculator.result(for: "-2^2") == "-4" &&
              Calculator.result(for: "2^3^2") == "512" &&
              Calculator.result(for: "0.1+0.2") == "0.3" &&
              Calculator.result(for: "1/3") == "0.333333333333" &&
              Calculator.result(for: "sqrt(16)+abs(-3)") == "7" &&
              Calculator.result(for: "sin(pi/2)") == "1" &&
              Calculator.result(for: "10 % 3") == "1" &&
              Calculator.result(for: "50%") == "0.5" &&
              Calculator.result(for: "5!") == "120" &&
              Calculator.result(for: "log(8, 2)") == "3" &&
              Calculator.result(for: "2(3+4)") == "14" &&
              Calculator.result(for: "２×３") == "6" &&
              Calculator.result(for: "1/0") == nil &&
              Calculator.result(for: "sqrt(-1)") == nil &&
              Calculator.result(for: "unknown(2)") == nil,
              "计算器：四则 / 括号 / 幂 / 隐式乘法 / 函数 / 取模 / 阶乘 / 百分比 / 错误输入")
        let calcOutcome = await outcome { try await QueryEngine.execute(QueryEngine.parse("sqrt(16)+2^3", config: emptyConfig), config: emptyConfig) }
        let calcItems = (try? calcOutcome.get()) ?? []
        check(calcItems.count == 4 && calcItems.first?.title == "12" && calcItems.first?.arg == "12" &&
              calcItems.first?.defaultAction == .copy && calcItems.first?.previewHTML != nil,
              "计算器条目：结果置顶并支持回车复制，下方保留默认搜索")

        // 2. File search
        print("\n[2] 本地文件搜索")
        check(FileSearchService.tokenize("  foo   bar ") == ["foo", "bar"] &&
              FileSearchService.tokenize("find “浙江省”").count == 2 &&
              FileSearchService.spotlightExpression(for: "“浙江省”")?.contains("浙江省") == true,
              "文件搜索：关键词分词与中文弯引号清理")
        let fsTemp = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-fs-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: fsTemp.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let fsPaths = ["report.pdf", "my-report-final.txt", "other.txt", "sub/report-old.txt"].map { fsTemp.appendingPathComponent($0).path }
        for path in fsPaths { try? "x".write(toFile: path, atomically: true, encoding: .utf8) }
        let fsHits = FileSearchService.buildHits(paths: fsPaths, tokens: ["report"], limit: 10)
        check(fsHits.count == 3 && fsHits[0].name == "report.pdf", "本地文件搜索：按文件名匹配并优先短/浅结果")
        if let hit = fsHits.first {
            let fileItem = FileSearchService.makeItem(for: hit)
            check(fileItem.command == .revealFile(hit.url) && fileItem.fileURL == hit.url && fileItem.title == "report.pdf",
                  "文件结果携带 Finder 显示动作与系统文件图标")
        }
        try? FileManager.default.removeItem(at: fsTemp)

        // 3. Workflow engine
        print("\n[3] 工作流引擎")
        let cycleA = WorkflowNode.processor(.shell, value: "echo A", x: 0, y: 0)
        let cycleB = WorkflowNode.processor(.shell, value: "echo B", x: 200, y: 0)
        let cycleWF = Workflow(name: "cycle-test", nodes: [cycleA, cycleB], edges: [WorkflowEdge(fromNodeID: cycleA.id, toNodeID: cycleB.id)])
        check(!cycleWF.canConnect(from: cycleB.id, to: cycleA.id) && !cycleWF.canConnect(from: cycleA.id, to: cycleB.id),
              "连线环路检测与重复连线检测")

        let shTrigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let shNode = WorkflowNode.processor(.shell, value: "printf 'shell-%s' \"$NICIAS_INPUT\"", x: 200, y: 0)
        let shOut = WorkflowNode.output(x: 400, y: 0)
        let shFlow = Workflow(name: "shell-test", category: "测试", nodes: [shTrigger, shNode, shOut],
                              edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: shNode.id),
                                      WorkflowEdge(fromNodeID: shNode.id, toNodeID: shOut.id)])
        let shResult = await outcome { try await WorkflowEngine.run(workflow: shFlow, triggerNodeID: shTrigger.id, initialText: "abc", config: emptyConfig, bundleURL: bundleStub) }
        check((try? shResult.get())?.items.first?.arg == "shell-abc", "引擎：内联 Shell 卡片透传输入")

        let bundleTemp = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-bundle-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: bundleTemp.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try? "#!/bin/zsh\nprintf 'file-%s' \"$NICIAS_INPUT\"\n".write(to: bundleTemp.appendingPathComponent("scripts/echo.sh"), atomically: true, encoding: .utf8)
        let fileNode = WorkflowNode.processor(.scriptFile, file: "scripts/echo.sh", x: 200, y: 0)
        let fileFlow = Workflow(name: "file-shell-test", category: "测试", nodes: [shTrigger, fileNode, shOut],
                                edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: fileNode.id),
                                        WorkflowEdge(fromNodeID: fileNode.id, toNodeID: shOut.id)])
        let fileResult = await outcome { try await WorkflowEngine.run(workflow: fileFlow, triggerNodeID: shTrigger.id, initialText: "abc", config: emptyConfig, bundleURL: bundleTemp) }
        check((try? fileResult.get())?.items.first?.arg == "file-abc", "引擎：运行包内 scripts/echo.sh 资源文件")
        try? FileManager.default.removeItem(at: bundleTemp)

        func edgeParamFlow(_ name: String, params: [EdgeParam]) -> (Workflow, UUID) {
            let trg = WorkflowNode.defaultInput(x: 0, y: 0)
            let sh = WorkflowNode.processor(.shell, value: "printf '%s' \"${NICIAS_TEST_SCOPED_KEY:-missing}\"", x: 200, y: 0)
            let out = WorkflowNode.output(x: 400, y: 0)
            var e1 = WorkflowEdge(fromNodeID: trg.id, toNodeID: sh.id)
            e1.params = params
            return (Workflow(name: name, category: "测试", nodes: [trg, sh, out],
                             edges: [e1, WorkflowEdge(fromNodeID: sh.id, toNodeID: out.id)]), trg.id)
        }
        func runArg(_ flow: (Workflow, UUID), input: String = "", providers: TriggerInputProviders = .live, bundle: URL = bundleStub) async -> String {
            let res = await outcome { try await WorkflowEngine.run(workflow: flow.0, triggerNodeID: flow.1, initialText: input, config: emptyConfig, bundleURL: bundle, providers: providers) }
            if case .success(let r) = res { return r.items.first?.arg ?? "" }
            return "ERR"
        }
        let valA = await runArg(edgeParamFlow("edge-A", params: [EdgeParam(key: "NICIAS_TEST_SCOPED_KEY", value: "flowA")]))
        let valB = await runArg(edgeParamFlow("edge-B", params: [EdgeParam(key: "NICIAS_TEST_SCOPED_KEY", value: "flowB")]))
        let valC = await runArg(edgeParamFlow("edge-C", params: []))
        check(valA == "flowA" && valB == "flowB" && valC == "missing", "连线键值对参数注入脚本环境变量并按路径隔离")

        func workflowEnvFlow(_ name: String, env: [WorkflowEnvVar], edgeParams: [EdgeParam]) -> (Workflow, UUID) {
            let trg = WorkflowNode.defaultInput(x: 0, y: 0)
            let sh = WorkflowNode.processor(.shell, value: #"printf '%s/%s' "${WORKFLOW_KEY:-missing}" "${EDGE_KEY:-none}""#, x: 200, y: 0)
            let out = WorkflowNode.output(x: 400, y: 0)
            var e1 = WorkflowEdge(fromNodeID: trg.id, toNodeID: sh.id)
            e1.params = edgeParams
            return (Workflow(name: name, category: "测试", nodes: [trg, sh, out],
                             edges: [e1, WorkflowEdge(fromNodeID: sh.id, toNodeID: out.id)], env: env), trg.id)
        }
        let envValA = await runArg(workflowEnvFlow("wf-env-A", env: [WorkflowEnvVar(key: "WORKFLOW_KEY", value: "flowA")], edgeParams: [EdgeParam(key: "EDGE_KEY", value: "lineA")]))
        let envValB = await runArg(workflowEnvFlow("wf-env-B", env: [WorkflowEnvVar(key: "WORKFLOW_KEY", value: "flowB")], edgeParams: []))
        let envValOverride = await runArg(workflowEnvFlow("wf-env-override", env: [WorkflowEnvVar(key: "EDGE_KEY", value: "from-flow")], edgeParams: [EdgeParam(key: "EDGE_KEY", value: "from-edge")]))
        check(envValA == "flowA/lineA" && envValB == "flowB/none" && envValOverride == "missing/from-edge",
              "workflow 固定环境变量隔离注入，连线参数覆盖同名变量")

        let mockProviders = TriggerInputProviders(clipboard: { "  from clipboard  " }, selection: { "  selected text  " }, isLive: false)
        func edgeSourceValue(_ source: EdgeInputSource, fixed: String = "", params: [EdgeParam] = []) async -> String {
            let trg = WorkflowNode.defaultInput(x: 0, y: 0)
            let sh = WorkflowNode.processor(.shell, value: #"printf 'got:%s|%s' "${NICIAS_INPUT:-}" "${API_KEY:-none}""#, x: 200, y: 0)
            let out = WorkflowNode.output(x: 400, y: 0)
            var e1 = WorkflowEdge(fromNodeID: trg.id, toNodeID: sh.id)
            e1.inputSource = source.rawValue
            e1.fixedText = fixed
            e1.params = params
            let wf = Workflow(name: "edge-source-\(source.rawValue)", category: "测试", nodes: [trg, sh, out],
                              edges: [e1, WorkflowEdge(fromNodeID: sh.id, toNodeID: out.id)])
            return await runArg((wf, trg.id), input: "upstream-text", providers: mockProviders)
        }
        let fromUpstream = await edgeSourceValue(.upstream)
        let fromClipboard = await edgeSourceValue(.clipboard)
        let fromSelection = await edgeSourceValue(.selection)
        let fromFixedText = await edgeSourceValue(.fixedText, fixed: "fixed-value", params: [EdgeParam(key: "API_KEY", value: "k1")])
        let fromEmpty = await edgeSourceValue(.empty)
        check(fromUpstream == "got:upstream-text|none" &&
              fromClipboard == "got:from clipboard|none" &&
              fromSelection == "got:  selected text  |none" &&
              fromFixedText == "got:fixed-value|k1" &&
              fromEmpty == "got:|none",
              "连线传入来源：上游 / 剪贴板 / 选中文字 / 固定文本 / 空内容")

        let cmdBundle = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-cmd-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: cmdBundle.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try? "cwd-ok".write(to: cmdBundle.appendingPathComponent("scripts/cwd.txt"), atomically: true, encoding: .utf8)
        let cmdShell = WorkflowNode.processor(.shell, value: #"printf '%s' "$(cat ./scripts/cwd.txt)""#, x: 200, y: 0)
        let cmdFlow = Workflow(name: "cmd-test", category: "测试", nodes: [shTrigger, cmdShell, shOut],
                               edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: cmdShell.id),
                                       WorkflowEdge(fromNodeID: cmdShell.id, toNodeID: shOut.id)])
        let cmdOutcome = await outcome { try await WorkflowEngine.run(workflow: cmdFlow, triggerNodeID: shTrigger.id, initialText: "x", config: emptyConfig, bundleURL: cmdBundle) }
        check((try? cmdOutcome.get())?.items.first?.arg == "cwd-ok", "脚本卡片在 workflow 包根目录执行")
        let argScript = """
        import sys, json
        a = sys.argv[1] if len(sys.argv) > 1 else ""
        k = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
        print(f"{a}|{k.get('API_KEY','')}|{len(sys.argv)-1}|{','.join(sorted(k.keys()))}")
        """
        try? argScript.write(to: cmdBundle.appendingPathComponent("scripts/args.py"), atomically: true, encoding: .utf8)
        func argFlow(edgeParams: [EdgeParam]) -> (Workflow, UUID) {
            let trg = WorkflowNode.defaultInput(x: 0, y: 0)
            let sh = WorkflowNode.processor(.shell, value: "/usr/bin/python3 ./scripts/args.py $A $K", x: 200, y: 0)
            let out = WorkflowNode.output(x: 400, y: 0)
            var e1 = WorkflowEdge(fromNodeID: trg.id, toNodeID: sh.id)
            e1.params = edgeParams
            let wf = Workflow(name: "arg-test", category: "测试", nodes: [trg, sh, out],
                              edges: [e1, WorkflowEdge(fromNodeID: sh.id, toNodeID: out.id)],
                              env: [WorkflowEnvVar(key: "FLOW_FIXED", value: "flow-env")])
            return (wf, trg.id)
        }
        check(await runArg(argFlow(edgeParams: [EdgeParam(key: "API_KEY", value: "sk-x")]), input: "hello world", bundle: cmdBundle) == "hello world|sk-x|2|API_KEY",
              "命令行简写：$A=上游内容，$K=连线键值对 JSON 字典")
        let imgData = Data([0x89, 0x50, 0x4E, 0x47])
        let imgProviderData = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false, clipboardImage: { imgData })
        let imgTrigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let imgShell = WorkflowNode.processor(.shell, value: #"printf '%s:%s' "$NICIAS_INPUT_TYPE" "$(stat -f%z "$NICIAS_INPUT_FILE")""#, x: 200, y: 0)
        let imgOut = WorkflowNode.output(x: 400, y: 0)
        var imgEdge = WorkflowEdge(fromNodeID: imgTrigger.id, toNodeID: imgShell.id)
        imgEdge.inputSource = EdgeInputSource.clipboard.rawValue
        let imgFlow = Workflow(name: "image-edge-test", category: "测试", nodes: [imgTrigger, imgShell, imgOut],
                               edges: [imgEdge, WorkflowEdge(fromNodeID: imgShell.id, toNodeID: imgOut.id)])
        let imgOutcome = await outcome { try await WorkflowEngine.run(workflow: imgFlow, triggerNodeID: imgTrigger.id, initialText: "", config: emptyConfig, bundleURL: cmdBundle, providers: imgProviderData) }
        check((try? imgOutcome.get())?.items.first?.arg == "image:4", "剪贴板图片通过连线传入脚本：临时 input.png + NICIAS_INPUT_FILE")
        try? FileManager.default.removeItem(at: cmdBundle)

        func inputFlow(source: TriggerInputSource, delay: Double = 0) -> (Workflow, UUID) {
            var trg = WorkflowNode(kind: .triggerHotkey, x: 0, y: 0)
            trg.inputSource = source.rawValue
            trg.delay = delay
            let sh = WorkflowNode.processor(.shell, value: #"printf 'in:%s' "$NICIAS_INPUT""#, x: 200, y: 0)
            let out = WorkflowNode.output(x: 400, y: 0)
            let wf = Workflow(name: "input-\(source.rawValue)", category: "测试", nodes: [trg, sh, out],
                              edges: [WorkflowEdge(fromNodeID: trg.id, toNodeID: sh.id),
                                      WorkflowEdge(fromNodeID: sh.id, toNodeID: out.id)])
            return (wf, trg.id)
        }
        let clipboardInput = await runArg(inputFlow(source: .clipboard), providers: mockProviders)
        let selectionInput = await runArg(inputFlow(source: .selection), providers: mockProviders)
        let paletteInput = await runArg(inputFlow(source: .paletteInput, delay: 0.5), input: "typed word")
        check(clipboardInput == "in:from clipboard" &&
              selectionInput == "in:  selected text" &&
              paletteInput == "in:typed word",
              "触发输入来源：剪贴板 / 选中文本 / 面板输入框")
        let rawSelection = "  第一段\r\n\r\n\tsecond   line\n  "
        let multiline = TriggerInputProviders(clipboard: { "" }, selection: { rawSelection }, isLive: false)
        for isEdge in [false, true] {
            var (flow, triggerID) = inputFlow(source: isEdge ? .none : .selection)
            if isEdge { flow.edges[0].inputSource = EdgeInputSource.selection.rawValue }
            flow.nodes[1].value = #"printf '<%s>|<%s>' "$A" "$NICIAS_SELECTION""#
            check(await runArg((flow, triggerID), providers: multiline) == "<\(rawSelection)>|<\(rawSelection)>",
                  "\(isEdge ? "连线" : "触发器")选区保留换行、缩进和首尾空格")
        }
        await testConcurrentRuns()
        await testWorkflowComponents()
        await testProcessCancellation()
        let promptNode = WorkflowNode.prompt(x: 0, y: 0)
        let directHotkeyNode = WorkflowNode.hotkey(nil, x: 0, y: 0)
        check(promptNode.inputSourceKind == .paletteInput && promptNode.producesTriggerContent && !directHotkeyNode.producesTriggerContent,
              "唤出对话框触发器产生面板输入内容；直接全局快捷键默认不产生内容")

        var delayShell = WorkflowNode.processor(.shell, value: #"printf 'delayed:%s' "$NICIAS_INPUT""#, x: 200, y: 0)
        delayShell.delay = 0.08
        let delayOut = WorkflowNode.output(x: 400, y: 0)
        let delayFlow = Workflow(name: "delay-test", category: "测试", nodes: [shTrigger, delayShell, delayOut],
                                 edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: delayShell.id),
                                         WorkflowEdge(fromNodeID: delayShell.id, toNodeID: delayOut.id)])
        let delayStart = Date()
        let delayValue = await runArg((delayFlow, shTrigger.id), input: "x")
        check(delayValue == "delayed:x" && Date().timeIntervalSince(delayStart) >= 0.06, "卡片延迟：执行前等待设定的秒数")

        // Fan-out branching
        let fanA = WorkflowNode.processor(.shell, value: #"printf 'A%s' "$NICIAS_INPUT""#, x: 200, y: 0)
        let fanB = WorkflowNode.processor(.shell, value: #"printf 'B%s' "$NICIAS_INPUT""#, x: 200, y: 120)
        let fanOutA = WorkflowNode.output(x: 400, y: 0)
        let fanOutB = WorkflowNode.output(x: 400, y: 120)
        let fanFlow = Workflow(name: "fan-test", category: "测试", nodes: [shTrigger, fanA, fanB, fanOutA, fanOutB],
                               edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: fanA.id),
                                       WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: fanB.id),
                                       WorkflowEdge(fromNodeID: fanA.id, toNodeID: fanOutA.id),
                                       WorkflowEdge(fromNodeID: fanB.id, toNodeID: fanOutB.id)])
        let fanOutcome = await outcome { try await WorkflowEngine.run(workflow: fanFlow, triggerNodeID: shTrigger.id, initialText: "x", config: emptyConfig, bundleURL: bundleStub) }
        let fanArgs = (try? fanOutcome.get())?.items.compactMap { $0.arg } ?? []
        check(fanArgs.contains("Ax") && fanArgs.contains("Bx"), "引擎：一张卡片的输出可以分叉连到多条流")

        // Screenshot action + passthrough
        let shotProviders = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false,
                                                  clipboardImage: { nil }, screenshotFile: { "/tmp/nicias-fake-shot.png" },
                                                  screenshotIsStub: true)
        let shotTrigger = WorkflowNode.keyword("shot", requiresArgument: false, x: 0, y: 0)
        let shotNode = WorkflowNode(kind: .screenshot, x: 200, y: 0)
        let shotShell = WorkflowNode.processor(.shell, value: #"printf '%s|%s|%s' "$A" "$OCR_TYPE" "$K""#, x: 400, y: 0)
        let shotOut = WorkflowNode.output(x: 600, y: 0)
        let shotFlow = Workflow(name: "screenshot-passthrough", category: "测试", nodes: [shotTrigger, shotNode, shotShell, shotOut],
                                edges: [WorkflowEdge(fromNodeID: shotTrigger.id, toNodeID: shotNode.id,
                                                     inputSource: EdgeInputSource.empty.rawValue,
                                                     params: [EdgeParam(key: "OCR_TYPE", value: "Accurate")]),
                                        WorkflowEdge(fromNodeID: shotNode.id, toNodeID: shotShell.id),
                                        WorkflowEdge(fromNodeID: shotShell.id, toNodeID: shotOut.id)])
        let shotArg = await runArg((shotFlow, shotTrigger.id), providers: shotProviders)
        check(shotArg.hasPrefix("/tmp/nicias-fake-shot.png|Accurate|") && shotArg.contains("\"OCR_TYPE\":\"Accurate\""),
              "截图动作：输出临时 PNG 路径，连线键值参数穿透传给后续脚本")

        // Apple Music action + queue script
        var performedMusicActions: [AppleMusicAction] = []
        let musicProviders = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false,
                                                   appleMusicPerform: { action in
                                                       performedMusicActions.append(action)
                                                       return action.rawValue
                                                   })
        let musicTrigger = WorkflowNode.defaultInput(x: 0, y: 0)
        var musicNextNode = WorkflowNode.action(.appleMusic, value: "", x: 200, y: 0)
        musicNextNode.option = AppleMusicAction.nextTrack.rawValue
        var musicVolNode = WorkflowNode.action(.appleMusic, value: "", x: 400, y: 0)
        musicVolNode.option = AppleMusicAction.volumeUp.rawValue
        let musicOut = WorkflowNode.output(x: 600, y: 0)
        let musicFlow = Workflow(name: "apple-music-action", category: "测试", nodes: [musicTrigger, musicNextNode, musicVolNode, musicOut],
                                 edges: [WorkflowEdge(fromNodeID: musicTrigger.id, toNodeID: musicNextNode.id,
                                                      params: [EdgeParam(key: "KEEP", value: "yes")]),
                                         WorkflowEdge(fromNodeID: musicNextNode.id, toNodeID: musicVolNode.id),
                                         WorkflowEdge(fromNodeID: musicVolNode.id, toNodeID: musicOut.id)])
        let musicOutcome = await outcome { try await WorkflowEngine.run(workflow: musicFlow, triggerNodeID: musicTrigger.id, initialText: "hello", config: emptyConfig, bundleURL: bundleStub, providers: musicProviders) }
        let musicResult = try? musicOutcome.get()
        check(performedMusicActions == [.nextTrack, .volumeUp] && musicResult?.items.first?.arg == "hello" && musicResult?.didSideEffect == true,
              "Apple Music 动作：按顺序执行子动作、透传上游内容并标记为已产生副作用")
        check(WorkflowNode(kind: .appleMusic, x: 0, y: 0).displayTitle == "Apple Music · 播放 / 暂停" &&
              musicNextNode.displayTitle == "Apple Music · 下一首" && musicNextNode.appleMusicAction == .nextTrack,
              "Apple Music 动作卡片标题随子动作变化")
        await testMusicPlayback()

        // Copy to clipboard + pass-through toggle
        var copiedCapture = ""
        let copyProviders = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false, writeClipboard: { copiedCapture = $0 })
        let copyNode = WorkflowNode.action(.copyToClipboard, value: "复制：{input}", x: 200, y: 0)
        let notifyNode = WorkflowNode.action(.showNotification, value: "完成", value2: "已复制：{input}", x: 400, y: 0)
        let copyOut = WorkflowNode.output(x: 600, y: 0)
        let copyFlow = Workflow(name: "copy-passthrough", category: "测试", nodes: [shTrigger, copyNode, notifyNode, copyOut],
                                edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: copyNode.id),
                                        WorkflowEdge(fromNodeID: copyNode.id, toNodeID: notifyNode.id),
                                        WorkflowEdge(fromNodeID: notifyNode.id, toNodeID: copyOut.id)])
        let copyValue = await runArg((copyFlow, shTrigger.id), input: "orig", providers: copyProviders)
        check(copiedCapture == "复制：orig" && copyValue == "复制：orig", "复制到剪贴板：output 透传实际复制内容，可继续接显示通知等卡片")
        var terminalCopyNode = WorkflowNode.action(.copyToClipboard, value: "", x: 200, y: 0)
        terminalCopyNode.passThrough = false
        let terminalNotify = WorkflowNode.action(.showNotification, value: "不应执行", x: 400, y: 0)
        let terminalOut = WorkflowNode.output(x: 600, y: 0)
        let terminalCopyFlow = Workflow(name: "copy-terminal", category: "测试", nodes: [shTrigger, terminalCopyNode, terminalNotify, terminalOut],
                                        edges: [WorkflowEdge(fromNodeID: shTrigger.id, toNodeID: terminalCopyNode.id),
                                                WorkflowEdge(fromNodeID: terminalCopyNode.id, toNodeID: terminalNotify.id),
                                                WorkflowEdge(fromNodeID: terminalNotify.id, toNodeID: terminalOut.id)])
        var terminalCapture = ""
        let terminalProviders = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false, writeClipboard: { terminalCapture = $0 })
        let terminalOutcome = await outcome { try await WorkflowEngine.run(workflow: terminalCopyFlow, triggerNodeID: shTrigger.id, initialText: "stop-here", config: emptyConfig, bundleURL: bundleStub, providers: terminalProviders) }
        let terminalResult = try? terminalOutcome.get()
        check(terminalCapture == "stop-here" && terminalResult?.wantsPalette == false && terminalResult?.items.isEmpty == true,
              "复制到剪贴板：关闭透传后复制完成即停止分支")

        // JSON / rich palette output
        let jsonTrigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let jsonShell = WorkflowNode.processor(.shell, value: #"printf '%s' '[{"word":"gospel","translation":"福音"},{"word":"grace","translation":"恩典"}]'"#, x: 200, y: 0)
        let jsonOut = WorkflowNode.output(x: 400, y: 0)
        let jsonFlow = Workflow(name: "json-array-test", category: "测试", nodes: [jsonTrigger, jsonShell, jsonOut],
                                edges: [WorkflowEdge(fromNodeID: jsonTrigger.id, toNodeID: jsonShell.id),
                                        WorkflowEdge(fromNodeID: jsonShell.id, toNodeID: jsonOut.id)])
        let jsonResult = try? await WorkflowEngine.run(workflow: jsonFlow, triggerNodeID: jsonTrigger.id, initialText: "", config: emptyConfig, bundleURL: bundleStub)
        check(jsonResult?.items.count == 2 && jsonResult?.items[0].title == "gospel" && jsonResult?.items[0].subtitle.contains("福音") == true &&
              jsonResult?.items[0].arg == "福音" && jsonResult?.items[1].title == "grace",
              "结果输出：脚本 stdout 的 JSON 数组渲染成多条面板结果")
        let longTitle = String(repeating: "A very long title that should wrap across more than one line and eventually truncate cleanly with an ellipsis. ", count: 4)
        let longSub1 = String(repeating: "这是一段很长的左侧副标题，用来验证两行换行以及展开后的完整排版效果。", count: 4)
        let longSub2 = String(repeating: "右对齐的第二副标题也会换行，并在折叠时限制为两行，展开后完整显示。", count: 4)
        let richJSON = #"[{"word":"**gospel** *n.*","translation":"福音 / 好消息","subtitle2":"/ˈɡɒspəl/ · noun","weight":"bold","italic":true,"title_icon":"book.fill","prompt_tokens":123,"completion_tokens":45},{"word":""# + longTitle + #"","translation":""# + longSub1 + #"","subtitle2":""# + longSub2 + #"","italic":false}]"#
        let richShell = WorkflowNode.processor(.shell, value: "printf '%s' " + "'" + richJSON.replacingOccurrences(of: "'", with: "'\\''") + "'", x: 200, y: 0)
        let richFlow = Workflow(name: "json-rich-test", category: "测试", nodes: [jsonTrigger, richShell, jsonOut],
                                edges: [WorkflowEdge(fromNodeID: jsonTrigger.id, toNodeID: richShell.id),
                                        WorkflowEdge(fromNodeID: richShell.id, toNodeID: jsonOut.id)])
        let richResult = try? await WorkflowEngine.run(workflow: richFlow, triggerNodeID: jsonTrigger.id, initialText: "", config: emptyConfig, bundleURL: bundleStub)
        let richFirst = richResult?.items.first
        check(richResult?.items.count == 2 && richFirst?.title == "**gospel** *n.*" && richFirst?.subtitle2 == "/ˈɡɒspəl/ · noun" &&
              richFirst?.titleWeight == "bold" && richFirst?.titleItalic == true && richFirst?.titleIcon == "book.fill",
              "结果输出：JSON 支持 subtitle2、字体粗细/斜体与标题内嵌 icon 字段")
        let tokenShell = WorkflowNode.processor(.shell, value: #"printf '%s' '[{"word":"tokens","subtitle":"译文","prompt_tokens":123,"completion_tokens":45}]'"#, x: 200, y: 0)
        let tokenFlow = Workflow(name: "json-token-test", category: "测试", nodes: [jsonTrigger, tokenShell, jsonOut],
                                 edges: [WorkflowEdge(fromNodeID: jsonTrigger.id, toNodeID: tokenShell.id),
                                         WorkflowEdge(fromNodeID: tokenShell.id, toNodeID: jsonOut.id)])
        let tokenItem = (try? await WorkflowEngine.run(workflow: tokenFlow, triggerNodeID: jsonTrigger.id, initialText: "", config: emptyConfig, bundleURL: bundleStub))?.items.first
        check(tokenItem?.subtitle == "译文" && tokenItem?.subtitle2 == "↑ 123 · ↓ 45 tokens",
              "结果输出：prompt_tokens / completion_tokens 自动显示在 subtitle2")
        if let longItem = richResult?.items.dropFirst().first {
            let collapsed = ResultRowLayout.metrics(for: longItem, width: 720, expanded: false, childCount: 0, childLoading: false, childMessage: nil)
            let expanded = ResultRowLayout.metrics(for: longItem, width: 720, expanded: true, childCount: 0, childLoading: false, childMessage: nil)
            let withChildren = ResultRowLayout.metrics(for: longItem, width: 720, expanded: true, childCount: 5, childLoading: false, childMessage: nil)
            check(collapsed.subtitle1Height > 12 && collapsed.subtitle2Height > 12 &&
                  collapsed.titleHeight <= 44 && collapsed.subtitle1Height <= 38 && collapsed.subtitle2Height <= 38 &&
                  expanded.cellHeight > collapsed.cellHeight && withChildren.cellHeight > expanded.cellHeight,
                  "面板行布局：标题/双副标题默认最多两行，展开完整高度，子条目增加高度")
            let richAttr = ResultTitleTypography.attributedTitle(for: richResult!.items[0])
            check(richAttr.string.contains("gospel") && !richAttr.string.contains("**"), "富标题：Markdown 粗体/斜体标记解析为属性字符串")
        }
        let groupedJSON = #"[{"title":"牛津高阶","subtitle":"1 个词条","subtitle2":"OALD","tint":"blue","icon":"text.book.closed.fill","header_style":"minimal","children_style":"large","children":[{"title":"gospel · n.","subtitle":"福音","arg":"gospel\n福音","tint":"blue","preview_html":"<html><body><b>gospel</b></body></html>","preview_base_url":"https://dict.lucelatus.online:36597"}]}]"#
        let groupedShell = WorkflowNode.processor(.shell, value: "printf '%s' " + "'" + groupedJSON.replacingOccurrences(of: "'", with: "'\\''") + "'", x: 200, y: 0)
        let groupedFlow = Workflow(name: "grouped-json-test", category: "测试", nodes: [jsonTrigger, groupedShell, jsonOut],
                                   edges: [WorkflowEdge(fromNodeID: jsonTrigger.id, toNodeID: groupedShell.id),
                                           WorkflowEdge(fromNodeID: groupedShell.id, toNodeID: jsonOut.id)])
        let groupedItem = (try? await WorkflowEngine.run(workflow: groupedFlow, triggerNodeID: jsonTrigger.id, initialText: "", config: emptyConfig, bundleURL: bundleStub))?.items.first
        let groupedChild = groupedItem?.children.first
        check(groupedItem?.subtitle2 == "OALD" && groupedItem?.rowTint != nil && groupedItem?.children.count == 1 &&
              groupedItem?.minimalHeader == true && groupedItem?.largeChildren == true &&
              groupedChild?.title == "gospel · n." && groupedChild?.previewHTML?.contains("<b>gospel</b>") == true &&
              groupedChild?.previewBaseURL?.host == "dict.lucelatus.online",
              "结果输出：支持分组 tint、children、minimal header / large children 与富文本 preview")
        let cols = ResultRowLayout.subtitleColumns(for: 800)
        check(abs(cols.left - 520) < 0.01 && abs(cols.gap - 80) < 0.01 && abs(cols.right - 200) < 0.01,
              "副标题布局分割：subtitle1 / 空档 / subtitle2 = 65 : 10 : 25")

        // Catalog & keyword item appearance
        check(NodeCategory.allCases.map { $0.title } == ["热键触发", "关键词触发", "脚本执行", "动作", "结果"] &&
              NodeKind.catalogKinds.filter { $0.category == .action } == [.screenshot, .appleMusic],
              "新建卡片保留五个大类，动作大类只有截图与 Apple Music")
        var kwDisplayNode = WorkflowNode.keyword("oot", requiresArgument: false, x: 0, y: 0)
        kwDisplayNode.title = "**精确识别**"
        kwDisplayNode.value = "左下 · {keyword}"
        kwDisplayNode.value2 = "右下 / {workflow}"
        kwDisplayNode.iconSymbol = "viewfinder"
        let kwDisplayFlow = Workflow(name: "OCR 选项", nodes: [kwDisplayNode])
        let kwCmdOutcome = await outcome { try await QueryEngine.execute(QueryEngine.parse("oot", config: emptyConfig, workflows: [kwDisplayFlow]), config: emptyConfig, workflows: [kwDisplayFlow]) }
        let kwCmdItem = (try? kwCmdOutcome.get())?.first
        check(kwCmdItem?.title == "**精确识别**" && kwCmdItem?.subtitle == "左下 · oot" &&
              kwCmdItem?.subtitle2 == "右下 / OCR 选项" && kwCmdItem?.icon == "viewfinder",
              "关键词触发生成的面板条目支持自定义 Title / Subtitle1 / Subtitle2 / 图标")
        var iconNode = WorkflowNode(kind: .shell, x: 0, y: 0)
        iconNode.iconSymbol = "sparkles"
        var persistEdge = WorkflowEdge(fromNodeID: iconNode.id, toNodeID: UUID())
        persistEdge.inputSource = EdgeInputSource.fixedText.rawValue
        persistEdge.fixedText = "fixed"
        persistEdge.params = [EdgeParam(key: "API_KEY", value: "v1")]
        let persistFlow = Workflow(name: "persist-test", nodes: [iconNode], edges: [persistEdge])
        let persistBack = (try? JSONEncoder().encode(persistFlow)).flatMap { try? JSONDecoder().decode(Workflow.self, from: $0) }
        check(iconNode.displayIcon == "sparkles" && persistBack?.edges.first?.inputSourceKind == .fixedText &&
              persistBack?.edges.first?.params.first?.value == "v1", "卡片 icon 与连线传入来源 / 键值参数可持久化")
        check(DoubleTapKey.normalized("") == .optionRight && DoubleTapKey.option.matches(.optionLeft) &&
              DoubleTapKey.option.matches(.optionRight) && !DoubleTapKey.optionLeft.matches(.optionRight) &&
              DoubleTapKey.command.matches(.command),
              "双击修饰键：Option 左右 / Command / Control / Shift 匹配")

        // 4. Music library
        print("\n[4] 音乐库")
        func fakeTrack(_ title: String, _ artist: String, _ album: String, _ no: Int,
                       _ duration: TimeInterval, folderArtist: String? = nil) -> MusicTrack {
            let folder = folderArtist ?? artist
            let path = "/tmp/nicias-music-test/\(folder)/\(album)/\(String(format: "%02d", no)) \(title).m4a"
            return MusicTrack(id: "\(folder)-\(album)-\(title)", url: URL(fileURLWithPath: path),
                              title: title, artist: artist, album: album, duration: duration,
                              trackNumber: no, format: "M4A", albumTrackCount: 1)
        }
        let musicLibrary = [
            fakeTrack("Daylight Lucidity", "Delain", "Lucidity", 2, 250),
            fakeTrack("Frozen", "Delain", "Lucidity", 4, 260),
            fakeTrack("A Day For Ghosts", "Delain feat. Liv Kristine", "Lucidity", 6, 200, folderArtist: "Delain"),
            fakeTrack("Pristine", "Delain", "Lucidity", 8, 300),
            fakeTrack("Fire With Fire", "Delain", "Moonbathers", 1, 270),
            fakeTrack("Hands of Gold", "Delain", "Moonbathers", 5, 310),
            fakeTrack("Bohemian Rhapsody", "Queen", "A Night at the Opera", 11, 355),
            fakeTrack("Love of My Life", "Queen", "A Night at the Opera", 9, 219)
        ]
        await testPaletteComponents(musicLibrary)
        let emptyQuery = MusicLibrarySearch.search(musicLibrary, query: "   ", limit: 10)
        let cappedQuery = MusicLibrarySearch.search(musicLibrary, query: "", limit: 2)
        let artistQuery = MusicLibrarySearch.search(musicLibrary, query: "delain", limit: 10)
        let albumOnlyQuery = MusicLibrarySearch.search(musicLibrary, query: "moonbathers", limit: 10)
        let songQuery = MusicLibrarySearch.search(musicLibrary, query: "frozen", limit: 10)
        let combinedQuery = MusicLibrarySearch.search(musicLibrary, query: "delain lucidity", limit: 10)
        let fallbackQuery = MusicLibrarySearch.search(musicLibrary, query: "delain frozen", limit: 10)
        let lucidityAlbum = emptyQuery.albums.first(where: { $0.album.title == "Lucidity" })
        check(emptyQuery.albums.count == 3 && emptyQuery.matchedTrackCount == 8 && cappedQuery.albums.count == 2 &&
              emptyQuery.albums.allSatisfy { $0.childrenInitiallyCollapsed } &&
              lucidityAlbum?.album.artist == "Delain" && lucidityAlbum?.album.trackCount == 4 &&
              lucidityAlbum?.children.map { $0.title } == ["Daylight Lucidity", "Frozen", "A Day For Ghosts", "Pristine"],
              "音乐库：按专辑分组（feat. 艺人归入同一专辑），空查询列出折叠专辑并限制数量")
        check(artistQuery.matchedAlbumCount == 2 && artistQuery.albums.allSatisfy { $0.childrenInitiallyCollapsed },
              "音乐库搜索：命中艺人 → 列出全部专辑（折叠）")
        check(albumOnlyQuery.matchedAlbumCount == 1 && albumOnlyQuery.albums[0].childrenInitiallyCollapsed,
              "音乐库搜索：只命中专辑 → 专辑条目保持折叠")
        check(songQuery.albums.count == 1 && !songQuery.albums[0].childrenInitiallyCollapsed &&
              songQuery.albums[0].children.map { $0.title } == ["Frozen"],
              "音乐库搜索：命中歌曲 → 展开专辑只显示命中歌曲")
        check(combinedQuery.albums[0].childrenInitiallyCollapsed && combinedQuery.albums[0].children.count == 4 &&
              fallbackQuery.albums[0].children.map { $0.title } == ["Frozen"],
              "音乐库搜索：跨字段关键词命中专辑或歌曲")
        check(MusicTrack.formatDuration(125) == "2:05" && MusicTrack.formatDuration(3725) == "1:02:05" &&
              MusicTrack.formatDuration(0) == "—", "音乐时长格式化")

        // 5. Workflow packages
        print("\n[5] 工作流资源包")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-store-test-\(UUID().uuidString)", isDirectory: true)
        let store = WorkflowStore(directory: tempDir)
        check(store.loadFiles().isEmpty, "资源包存储：空目录不会自动生成任何 workflow")
        let seedNode = WorkflowNode.processor(.shell, value: "echo hello", x: 30, y: 60)
        let seedTrigger = WorkflowNode.keyword("hi", requiresArgument: false, x: 0, y: 0)
        let seeded = [Workflow(name: "测试工作流 A", nodes: [seedTrigger, seedNode], edges: [WorkflowEdge(fromNodeID: seedTrigger.id, toNodeID: seedNode.id)]),
                      Workflow(name: "测试工作流 B", nodes: [], edges: [])]
        try? store.saveChanges(seeded)
        check(WorkflowStore(directory: tempDir).loadFiles().count == seeded.count, "资源包存储：手动保存后读取 .nicias 包")
        if let first = seeded.first {
            let pkg = store.packageURL(for: first.id)
            check(FileManager.default.fileExists(atPath: pkg.appendingPathComponent("workflow.json").path) &&
                  FileManager.default.fileExists(atPath: pkg.appendingPathComponent("scripts").path) &&
                  FileManager.default.fileExists(atPath: pkg.appendingPathComponent("resources").path) &&
                  FileManager.default.fileExists(atPath: pkg.appendingPathComponent("bin").path),
                  "资源包结构：workflow.json / scripts / resources / bin")
            try? store.writeResource(workflowID: first.id, relativePath: "scripts/hello.sh", text: "echo hi")
            check(store.readResource(workflowID: first.id, relativePath: "scripts/hello.sh") == "echo hi", "资源包：读写包内脚本")
            if let img = makeTestIcon() {
                let imgURL = tempDir.appendingPathComponent("icon-src.png")
                try? img.write(to: imgURL)
                try? store.setBundleIcon(for: first.id, from: imgURL)
                let icon = store.iconURL(for: first.id).flatMap { try? Data(contentsOf: $0) }.flatMap { NSBitmapImageRep(data: $0) }
                check(icon?.pixelsWide == 256 && icon?.pixelsHigh == 128, "资源包：icon.png 等比缩放至最长边 256 像素")
            } else {
                check(false, "测试图标生成")
            }
            let sourceFile = tempDir.appendingPathComponent("note.txt")
            try? "hello".write(to: sourceFile, atomically: true, encoding: .utf8)
            let rel = (try? store.addResource(to: first.id, from: sourceFile)) ?? ""
            check(rel.hasPrefix("resources/") && store.resourceFiles(for: first.id).contains(rel), "资源包：添加文件到 resources/")
        }
        var modified = seeded
        modified[0].name = "改名测试工作流"
        modified[0].env = [
            WorkflowEnvVar(key: "SECRET_TOKEN", value: "local-secret", exportValue: false),
            WorkflowEnvVar(key: "PUBLIC_BASE", value: "https://example.com", exportValue: true)
        ]
        try? store.saveChanges(modified)
        let reloaded = WorkflowStore(directory: tempDir).loadFiles()
        let reloadedFirst = reloaded.first(where: { $0.id == modified[0].id })
        check(reloaded.count == seeded.count && reloadedFirst?.name == "改名测试工作流" &&
              reloadedFirst?.env.first(where: { $0.key == "SECRET_TOKEN" })?.value == "local-secret",
              "资源包存储：workflow.json 与固定环境变量读写往返")
        if let first = modified.first {
            let legacyDir = tempDir.appendingPathComponent("legacy-folder.nicias", isDirectory: true)
            try? FileManager.default.copyItem(at: store.packageURL(for: first.id), to: legacyDir)
            if let legacyImported = try? await store.prepareImport(from: legacyDir) {
                try? store.saveChanges([legacyImported])
                check(legacyImported.name == first.name && legacyImported.nodes.count == first.nodes.count, "资源包：兼容导入旧版 .nicias 文件夹")
            } else {
                check(false, "资源包：兼容导入旧版 .nicias 文件夹")
            }
            let exportURL = tempDir.appendingPathComponent("exported.nicias")
            try? store.exportWorkflow(first, to: exportURL)
            var exportIsDir: ObjCBool = true
            let exportExists = FileManager.default.fileExists(atPath: exportURL.path, isDirectory: &exportIsDir)
            check(exportExists && !exportIsDir.boolValue && exportURL.pathExtension == "nicias", "资源包：导出为单文件 .nicias")
            let hasFinderIcon = getxattr(exportURL.path, "com.apple.FinderInfo", nil, 0, 0, 0) > 0 ||
                getxattr(exportURL.path, "com.apple.ResourceFork", nil, 0, 0, 0) > 0
            check(hasFinderIcon, "资源包：导出时写入 .nicias 专属文件图标")
            if let imported = try? await store.prepareImport(from: exportURL) {
                try? store.saveChanges([imported])
                check(store.loadFiles { _ in }.contains { $0.id == imported.id }, "导入完成后可从磁盘重新载入")
                let secret = imported.env.first(where: { $0.key == "SECRET_TOKEN" })
                let pub = imported.env.first(where: { $0.key == "PUBLIC_BASE" })
                check(imported.id != first.id && imported.name == first.name && imported.nodes.count == first.nodes.count &&
                      store.iconURL(for: imported.id) != nil && secret?.value == "" && secret?.exportValue == false &&
                      pub?.value == "https://example.com",
                      "资源包：单文件导出重新导入保留结构并清理不导出变量的值")
            } else {
                check(false, "资源包：单文件导出重新导入")
            }
            if let extracted = try? store.extractPackage(from: exportURL) {
                check(extracted.lastPathComponent == "exported" &&
                      FileManager.default.fileExists(atPath: extracted.appendingPathComponent("workflow.json").path) &&
                      FileManager.default.fileExists(atPath: extracted.appendingPathComponent("scripts/hello.sh").path) &&
                      !FileManager.default.fileExists(atPath: extracted.appendingPathComponent(first.id.uuidString + ".nicias").path),
                      "资源包解压：展开到同目录同名文件夹")
                check((try? store.extractPackage(from: exportURL))?.lastPathComponent == "exported-2", "资源包解压：同名目录自动加 -2 后缀")
            } else {
                check(false, "资源包解压")
            }
            let source = store.packageURL(for: first.id)
            do {
                try store.exportWorkflow(first, to: source)
                check(false, "导出不能覆盖工作流目录")
            } catch {
                check(store.readResource(workflowID: first.id, relativePath: "scripts/hello.sh") == "echo hi",
                      "导出目标若为工作流目录，保留原包")
            }
            let sourceReloaded = WorkflowStore(directory: tempDir).loadFiles().first(where: { $0.id == first.id })
            check(sourceReloaded?.env.first(where: { $0.key == "SECRET_TOKEN" })?.value == "local-secret", "资源包：导出后本机仍保留未导出的值")
        }
        let allIDs = Set(store.loadFiles().map(\.id))
        try? store.saveChanges([])
        check(!allIDs.isEmpty && Set(store.loadFiles().map(\.id)) == allIDs, "空快照不会触发删除")
        try? store.saveChanges([], deleting: allIDs)
        testSaveRecovery()
        await testWorkbenchEditing()
        await testAppLifecycle()
        check(WorkflowStore(directory: tempDir).loadFiles().isEmpty, "资源包存储：删除全部后不会重新自动填充")
        let loginPlistURL = tempDir.appendingPathComponent("login-test.plist")
        try? LaunchAtLogin.writePlist(to: loginPlistURL, executablePath: "/Applications/Nicias.app/Contents/MacOS/Nicias")
        if let loginData = try? Data(contentsOf: loginPlistURL),
           let loginPlist = try? PropertyListSerialization.propertyList(from: loginData, options: [], format: nil) as? [String: Any] {
            let args = loginPlist["ProgramArguments"] as? [String] ?? []
            let associated = loginPlist["AssociatedBundleIdentifiers"] as? [String] ?? []
            check(loginPlist["Label"] as? String == LaunchAtLogin.label && loginPlist["RunAtLoad"] as? Bool == true &&
                  args == ["/Applications/Nicias.app/Contents/MacOS/Nicias"] && associated.contains("local.nicias.Nicias") &&
                  loginPlist["LimitLoadToSessionType"] as? String == "Aqua",
                  "开机自启动：生成有效的 LaunchAgent plist")
        } else {
            check(false, "开机自启动：生成有效的 LaunchAgent plist")
        }
        try? FileManager.default.removeItem(at: tempDir)

        // 6. Workbench model
        print("\n[6] 工作台模型")
        let baseWorkflows = seeded
        let modelDir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: modelDir) }
        let modelStore = WorkflowStore(directory: modelDir)
        let wbModel = WorkbenchModel(workflows: baseWorkflows, store: modelStore)
        var appliedWorkflows: [Workflow] = []
        wbModel.onApply = { list in appliedWorkflows = list; return [] }
        wbModel.addWorkflow()
        guard let newID = wbModel.selectedID, let blank = wbModel.workflows.first(where: { $0.id == newID }) else {
            check(false, "工作台模型：新建空白画布")
            return
        }
        check(wbModel.workflows.count == baseWorkflows.count + 1 && blank.nodes.isEmpty && blank.edges.isEmpty, "工作台模型：新建 workflow 是空白画布")
        wbModel.addNode(kind: .triggerDefault)
        wbModel.addNode(kind: .outputPalette)
        guard let withNodes = wbModel.workflows.first(where: { $0.id == newID }), withNodes.nodes.count == 2 else {
            check(false, "工作台模型：添加卡片")
            return
        }
        let firstNode = withNodes.nodes[0], secondNode = withNodes.nodes[1]
        wbModel.addEdge(workflowID: newID, from: firstNode.id, to: secondNode.id)
        check(wbModel.workflows.first(where: { $0.id == newID })?.edges.count == 1 &&
              wbModel.selectedEdgeID != nil && wbModel.selectedNodeIDs.isEmpty,
              "工作台模型：连接两张卡片并自动选中新连线")
        if let wi = wbModel.workflows.firstIndex(where: { $0.id == newID }),
           let ei = wbModel.workflows[wi].edges.firstIndex(where: { $0.id == wbModel.selectedEdgeID }) {
            wbModel.workflows[wi].edges[ei].inputSource = EdgeInputSource.fixedText.rawValue
            wbModel.workflows[wi].edges[ei].fixedText = "hello"
            wbModel.workflows[wi].edges[ei].params = [EdgeParam(key: " API_KEY ", value: "abc"), EdgeParam(key: "BASE", value: "https://x")]
        }
        let edgeAfter = wbModel.workflows.first(where: { $0.id == newID })?.edges.first
        check(edgeAfter?.inputSourceKind == .fixedText && edgeAfter?.fixedText == "hello" &&
              edgeAfter?.effectiveParams.map { $0.0 } == ["API_KEY", "BASE"],
              "工作台模型：连线传入来源与键值参数保存")
        wbModel.applyWorkflowEnv(workflowID: newID, rows: [
            WorkflowEnvVar(key: "  API_KEY  ", value: "abc", exportValue: false),
            WorkflowEnvVar(key: "  ", value: "ignored", exportValue: true),
            WorkflowEnvVar(key: "BASE", value: "https://x", exportValue: true)
        ])
        let envAfter = wbModel.workflows.first(where: { $0.id == newID })?.env ?? []
        check(envAfter.count == 2 && envAfter[0].key == "API_KEY" && envAfter[0].exportValue == false &&
              appliedWorkflows.first(where: { $0.id == newID })?.env.count == 2,
              "工作台模型：workflow 固定环境变量保存并触发应用回调")
        wbModel.updateNodePosition(workflowID: newID, nodeID: firstNode.id, x: 321, y: 123)
        check(wbModel.workflows.first(where: { $0.id == newID })?.nodes[0].x == 321, "工作台模型：拖动卡片位置")
        wbModel.addEdge(workflowID: newID, from: firstNode.id, to: secondNode.id)
        check(wbModel.workflows.first(where: { $0.id == newID })?.edges.count == 1, "工作台模型：拒绝重复连线")
        wbModel.saveNow(manual: true)
        check(appliedWorkflows.count == baseWorkflows.count + 1 && wbModel.status.contains("已保存"), "工作台模型：保存并触发应用回调")
        wbModel.moveSelected(by: -1)
        check(wbModel.workflows.dropLast().last?.id == newID, "工作台模型：上移 workflow 调整排序")
        wbModel.deleteSelected { _, _ in true }
        wbModel.saveNow(manual: true)
        check(wbModel.workflows.count == baseWorkflows.count &&
              !FileManager.default.fileExists(atPath: modelStore.packageURL(for: newID).path),
              "工作台模型：明确删除后才移除工作流包")
        wbModel.adjustCanvasZoom(by: 0.1)
        check(abs(wbModel.canvasZoom - 1.1) < 0.001, "工作台模型：放大画布")
        wbModel.adjustCanvasZoom(by: 10)
        check(abs(wbModel.canvasZoom - WorkbenchModel.maxCanvasZoom) < 0.001, "工作台模型：缩放有上限")
        wbModel.adjustCanvasZoom(by: -10)
        check(abs(wbModel.canvasZoom - WorkbenchModel.minCanvasZoom) < 0.001, "工作台模型：缩放有下限")
        wbModel.resetCanvasZoom()
        check(wbModel.canvasZoom == 1.0, "工作台模型：恢复 100% 缩放")

        // Multi-select + copy/paste/cut
        let srcA = WorkflowNode.processor(.shell, value: "printf 'A%s' \"$NICIAS_INPUT\"", x: 30, y: 60)
        let srcB = WorkflowNode.processor(.shell, value: "cat", x: 260, y: 60)
        let srcC = WorkflowNode.processor(.shell, value: "printf 'C%s' \"$NICIAS_INPUT\"", x: 490, y: 60)
        let sourceFlow = Workflow(name: "复制源 flow", nodes: [srcA, srcB, srcC],
                                  edges: [WorkflowEdge(fromNodeID: srcA.id, toNodeID: srcB.id),
                                          WorkflowEdge(fromNodeID: srcB.id, toNodeID: srcC.id)])
        let existingTarget = WorkflowNode.processor(.shell, value: "echo hi", x: 30, y: 60)
        let targetFlow = Workflow(name: "复制目标 flow", nodes: [existingTarget], edges: [])
        let clipModel = WorkbenchModel(workflows: [sourceFlow, targetFlow], store: modelStore)
        clipModel.selectNode(srcA.id, additive: false)
        clipModel.selectNode(srcB.id, additive: true)
        check(clipModel.selectedNodeIDs == Set([srcA.id, srcB.id]), "多选：点选 + 追加选择")
        clipModel.selectNode(srcB.id, additive: true)
        check(clipModel.selectedNodeIDs == Set([srcA.id]), "多选：再次追加点击取消该卡片")
        clipModel.selectNode(srcB.id, additive: true)
        clipModel.copySelectedNodes()
        check(CardClipboard.shared.payload?.nodes.count == 2 && CardClipboard.shared.payload?.edges.count == 1,
              "复制：只复制选中卡片和它们之间的内部连线")
        clipModel.selectedID = targetFlow.id
        check(clipModel.selectedNodeIDs.isEmpty, "切换 workflow 后清空卡片选中，但剪贴板保留")
        clipModel.pasteNodes()
        let targetAfterPaste = clipModel.workflows.first(where: { $0.id == targetFlow.id }) ?? targetFlow
        check(targetAfterPaste.nodes.count == 3 && targetAfterPaste.edges.count == 1, "跨 workflow 粘贴：新增 2 张卡片 + 1 条内部连线")
        if let edge = targetAfterPaste.edges.first {
            check(clipModel.selectedNodeIDs == Set([edge.fromNodeID, edge.toNodeID]) && edge.fromNodeID != srcA.id && edge.toNodeID != srcB.id &&
                  !targetAfterPaste.nodes.contains(where: { $0.id == srcA.id || $0.id == srcB.id || $0.id == srcC.id }),
                  "粘贴：重新生成节点 ID 与连线并选中新卡片")
        }
        let beforeDup = targetAfterPaste.nodes.count
        clipModel.duplicateSelectedNodes()
        let targetAfterDup = clipModel.workflows.first(where: { $0.id == targetFlow.id }) ?? targetFlow
        check(targetAfterDup.nodes.count == beforeDup + 2 && targetAfterDup.edges.count == 2, "创建副本：复制已选卡片到同一 workflow")
        clipModel.deleteSelectedNodes()
        let targetAfterDelete = clipModel.workflows.first(where: { $0.id == targetFlow.id }) ?? targetFlow
        check(targetAfterDelete.nodes.count == beforeDup && targetAfterDelete.edges.count == 1, "删除已选卡片：连同相连的连线一起移除")
        clipModel.selectedID = sourceFlow.id
        clipModel.setSelection([srcA.id, srcC.id], additive: false)
        clipModel.cutSelectedNodes()
        let sourceAfterCut = clipModel.workflows.first(where: { $0.id == sourceFlow.id }) ?? sourceFlow
        check(sourceAfterCut.nodes.count == 1 && sourceAfterCut.nodes.first?.id == srcB.id && sourceAfterCut.edges.isEmpty &&
              CardClipboard.shared.payload?.nodes.count == 2, "剪切：复制到剪贴板后删除已选卡片及相连连线")
        CardClipboard.shared.payload = nil

        let resStoreDir = FileManager.default.temporaryDirectory.appendingPathComponent("nicias-rescopy-test-\(UUID().uuidString)", isDirectory: true)
        let resStore = WorkflowStore(directory: resStoreDir)
        let resNode = WorkflowNode.processor(.shell, file: "scripts/foo.sh", x: 20, y: 20)
        let resFlowA = Workflow(name: "资源源 flow", nodes: [resNode], edges: [])
        let resFlowB = Workflow(name: "资源目标 flow", nodes: [], edges: [])
        try? resStore.writeResource(workflowID: resFlowA.id, relativePath: "scripts/foo.sh", text: "echo A")
        try? resStore.writeResource(workflowID: resFlowB.id, relativePath: "scripts/foo.sh", text: "echo B")
        let resModel = WorkbenchModel(workflows: [resFlowA, resFlowB], store: resStore)
        resModel.selectNode(resNode.id, additive: false)
        resModel.copySelectedNodes()
        resModel.selectedID = resFlowB.id
        resModel.pasteNodes()
        let firstPasted = resModel.workflows.first(where: { $0.id == resFlowB.id })?.nodes.first
        check(firstPasted?.file == "scripts/foo-2.sh" &&
              resStore.readResource(workflowID: resFlowB.id, relativePath: "scripts/foo-2.sh") == "echo A" &&
              resStore.readResource(workflowID: resFlowB.id, relativePath: "scripts/foo.sh") == "echo B",
              "跨 flow 粘贴：同名但内容不同的资源自动改名为 foo-2.sh 并重写卡片文件引用")
        resModel.pasteNodes()
        let secondPasted = resModel.workflows.first(where: { $0.id == resFlowB.id })?.nodes.last
        check(secondPasted?.file == "scripts/foo-2.sh" &&
              resStore.readResource(workflowID: resFlowB.id, relativePath: "scripts/foo-3.sh") == nil,
              "跨 flow 粘贴：重复粘贴相同资源时复用已有副本")
        CardClipboard.shared.payload = nil
        try? FileManager.default.removeItem(at: resStoreDir)
        if online {
            info("内置远程翻译 / OCR SDK 已移除；在线能力由 workflow 包内的脚本与各自环境变量提供")
        }
        print("\n\(failures == 0 ? "全部通过 ✓" : "失败 \(failures) 项 ✗")")
    }
}

extension SelfTest {
    private static func testSaveRecovery() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("nicias-save-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let store = WorkflowStore(directory: root)
        let good = Workflow(name: "good", nodes: [], edges: [])
        let broken = Workflow(name: "broken", nodes: [], edges: [])
        let other = Workflow(name: "other", nodes: [], edges: [])
        do {
            try store.saveChanges([good, broken, other])
            try store.writeResource(workflowID: broken.id, relativePath: "scripts/keep.sh", text: "keep")
            let invalid = store.packageURL(for: broken.id).appendingPathComponent("workflow.json")
            try Data("{".utf8).write(to: invalid)
            var warnings: [String] = []
            let loaded = store.loadFiles { warnings.append($0) }
            check(loaded.count == 2 && warnings.count == 1 && warnings[0].contains(broken.id.uuidString),
                  "损坏的包会报告具体目录并跳过加载")
            let otherJSON = store.packageURL(for: other.id).appendingPathComponent("workflow.json")
            var external = other
            external.name = "external"
            try WorkflowStore.encoder().encode(external).write(to: otherJSON)
            let model = WorkbenchModel(workflows: loaded, store: store)
            var applied = 0
            model.onApply = { _ in applied += 1; return [] }
            guard let index = loaded.firstIndex(where: { $0.id == good.id }) else {
                check(false, "正常包仍能加载")
                return
            }
            model.workflows[index].name = "edited"
            check(model.flushPendingChanges() && applied == 1, "正常包独立保存并生效")
            check((try? Data(contentsOf: invalid)) == Data("{".utf8) &&
                  store.readResource(workflowID: broken.id, relativePath: "scripts/keep.sh") == "keep",
                  "保存其他修改不会误删损坏包及其脚本")
            check(store.loadFiles { _ in }.contains { $0.name == "external" }, "未编辑的工作流不会被旧快照覆盖")

            // A plain file in place of a directory fails reliably even on a privileged test runner.
            let blocker = root.appendingPathComponent("blocked")
            try Data().write(to: blocker)
            let blocked = WorkflowStore(directory: blocker)
            let draft = WorkbenchModel(workflows: [], store: blocked)
            draft.onApply = { _ in applied += 1; return [] }
            draft.addWorkflow()
            check(!draft.flushPendingChanges() && draft.saveError != nil && draft.hasPendingChanges &&
                  draft.workflows.count == 1 && applied == 1, "保存失败保留草稿，不触发生效回调")
            let file = WorkflowResourceID(workflowID: draft.workflows[0].id, relativePath: "scripts/test.txt")
            draft.editResource(file, text: "pending")
            check(draft.readResource(file) == "pending", "写入失败仍可读回资源草稿")
            try fm.removeItem(at: blocker)
            check(draft.flushPendingChanges() && draft.saveError == nil && !draft.hasPendingChanges &&
                  applied == 2 && blocked.loadFiles().count == 1 &&
                  blocked.readResource(workflowID: draft.workflows[0].id, relativePath: "scripts/test.txt") == "pending",
                  "恢复可写后重试保存资源和草稿，只生效一次")

            let failed = Workflow(name: "blocked", nodes: [], edges: [])
            let badPath = store.packageURL(for: failed.id)
            try Data().write(to: URL(fileURLWithPath: badPath.path, isDirectory: false))
            var changed = good
            changed.name = "uncommitted"
            do {
                try store.saveChanges([changed, failed], deleting: [other.id])
                check(false, "批量保存遇到错误应抛出")
            } catch {
                let names = store.loadFiles { _ in }.map(\.name)
                check(names.contains("edited") && names.contains("external"), "批量写入失败回滚且不执行删除")
            }
        } catch {
            check(false, "保存异常与恢复测试", error.localizedDescription)
        }
    }

    private static func testConcurrentRuns() async {
        let trigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let script = WorkflowNode.processor(.shell, value: #"sleep 0.05; printf '%s|%s|' "$A" "$NICIAS_CLIPBOARD"; cat "$NICIAS_INPUT_FILE""#, x: 100, y: 0)
        let output = WorkflowNode.output(x: 200, y: 0)
        let flow = Workflow(name: "parallel", nodes: [trigger, script, output],
                            edges: [WorkflowEdge(fromNodeID: trigger.id, toNodeID: script.id),
                                    WorkflowEdge(fromNodeID: script.id, toNodeID: output.id)])
        let tasks = (0..<4).map { index in
            Task { @MainActor in
                let input = "text-\(index)"
                let providers = TriggerInputProviders(clipboard: { "mock-\(index)" }, selection: { nil }, isLive: false)
                let result = try await WorkflowEngine.run(workflow: flow, triggerNodeID: trigger.id,
                    initialText: input, config: AppConfig(), bundleURL: FileManager.default.temporaryDirectory,
                    providers: providers)
                return result.items.first?.arg == "\(input)|mock-\(index)|\(input)"
            }
        }
        var matches = 0
        for task in tasks {
            if (try? await task.value) == true { matches += 1 }
        }
        check(matches == tasks.count, "并发工作流各自保留输入、剪贴板快照和临时文件")
    }

    private static func testProcessCancellation() async {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("nicias-cancel-\(UUID())")
        defer { try? fm.removeItem(at: dir) }
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { check(false, "取消测试初始化", error.localizedDescription); return }
        let trigger = WorkflowNode.defaultInput(x: 0, y: 0)
        let slow = WorkflowNode.processor(.shell, value: """
            printf '%s' "$NICIAS_INPUT_FILE" > input-path
            /bin/zsh -c 'trap "" TERM; echo $$ > child; sleep 1; echo stale > late' &
            wait
            printf old
            """, x: 100, y: 0)
        let copy = WorkflowNode.action(.copyToClipboard, value: "", x: 200, y: 0)
        let flow = Workflow(name: "cancel-test", nodes: [trigger, slow, copy],
                            edges: [WorkflowEdge(fromNodeID: trigger.id, toNodeID: slow.id),
                                    WorkflowEdge(fromNodeID: slow.id, toNodeID: copy.id)])
        var copied = false
        let mock = TriggerInputProviders(clipboard: { "" }, selection: { nil }, isLive: false,
                                         writeClipboard: { _ in copied = true })
        let cancellation = await outcome { () async throws -> Bool in
            let task = Task {
                try await WorkflowEngine.run(workflow: flow, triggerNodeID: trigger.id, initialText: "test",
                                             config: AppConfig(), bundleURL: dir, providers: mock)
            }
            let marker = dir.appendingPathComponent("child").path
            for _ in 0..<300 {
                if fm.fileExists(atPath: marker) { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let started = fm.fileExists(atPath: marker)
            task.cancel()
            do { _ = try await task.value; return false }
            catch is CancellationError { return started }
        }
        check((try? cancellation.get()) == true && !copied, "取消已启动的脚本后不会写入剪贴板")
        let path = try? String(contentsOf: dir.appendingPathComponent("input-path"), encoding: .utf8)
        check(path.map { !$0.isEmpty && !fm.fileExists(atPath: $0) } == true, "取消脚本后清理输入临时文件")
        let child = try? String(contentsOf: dir.appendingPathComponent("child"), encoding: .utf8)
        let pid = child.flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let gone = pid.map { $0 > 1 && kill($0, 0) == -1 && errno == ESRCH } == true
        check(gone && !fm.fileExists(atPath: dir.appendingPathComponent("late").path),
              "取消后回收忽略 TERM 的子进程", "已回收=\(gone)")

        func shell(_ script: String, timeout: TimeInterval) async -> Result<String, Error> {
            await outcome {
                try await WorkflowProcess.run(executable: URL(fileURLWithPath: "/bin/zsh"),
                                              arguments: ["-c", script], environment: [:],
                                              currentDirectory: dir, timeout: timeout)
            }
        }
        let unavailable = await outcome {
            try await WorkflowProcess.run(executable: dir.appendingPathComponent("missing"), arguments: [],
                                          environment: [:], currentDirectory: dir, timeout: 1)
        }
        if case .failure(let error) = unavailable {
            check(error.localizedDescription.contains("无法启动"), "脚本无法启动时报告失败")
        } else { check(false, "缺失脚本不能视为成功") }
        let timedOut = await shell("trap '' TERM; sleep 2", timeout: 0.1)
        if case .failure(let error) = timedOut {
            check(error.localizedDescription.contains("超时"), "超时与主动取消分别报告")
        } else { check(false, "超时应终止脚本") }
        let large = await shell("head -c 262144 /dev/zero >&2; head -c 262144 /dev/zero", timeout: 5)
        check((try? large.get())?.utf8.count == 262144, "并行读取大量标准输出和错误输出，不截断或阻塞")
        let failed = await shell("echo example >&2; exit 7", timeout: 5)
        if case .failure(let error) = failed {
            check(error.localizedDescription.contains("7") && error.localizedDescription.contains("example"),
                  "脚本失败保留退出码与错误信息")
        } else { check(false, "非零退出码不能视为成功") }
    }
}
