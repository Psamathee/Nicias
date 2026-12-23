import Foundation
import AppKit

enum ImageTool {
    static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func clipboardImageData() -> Data? {
        let pb = NSPasteboard.general
        if let png = pb.data(forType: .png), !png.isEmpty { return png }
        if let tiff = pb.data(forType: .tiff), !tiff.isEmpty {
            if let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                return png
            }
            if let img = NSImage(data: tiff), let png = pngData(from: img) { return png }
        }
        if let image = NSImage(pasteboard: pb), let png = pngData(from: image) { return png }
        return nil
    }
}

enum ScreenshotCapture {
    /// Captures a selected screen region into a persistent temporary PNG and returns its path.
    /// Used by the「动作 · 截图」card, whose output is the image file path rather than image bytes.
    static func captureSelectionFile() async throws -> URL? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("NiciasScreenshots", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let old = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let cutoff = Date().addingTimeInterval(-86_400)
            for url in old {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified = modified, modified < cutoff { try? fm.removeItem(at: url) }
            }
        }
        let url = dir.appendingPathComponent("screenshot-\(UUID().uuidString).png")
        let ok: Bool = try await withCheckedThrowingContinuation { continuation in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-s", "-x", "-t", "png", url.path]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            task.terminationHandler = { proc in
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                continuation.resume(returning: proc.terminationStatus == 0 && size > 0)
            }
            do {
                try task.run()
            } catch {
                continuation.resume(throwing: AppError("无法启动截图：\(error.localizedDescription)"))
            }
        }
        if !ok { try? fm.removeItem(at: url) }
        return ok ? url : nil
    }
}
