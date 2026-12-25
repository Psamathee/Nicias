import CoreGraphics

// Continuous corners with a quiet flat section along each side.
func tile(inset: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let side = 1024 - 2 * inset
    let s = side / 824
    for quadrant in 0..<4 {
        let t = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(quadrant) * .pi / 2)
            .scaledBy(x: s, y: s).translatedBy(x: -412, y: -412)
        let start = CGPoint(x: 0, y: 300).applying(t)
        if quadrant == 0 { path.move(to: start) } else { path.addLine(to: start) }
        path.addCurve(to: CGPoint(x: 51, y: 51).applying(t),
                      control1: CGPoint(x: 0, y: 156).applying(t), control2: CGPoint(x: 0, y: 102).applying(t))
        path.addCurve(to: CGPoint(x: 300, y: 0).applying(t),
                      control1: CGPoint(x: 102, y: 0).applying(t), control2: CGPoint(x: 156, y: 0).applying(t))
    }
    path.closeSubpath()
    return path
}

func drawAppIcon(_ ctx: CGContext, small: Bool) {
    let inset: CGFloat = small ? 64 : 100
    let plate = tile(inset: inset)
    ctx.raised(plate, fill: Brand.ink, shadow: 0x101517, alpha: 0.32, drop: 14, blur: 24)
    ctx.edge(plate, color(0x000000, 0.14), width: 2)
    let side: CGFloat = small ? 899 : 824
    ctx.drawMonogram(center: CGPoint(x: 512, y: small ? 534 : 521), side: side, ink: Brand.paper, small: small)
}
