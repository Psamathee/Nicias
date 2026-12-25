import SwiftUI

struct DefaultResultsSettings: View {
    @Binding var settings: BuiltInSettings
    @Binding var confirmsReset: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("默认结果").font(.title3.weight(.semibold))
                Spacer()
                Button("恢复默认顺序和内容") { confirmsReset = true }
                    .confirmationDialog("恢复为 Bing、Google 和本地文件？", isPresented: $confirmsReset) {
                        Button("恢复默认结果", role: .destructive) { settings.results = SearchRow.defaults }
                    } message: {
                        Text("会替换当前列表。点击保存后生效。")
                    }
                Menu {
                    ForEach(SearchPreset.allCases) { preset in
                        Button(preset.rawValue) { settings.results.append(preset.row()) }
                    }
                    Divider()
                    Button("自定义搜索…") { settings.results.append(SearchRow()) }
                } label: {
                    Label("添加搜索", systemImage: "plus")
                }
                .fixedSize()
            }
            Text("普通输入未命中工作流时，按下方顺序显示启用的结果。回车执行第一项。")
                .foregroundStyle(.secondary)
            Text("在搜索网址中用 {query} 表示输入的文字。选择预设可直接替换这一行。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach($settings.results) { $row in
                            let index = settings.results.firstIndex { $0.id == row.id } ?? 0
                            SearchRowEditor(row: $row, number: index + 1, count: settings.results.count,
                                            filesEnabled: settings.fileSearchEnabled,
                                            move: { settings.move(row.id, by: $0) },
                                            remove: {
                                                let id = row.id
                                                settings.results.removeAll { $0.id == id }
                                            })
                            .id(row.id)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.trailing, 12)
                }
                .onChange(of: settings.results.count) { _ in
                    if let last = settings.results.last { scroll.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

private struct SearchRowEditor: View {
    @Binding var row: SearchRow
    let number: Int
    let count: Int
    let filesEnabled: Bool
    let move: (Int) -> Void
    let remove: () -> Void

    private var available: Bool { row.kind == .web || filesEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 22)
                Image(systemName: row.kind == .web ? "globe" : "folder")
                    .foregroundStyle(Color.accentColor)
                if row.kind == .web {
                    TextField("搜索名称", text: $row.name)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 200)
                    Menu("预设") {
                        ForEach(SearchPreset.allCases) { preset in
                            Button(preset.rawValue) {
                                row = preset.row(id: row.id, enabled: row.enabled)
                            }
                        }
                    }
                    .fixedSize()
                } else {
                    Text("本地文件").fontWeight(.medium)
                }
                Spacer()
                Button { move(-1) } label: { Image(systemName: "chevron.up") }
                    .help("上移").accessibilityLabel("上移").disabled(number == 1)
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .help("下移").accessibilityLabel("下移").disabled(number == count)
                if row.kind == .web {
                    Button(action: remove) { Image(systemName: "trash") }
                        .help("移除搜索").accessibilityLabel("移除搜索")
                }
                Toggle("显示这一行", isOn: $row.enabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(!available).help("显示这一行")
            }
            if row.kind == .web {
                TextField("https://www.baidu.com/s?wd={query}", text: $row.template)
                    .font(.system(.body, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                if row.enabled, let message = row.validationMessage {
                    Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.orange).font(.caption)
                }
            } else {
                Text(filesEnabled ? "用 Spotlight 展开文件列表。隐藏此行后仍可输入 find 搜索。"
                                  : "文件搜索已关闭。可在「通用」里重新开启。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.09)))
    }
}
