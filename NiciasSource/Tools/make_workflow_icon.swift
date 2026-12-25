import CoreGraphics

/// The archive shares the application's tile geometry. The paper-colored quill
/// exits the lower-left curl, so its shaft remains visible at Finder list sizes.
func drawWorkflowIcon(_ ctx: CGContext, small: Bool) {
    let inset: CGFloat = small ? 64 : 100
    let plate = tile(inset: inset)
    ctx.raised(plate, fill: Brand.paper, shadow: 0x181714, alpha: 0.26, drop: 14, blur: 24)
    ctx.edge(plate, color(Brand.ink, 0.18), width: small ? 12 : 3)

    // Design grid in points, origin at the top left.
    let scale = (1024 - inset * 2) / 600
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.translateBy(x: inset, y: 1024 - inset)
    ctx.scaleBy(x: scale, y: -scale)
    func move(_ x: CGFloat, _ y: CGFloat) { ctx.move(to: CGPoint(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { ctx.addLine(to: CGPoint(x: x, y: y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        ctx.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
    }

    // Rolled ends, rotated copies on opposing corners of the scroll.
    ctx.setFillColor(color(Brand.ink))
    move(61, 467)
    for _ in 0..<2 {
        line(61, 132)
        curve(61, 74, 178, 60, 178, 113)
        line(178, 153)
        curve(156, 157, 132, 158, 116, 153)
        line(116, 135)
        curve(159, 143, 177, 110, 147, 96)
        curve(108, 80, 57, 117, 78, 145)
        curve(145, 242, 430, -2, 527, 103)
        curve(536, 113, 539, 119, 539, 133)
        ctx.translateBy(x: 600, y: 600)
        ctx.scaleBy(x: -1, y: -1)
    }
    ctx.closePath()
    ctx.fillPath()

    ctx.setFillColor(color(Brand.paper))
    move(67, 515)
    curve(83, 477, 106, 443, 127, 416)
    if small {
        curve(183, 220, 358, 174, 506, 113)
        curve(472, 331, 254, 337, 146, 437)
    } else {
        curve(155, 314, 251, 223, 339, 171)
        line(308, 218)
        curve(361, 154, 434, 157, 506, 112)
        curve(493, 184, 456, 220, 377, 238)
        curve(406, 235, 436, 228, 462, 217)
        curve(422, 280, 358, 310, 272, 330)
        curve(320, 326, 353, 319, 382, 309)
        curve(311, 383, 193, 379, 131, 443)
    }
    line(81, 525)
    ctx.closePath()
    ctx.fillPath()

    ctx.setFillColor(color(Brand.ink))
    move(119, 429)
    curve(195, 308, 311, 223, 393, 184)
    curve(291, 249, 199, 333, 119, 429)
    ctx.fillPath()

    ctx.setFillColor(color(Brand.cinnabar))
    let seal = small ? CGRect(x: 486, y: 528, width: 54, height: 54)
                     : CGRect(x: 494, y: 530, width: 41, height: 41)
    ctx.addPath(CGPath(roundedRect: seal, cornerWidth: 4, cornerHeight: 4, transform: nil))
    ctx.fillPath()
}
