import AVFoundation
import Foundation

/// Music.app uses "2-03 Title". A separate CD folder also belongs to its parent album.
struct MusicPosition {
    let folder: URL
    let disc: Int?
    let track: Int?
    let title: String

    private static let folderPattern = try! NSRegularExpression(pattern: #"(?i)^(?:cd|disc|disk)[ ._-]*(\d{1,3})$"#)
    private static let filePattern = try! NSRegularExpression(
        pattern: #"(?i)^(?:(?:(?:cd|disc|disk)\s*)?(\d{1,3})[-._])?(\d{1,3})(?:[\s._-]+|$)"#)

    static func albumFolder(_ url: URL) -> (url: URL, disc: Int?) {
        let directory = url.deletingLastPathComponent()
        let name = directory.lastPathComponent as NSString
        if let match = folderPattern.firstMatch(in: name as String, range: NSRange(location: 0, length: name.length)),
           let disc = Int(name.substring(with: match.range(at: 1))), disc > 0 {
            return (directory.deletingLastPathComponent(), disc)
        }
        return (directory, nil)
    }

    init(_ url: URL) {
        let directory = Self.albumFolder(url)
        folder = directory.url
        let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = name as NSString
        let match = Self.filePattern.firstMatch(in: name, range: NSRange(location: 0, length: ns.length))
        func number(_ index: Int) -> Int? {
            guard let range = match?.range(at: index), range.location != NSNotFound,
                  let n = Int(ns.substring(with: range)), n > 0 else { return nil }
            return n
        }
        disc = directory.disc ?? number(1)
        track = number(2)
        let remainder = ns.substring(from: match.map { NSMaxRange($0.range) } ?? 0)
        title = remainder.isEmpty ? name : remainder
    }

    // ID3 uses "n/total". MP4 trkn and disk atoms use big-endian 16-bit fields.
    static func tagNumber(_ text: String?, _ bytes: Data?) -> Int? {
        if let bytes, bytes.count >= 6, bytes.prefix(2).allSatisfy({ $0 == 0 }) {
            let n = bytes.dropFirst(2).prefix(2).reduce(0) { $0 * 256 + Int($1) }
            return n > 0 ? n : nil
        }
        guard let text, let n = Int(text.prefix { $0 != "/" }.trimmingCharacters(in: .whitespaces)),
              n > 0 else { return nil }
        return n
    }

    func numbers(in asset: AVURLAsset) async -> (disc: Int?, track: Int?) {
        if disc != nil && track != nil { return (disc, track) }
        var d = disc
        var t = track
        for item in (try? await asset.load(.metadata)) ?? [] {
            let isDisc: Bool
            switch item.identifier {
            case .iTunesMetadataDiscNumber, .id3MetadataPartOfASet: isDisc = true
            case .iTunesMetadataTrackNumber, .id3MetadataTrackNumber: isDisc = false
            default: continue
            }
            if isDisc ? d != nil : t != nil { continue }
            let number = Self.tagNumber(try? await item.load(.stringValue), try? await item.load(.dataValue))
            if isDisc { d = number } else { t = number }
        }
        return (d, t)
    }
}
