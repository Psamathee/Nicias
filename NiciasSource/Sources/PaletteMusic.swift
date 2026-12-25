import AppKit

extension PaletteController {
    func resetMusicMode() {
        if musicMode { MusicArtworkCache.shared.purge() }
        musicLoadTask?.cancel()
        musicLoadTask = nil
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        musicArtworkGeneration += 1
        musicMode = false
        musicLibraryLoading = false
        musicCatalog = []
        musicAlbums = []
        musicMatchedAlbumCount = 0
        musicMatchedTrackCount = 0
        musicTotalAlbumCount = 0
        musicTotalTrackCount = 0
        expandedCollapsedGroups.removeAll()
        musicPreview.isHidden = true
        musicPreview.configure(track: nil, artwork: nil)
    }

    /// Opens the built-in Apple Music library (Ctrl+Cmd+Return). The library metadata is
    /// indexed once in memory; album artwork is loaded lazily for the highlighted song.
    func showMusicLibrary(query: String = "") {
        guard config.builtIns.musicEnabled else { return }
        inputSession = nil
        inputPending = false
        presentPanel(text: query)
        musicMode = true
        musicLibraryLoading = true
        setSearchIcon(symbol: "music.note")
        setSearchPlaceholder("搜索歌曲、艺人或专辑…")
        previewVisible = true
        previewContainer.isHidden = false
        previewWidthConstraint.constant = previewWidth
        webView?.isHidden = true
        musicPreview.isHidden = false
        previewContentHeight = musicPreviewHeight
        if let column = tableView.tableColumns.first { column.width = previewLeftWidth }
        updatePanelFrame(animated: false)
        apply(items: [ResultItem.loading("正在读取音乐库…", subtitle: "扫描 Apple Music 本地媒体库")], loading: true)
        musicLoadTask?.cancel()
        musicLoadTask = Task { @MainActor [weak self] in
            let catalog = await PaletteMusicResults.loadCatalog()
            guard let self = self, !Task.isCancelled, self.musicMode else { return }
            self.musicLibraryLoading = false
            self.musicCatalog = catalog
            self.musicLoadTask = nil
            self.filterMusic(self.searchField.stringValue)
        }
    }

    private var selectedMusicAlbum: MusicAlbum? {
        guard musicMode, results.indices.contains(selectedIndex),
              musicAlbums.indices.contains(selectedIndex) else { return nil }
        return musicAlbums[selectedIndex].album
    }

    private var selectedMusicTrack: MusicTrack? {
        guard musicMode, results.indices.contains(selectedIndex),
              musicAlbums.indices.contains(selectedIndex),
              let ci = selectedChildIndex,
              let visible = visibleChildren(for: selectedIndex),
              visible.indices.contains(ci),
              musicAlbums[selectedIndex].children.indices.contains(ci) else { return nil }
        return musicAlbums[selectedIndex].children[ci]
    }

    func filterMusic(_ raw: String) {
        guard musicMode else { return }
        guard !musicLibraryLoading else { return }
        if musicCatalog.isEmpty {
            musicAlbums = []
            musicMatchedAlbumCount = 0
            musicMatchedTrackCount = 0
            musicTotalAlbumCount = 0
            musicTotalTrackCount = 0
            apply(items: [ResultItem(title: "没有找到音乐",
                                     subtitle: "~/Music 媒体目录里没有可播放的歌曲",
                                     icon: "music.note", tint: .systemGray,
                                     defaultAction: .none, valid: false)], loading: false)
            return
        }
        query.start(operation: { [musicCatalog, maxMusicAlbums] in
            try await PaletteMusicResults.filter(musicCatalog, query: raw, limit: maxMusicAlbums)
        }) { [weak self] outcome in
            guard let self, self.musicMode, case .success(let page) = outcome else { return }
            self.applyMusic(page)
        }
    }

    private func applyMusic(_ page: PaletteMusicResults) {
        let search = page.search
        let items = page.items
        musicAlbums = search.albums
        musicMatchedAlbumCount = search.matchedAlbumCount
        musicMatchedTrackCount = search.matchedTrackCount
        musicTotalAlbumCount = search.totalAlbumCount
        musicTotalTrackCount = search.totalTrackCount
        expandedCollapsedGroups.removeAll()
        if items.isEmpty {
            apply(items: [ResultItem(title: "没有找到匹配的专辑或歌曲",
                                     subtitle: "试试歌名、艺人或专辑名",
                                     icon: "music.note", tint: .systemGray,
                                     defaultAction: .none, valid: false)], loading: false)
        } else {
            apply(items: items, loading: false)
        }
    }

    func refreshMusicPreview() {
        guard musicMode, previewVisible else { return }
        musicArtworkGeneration += 1
        let gen = musicArtworkGeneration
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        guard let album = selectedMusicAlbum else {
            musicPreview.configure(track: nil, artwork: nil)
            return
        }
        if let track = selectedMusicTrack {
            if let cached = MusicArtworkCache.shared.cachedImage(for: track) {
                musicPreview.configure(track: track, artwork: cached)
                return
            }
            musicPreview.configure(track: track, artwork: nil)
            loadMusicArtwork(for: track, generation: gen) { [weak self] image in
                self?.musicPreview.setArtwork(image)
            }
            return
        }
        if let artTrack = album.artworkTrack {
            if let cached = MusicArtworkCache.shared.cachedImage(for: artTrack) {
                musicPreview.configure(album: album, artwork: cached)
                return
            }
            musicPreview.configure(album: album, artwork: nil)
            loadMusicArtwork(for: artTrack, generation: gen) { [weak self] image in
                self?.musicPreview.setArtwork(image)
            }
            return
        }
        musicPreview.configure(album: album, artwork: nil)
    }

    private func loadMusicArtwork(for track: MusicTrack, generation gen: Int,
                                  apply: @escaping @MainActor (NSImage?) -> Void) {
        musicArtworkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let image = await MusicArtworkCache.shared.artwork(for: track)
            guard let self = self, !Task.isCancelled, self.musicMode,
                  gen == self.musicArtworkGeneration,
                  self.selectedMusicAlbum?.id == track.albumKey else { return }
            apply(image)
        }
    }
}


struct PaletteMusicResults: Sendable {
    let search: MusicSearchResult
    let items: [ResultItem]

    @concurrent
    static func loadCatalog() async -> [MusicAlbum] {
        await MusicLibraryIndex.shared.catalog()
    }

    @concurrent
    static func filter(_ catalog: [MusicAlbum], query: String, limit: Int) async throws -> Self {
        try Task.checkCancellation()
        let total = catalog.reduce(0) { $0 + $1.trackCount }
        let search = MusicLibrarySearch.search(albums: catalog, totalTracks: total, query: query, limit: limit)
        try Task.checkCancellation()
        let items = try search.albums.map { albumResult -> ResultItem in
            try Task.checkCancellation()
            let album = albumResult.album
            let queueURLs = album.tracks.map { $0.url }
            let positions = Dictionary(album.tracks.enumerated().map { ($0.element.id, $0.offset) },
                                       uniquingKeysWith: { first, _ in first })
            let childItems = albumResult.children.map { track -> ResultItem in
                let durationText = MusicTrack.formatDuration(track.duration)
                let disc = track.showsDisc ? "CD \(track.disc) · " : ""
                let detail: String
                if let number = track.trackNumber {
                    detail = "第 \(number) 首 · \(durationText)"
                } else {
                    detail = "\(track.format.isEmpty ? "曲目" : track.format) · \(durationText)"
                }
                let startIndex = positions[track.id] ?? 0
                return ResultItem(
                    id: "music-song:\(track.id)",
                    title: track.title,
                    subtitle: disc + detail,
                    icon: "music.note",
                    tint: .systemPink,
                    defaultAction: .none,
                    command: .playMusic(queue: queueURLs, startIndex: startIndex, album: album.title),
                    subtitle2: durationText
                )
            }
            return ResultItem(
                id: "music-album:\(album.id)",
                title: album.title,
                subtitle: album.artist,
                icon: "opticaldisc.fill",
                tint: .systemPink,
                defaultAction: .none,
                subtitle2: "\(album.trackSummary) · \(MusicTrack.formatDuration(album.totalDuration))",
                children: childItems,
                childrenInitiallyCollapsed: albumResult.childrenInitiallyCollapsed,
                separatedChildrenStyle: true
            )
        }
        return Self(search: search, items: items)
    }
}
