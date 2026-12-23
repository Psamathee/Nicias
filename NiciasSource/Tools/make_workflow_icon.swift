import AppKit

guard CommandLine.arguments.count > 1 else {
    fputs("usage: make_workflow_icon.swift <iconset_dir>\n", stderr)
    exit(1)
}
let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: a).cgColor
}

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let pixels = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setShouldAntialias(true)
    ctx.scaleBy(x: size / 1024.0, y: size / 1024.0)

    // MARK: Flat vector tile (teal / blue to distinguish from the app icon)
    let tile = CGRect(x: 56, y: 56, width: 912, height: 912)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 205, cornerHeight: 205, transform: nil)
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bgColors = [c(0.05, 0.24, 0.30), c(0.10, 0.18, 0.42)] as CFArray
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: tile.minX, y: tile.maxY),
                           end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    let glowColors = [c(0.55, 0.86, 0.80, 0.16), c(0.55, 0.86, 0.80, 0)] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 512), startRadius: 10,
                           endCenter: CGPoint(x: 512, y: 512), endRadius: 470, options: [])
    ctx.restoreGState()

    // MARK: Flat vector scroll
    let cream = c(0.97, 0.92, 0.80)
    let creamShade = c(0.88, 0.79, 0.61)
    let gold = c(0.76, 0.57, 0.31)
    let goldDeep = c(0.57, 0.39, 0.19)

    let sheet = CGRect(x: 288, y: 214, width: 448, height: 596)
    ctx.setFillColor(cream)
    ctx.fill(sheet)
    ctx.setFillColor(creamShade)
    ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: 26, height: sheet.height))
    ctx.fill(CGRect(x: sheet.maxX - 26, y: sheet.minY, width: 26, height: sheet.height))

    func roll(y: CGFloat) {
        let rect = CGRect(x: 224, y: y, width: 576, height: 84)
        let path = CGPath(roundedRect: rect, cornerWidth: 42, cornerHeight: 42, transform: nil)
        ctx.setFillColor(cream)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(creamShade)
        ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 20))
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(gold)
        ctx.setLineWidth(7)
        ctx.strokePath()
        for side in 0..<2 {
            let cx = side == 0 ? rect.minX + 44 : rect.maxX - 44
            let cy = rect.midY + 2
            ctx.setStrokeColor(goldDeep)
            ctx.setLineWidth(7)
            ctx.setLineCap(.round)
            ctx.addEllipse(in: CGRect(x: cx - 17, y: cy - 17, width: 34, height: 34))
            ctx.strokePath()
            ctx.setFillColor(goldDeep)
            ctx.fillEllipse(in: CGRect(x: cx - 6, y: cy - 6, width: 12, height: 12))
        }
    }
    roll(y: 742)
    roll(y: 130)

    // MARK: Flat vector workflow graph (three nodes, two arrows)
    let ink = c(0.34, 0.23, 0.13, 0.82)
    func arrow(from: CGPoint, to: CGPoint) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let len = max(0.001, hypot(dx, dy))
        let ux = dx / len, uy = dy / len
        let px = -uy, py = ux
        let headLen: CGFloat = 34, headHalf: CGFloat = 20
        let base = CGPoint(x: to.x - ux * headLen, y: to.y - uy * headLen)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(14)
        ctx.setLineCap(.round)
        ctx.move(to: from)
        ctx.addLine(to: base)
        ctx.strokePath()
        ctx.setFillColor(ink)
        ctx.move(to: CGPoint(x: to.x + ux * 6, y: to.y + uy * 6))
        ctx.addLine(to: CGPoint(x: base.x + px * headHalf, y: base.y + py * headHalf))
        ctx.addLine(to: CGPoint(x: base.x - px * headHalf, y: base.y - py * headHalf))
        ctx.closePath()
        ctx.fillPath()
    }

    let nodeA = CGPoint(x: 338, y: 540)
    let nodeB = CGPoint(x: 512, y: 512)
    let nodeC = CGPoint(x: 686, y: 484)
    arrow(from: CGPoint(x: nodeA.x + 66, y: nodeA.y - 3), to: CGPoint(x: nodeB.x - 70, y: nodeB.y + 3))
    arrow(from: CGPoint(x: nodeB.x + 70, y: nodeB.y - 3), to: CGPoint(x: nodeC.x - 66, y: nodeC.y + 3))

    // Node A: flat blue circle
    let rectA = CGRect(x: nodeA.x - 56, y: nodeA.y - 56, width: 112, height: 112)
    ctx.setFillColor(c(0.30, 0.52, 0.93))
    ctx.fillEllipse(in: rectA)
    ctx.setStrokeColor(cream)
    ctx.setLineWidth(8)
    ctx.strokeEllipse(in: rectA.insetBy(dx: 4, dy: 4))
    ctx.setFillColor(cream)
    ctx.fillEllipse(in: CGRect(x: nodeA.x - 16, y: nodeA.y - 16, width: 32, height: 32))

    // Node B: flat pink rounded square
    let rectB = CGRect(x: nodeB.x - 58, y: nodeB.y - 58, width: 116, height: 116)
    let pathB = CGPath(roundedRect: rectB, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.setFillColor(c(0.91, 0.34, 0.63))
    ctx.addPath(pathB)
    ctx.fillPath()
    ctx.setStrokeColor(cream)
    ctx.setLineWidth(8)
    ctx.addPath(CGPath(roundedRect: rectB.insetBy(dx: 4, dy: 4), cornerWidth: 24, cornerHeight: 24, transform: nil))
    ctx.strokePath()
    ctx.setFillColor(cream)
    ctx.addPath(CGPath(roundedRect: CGRect(x: nodeB.x - 22, y: nodeB.y - 22, width: 44, height: 44),
                       cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.fillPath()

    // Node C: flat green circle with check
    let rectC = CGRect(x: nodeC.x - 56, y: nodeC.y - 56, width: 112, height: 112)
    ctx.setFillColor(c(0.20, 0.73, 0.52))
    ctx.fillEllipse(in: rectC)
    ctx.setStrokeColor(cream)
    ctx.setLineWidth(8)
    ctx.strokeEllipse(in: rectC.insetBy(dx: 4, dy: 4))
    ctx.setStrokeColor(cream)
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: nodeC.x - 22, y: nodeC.y + 1))
    ctx.addLine(to: CGPoint(x: nodeC.x - 6, y: nodeC.y - 16))
    ctx.addLine(to: CGPoint(x: nodeC.x + 24, y: nodeC.y + 17))
    ctx.strokePath()

    // Clean tile border
    ctx.addPath(tilePath)
    ctx.setStrokeColor(c(1, 1, 1, 0.16))
    ctx.setLineWidth(10)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, size) in specs {
    let rep = drawIcon(size: size)
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try data.write(to: outputDir.appendingPathComponent(name))
}
print("workflow icon set written to \(outputDir.path)")
