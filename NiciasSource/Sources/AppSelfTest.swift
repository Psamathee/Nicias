import AppKit

@MainActor
private final class TestHotKeys: HotKeyBackend {
    var active: [HotKeyChord: UInt32] = [:]
    var registrations = 0
    var removals = 0
    var blocked: HotKeyChord?

    func register(_ chord: HotKeyChord, id: UInt32) throws {
        registrations += 1
        guard chord != blocked, active[chord] == nil else { throw AppError("快捷键占用") }
        active[chord] = id
    }

    func unregister(_ id: UInt32) {
        removals += 1
        active = active.filter { $0.value != id }
    }

    func shutdown() { active.removeAll() }
}

extension SelfTest {
    static func testAppLifecycle() async {
        testHotkeys()
        testScreenshotShortcuts()
        testBuiltInSettings()
        testEditableHotkeys()
        testDoubleTap()
        testPermissionWatch()
        testPermissionGuide()
        testTriggerRequirements()
        await testShutdown()
    }

    private static func testScreenshotShortcuts() {
        let backend = TestHotKeys()
        let manager = HotKeyManager(backend: backend)
        let key = KeyCombo(keyCode: 19, modifiers: 4096, label: "2")
        let trigger = WorkflowNode.hotkey(key, x: 0, y: 0)
        let capture = WorkflowNode.action(.screenshot, x: 0, y: 0)
        let flow = Workflow(name: "OCR", nodes: [trigger, capture],
                            edges: [WorkflowEdge(fromNodeID: trigger.id, toNodeID: capture.id)])
        var duplicate = flow
        duplicate.id = UUID()
        duplicate.sortOrder = flow.sortOrder + 1
        let flows = [duplicate, flow]
        let plan = HotKeyPlan(config: AppConfig(), workflows: flows)
        func states() -> [ScreenshotShortcut.State] {
            manager.screenshotShortcuts(config: AppConfig(), workflows: flows).map(\.state)
        }
        backend.blocked = HotKeyChord(key)
        _ = manager.apply(plan)
        check(states() == [.unavailable], "同一截图按键只显示一次，保留系统注册错误")
        let row = manager.screenshotShortcuts(config: AppConfig(), workflows: flows).first
        check(row?.duplicates == 1 && row?.workflow.contains(String(flow.id.uuidString.prefix(8))) == true,
              "重复截图键合并到优先级最高的工作流")
        backend.blocked = nil
        _ = manager.apply(plan)
        check(states() == [.registered] && backend.removals == 0, "重试只补注册缺失的截图键")
        var received: HotkeyTarget?
        manager.onPress = { received = $0 }
        if let id = backend.active[HotKeyChord(key)] { manager.receive(id) }
        check(received == .workflow(workflowID: flow.id, triggerID: trigger.id), "⌃2 指向优先级最高的截图工作流")
        manager.shutdown()
        check((try? ScreenshotCapture.checkSelection(exitCode: 1, stderr: "", bytes: 0)) == false,
              "退出框选仍视为取消")
        check((try? ScreenshotCapture.checkSelection(exitCode: 1, stderr: "denied", bytes: 0)) == nil,
              "系统截图报错不再显示为已取消")
        check((try? ScreenshotCapture.checkSelection(exitCode: 0, stderr: "", bytes: 42)) == true,
              "系统截图成功并生成非空文件")
    }

    private static func testHotkeys() {
        let backend = TestHotKeys()
        let manager = HotKeyManager(backend: backend)
        var received: [HotkeyTarget] = []
        manager.onPress = { received.append($0) }
        let config = AppConfig()
        let original = HotKeyChord(.mainPalette)
        let key = KeyCombo(keyCode: 12, modifiers: KeyCombo.mainPalette.modifiers, label: "Q")
        let trigger = WorkflowNode.hotkey(key, x: 0, y: 0)
        var workflow = Workflow(name: "测试", nodes: [trigger])
        func plan() -> HotKeyPlan { HotKeyPlan(config: config, workflows: [workflow]) }
        let errors = manager.apply(plan())
        guard let mainID = backend.active[original], let workflowID = backend.active[HotKeyChord(key)] else {
            check(false, "注册主面板和工作流快捷键")
            return
        }
        check(errors.isEmpty && backend.active.count == 3, "注册主面板、音乐库与工作流快捷键")
        workflow.name = "更名"
        workflow.sortOrder = 42
        workflow.nodes[0].hotkey?.label = "另一个键名"
        _ = manager.apply(plan())
        check(backend.registrations == 3 && backend.removals == 0, "更名、排序或按键显示文字变化不重新注册")
        workflow.nodes.append(.prompt(hotkey: key, x: 0, y: 0))
        check(manager.apply(plan()).count == 1 && backend.registrations == 3, "显示文字不同的相同组合键仍然冲突")
        workflow.nodes[0].enabled = false
        _ = manager.apply(plan())
        manager.receive(workflowID)
        if let current = backend.active[HotKeyChord(key)] { manager.receive(current) }
        check(received == [.workflow(workflowID: workflow.id, triggerID: workflow.nodes[1].id)] &&
              backend.removals == 1 && backend.registrations == 4, "重绑只更新对应按键，过期事件不触发新流程")

        var saved: AppConfig?
        func save(_ key: KeyCombo, fail: Bool = false) -> Bool {
            do {
                _ = try manager.saveSettings(AppConfig(mainHotkey: key), replacing: config, workflows: [workflow]) {
                    if fail { throw AppError("模拟写入失败") }
                    saved = $0
                }
                return true
            } catch { return false }
        }
        let before = backend.active
        check(!save(.musicLibrary) && !save(key) && saved == nil && backend.active == before,
              "主快捷键与音乐库或工作流冲突时拒绝保存")
        var replacement = key
        replacement.keyCode = 13
        replacement.label = "W"
        backend.blocked = HotKeyChord(replacement)
        check(!save(replacement) && saved == nil && backend.active == before, "系统拒绝新快捷键时保留原键与原设置")
        backend.blocked = nil
        check(!save(replacement, fail: true) && saved == nil && backend.active == before, "配置写入失败后释放预留键")
        check(save(replacement) && saved?.mainHotkey == replacement && backend.active[original] == nil &&
              backend.active.count == 3, "保存成功后再释放原键")
        received.removeAll()
        manager.receive(mainID)
        if let current = backend.active[HotKeyChord(replacement)] { manager.receive(current) }
        check(received == [.palette], "只响应新主键")
        manager.shutdown()
        manager.shutdown()
        check(backend.active.isEmpty && manager.onPress == nil, "重复关闭安全，清除快捷键与回调")
    }

    private static func testEditableHotkeys() {
        let backend = TestHotKeys()
        let manager = HotKeyManager(backend: backend)
        let original = AppConfig()
        let main = KeyCombo(keyCode: 12, modifiers: KeyCombo.mainPalette.modifiers, label: "Q")
        let music = KeyCombo(keyCode: 13, modifiers: KeyCombo.mainPalette.modifiers, label: "W")
        let reserved = KeyCombo(keyCode: 14, modifiers: KeyCombo.mainPalette.modifiers, label: "E")
        let flows = [Workflow(name: "快捷键", nodes: [.hotkey(reserved, x: 0, y: 0)])]
        _ = manager.apply(HotKeyPlan(config: original, workflows: flows))
        defer { manager.shutdown() }
        var saved = original
        func save(_ config: AppConfig, fail: Bool = false) -> Bool {
            do {
                _ = try manager.saveSettings(config, replacing: saved, workflows: flows) {
                    if fail { throw AppError("写入失败") }
                    saved = $0
                }
                return true
            } catch { return false }
        }
        let before = backend.active
        var draft = original
        draft.mainHotkey = main
        draft.builtIns.musicHotkey = main
        check(!save(draft) && backend.active == before, "主面板与音乐库不能共用快捷键")
        draft.builtIns.musicHotkey = reserved
        check(!save(draft) && backend.active == before, "音乐库热键与工作流冲突时释放已预留的主键")
        draft.builtIns.musicHotkey = music
        backend.blocked = HotKeyChord(music)
        check(!save(draft) && saved == original && backend.active == before, "第二个快捷键被系统占用时两个设置一起回退")
        backend.blocked = nil
        check(!save(draft, fail: true) && backend.active == before, "写入失败时同时撤销两个新快捷键")
        var bad = draft
        bad.builtIns.results[0].template = "invalid"
        check(!save(bad) && backend.active == before && saved == original, "无效的默认搜索不会改动热键或保存设置")
        check(save(draft) && backend.active[HotKeyChord(music)] != nil &&
              backend.active[HotKeyChord(.musicLibrary)] == nil, "保存自定义音乐库快捷键后注销原组合键")
        let steady = backend.active
        draft.mainHotkey = music
        draft.builtIns.musicHotkey = main
        var received: [HotkeyTarget] = []
        manager.onPress = { received.append($0) }
        let swapped = save(draft)
        if let id = steady[HotKeyChord(main)] { manager.receive(id) }
        if let id = steady[HotKeyChord(music)] { manager.receive(id) }
        check(swapped && backend.active == steady && received == [.musicLibrary, .palette], "两个应用快捷键可在同一次保存中互换")
        draft.builtIns.musicEnabled = false
        check(save(draft) && backend.active[HotKeyChord(main)] == nil && saved.builtIns.musicHotkey == main,
              "关闭音乐库释放快捷键并记住选择")
        draft.builtIns.musicEnabled = true
        check(save(draft) && backend.active[HotKeyChord(main)] != nil, "重新开启音乐库恢复自定义热键")
        draft.builtIns.musicHotkey = nil
        check(save(draft) && saved.builtIns.musicEnabled && backend.active[HotKeyChord(main)] == nil,
              "单独清除音乐快捷键不关闭音乐库")
    }

    private static func testDoubleTap() {
        let right = WorkflowNode.doubleTap(x: 0, y: 0)
        var either = WorkflowNode.doubleTap(x: 0, y: 0)
        either.option = DoubleTapKey.option.rawValue
        var flow = Workflow(name: "双击", nodes: [right, either])
        let plan = HotKeyPlan(config: AppConfig(), workflows: [flow])
        check(plan.doubleTaps[.optionRight] == .workflow(workflowID: flow.id, triggerID: right.id) &&
              plan.doubleTaps[.optionLeft] == .workflow(workflowID: flow.id, triggerID: either.id),
              "双击 Option 按优先顺序分别匹配左右键")
        flow.enabled = false
        check(HotKeyPlan(config: AppConfig(), workflows: [flow]).doubleTaps.isEmpty, "停用的工作流无需监听双击")
        var gesture = DoubleTapGesture()
        @discardableResult
        func event(_ code: UInt16, _ time: Double, _ flags: CGEventFlags = []) -> DoubleTapKey? {
            gesture.receive(type: .flagsChanged, code: code, flags: flags, time: time)
        }
        event(58, 0, .maskAlternate)
        event(58, 0.1)
        check(event(58, 0.2, .maskAlternate) == nil && event(58, 0.3) == .optionLeft, "第二次松开才确认双击")
        event(58, 0.4, .maskAlternate)
        check(event(58, 0.5) == nil, "连续三击只触发一次")
        event(58, 0.6, .maskAlternate)
        _ = gesture.receive(type: .keyDown, code: 12, flags: .maskAlternate, time: 0.7)
        check(event(58, 0.8) == nil, "第二次按键用于组合快捷键时取消双击")
        event(58, 1, .maskAlternate)
        event(58, 1.1)
        event(61, 1.2, .maskAlternate)
        check(event(61, 1.3) == nil, "左右 Option 混按不算双击")
        event(61, 2, .maskAlternate)
        check(event(61, 2.1) == nil, "两次按键间隔过长不触发")
        event(61, 2.2, .maskAlternate)
        check(event(61, 2.3) == .optionRight, "超时后可重新双击")
    }

    private static func testPermissionWatch() {
        var checks = 0
        var trusted = false
        var listening = false
        var canStart = false
        var warnings = 0
        var starts = 0
        var stops = 0
        let watch = DoubleTapWatch(trusted: { checks += 1; return trusted },
                                   running: { listening },
                                   start: { starts += 1; listening = canStart; return listening },
                                   stop: { stops += 1; listening = false }, warning: { warnings += 1 })
        watch.update(needed: false)
        watch.refresh()
        check(!watch.isWatching && checks == 0, "未启用双击时无权限轮询")
        watch.update(needed: true)
        check(watch.isWatching && starts == 0, "缺少授权时不创建监听")
        trusted = true
        watch.refresh()
        watch.refresh()
        check(starts == 2 && warnings == 1, "监听启动失败可重试，连续失败只提示一次")
        canStart = true
        watch.refresh()
        watch.update(needed: true)
        check(listening && starts == 3, "恢复授权后自动启动且不重复安装")
        trusted = false
        listening = false // System disabled the event source before the permission check.
        watch.refresh()
        watch.refresh()
        check(stops == 1, "撤销授权时即使系统已禁用监听，也会释放端口且只清理一次")
        trusted = true
        watch.refresh()
        watch.update(needed: false)
        let lastCheck = checks
        watch.refresh()
        check(!watch.isWatching && !listening && checks == lastCheck, "停用最后一个双击触发器时回收计时器和监听")
        var policy = PermissionPromptPolicy(enabled: true)
        check(policy.shouldRequest(.accessibility) && !policy.shouldRequest(.accessibility) &&
              policy.shouldRequest(.screenRecording) && !policy.shouldRequest(.screenRecording),
              "自动授权请求按权限种类去重")
        var muted = PermissionPromptPolicy(enabled: false)
        check(!muted.shouldRequest(.screenRecording) && !muted.shouldRequest(.accessibility), "静默模式禁止自动弹出权限请求")
    }

    private static func testPermissionGuide() {
        var now = 0.0
        var prompts = 0
        var requests: [PermissionKind] = []
        var opened: [PermissionKind] = []
        let guide = PermissionGuide(policy: PermissionPromptPolicy(enabled: true), uptime: { now },
            confirm: { _ in prompts += 1; return prompts > 1 },
            request: { requests.append($0) }, open: { opened.append($0) })
        check(guide.actionTitle(for: .screenRecording) == "请求授权", "首次可请求录屏")
        guide.offer(.screenRecording)
        guide.offer(.screenRecording)
        guide.offer(.accessibility)
        check(prompts == 0 && requests == [.screenRecording] && opened.isEmpty,
              "首次截图只请求系统授权，连续触发其他权限不叠窗")
        check(guide.actionTitle(for: .screenRecording) == "重新申请", "请求后保留显式重试入口")
        now += 3
        guide.offer(.screenRecording)
        check(prompts == 1 && requests.count == 1 && opened.isEmpty, "拒绝后的引导可取消，不重发系统请求")
        now += 3
        guide.offer(.screenRecording)
        check(prompts == 2 && requests.count == 1 && opened == [.screenRecording],
              "再次触发截图只显示一个设置引导")
        now += 3
        guide.manage(.accessibility, granted: false)
        check(prompts == 2 && requests == [.screenRecording, .accessibility] && opened == [.screenRecording],
              "从菜单或设置申请辅助功能，不抢先打开设置")
        now += 3
        guide.manage(.accessibility, granted: false)
        check(prompts == 2 && opened.last == .accessibility && requests.count == 2,
              "用户再次点击权限按钮直接进入设置")
        now += 3
        guide.offer(.musicAutomation)
        check(prompts == 2 && opened.count == 2 && requests.count == 2,
              "首次音乐授权被拒绝时不紧接着弹窗")
        now += 3
        guide.offer(.musicAutomation)
        check(prompts == 3 && opened.last == .musicAutomation && requests.count == 2,
              "再次操作可进入自动化设置，不重放音乐操作")
        now += 3
        guide.manage(.screenRecording, granted: true)
        check(prompts == 3 && opened.last == .screenRecording && requests.count == 2,
              "已授权时菜单直达设置")
        let beforeRetry = opened
        guide.requestAccess(.screenRecording)
        guide.requestAccess(.accessibility)
        guide.requestAccess(.musicAutomation)
        check(requests.suffix(3) == [.screenRecording, .accessibility, .musicAutomation] &&
              opened == beforeRetry && prompts == 3, "重新申请不会只跳到设置或叠加确认框")
        check(PermissionKind.screenRecording.anchor == "Privacy_ScreenCapture" &&
              PermissionKind.accessibility.anchor == "Privacy_Accessibility" &&
              PermissionKind.musicAutomation.anchor == "Privacy_Automation", "三类权限的设置链接")
        let muted = PermissionGuide(policy: PermissionPromptPolicy(enabled: false),
            confirm: { _ in prompts += 1; return true }, request: { requests.append($0) }, open: { opened.append($0) })
        let before = prompts
        let previousRequests = requests
        muted.offer(.screenRecording)
        muted.requestAccess(.musicAutomation)
        check(prompts == before && requests == previousRequests && opened == beforeRetry, "静默运行不触发系统请求或窗口")
    }

    private static func testTriggerRequirements() {
        let trigger = WorkflowNode.quick(x: 0, y: 0)
        var copy = WorkflowNode.action(.copyToClipboard, x: 0, y: 0)
        copy.passThrough = false
        let screenshot = WorkflowNode.action(.screenshot, x: 0, y: 0)
        let output = WorkflowNode.output(x: 0, y: 0)
        var flow = Workflow(name: "权限预检", nodes: [trigger, copy, screenshot, output], edges: [
            WorkflowEdge(fromNodeID: trigger.id, toNodeID: copy.id),
            WorkflowEdge(fromNodeID: copy.id, toNodeID: screenshot.id, inputSource: EdgeInputSource.selection.rawValue),
            WorkflowEdge(fromNodeID: screenshot.id, toNodeID: output.id)
        ])
        func requirements() -> WorkflowGraph.TriggerRequirements {
            WorkflowGraph(flow).requirements(from: trigger.id)
        }
        let stopped = requirements()
        check(!stopped.selection && !stopped.screenshot && !stopped.palette, "终止复制分支后不多申请权限或唤出面板")
        flow.nodes[1].enabled = false
        let forwarded = requirements()
        check(forwarded.selection && forwarded.screenshot && forwarded.palette, "禁用的卡片透传，保留下游权限需求")
        flow.edges.insert(WorkflowEdge(fromNodeID: trigger.id, toNodeID: screenshot.id), at: 0)
        check(!requirements().selection, "汇合节点跳过的第二条连线不读取选中文本")
        flow.nodes[2].enabled = false
        check(!requirements().screenshot, "停用的截图卡片不申请录屏权限")
    }

    private static func testShutdown() async {
        let tasks = AppTasks()
        var fired = false
        tasks.run(after: .seconds(30)) { fired = true }
        tasks.run { fired = true }
        let pending = tasks.shutdown()
        tasks.run { fired = true }
        let wait = TerminationWait()
        await withCheckedContinuation { reply in
            wait.start(pending) { reply.resume() }
        }
        check(pending.count == 2 && pending.allSatisfy(\.isCancelled) && !fired && tasks.count == 0 &&
              tasks.shutdown().isEmpty, "退出取消延时和排队操作，拒绝新任务")
        let running = AppTasks()
        var interrupted = false
        await withCheckedContinuation { started in
            running.run {
                started.resume()
                do { try await Task.sleep(for: .seconds(30)) }
                catch is CancellationError { interrupted = true }
                catch {}
            }
        }
        let active = running.shutdown()
        await withCheckedContinuation { reply in
            wait.start(active) { reply.resume() }
        }
        check(interrupted && active.count == 1, "已运行的任务先处理取消再完成退出")

        let request = PaletteRequest()
        for _ in 0..<2 {
            request.start(after: .seconds(30), operation: { true }, completion: { _ in fired = true })
        }
        let closing = request.shutdown()
        for task in closing { await task.value }
        check(closing.count == 2 && request.shutdown().isEmpty && !fired, "退出等待已替换的面板请求完成清理")

        let slow = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
        var replies = 0
        await withCheckedContinuation { reply in
            wait.start([slow], timeout: .milliseconds(5)) {
                replies += 1
                if replies == 1 { reply.resume() }
            }
        }
        slow.cancel()
        await slow.value
        await Task.yield()
        check(replies == 1, "退出等待超时后，迟到的任务不会重复回复")
        do {
            let result = try await WorkflowProcess.capture(executable: URL(fileURLWithPath: "/bin/zsh"),
                                                           arguments: ["-fc", "printf out; printf err >&2; exit 7"])
            check(result.exitCode == 7 && result.stdout == "out" && result.stderr == "err",
                  "系统工具保留退出码并分别排空标准输出和错误")
        } catch {
            check(false, "系统工具退出状态", error.localizedDescription)
        }
    }
}
