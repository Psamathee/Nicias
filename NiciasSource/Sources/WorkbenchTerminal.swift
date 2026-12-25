import SwiftUI

struct WorkbenchTerminal: View {
    @ObservedObject var model: WorkbenchModel
    @ObservedObject private var logStore = NiciasLog.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal.fill").foregroundColor(.green)
                Text("Terminal").font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text("调试与运行日志").font(.caption2).foregroundColor(.secondary)
                Spacer()
                Button {
                    logStore.debugEnabled.toggle()
                    logStore.info(logStore.debugEnabled ? "Debug 模式已开启（显示卡片级详细日志）" : "Debug 模式已关闭（只显示运行与错误日志）")
                } label: {
                    Label(logStore.debugEnabled ? "Debug：已开启" : "开启 Debug", systemImage: "ladybug.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .tint(logStore.debugEnabled ? .green : .accentColor)
                .help("开启后显示卡片输入输出摘要、连线来源等，可能包含剪贴板或选中文字")
                Button {
                    model.editEnvironment()
                } label: {
                    Label("编辑环境变量", systemImage: "key.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(model.selectedID == nil)
                .help("编辑当前 workflow 的固定环境变量（整个 flow 内所有脚本都能读取；单条线参数请在连线上设置）")
                Button {
                    logStore.clear()
                } label: {
                    Label("清空", systemImage: "trash").font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Button {
                    model.terminalExpanded.toggle()
                } label: {
                    Image(systemName: model.terminalExpanded ? "chevron.down" : "chevron.up")
                }
                .buttonStyle(.borderless)
                .help(model.terminalExpanded ? "收起 Terminal" : "展开 Terminal")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: NSColor(calibratedWhite: 0.14, alpha: 1)))

            if model.terminalExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let visible = logStore.visibleEntries
                            if visible.isEmpty {
                                Text("暂无日志。触发 workflow 后会在这里显示运行日志；打开 Debug 可看到卡片级详细输出。")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.42))
                            }
                            ForEach(visible) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(entry.time).foregroundColor(.white.opacity(0.35))
                                    Text(entry.level.rawValue)
                                        .foregroundColor(levelColor(entry.level))
                                        .frame(width: 42, alignment: .leading)
                                    Text(entry.message)
                                        .foregroundColor(.white.opacity(0.88))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 128)
                    .background(Color(nsColor: NSColor(calibratedRed: 0.055, green: 0.065, blue: 0.085, alpha: 1)))
                    .onChange(of: logStore.entries.last?.id) { _ in
                        if let last = logStore.visibleEntries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: NSColor(calibratedWhite: 0.10, alpha: 1)))
        .foregroundColor(.white)
        .environment(\.colorScheme, .dark)
    }

    private func levelColor(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return .cyan
        case .info: return .green
        case .warn: return .yellow
        case .error: return .red
        }
    }
}
