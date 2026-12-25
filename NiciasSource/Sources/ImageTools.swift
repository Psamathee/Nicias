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
    static func checkSelection(exitCode: Int32, stderr: String, bytes: Int) throws -> Bool {
        if exitCode == 0 && bytes > 0 { return true }
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        // Escape normally returns 1 with no error output.
        if message.isEmpty && (exitCode == 1 || exitCode == 0) { return false }
        let reason = message.isEmpty ? "退出码 \(exitCode)" : String(message.prefix(160))
        throw AppError("系统截图失败（\(reason)）。请检查 Nicias 的屏幕录制权限。")
    }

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
        var keepFile = false
        defer { if !keepFile { try? fm.removeItem(at: url) } }
        let result = try await WorkflowProcess.capture(executable: URL(fileURLWithPath: "/usr/sbin/screencapture"),
                                                       arguments: ["-i", "-s", "-x", "-t", "png", url.path])
        try Task.checkCancellation()
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        guard try checkSelection(exitCode: result.exitCode, stderr: result.stderr,
                                 bytes: (attrs?[.size] as? NSNumber)?.intValue ?? 0) else { return nil }
        keepFile = true
        return url
    }
}
