import AppKit

extension SelfTest {
    static func testPaletteComponents(_ tracks: [MusicTrack]) async {
        await testRequestReplacement()
        await testMusicScanCancellation(tracks)
        testPaletteTriggers()
        testPaletteLayout()
        do {
            let groups = MusicLibrarySearch.albumGroups(from: tracks)
            let page = try await PaletteMusicResults.filter(groups, query: "frozen", limit: 10)
            let reference = MusicLibrarySearch.search(tracks, query: "frozen", limit: 10)
            check(page.search == reference && page.items.first?.children.first?.title == "Frozen",
                  "后台筛选沿用专辑分组，匹配曲目和顺序不变")
            if case .playMusic(let urls, let start, _) = page.items.first?.children.first?.command {
                check(urls.count == 4 && start == 1, "匹配单曲保留整张专辑中的原始位置")
            } else {
                check(false, "匹配单曲保留整张专辑中的原始位置")
            }
            try await testCandidateLimit()
        } catch {
            check(false, "面板异步组件测试", error.localizedDescription)
        }
    }

    private static func testMusicScanCancellation(_ tracks: [MusicTrack]) async {
        actor Probe {
            var scans = 0
            var interrupted = false

            func read(_ tracks: [MusicTrack]) async -> [MusicTrack] {
                scans += 1
                if scans == 1 {
                    do { try await Task.sleep(for: .seconds(1)) }
                    catch { interrupted = true; return [] }
                }
                return tracks
            }
        }
        let probe = Probe()
        let index = MusicLibraryIndex(scan: { await probe.read(tracks) })
        let first = Task { await index.tracks() }
        while await probe.scans == 0 { await Task.yield() }
        first.cancel()
        let cancelled = await first.value
        let stopped = await probe.interrupted
        check(stopped && cancelled.isEmpty, "关闭音乐库时停止无人等待的扫描")
        let second = await index.tracks()
        let cached = await index.tracks()
        let scans = await probe.scans
        check(second == tracks && cached == tracks && scans == 2, "重开音乐库会重新扫描，成功后复用索引")
    }

    private static func testRequestReplacement() async {
        let request = PaletteRequest()
        var starts = 0
        var displayed: [String] = []
        let delayed = request.start(after: .seconds(1), willStart: { starts += 1 }, operation: { "waiting" }) { _ in
            displayed.append("waiting")
        }
        let latest = request.start(operation: { "latest" }) { result in
            if let text = try? result.get() { displayed.append(text) }
        }
        await delayed.value
        await latest.value
        check(starts == 0 && displayed == ["latest"] && !request.isPending, "连续输入时跳过已取消的等待和加载提示")

        // Resume the old provider only after its replacement has already completed.
        for fails in [false, true] {
            var paused: CheckedContinuation<Void, Never>?
            let old = request.start(operation: {
                await withCheckedContinuation { paused = $0 }
                if fails { throw AppError("late error") }
                return "late"
            }) { _ in displayed.append("late") }
            while paused == nil { await Task.yield() }
            let newer = request.start(operation: { "current" }) { _ in displayed.append("current") }
            await newer.value
            paused?.resume()
            await old.value
            check(displayed.last == "current" && !request.isPending,
                  fails ? "迟到的查询错误不会覆盖新结果" : "忽略取消信号的旧查询不会覆盖新结果")
        }
        let pending = request.start(after: .seconds(1), operation: { "closed" }) { _ in displayed.append("closed") }
        request.cancel()
        await pending.value
        check(displayed == ["latest", "current", "current"] && !request.isPending, "关闭或切换面板模式时取消待执行查询")
    }

    private static func testPaletteTriggers() {
        let node = WorkflowNode.keyword(" Go ", x: 0, y: 0)
        let other = WorkflowNode.keyword("go", requiresArgument: false, x: 0, y: 0)
        let fallback = WorkflowNode.defaultInput(x: 0, y: 0)
        let output = WorkflowNode.output(x: 1, y: 1)
        var first = Workflow(name: "first", nodes: [node, output],
                             edges: [WorkflowEdge(fromNodeID: node.id, toNodeID: output.id)])
        let second = Workflow(name: "second", nodes: [other, fallback])
        let index = PaletteTriggerIndex([first, second])
        check(QueryEngine.parse("gO", index: index) == .workflowHelp(workflowID: first.id, triggerID: node.id) &&
              QueryEngine.parse("GO text", index: index) == .workflowQuery(workflowID: first.id, triggerID: node.id, input: "text"),
              "同名关键词按工作流顺序匹配，忽略前后空白和大小写")
        first.enabled = false
        let updated = PaletteTriggerIndex([first, second])
        check(QueryEngine.parse("go text", index: updated) == .runWorkflowCommand(workflowID: second.id, triggerID: other.id, typedArgument: "") &&
              QueryEngine.parse("words", index: updated) == .runWorkflowCommand(workflowID: second.id, triggerID: fallback.id, typedArgument: "words"),
              "更新触发器索引后跳过已停用工作流并保留默认回退")
        let config = AppConfig()
        check(QueryEngine.suggestions(for: .fileSearch("item"), config: config, workflows: []) == nil &&
              QueryEngine.suggestions(for: .defaultSearch("item"), config: config, workflows: [])?.count == 3,
              "普通搜索直接返回建议，文件查询交给异步任务")
    }

    private static func testPaletteLayout() {
        let cache = PaletteLayoutCache()
        let long = ResultItem(title: String(repeating: "测量标题 ", count: 45), subtitle: "细节")
        func height(_ item: ResultItem, _ width: CGFloat, _ count: Int) -> CGFloat {
            cache.metrics(row: 0, item: item, width: width, expanded: true,
                          count: count, loading: false, message: nil).cellHeight
        }
        let wide = height(long, 760, 0)
        let narrow = height(long, 360, 0)
        let expanded = height(long, 360, 2)
        check(narrow > wide && expanded > narrow, "面板变窄和展开子项时重新测量对应行")
        let width = cache.preferredWidth(for: [long], limit: 912)
        cache.reset()
        let short = ResultItem(title: "短")
        check(height(short, 360, 2) < expanded && width == 912 && cache.preferredWidth(for: [short], limit: 912) < width,
              "替换结果后清空行高和面板宽度缓存")
    }

    private static func testCandidateLimit() async throws {
        func lines(_ script: String, limit: Int) async throws -> String {
            try await WorkflowProcess.run(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", script],
                environment: [:], currentDirectory: FileManager.default.temporaryDirectory,
                timeout: 3, maxOutputLines: limit)
        }
        let prefix = try await lines(#"printf '一\n二  \n三\n'; sleep 5"#, limit: 2)
        check(prefix == "一\n二  ", "文件搜索达到候选上限后停止进程，保留文件名末尾空格")
        let short = try await lines(#"printf 'a\nb '"#, limit: 3)
        check(short == "a\nb ", "不足候选上限时保留最后一条没有换行的记录")
    }
}
