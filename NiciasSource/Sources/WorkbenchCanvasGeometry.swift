import Foundation

// MARK: - Canvas constants & helpers

let cardWidth: CGFloat = 170
let cardHeight: CGFloat = 74
let canvasWidth: CGFloat = 2800
let canvasHeight: CGFloat = 1800

/// Drawing, edge buttons and hit testing all use the same Bézier curve.
struct WorkbenchWire {
    let from: CGPoint
    let to: CGPoint
    let c1: CGPoint
    let c2: CGPoint

    init(from: CGPoint, to: CGPoint) {
        self.from = from
        self.to = to
        let dx = max(60, abs(to.x - from.x) * 0.5)
        c1 = CGPoint(x: from.x + dx, y: from.y)
        c2 = CGPoint(x: to.x - dx, y: to.y)
    }

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let x = u*u*u*from.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*to.x
        let y = u*u*u*from.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*to.y
        return CGPoint(x: x, y: y)
    }

    func distance(to point: CGPoint) -> CGFloat {
        var prev = from
        var best = CGFloat.greatestFiniteMagnitude
        let steps = 28
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let cur = self.point(at: t)
            let vx = cur.x - prev.x
            let vy = cur.y - prev.y
            let len2 = vx*vx + vy*vy
            let proj: CGFloat
            if len2 <= 0.001 { proj = 0 } else {
                proj = max(0, min(1, ((point.x - prev.x)*vx + (point.y - prev.y)*vy) / len2))
            }
            let px = prev.x + proj*vx
            let py = prev.y + proj*vy
            best = min(best, hypot(point.x - px, point.y - py))
            prev = cur
        }
        return best
    }

}

/// Constrain a whole group once, so cards stay the same distance apart at canvas edges.
enum WorkbenchDrag {
    static func offsets(nodes: [WorkflowNode], selected: Set<UUID>, translation: CGSize) -> [UUID: CGSize] {
        var bounds = CGRect.null
        for node in nodes where selected.contains(node.id) {
            bounds = bounds.union(CGRect(x: node.x, y: node.y, width: cardWidth, height: cardHeight))
        }
        guard !bounds.isNull else { return [:] }
        let delta = CGSize(width: min(max(translation.width, -bounds.minX), canvasWidth - bounds.maxX),
                           height: min(max(translation.height, -bounds.minY), canvasHeight - bounds.maxY))
        return Dictionary(uniqueKeysWithValues: selected.map { ($0, delta) })
    }
}
