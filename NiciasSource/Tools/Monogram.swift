import CoreGraphics

enum Brand {
    static let ink = 0x29353A
    static let paper = 0xF6EFDF
    static let cinnabar = 0xB55743
}

extension CGContext {
    // A 600-unit, top-down drawing grid. Two half-turns of the same stroke
    // make the scroll ends. The feather is a hole, also in the menu template.
    func drawMonogram(center: CGPoint, side: CGFloat, ink: Int, small: Bool, seal: Bool = true) {
        saveGState()
        defer { restoreGState() }
        translateBy(x: center.x, y: center.y)
        scaleBy(x: side / 600, y: -side / 600)
        translateBy(x: -300, y: -300)
        let path = CGMutablePath()
        func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
        func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
            path.addCurve(to: CGPoint(x: c, y: d), control1: CGPoint(x: x, y: y), control2: CGPoint(x: a, y: b))
        }
        path.move(to: CGPoint(x: 150, y: 94))
        for turn in [false, true] {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                turn ? CGPoint(x: 600 - x, y: 600 - y) : CGPoint(x: x, y: y)
            }
            let stem: CGFloat = small ? 400 : 420
            let edge: CGFloat = small ? 478 : 472
            let serif: CGFloat = small ? 121 : 105
            path.addCurve(to: p(274, 154), control1: p(210, 94), control2: p(236, 113))
            path.addLine(to: p(stem, stem - 103))
            path.addLine(to: p(stem, 182))
            path.addCurve(to: p(362, serif), control1: p(stem, 137), control2: p(395, serif + 8))
            path.addLine(to: p(362, 94))
            path.addLine(to: p(519, 94))
            path.addLine(to: p(519, serif))
            path.addCurve(to: p(edge, 182), control1: p(484, serif + 10), control2: p(edge, 137))
            if small {
                path.addLine(to: p(edge, 421))
                path.addCurve(to: p(521, 462), control1: p(501, 421), control2: p(521, 437))
            } else {
                path.addLine(to: p(edge, 419))
                path.addCurve(to: p(482, 486), control1: p(436, 434), control2: p(443, 490))
                path.addCurve(to: p(464, 451), control1: p(466, 483), control2: p(458, 469))
                path.addCurve(to: p(521, 462), control1: p(473, 421), control2: p(521, 428))
            }
            path.addCurve(to: p(450, 506), control1: p(521, 492), control2: p(489, 506))
        }
        path.closeSubpath()

        // Swept quill. Omit the barbs and open the counter at Finder list sizes.
        if small {
            path.move(to: CGPoint(x: 146, y: 146))
            curve(184, 218, 349, 169, 451, 454)
            curve(392, 378, 231, 418, 146, 146)
        } else {
            path.move(to: CGPoint(x: 156, y: 140))
            curve(177, 220, 250, 179, 306, 265)
            line(290, 226)
            curve(389, 279, 409, 362, 444, 460)
            curve(411, 371, 315, 416, 219, 290)
            line(281, 311)
            curve(183, 255, 168, 201, 156, 140)
        }
        path.closeSubpath()
        addPath(path)
        setFillColor(color(ink))
        fillPath(using: .evenOdd)
        if seal {
            let stamp = small ? CGRect(x: 481, y: 511, width: 62, height: 62)
                              : CGRect(x: 493, y: 513, width: 55, height: 55)
            addPath(CGPath(roundedRect: stamp, cornerWidth: 5, cornerHeight: 5, transform: nil))
            setFillColor(color(Brand.cinnabar))
            fillPath()
            if !small {
                // A single incised Greek meander in the seal.
                setStrokeColor(color(Brand.paper))
                setLineWidth(5)
                move(to: CGPoint(x: 504, y: 557))
                addLine(to: CGPoint(x: 504, y: 524))
                addLine(to: CGPoint(x: 537, y: 524))
                addLine(to: CGPoint(x: 537, y: 557))
                addLine(to: CGPoint(x: 515, y: 557))
                addLine(to: CGPoint(x: 515, y: 535))
                addLine(to: CGPoint(x: 526, y: 535))
                addLine(to: CGPoint(x: 526, y: 546))
                strokePath()
            }
        }
    }
}
