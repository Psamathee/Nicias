import AppKit
import AVFoundation
import QuartzCore
import ImageIO

// MARK: - Apple Music actions (workbench action card)

enum AppleMusicAction: String, CaseIterable, Codable, Identifiable {
    case playPause
    case play
    case pause
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case muteToggle
    case maxVolume
    case stop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playPause: return "播放 / 暂停"
        case .play: return "播放"
        case .pause: return "暂停"
        case .nextTrack: return "下一首"
        case .previousTrack: return "上一首"
        case .volumeUp: return "音量增大"
        case .volumeDown: return "音量减小"
        case .muteToggle: return "静音 / 取消静音"
        case .maxVolume: return "音量最大"
        case .stop: return "停止播放"
        }
    }

    var icon: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .play: return "play.fill"
        case .pause: return "pause.fill"
        case .nextTrack: return "forward.end.fill"
        case .previousTrack: return "backward.end.fill"
        case .volumeUp: return "speaker.plus.fill"
        case .volumeDown: return "speaker.minus.fill"
        case .muteToggle: return "speaker.slash.fill"
        case .maxVolume: return "speaker.wave.3.fill"
        case .stop: return "stop.fill"
        }
    }

    /// AppleScript sent to the system Music app. Volume actions step by 10 and clamp 0–100.
    var applescript: String {
        switch self {
        case .playPause:
            return "tell application \"/System/Applications/Music.app\" to playpause"
        case .play:
            return "tell application \"/System/Applications/Music.app\" to play"
        case .pause:
            return "tell application \"/System/Applications/Music.app\" to pause"
        case .nextTrack:
            return "tell application \"/System/Applications/Music.app\" to next track"
        case .previousTrack:
            return "tell application \"/System/Applications/Music.app\" to previous track"
        case .stop:
            return "tell application \"/System/Applications/Music.app\" to stop"
        case .maxVolume:
            return "tell application \"/System/Applications/Music.app\"\n  set sound volume to 100\n  return sound volume\nend tell"
        case .muteToggle:
            return """
            tell application "/System/Applications/Music.app"
              if mute then
                set mute to false
              else
                set mute to true
              end if
              return mute
            end tell
            """
        case .volumeUp:
            return """
            tell application "/System/Applications/Music.app"
              set v to (sound volume) + 10
              if v > 100 then set v to 100
              if v < 0 then set v to 0
              set sound volume to v
              return v
            end tell
            """
        case .volumeDown:
            return """
            tell application "/System/Applications/Music.app"
              set v to (sound volume) - 10
              if v > 100 then set v to 100
              if v < 0 then set v to 0
              set sound volume to v
              return v
            end tell
            """
        }
    }
}

// MARK: - Local music library index

struct MusicTrack: Identifiable, Equatable, Sendable {
    let id: String
    let url: URL
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let trackNumber: Int?
    let format: String
    var albumTrackCount: Int
    var discNumber: Int? = nil
    var albumDiscCount = 1
    var discTrackCount = 0
    var disc: Int { discNumber ?? 1 }
    var showsDisc: Bool { albumDiscCount > 1 || disc > 1 }

    /// Album grouping is based on the Music media folder structure (Artist/Album/file), not
    /// on the per-track artist tag: collaboration tracks ("Delain feat. …") still belong to
    /// the same album folder and must stay under one album entry.
    var albumKey: String {
        MusicPosition.albumFolder(url).url.standardizedFileURL.path.lowercased()
    }

    var searchTitle: String { title.lowercased() }
    var searchArtist: String { artist.lowercased() }
    var searchAlbum: String { album.lowercased() }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }
}

struct MusicAlbum: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let tracks: [MusicTrack]

    var trackCount: Int { tracks.count }
    var discCount: Int { tracks.first?.albumDiscCount ?? 1 }
    var trackSummary: String { discCount > 1 ? "\(discCount) CD · \(trackCount) 首" : "\(trackCount) 首" }
    var totalDuration: TimeInterval { tracks.reduce(0) { $0 + max(0, $1.duration) } }
    var averageDuration: TimeInterval { trackCount > 0 ? totalDuration / Double(trackCount) : 0 }
    var artworkTrack: MusicTrack? { tracks.first }
    var searchTitle: String { title.lowercased() }
    var searchArtist: String { artist.lowercased() }

    var formatLabel: String {
        let formats = Set(tracks.map { $0.format.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty })
        if formats.isEmpty { return "—" }
        if formats.count == 1 { return formats.first ?? "—" }
        return "混合"
    }
}

struct MusicAlbumResult: Equatable, Sendable {
    let album: MusicAlbum
    /// Matched tracks when `childrenInitiallyCollapsed == false`; the full album track list
    /// when collapsed (ready to reveal via Shift / Enter).
    let children: [MusicTrack]
    let childrenInitiallyCollapsed: Bool
}

struct MusicSearchResult: Equatable, Sendable {
    let albums: [MusicAlbumResult]
    let matchedAlbumCount: Int
    let matchedTrackCount: Int
    let totalAlbumCount: Int
    let totalTrackCount: Int
}

enum MusicLibrarySearch {
    /// Hierarchical music search:
    /// - artist matches → every album by that artist, collapsed (Shift expands all songs);
    /// - song-title matches → those albums expanded showing only the matched songs;
    /// - album-only matches → album rows collapsed (Shift expands all songs);
    /// - otherwise falls back to album+artist and finally combined track-field matches.
    static func search(_ tracks: [MusicTrack], query: String, limit: Int) -> MusicSearchResult {
        let albums = albumGroups(from: tracks)
        return search(albums: albums, totalTracks: tracks.count, query: query, limit: limit)
    }

    static func search(albums: [MusicAlbum], totalTracks: Int, query: String, limit: Int) -> MusicSearchResult {
        let totalAlbums = albums.count
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty {
            let results = albums.map { album in
                MusicAlbumResult(album: album, children: album.tracks, childrenInitiallyCollapsed: true)
            }
            return cap(results, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
        }

        func matchScore(_ text: String) -> Int? {
            var score = 0
            for token in tokens {
                if text.hasPrefix(token) {
                    score += 420
                } else if text.contains(token) {
                    score += 260
                } else {
                    return nil
                }
            }
            return score
        }

        struct Info {
            let album: MusicAlbum
            let albumScore: Int?
            let artistScore: Int?
            let songHits: [(track: MusicTrack, score: Int)]
        }

        var infos = [Info]()
        infos.reserveCapacity(albums.count)
        for album in albums {
            if Task.isCancelled { return cap([], limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks) }
            var hits: [(track: MusicTrack, score: Int)] = []
            for track in album.tracks {
                if let score = matchScore(track.searchTitle) {
                    hits.append((track, score))
                }
            }
            infos.append(Info(album: album,
                              albumScore: matchScore(album.searchTitle),
                              artistScore: matchScore(album.searchArtist),
                              songHits: hits))
        }

        // 1. Artist hit → list all albums by the matched artist(s), collapsed.
        let artistAlbums = infos.filter { $0.artistScore != nil }
        if !artistAlbums.isEmpty {
            let sorted = artistAlbums.sorted { lhs, rhs in
                let ls = lhs.artistScore ?? 0
                let rs = rhs.artistScore ?? 0
                if ls != rs { return ls > rs }
                return albumOrder(lhs.album, rhs.album)
            }
            let results = sorted.map { info in
                MusicAlbumResult(album: info.album, children: info.album.tracks, childrenInitiallyCollapsed: true)
            }
            return cap(results, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
        }

        // 2. Song title hits → expand those albums with only the matched songs; album-only
        //    hits stay collapsed.
        let songAlbums = infos.filter { !$0.songHits.isEmpty }
        let albumOnly = infos.filter { $0.songHits.isEmpty && $0.albumScore != nil }
        if !songAlbums.isEmpty || !albumOnly.isEmpty {
            let expanded = songAlbums.sorted { lhs, rhs in
                let ls = lhs.songHits.map { $0.score }.max() ?? 0
                let rs = rhs.songHits.map { $0.score }.max() ?? 0
                if ls != rs { return ls > rs }
                return albumOrder(lhs.album, rhs.album)
            }.map { info in
                let matched = info.songHits.map { $0.track }.sorted(by: trackOrder)
                return MusicAlbumResult(album: info.album, children: matched, childrenInitiallyCollapsed: false)
            }
            let collapsed = albumOnly.sorted { albumOrder($0.album, $1.album) }.map { info in
                MusicAlbumResult(album: info.album, children: info.album.tracks, childrenInitiallyCollapsed: true)
            }
            return cap(expanded + collapsed, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
        }

        // 3. Album name only → collapsed album rows.
        let albumHits = infos.filter { $0.albumScore != nil }
        if !albumHits.isEmpty {
            let results = albumHits.sorted { albumOrder($0.album, $1.album) }.map { info in
                MusicAlbumResult(album: info.album, children: info.album.tracks, childrenInitiallyCollapsed: true)
            }
            return cap(results, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
        }

        // 4. Tokens split between artist and album, e.g. "delain lucidity".
        let combinedAlbums = infos.filter {
            matchScore($0.album.searchTitle + " " + $0.album.searchArtist) != nil
        }
        if !combinedAlbums.isEmpty {
            let results = combinedAlbums.sorted { albumOrder($0.album, $1.album) }.map { info in
                MusicAlbumResult(album: info.album, children: info.album.tracks, childrenInitiallyCollapsed: true)
            }
            return cap(results, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
        }

        // 5. Fallback: tokens spread inside one song's title/artist/album.
        let fallback: [MusicAlbumResult] = infos.compactMap { info in
            guard !Task.isCancelled else { return nil }
            let hits = info.album.tracks.filter { track in
                matchScore(track.searchTitle + " " + track.searchArtist + " " + track.searchAlbum) != nil
            }
            guard !hits.isEmpty else { return nil }
            return MusicAlbumResult(album: info.album, children: hits.sorted(by: trackOrder),
                                    childrenInitiallyCollapsed: false)
        }.sorted { albumOrder($0.album, $1.album) }
        return cap(fallback, limit: limit, totalAlbums: totalAlbums, totalTracks: totalTracks)
    }

    private static func cap(_ results: [MusicAlbumResult], limit: Int, totalAlbums: Int, totalTracks: Int) -> MusicSearchResult {
        let matchedTracks = results.reduce(0) { $0 + $1.children.count }
        let shown = limit > 0 ? Array(results.prefix(limit)) : results
        return MusicSearchResult(albums: shown,
                                 matchedAlbumCount: results.count,
                                 matchedTrackCount: matchedTracks,
                                 totalAlbumCount: totalAlbums,
                                 totalTrackCount: totalTracks)
    }

    static func albumGroups(from tracks: [MusicTrack]) -> [MusicAlbum] {
        var buckets: [String: [MusicTrack]] = [:]
        for track in tracks {
            buckets[track.albumKey, default: []].append(track)
        }
        var albums: [MusicAlbum] = []
        albums.reserveCapacity(buckets.count)
        for (key, group) in buckets {
            var sortedTracks = group.sorted(by: trackOrder)
            var counts: [Int: Int] = [:]
            for track in group { counts[track.disc, default: 0] += 1 }
            for index in sortedTracks.indices {
                let disc = sortedTracks[index].disc
                sortedTracks[index].albumDiscCount = counts.count
                sortedTracks[index].discTrackCount = counts[disc] ?? 0
                sortedTracks[index].albumTrackCount = group.count
            }
            let folder = sortedTracks.first.map { MusicPosition.albumFolder($0.url).url }
            let folderAlbum = folder?.lastPathComponent ?? ""
            let folderArtist = folder?.deletingLastPathComponent().lastPathComponent ?? ""
            let title = mostCommon(sortedTracks.map { $0.album }, fallback: folderAlbum)
            let artist = albumArtist(from: sortedTracks, fallback: folderArtist)
            albums.append(MusicAlbum(id: key,
                                     title: title.isEmpty ? "未知专辑" : title,
                                     artist: artist,
                                     tracks: sortedTracks))
        }
        return albums.sorted(by: albumOrder)
    }

    private static func cleaned(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mostCommon(_ values: [String], fallback: String) -> String {
        var counts: [String: Int] = [:]
        for raw in values {
            let value = cleaned(raw)
            if value.isEmpty { continue }
            counts[value, default: 0] += 1
        }
        let fb = cleaned(fallback)
        guard let maxCount = counts.values.max() else { return fb }
        let tops = counts.filter { $0.value == maxCount }.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        if tops.count == 1 { return tops[0] }
        if !fb.isEmpty, tops.contains(where: { $0.caseInsensitiveCompare(fb) == .orderedSame }) {
            return fb
        }
        return tops.first ?? fb
    }

    private static func albumArtist(from tracks: [MusicTrack], fallback: String) -> String {
        var counts: [String: Int] = [:]
        for track in tracks {
            let value = cleaned(track.artist)
            if value.isEmpty { continue }
            counts[value, default: 0] += 1
        }
        let fb = cleaned(fallback)
        if counts.isEmpty { return fb.isEmpty ? "未知艺人" : fb }
        let maxCount = counts.values.max() ?? 0
        let tops = counts.filter { $0.value == maxCount }.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        if tops.count == 1 { return tops[0] }
        // Compilation-style split (every track has a different artist) or tie: prefer the
        // folder's artist name when we have one.
        if !fb.isEmpty { return fb }
        return tops.first ?? "未知艺人"
    }

    private static func albumOrder(_ lhs: MusicAlbum, _ rhs: MusicAlbum) -> Bool {
        let t = lhs.title.localizedStandardCompare(rhs.title)
        if t != .orderedSame { return t == .orderedAscending }
        let a = lhs.artist.localizedStandardCompare(rhs.artist)
        if a != .orderedSame { return a == .orderedAscending }
        return lhs.id < rhs.id
    }

    private static func trackOrder(_ lhs: MusicTrack, _ rhs: MusicTrack) -> Bool {
        if lhs.disc != rhs.disc { return lhs.disc < rhs.disc }
        let l = lhs.trackNumber ?? Int.max
        let r = rhs.trackNumber ?? Int.max
        if l != r { return l < r }
        let t = lhs.title.localizedStandardCompare(rhs.title)
        if t != .orderedSame { return t == .orderedAscending }
        return lhs.id < rhs.id
    }
}

/// Scans `~/Music` media folders once per launch and keeps a compact metadata index in
/// memory only: no database, no cache files and no writes to the music library.
actor MusicLibraryIndex {
    static let shared = MusicLibraryIndex()

    private var albums: [MusicAlbum]?
    private var cached: [MusicTrack]?
    private var loadTask: Task<[MusicTrack], Never>?
    private var readers = Set<UUID>()
    private let scan: @Sendable () async -> [MusicTrack]

    init(scan: @escaping @Sendable () async -> [MusicTrack] = { await MusicLibraryIndex.scanLibrary() }) {
        self.scan = scan
    }

    func tracks() async -> [MusicTrack] {
        guard !Task.isCancelled else { return [] }
        if let cached { return cached }
        let id = UUID()
        let task = loadTask ?? Task.detached(priority: .userInitiated, operation: scan)
        loadTask = task
        readers.insert(id)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.removeReader(id) }
        }
        readers.remove(id)
        guard !task.isCancelled else { return [] }
        if loadTask == task {
            cached = result
            loadTask = nil
        }
        return Task.isCancelled ? [] : result
    }

    // A reopened panel may already be sharing this scan when cancellation arrives.
    private func removeReader(_ id: UUID) {
        guard readers.remove(id) != nil, readers.isEmpty else { return }
        loadTask?.cancel()
        loadTask = nil
    }

    func catalog() async -> [MusicAlbum] {
        if let albums { return albums }
        let result = await tracks()
        guard !Task.isCancelled, cached != nil else { return [] }
        if let albums { return albums }
        let groups = MusicLibrarySearch.albumGroups(from: result)
        albums = groups
        return groups
    }

    func reload() async -> [MusicTrack] {
        albums = nil
        cached = nil
        readers.removeAll()
        loadTask?.cancel()
        loadTask = nil
        return await tracks()
    }

    private static let audioExtensions: Set<String> = [
        "m4a", "mp3", "mp4", "m4v", "aac", "flac", "wav", "aiff", "aif", "caf", "m4b"
    ]

    private static func mediaRoots() -> [URL] {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let candidates = [
            home.appendingPathComponent("Music/Music/Media.localized/Music", isDirectory: true),
            home.appendingPathComponent("Music/Music/Media/Music", isDirectory: true),
            home.appendingPathComponent("Music/iTunes/iTunes Media/Music", isDirectory: true)
        ]
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func scanLibrary() async -> [MusicTrack] {
        let fm = FileManager.default
        var urls: [URL] = []
        var seen = Set<String>()
        for root in mediaRoots() {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let url = enumerator.nextObject() as? URL {
                guard !Task.isCancelled else { return [] }
                guard audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
                let path = url.path
                if seen.insert(path).inserted { urls.append(url) }
            }
        }
        guard !urls.isEmpty else { return [] }

        let raw = await loadMetadata(for: urls, concurrency: 8)
        guard !Task.isCancelled else { return [] }
        return raw
    }

    private static func loadMetadata(for urls: [URL], concurrency: Int) async -> [MusicTrack] {
        let count = urls.count
        guard count > 0 else { return [] }
        return await withTaskGroup(of: (Int, MusicTrack).self, returning: [MusicTrack].self) { group in
            var next = 0
            var out = [MusicTrack?](repeating: nil, count: count)
            let workers = max(1, min(concurrency, count))
            for _ in 0..<workers {
                let index = next
                next += 1
                let url = urls[index]
                group.addTask { (index, await readTrack(url)) }
            }
            while let (index, track) = await group.next() {
                out[index] = track
                if next < count && !Task.isCancelled {
                    let i = next
                    next += 1
                    let url = urls[i]
                    group.addTask { (i, await readTrack(url)) }
                }
            }
            return out.compactMap { $0 }
        }
    }

    private static func clean(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readTrack(_ url: URL) async -> MusicTrack {
        let parsedName = MusicPosition(url)
        let folder = parsedName.folder
        let albumFolder = folder.lastPathComponent
        let artistFolder = folder.deletingLastPathComponent().lastPathComponent
        let baseName = url.deletingPathExtension().lastPathComponent

        var title = ""
        var artist = ""
        var album = ""
        var duration: TimeInterval = 0
        let asset = AVURLAsset(url: url)
        if let loadedDuration = try? await asset.load(.duration) {
            let seconds = loadedDuration.seconds
            if seconds.isFinite, seconds > 0 { duration = seconds }
        }
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if title.isEmpty { title = clean(try? await item.load(.stringValue)) }
                case .commonKeyArtist:
                    if artist.isEmpty { artist = clean(try? await item.load(.stringValue)) }
                case .commonKeyAlbumName:
                    if album.isEmpty { album = clean(try? await item.load(.stringValue)) }
                default:
                    break
                }
            }
        }

        let numbers = await parsedName.numbers(in: asset)
        let fallbackTitle = parsedName.title.isEmpty ? baseName : parsedName.title
        return MusicTrack(
            id: url.path,
            url: url,
            title: title.isEmpty ? fallbackTitle : title,
            artist: artist.isEmpty ? artistFolder : artist,
            album: album.isEmpty ? albumFolder : album,
            duration: duration,
            trackNumber: numbers.track,
            format: url.pathExtension.uppercased(),
            albumTrackCount: 1,
            discNumber: numbers.disc
        )
    }
}

/// Memory-only album-art cache. Artwork is read from a song's metadata only when that song
/// is selected, and at most a handful of covers are kept in RAM. Nothing is written to disk.
@MainActor
final class MusicArtworkCache {
    static let shared = MusicArtworkCache()

    private let cache = NSCache<NSString, NSImage>()
    private var missing = Set<String>()
    private init() {
        cache.countLimit = 24
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func cachedImage(for track: MusicTrack) -> NSImage? {
        cache.object(forKey: track.albumKey as NSString)
    }

    func purge() {
        cache.removeAllObjects()
        missing.removeAll()
    }

    // Decode a bounded preview off the main actor, even when the embedded original is huge.
    @concurrent
    private static func thumbnail(at url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata),
              let item = items.first(where: { $0.commonKey == .commonKeyArtwork }) else { return nil }
        guard !Task.isCancelled, let data = try? await item.load(.dataValue), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 768
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func artwork(for track: MusicTrack) async -> NSImage? {
        let key = track.albumKey
        if let image = cachedImage(for: track) { return image }
        guard !missing.contains(key) else { return nil }
        let thumbnail = await Self.thumbnail(at: track.url)
        guard !Task.isCancelled else { return nil }
        guard let thumbnail else {
            missing.insert(key)
            return nil
        }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        let cost = thumbnail.bytesPerRow * thumbnail.height
        cache.setObject(image, forKey: key as NSString, cost: cost)
        return image
    }
}

// MARK: - Music preview pane

private final class MusicStatBox: NSView {
    private let captionLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor

        captionLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        captionLabel.textColor = NSColor.white.withAlphaComponent(0.46)
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.maximumNumberOfLines = 1
        addSubview(captionLabel)

        valueLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        valueLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        addSubview(valueLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(caption: String, value: String) {
        captionLabel.stringValue = caption
        valueLabel.stringValue = value
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 14
        let w = max(0, bounds.width - pad * 2)
        captionLabel.frame = CGRect(x: pad, y: 10, width: w, height: 14)
        valueLabel.frame = CGRect(x: pad, y: 27, width: w, height: 24)
    }
}

final class MusicPreviewView: NSView {
    private let artworkShadow = NSView()
    private let placeholderView = NSView()
    private let placeholderGradient = CAGradientLayer()
    private let placeholderIcon = NSImageView()
    private let artworkImageView = NSImageView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private let albumLabel = NSTextField(labelWithString: "")
    private let divider = NSView()
    private let durationBox = MusicStatBox()
    private let trackBox = MusicStatBox()
    private let albumTracksBox = MusicStatBox()
    private let formatBox = MusicStatBox()
    private var currentTrack: MusicTrack?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true

        artworkShadow.wantsLayer = true
        artworkShadow.layer?.shadowColor = NSColor.black.cgColor
        artworkShadow.layer?.shadowOpacity = 0.5
        artworkShadow.layer?.shadowRadius = 20
        artworkShadow.layer?.shadowOffset = CGSize(width: 0, height: 10)
        addSubview(artworkShadow)

        placeholderView.wantsLayer = true
        placeholderView.layer?.cornerRadius = 16
        placeholderView.layer?.masksToBounds = true
        placeholderGradient.startPoint = CGPoint(x: 0, y: 0)
        placeholderGradient.endPoint = CGPoint(x: 1, y: 1)
        placeholderView.layer?.addSublayer(placeholderGradient)
        artworkShadow.addSubview(placeholderView)

        placeholderIcon.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 64, weight: .light))
        placeholderIcon.contentTintColor = NSColor.white.withAlphaComponent(0.72)
        placeholderIcon.imageScaling = .scaleProportionallyUpOrDown
        placeholderView.addSubview(placeholderIcon)

        artworkImageView.imageScaling = .scaleProportionallyUpOrDown
        artworkImageView.imageAlignment = .alignCenter
        artworkImageView.wantsLayer = true
        artworkImageView.layer?.cornerRadius = 16
        artworkImageView.layer?.masksToBounds = true
        artworkImageView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        artworkImageView.isHidden = true
        artworkShadow.addSubview(artworkImageView)

        titleLabel.alignment = .center
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        artistLabel.alignment = .center
        artistLabel.font = .systemFont(ofSize: 15, weight: .medium)
        artistLabel.textColor = NSColor.white.withAlphaComponent(0.86)
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.maximumNumberOfLines = 1
        addSubview(artistLabel)

        albumLabel.alignment = .center
        albumLabel.font = .systemFont(ofSize: 13, weight: .regular)
        albumLabel.textColor = NSColor.white.withAlphaComponent(0.52)
        albumLabel.lineBreakMode = .byTruncatingTail
        albumLabel.maximumNumberOfLines = 1
        addSubview(albumLabel)

        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        addSubview(divider)

        [durationBox, trackBox, albumTracksBox, formatBox].forEach { addSubview($0) }
        configure(track: nil, artwork: nil)
    }

    func configure(track: MusicTrack?, artwork: NSImage?) {
        currentTrack = track
        guard let track = track else {
            titleLabel.stringValue = "选择专辑或歌曲"
            artistLabel.stringValue = "输入歌名、艺人或专辑开始搜索"
            albumLabel.stringValue = ""
            durationBox.set(caption: "时长", value: "—")
            trackBox.set(caption: "曲目", value: "—")
            albumTracksBox.set(caption: "专辑曲目", value: "—")
            formatBox.set(caption: "格式", value: "—")
            applyPlaceholderPalette(seed: "nicias-music")
            setArtwork(nil)
            return
        }
        titleLabel.stringValue = track.title
        artistLabel.stringValue = track.artist.isEmpty ? "未知艺人" : track.artist
        albumLabel.stringValue = track.album.isEmpty ? "未知专辑" : track.album
        durationBox.set(caption: "时长", value: MusicTrack.formatDuration(track.duration))
        let albumTotal = track.albumTrackCount
        if track.showsDisc {
            trackBox.set(caption: "CD \(track.disc) · 曲目", value: "\(track.trackNumber.map(String.init) ?? "—") / \(track.discTrackCount)")
        } else if let number = track.trackNumber {
            trackBox.set(caption: "曲目", value: "\(number) / \(max(albumTotal, number))")
        } else {
            trackBox.set(caption: "曲目", value: albumTotal > 0 ? "— / \(albumTotal)" : "—")
        }
        albumTracksBox.set(caption: "专辑曲目", value: albumTotal > 0 ? "\(albumTotal) 首" : "—")
        formatBox.set(caption: "格式", value: track.format.isEmpty ? "—" : track.format)
        applyPlaceholderPalette(seed: "\(track.artist)|\(track.album)|\(track.title)")
        setArtwork(artwork)
        needsLayout = true
    }

    func configure(album: MusicAlbum, artwork: NSImage?) {
        currentTrack = nil
        titleLabel.stringValue = album.title
        artistLabel.stringValue = album.artist
        albumLabel.stringValue = "专辑 · \(album.trackSummary)"
        durationBox.set(caption: "总时长", value: MusicTrack.formatDuration(album.totalDuration))
        trackBox.set(caption: "歌曲数量", value: "\(album.trackCount) 首")
        albumTracksBox.set(caption: "平均时长", value: MusicTrack.formatDuration(album.averageDuration))
        formatBox.set(caption: "格式", value: album.formatLabel)
        applyPlaceholderPalette(seed: "\(album.artist)|\(album.title)")
        setArtwork(artwork)
        needsLayout = true
    }

    func setArtwork(_ image: NSImage?) {
        if let image = image {
            artworkImageView.image = image
            artworkImageView.isHidden = false
            placeholderIcon.isHidden = true
        } else {
            artworkImageView.image = nil
            artworkImageView.isHidden = true
            placeholderIcon.isHidden = false
        }
    }

    private func applyPlaceholderPalette(seed: String) {
        let palettes: [(NSColor, NSColor)] = [
            (.systemPink, .systemPurple),
            (.systemBlue, .systemIndigo),
            (.systemTeal, .systemGreen),
            (.systemOrange, .systemPink),
            (.systemIndigo, .systemBlue),
            (.systemPurple, .systemRed),
            (.systemGreen, .systemTeal),
            (.systemRed, .systemOrange)
        ]
        var hash = 0
        for scalar in seed.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fffffff
        }
        let pair = palettes[hash % palettes.count]
        placeholderGradient.colors = [
            pair.0.withAlphaComponent(0.62).cgColor,
            pair.1.withAlphaComponent(0.42).cgColor
        ]
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 0 else { return }
        let contentWidth = min(464, max(240, width - 56))
        let contentX = (width - contentWidth) / 2

        let artSize = min(320, contentWidth)
        let artX = (width - artSize) / 2
        let artY: CGFloat = 26
        artworkShadow.frame = CGRect(x: artX, y: artY, width: artSize, height: artSize)
        artworkShadow.layer?.shadowPath = CGPath(roundedRect: artworkShadow.bounds, cornerWidth: 16, cornerHeight: 16, transform: nil)
        placeholderView.frame = artworkShadow.bounds
        placeholderGradient.frame = placeholderView.bounds
        placeholderIcon.frame = CGRect(x: (artSize - 78) / 2, y: (artSize - 78) / 2, width: 78, height: 78)
        artworkImageView.frame = artworkShadow.bounds

        let titleY = artY + artSize + 14
        titleLabel.frame = CGRect(x: contentX, y: titleY, width: contentWidth, height: 54)
        let artistY = titleY + 56
        artistLabel.frame = CGRect(x: contentX, y: artistY, width: contentWidth, height: 22)
        let albumY = artistY + 23
        albumLabel.frame = CGRect(x: contentX, y: albumY, width: contentWidth, height: 20)
        let dividerY = albumY + 34
        divider.frame = CGRect(x: contentX, y: dividerY, width: contentWidth, height: 1)

        let statsTop = dividerY + 15
        let gap: CGFloat = 12
        let cellWidth = (contentWidth - gap) / 2
        let cellHeight: CGFloat = 64
        durationBox.frame = CGRect(x: contentX, y: statsTop, width: cellWidth, height: cellHeight)
        trackBox.frame = CGRect(x: contentX + cellWidth + gap, y: statsTop, width: cellWidth, height: cellHeight)
        albumTracksBox.frame = CGRect(x: contentX, y: statsTop + cellHeight + 10, width: cellWidth, height: cellHeight)
        formatBox.frame = CGRect(x: contentX + cellWidth + gap, y: statsTop + cellHeight + 10, width: cellWidth, height: cellHeight)
    }
}
