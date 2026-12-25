import Foundation

extension SelfTest {
    static func testBuiltInSettings() {
        do {
            let legacy = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"autoPaste":true}"#.utf8))
            check(legacy.autoPaste && legacy.mainHotkey == nil && legacy.builtIns == BuiltInSettings(),
                  "旧设置保留自动粘贴和已清除的主键，新增功能沿用默认值")
            let customized = try JSONDecoder().decode(AppConfig.self, from: Data(
                #"{"mainHotkey":{"keyCode":12,"modifiers":2048,"label":"Q"},"autoPaste":false}"#.utf8))
            check(customized.mainHotkey?.keyCode == 12 && customized.builtIns.activeMusicHotkey == .musicLibrary,
                  "旧版自定义主键迁移后保留音乐库默认键")
            var config = AppConfig()
            let query = "中文 C++ & 100%? #1/2"
            config.builtIns.results[0] = SearchPreset.baidu.row()
            let baidu = QueryEngine.defaultSearchItems(for: query, config: config)
            guard case .openURL(let url) = baidu.first?.command else {
                check(false, "百度预设生成网址")
                return
            }
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            check(baidu.count == 3 && baidu.first?.title.contains("百度") == true &&
                  parts?.host == "www.baidu.com" && parts?.path == "/s" &&
                  parts?.queryItems == [URLQueryItem(name: "wd", value: query)] &&
                  url.absoluteString.contains("C%2B%2B"), "百度替换第一行，中文、加号和特殊字符只编码一次")
            let custom = SearchRow(name: "站内", template: "https://example.org/x/{query}?source=n&text={query}#section")
            check(custom.url(for: "a/b +")?.absoluteString == "https://example.org/x/a%2Fb%20%2B?source=n&text=a%2Fb%20%2B#section",
                  "自定义搜索支持路径、多个占位符、固定参数和锚点")
            let invalid = ["file:///tmp/{query}", "https://{query}.example.org/", "https://www.baidu.com/",
                           "http://user@site/?q={query}", "broken{query}", "https://example.org/?q={input}"]
            check(invalid.allSatisfy { SearchRow(name: "测试", template: $0).validationMessage != nil },
                  "拒绝无效网址、缺失占位符和动态域名")
            config.builtIns.results.append(custom)
            let files = config.builtIns.results[2]
            config.builtIns.move(files.id, by: -2)
            config.builtIns.results[1].enabled = false
            let rows = QueryEngine.defaultSearchItems(for: query, config: config)
            check(rows.count == 3 && rows.first?.command == .expandFileSearch(query) && rows.last?.title.contains("站内") == true,
                  "本地文件可移动到第一行，隐藏的网页不占结果位置")
            config.builtIns.results[0].enabled = false
            check(QueryEngine.parse("find test", config: config) == .fileSearch("test") &&
                  QueryEngine.defaultSearchItems(for: query, config: config).count == 2,
                  "隐藏文件结果行仍可通过 find 搜索")
            config.builtIns.results[0].enabled = true
            config.builtIns.fileSearchEnabled = false
            let node = WorkflowNode.keyword("find", x: 0, y: 0)
            let wf = Workflow(name: "同名关键词", nodes: [node])
            check(QueryEngine.parse("find test", config: config, workflows: [wf]) ==
                  .runWorkflowCommand(workflowID: wf.id, triggerID: node.id, typedArgument: "test") &&
                  QueryEngine.defaultSearchItems(for: query, config: config).count == 2,
                  "关闭文件搜索让出 find 前缀并隐藏文件行")
            config.builtIns.calculatorEnabled = false
            check(QueryEngine.parse("2+3", config: config) == .defaultSearch("2+3"), "关闭计算器后算式进入普通搜索")
            config.builtIns.musicHotkey = nil
            let stored = try JSONEncoder().encode(config)
            let restored = try JSONDecoder().decode(AppConfig.self, from: stored)
            check(restored == config && restored.builtIns.musicHotkey == nil, "自定义结果、顺序、开关与清空的音乐快捷键可完整保存")
            for i in config.builtIns.results.indices { config.builtIns.results[i].enabled = false }
            check(QueryEngine.defaultSearchItems(for: "text", config: config).isEmpty &&
                  QueryEngine.parse("设置", config: config) == .command(.openSettings) &&
                  QueryEngine.parse("wb", config: config) == .command(.openWorkbench),
                  "全部隐藏时仍能打开设置和工作台")
        } catch {
            check(false, "内置设置与默认结果", error.localizedDescription)
        }
    }
}
