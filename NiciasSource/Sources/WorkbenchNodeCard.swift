import SwiftUI

// MARK: - Node card

private struct PortDot: View {
    let color: Color
    let active: Bool

    var body: some View {
        ZStack {
            if active {
                Circle().stroke(color.opacity(0.45), lineWidth: 5).frame(width: 30, height: 30)
            }
            Circle().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 19, height: 19)
            Circle().fill(color).frame(width: 13, height: 13)
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).frame(width: 19, height: 19)
        }
        .frame(width: 34, height: 34)
        .contentShape(Rectangle())
    }
}

struct NodeCardView: View {
    let node: WorkflowNode
    let selected: Bool
    let dragOffset: CGSize
    let isConnectSource: Bool
    let isConnectTarget: Bool
    let onSelect: () -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: (CGSize) -> Void
    let onPortDragChanged: (CGPoint) -> Void
    let onPortDragEnded: (CGPoint) -> Void
    let onCopy: () -> Void
    let onCut: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onDisconnectAll: () -> Void

    private var accent: Color { Color(nsColor: node.kind.category.tint) }

    var body: some View {
        let card = ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.05)))
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.18)).frame(width: 34, height: 34)
                    Image(systemName: node.displayIcon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(.primary)
                    Text(node.kind.summary(for: node))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isConnectTarget ? Color.green : (selected ? Color.accentColor : accent.opacity(0.38)),
                        lineWidth: selected || isConnectTarget ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(selected ? 0.26 : 0.16), radius: selected ? 9 : 4, x: 0, y: 2)
        .opacity(node.enabled ? 1 : 0.55)
        .onTapGesture { onSelect() }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
                .onChanged { value in onDragChanged(value.translation) }
                .onEnded { value in onDragEnded(value.translation) }
        )
        .contextMenu {
            Button("复制已选卡片  ⌘C") { onCopy() }
            Button("剪切已选卡片  ⌘X") { onCut() }
            Button("创建副本  ⌘D") { onDuplicate() }
            Divider()
            Button("断开已选卡片的所有连线") { onDisconnectAll() }
            Button("删除已选卡片  ⌫", role: .destructive) { onDelete() }
        }

        return card
            .overlay(alignment: .leading) {
                if node.kind.hasInput {
                    PortDot(color: isConnectTarget ? .green : Color(nsColor: .secondaryLabelColor), active: isConnectTarget)
                        .offset(x: -17)
                }
            }
            .overlay(alignment: .trailing) {
                if node.kind.hasOutput {
                    PortDot(color: isConnectSource ? .accentColor : accent, active: isConnectSource)
                        .offset(x: 17)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                                .onChanged { value in onPortDragChanged(value.location) }
                                .onEnded { value in onPortDragEnded(value.location) }
                        )
                        .help("按住拖到另一张卡片左侧圆点连线")
                }
            }
    }
}
