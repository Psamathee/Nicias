import AppKit

guard CommandLine.arguments.count > 1 else {
    fputs("usage: make_icon.swift <iconset_dir>\n", stderr)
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

    // MARK: Flat vector rounded-square tile
    let tile = CGRect(x: 56, y: 56, width: 912, height: 912)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 205, cornerHeight: 205, transform: nil)
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bgColors = [c(0.09, 0.16, 0.38), c(0.19, 0.12, 0.42)] as CFArray
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: tile.minX, y: tile.maxY),
                           end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    // Soft flat glow accent behind the scroll
    let glowColors = [c(0.95, 0.78, 0.42, 0.18), c(0.95, 0.78, 0.42, 0)] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 460, y: 520), startRadius: 10,
                           endCenter: CGPoint(x: 460, y: 520), endRadius: 480, options: [])
    ctx.restoreGState()

    // MARK: Flat vector parchment scroll
    let cream = c(0.97, 0.92, 0.80)
    let creamShade = c(0.88, 0.79, 0.61)
    let gold = c(0.76, 0.57, 0.31)
    let goldDeep = c(0.57, 0.39, 0.19)

    // Sheet
    let sheet = CGRect(x: 290, y: 214, width: 380, height: 596)
    ctx.setFillColor(cream)
    ctx.fill(sheet)
    // Flat side shading strips
    ctx.setFillColor(creamShade)
    ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: 26, height: sheet.height))
    ctx.fill(CGRect(x: sheet.maxX - 26, y: sheet.minY, width: 26, height: sheet.height))

    // Subtle writing lines on the sheet (simple vector strokes)
    ctx.setFillColor(c(0.72, 0.60, 0.40, 0.60))
    for (index, width) in [236.0, 196.0, 222.0, 156.0].enumerated() {
        let y = 640 - CGFloat(index) * 58
        let line = CGRect(x: 362, y: y, width: CGFloat(width), height: 15)
        ctx.addPath(CGPath(roundedRect: line, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
        ctx.fillPath()
    }

    // Top and bottom rolled bars
    func roll(y: CGFloat) {
        let rect = CGRect(x: 226, y: y, width: 508, height: 84)
        let path = CGPath(roundedRect: rect, cornerWidth: 42, cornerHeight: 42, transform: nil)
        ctx.setFillColor(cream)
        ctx.addPath(path)
        ctx.fillPath()
        // Lower flat shade band clipped to the pill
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

        // Simple vector curl at each end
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

    // MARK: Flat vector quill pen
    let p0 = CGPoint(x: 586, y: 278)   // nib base
    let p1 = CGPoint(x: 650, y: 474)
    let p2 = CGPoint(x: 720, y: 690)
    let p3 = CGPoint(x: 802, y: 864)   // feather tip
    let feather = CGMutablePath()
    feather.move(to: CGPoint(x: 596, y: 292))
    feather.addCurve(to: CGPoint(x: 802, y: 864),
                     control1: CGPoint(x: 676, y: 408), control2: CGPoint(x: 804, y: 646))
    feather.addCurve(to: CGPoint(x: 586, y: 356),
                     control1: CGPoint(x: 758, y: 646), control2: CGPoint(x: 676, y: 480))
    feather.closeSubpath()
    ctx.setFillColor(c(1, 1, 1, 0.94))
    ctx.addPath(feather)
    ctx.fillPath()

    // Shaded lower half of the feather
    let featherShade = CGMutablePath()
    featherShade.move(to: CGPoint(x: 592, y: 318))
    featherShade.addCurve(to: CGPoint(x: 802, y: 864),
                          control1: CGPoint(x: 696, y: 430), control2: CGPoint(x: 792, y: 690))
    featherShade.addCurve(to: CGPoint(x: 586, y: 356),
                          control1: CGPoint(x: 724, y: 560), control2: CGPoint(x: 654, y: 430))
    featherShade.closeSubpath()
    ctx.setFillColor(c(0.79, 0.84, 0.96, 0.72))
    ctx.addPath(featherShade)
    ctx.fillPath()

    // Feather central shaft
    let shaft = CGMutablePath()
    shaft.move(to: p0)
    shaft.addCurve(to: p3, control1: p1, control2: p2)
    ctx.setStrokeColor(c(0.11, 0.15, 0.34))
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    ctx.addPath(shaft)
    ctx.strokePath()

    // Flat gold nib
    let nibTip = CGPoint(x: 560, y: 224)
    let nib = CGMutablePath()
    nib.move(to: nibTip)
    nib.addLine(to: CGPoint(x: 574, y: 278))
    nib.addLine(to: CGPoint(x: 604, y: 286))
    nib.addLine(to: CGPoint(x: 584, y: 304))
    nib.closeSubpath()
    ctx.setFillColor(c(0.93, 0.75, 0.36))
    ctx.addPath(nib)
    ctx.fillPath()
    ctx.setStrokeColor(c(0.40, 0.27, 0.10))
    ctx.setLineWidth(5)
    ctx.move(to: nibTip)
    ctx.addLine(to: CGPoint(x: 592, y: 284))
    ctx.strokePath()
    ctx.setFillColor(c(0.40, 0.27, 0.10))
    ctx.fillEllipse(in: CGRect(x: 588, y: 280, width: 15, height: 15))

    // Crisp tile border highlight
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
print("icon set written to \(outputDir.path)")
