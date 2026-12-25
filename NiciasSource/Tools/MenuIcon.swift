import CoreGraphics

func drawMenuIcon(scale: Int) -> CGImage {
    let ctx = bitmap(18 * scale)
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.drawMonogram(center: CGPoint(x: 9, y: 9), side: 22, ink: 0, small: true, seal: false)
    return ctx.makeImage()!
}
