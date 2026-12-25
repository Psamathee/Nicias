import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let iconRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
    return CGColor(colorSpace: iconRGB, components: components + [alpha])!
}

func bitmap(_ pixels: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: iconRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    return ctx
}

extension CGContext {
    func edge(_ path: CGPath, _ ink: CGColor, width: CGFloat) {
        setLineWidth(width)
        setStrokeColor(ink)
        addPath(path)
        strokePath()
    }

    func raised(_ path: CGPath, fill: Int, shadow: Int, alpha: CGFloat, drop: CGFloat, blur: CGFloat) {
        saveGState()
        setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: color(shadow, alpha))
        setFillColor(color(fill))
        addPath(path)
        fillPath()
        restoreGState()
    }
}

@main
enum IconBuilder {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw BuildError("用法：IconBuilder <Resources 目录>")
        }
        let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try write(to: resources.appendingPathComponent("AppIcon.icns"), draw: drawAppIcon)
        try write(to: resources.appendingPathComponent("NiciasWorkflow.icns"), draw: drawWorkflowIcon)
        for scale in [1, 2] {
            let file = scale == 1 ? "NiciasMenuTemplate.png" : "NiciasMenuTemplate@2x.png"
            guard let destination = CGImageDestinationCreateWithURL(
                resources.appendingPathComponent(file) as CFURL, UTType.png.identifier as CFString, 1, nil
            ) else { throw BuildError("无法创建 \(file)") }
            CGImageDestinationAddImage(destination, drawMenuIcon(scale: scale), nil)
            guard CGImageDestinationFinalize(destination) else { throw BuildError("无法写入 \(file)") }
        }
    }

    private static func write(to url: URL, draw: (CGContext, Bool) -> Void) throws {
        let pointSizes = [16, 32, 128, 256, 512]
        let count = pointSizes.count * 2
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.icns.identifier as CFString, count, nil
        ) else { throw BuildError("无法创建 \(url.lastPathComponent)") }

        // Keep shadow radii in the same coordinate space. Small variants have their
        // own optical sizing, then use high-quality downsampling from the 1024 grid.
        let masters = [false, true].map { small -> CGImage in
            let ctx = bitmap(1024)
            draw(ctx, small)
            return ctx.makeImage()!
        }
        for points in pointSizes {
            for scale in [1, 2] {
                let pixels = points * scale
                let ctx = bitmap(pixels)
                ctx.draw(masters[points <= 32 ? 1 : 0], in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
                guard let image = ctx.makeImage() else { throw BuildError("绘制失败：\(pixels) px") }
                let properties = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
                CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) == count else {
            throw BuildError("\(url.lastPathComponent) 图标尺寸不完整")
        }
    }

    private struct BuildError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
