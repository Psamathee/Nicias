import Foundation

extension SelfTest {
    static func testMusicPlayback() async {
        func track(_ name: String) -> MusicTrack {
            let url = URL(fileURLWithPath: "/tmp/nicias-mock/Artist/Album/" + name + ".m4a")
            let parsed = MusicPosition(url)
            return MusicTrack(id: url.path, url: url, title: parsed.title, artist: "Artist", album: "Album",
                              duration: 123, trackNumber: parsed.track, format: "M4A", albumTrackCount: 1,
                              discNumber: parsed.disc)
        }
        let songs = [track("2-02 Fourth"), track("1-02 Second"), track("2-01 Third"), track("1-01 First")]
        let groups = MusicLibrarySearch.albumGroups(from: songs)
        guard let album = groups.first else { check(false, "生成多碟专辑"); return }
        check(groups.count == 1 && album.tracks.map(\.title) == ["First", "Second", "Third", "Fourth"] &&
              album.discCount == 2 && album.tracks.allSatisfy { $0.discTrackCount == 2 }, "按碟号、曲号排序并统计每碟曲数")
        let folders = MusicLibrarySearch.albumGroups(from: [track("Disc 2/01 B"), track("CD1/02 A")])
        check(folders.count == 1 && folders[0].tracks.map(\.title) == ["A", "B"], "CD1 与 Disc 2 子目录合并成同一张专辑")
        let big = MusicLibrarySearch.albumGroups(from: [track("10-01 Ten"), track("2-10 Two")])
        check(big.first?.tracks.map(\.disc) == [2, 10], "碟号和曲号按数字比较")
        check(MusicPosition.tagNumber("03/12", nil) == 3 &&
              MusicPosition.tagNumber(nil, Data([0, 0, 0, 2, 0, 3])) == 2 &&
              MusicPosition.tagNumber("0/0", nil) == nil, "识别 ID3 和 MP4 碟号，忽略无效值")
        check(!track("03 Song").showsDisc && track("03 Song").trackNumber == 3, "单碟保持简洁显示")
        do {
            let page = try await PaletteMusicResults.filter(groups, query: "third", limit: 20)
            guard let child = page.items.first?.children.first,
                  case .playMusic(let urls, let start, let title) = child.command else {
                check(false, "多碟专辑搜索结果可播放")
                return
            }
            check(child.subtitle.hasPrefix("CD 2 · 第 1 首") && start == 2 && urls == album.tracks.map(\.url),
                  "仅命中 CD 2 第 1 首时保留完整专辑队列与碟号")
            var calls = [[String]]()
            var replies = ["queue", "direct:4", "direct:3", "external", ""]
            let player = AppleMusicController { _, args in
                calls.append(args)
                guard !replies.isEmpty else { throw AppError("意外的额外调用") }
                return replies.removeFirst()
            }
            _ = try await player.select(queue: urls, startIndex: start, album: title)
            check(calls == [["3", "Album", "select", "0"] + urls.map(\.path)] &&
                  MusicQueueScript.source.contains("play track pos of pl") &&
                  !MusicQueueScript.source.contains("whose location"),
                  "音乐库播放队列：按专辑曲目顺序创建 Nicias Queue 并播放选中歌曲")
            _ = try await player.command(.nextTrack)
            _ = try await player.command(.previousTrack)
            _ = try await player.command(.nextTrack)
            _ = try await player.command(.previousTrack)
            check(calls[1].starts(with: ["next", "Album", "queue", "0"]) &&
                  calls[2].starts(with: ["previous", "Album", "direct", "4"]) &&
                  calls[3].starts(with: ["next", "Album", "direct", "3"]),
                  "单文件回退仍保留整张专辑和最新播放位置")
            check(calls.last?.isEmpty == true && replies.isEmpty, "离开当前专辑后交回音乐应用控制")
            let special = URL(fileURLWithPath: "/tmp/A\"B\\C\nD.m4a")
            var escaped = false
            let isolated = AppleMusicController { source, args in
                escaped = args.last == special.path && !source.contains(special.path)
                return "queue"
            }
            _ = try await isolated.select(queue: [special], startIndex: 0, album: "Test")
            check(escaped, "含引号、反斜线或换行的文件路径独立传参")
            var events: [String] = []
            let serial = AppleMusicController { _, args in
                events.append(args.first ?? "native")
                await Task.yield()
                events.append("done")
                return "queue"
            }
            let first = Task { try await serial.select(queue: urls, startIndex: 1, album: title) }
            while events.isEmpty { await Task.yield() }
            _ = try await serial.command(.nextTrack)
            _ = try await first.value
            check(events == ["2", "done", "next", "done"], "回车后紧接着切歌仍按发出顺序执行")
        } catch {
            check(false, "专辑播放与快捷键", error.localizedDescription)
        }
    }
}
