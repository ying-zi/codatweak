// YingziBridge — reads host (Coda) model state via Swift Mirror and
// calls host native functions. Source evidence (ying-zi/Coda main):
//   PlayerService.lyrics: ParsedLyrics?   (Core/Player/PlayerService.swift:254)
//   ParsedLyrics.lines: [LyricLine]       (Core/Models/LyricsParser.swift:39)
//   LyricLine { id, time, text, ... }     (LyricsParser.swift:11)
//   PlayerService.queue/shuffledQueue/playNextList/currentIndex/
//     currentTrack/shuffleEnabled         (PlayerService.swift:122-291)
//   Track { id, name, artists, ... }      (Core/Models/Track.swift:40)
//   AccountStore.likedTrackIDs: Set<Int>  (Core/Storage/AccountStore.swift:12)
//   AccountStore.toggleLike(trackID:) async (AccountStore.swift:333)
//   MusicLibrary.songComments(id:sort:offset:before:limit:)
//     async throws -> SongCommentsPage    (MusicLibrary+Routing.swift:194)
//   SongComment { commentId, user{nickname}, content, likedCount }
//                                         (Core/Models/SongComment.swift)
// @Published wrappers are unwrapped by recursive Mirror search, so
// no field offsets are hardcoded.

import Foundation

// MARK: - Mirror helpers

private func childValue(_ value: Any, _ label: String) -> Any? {
    for child in Mirror(reflecting: value).children {
        if child.label == label || child.label == "_" + label {
            return child.value
        }
    }
    return nil
}

/// Depth-first search for a value whose Mirror satisfies `match`.
private func deepFind(_ value: Any, depth: Int = 0,
                      match: (Mirror) -> Bool) -> Any? {
    if depth > 6 { return nil }
    let mirror = Mirror(reflecting: value)
    if match(mirror) { return value }
    for child in mirror.children {
        if let found = deepFind(child.value, depth: depth + 1, match: match) {
            return found
        }
    }
    return nil
}

private func mirrorChildren(_ value: Any) -> [String: Any] {
    var out: [String: Any] = [:]
    for child in Mirror(reflecting: value).children {
        if let label = child.label { out[label] = child.value }
    }
    return out
}

/// Unwrap Optional / Published layers down to a struct with `label`.
private func structWithChild(_ value: Any, _ label: String) -> Any? {
    deepFind(value) { mirror in
        mirror.children.contains { $0.label == label }
    }
}

private func trackRow(_ track: Any) -> [String: Any]? {
    let fields = mirrorChildren(track)
    guard let id = fields["id"] as? Int,
          let name = fields["name"] as? String else { return nil }
    var artist = ""
    if let artists = fields["artists"] {
        let names = Mirror(reflecting: artists).children.compactMap {
            mirrorChildren($0.value)["name"] as? String
        }
        artist = names.joined(separator: " / ")
    }
    var pic = ""
    if let album = fields["album"],
       let url = mirrorChildren(album)["picUrl"] as? String {
        pic = url
    }
    return ["id": id, "name": name, "artist": artist, "pic": pic]
}

private func trackArray(_ value: Any?) -> [[String: Any]] {
    guard let value else { return [] }
    // The stored property may sit inside Published storage.
    let array = deepFind(value) { mirror in
        mirror.displayStyle == .collection &&
        mirror.children.contains {
            mirrorChildren($0.value)["id"] is Int &&
            mirrorChildren($0.value)["name"] is String
        }
    }
    guard let array else { return [] }
    return Mirror(reflecting: array).children.compactMap {
        trackRow($0.value)
    }
}

private func intValue(_ value: Any?) -> Int? {
    guard let value else { return nil }
    if let int = value as? Int { return int }
    let found = deepFind(value) { $0.subjectType == Int.self }
    return found as? Int
}

private func boolValue(_ value: Any?) -> Bool {
    guard let value else { return false }
    if let bool = value as? Bool { return bool }
    let found = deepFind(value) { $0.subjectType == Bool.self }
    return (found as? Bool) ?? false
}

// MARK: - Host native function shapes (static MusicLibrary methods)

enum YZSongCommentSort: String { case hot, latest }

struct YZCommentAuthor { let userId: Int; let nickname: String; let avatarUrl: String? }
struct YZCommentReply { let user: YZCommentAuthor?; let content: String? }
struct YZSongComment {
    let commentId: Int
    let user: YZCommentAuthor
    let content: String
    let time: Double
    var likedCount: Int
    var liked: Bool
    let beReplied: [YZCommentReply]
}
struct YZSongCommentsPage {
    let comments: [YZSongComment]
    let hotComments: [YZSongComment]
    let total: Int?
    let more: Bool?
    // Host SongCommentsPage has this fifth field (SongComment.swift:51);
    // omitting it made our indirect-result buffer smaller than the
    // host writes — a real ABI mismatch, not a cosmetic one.
    let hasMore: Bool?
}

private typealias PlaylistTracksFn = @convention(swift)
    (String, Int, [Int]) async throws -> Void

private typealias SongCommentsFn = @convention(swift)
    (Int, YZSongCommentSort, Int, Double, Int) async throws -> YZSongCommentsPage

// Native SongCommentsStore(track:) does not read comments by the
// track's own ID alone: SongCommentSources finds the same song on
// a comment-capable platform (AggregateSearch.request) and reads
// there. A plugin track (negative hashed ID) whose platform has
// no comments capability throws unsupported on the direct call.
// Mirror that locator for NetEase: search title+artist, take the
// first hit. SearchPage is read raw (first song id/name only);
// the page value is intentionally leaked rather than destroyed
// with a guessed Track layout, which would corrupt the heap.
struct YZMusicProvider { let rawValue: String }
enum YZSearchKind: Int { case songs = 1, albums = 10, artists = 100, playlists = 1000 }
struct YZSearchPageRaw {
    var w0: UnsafeRawPointer?; var w1: UInt64; var w2: UInt64; var w3: UInt64
    var w4: UInt64; var w5: UInt64; var w6: UInt64; var w7: UInt64
    var w8: UInt64; var w9: UInt64; var w10: UInt64; var w11: UInt64
    var w12: UInt64; var w13: UInt64; var w14: UInt64; var w15: UInt64
}
private typealias AggregateRequestFn = @convention(swift)
    (YZMusicProvider, String, YZSearchKind, Int, Int) async throws -> YZSearchPageRaw
private struct YZStringWords { var a: UInt64; var b: UInt64 }

// AccountStore.toggleLike(trackID:) async — NOT imported by mangled
// name: a silgen import creates a flat-namespace bind (incl. the Tu
// thunk) that dyld must resolve at load time and fails the whole
// dylib if absent. ObjC resolves the host symbol at runtime and
// passes the pointer; we rebuild the thick closure (fn + context,
// context = account in x20, matching the method's self) by hand.
private typealias ToggleLikeFn = (Int) async -> Void
private struct YZThickClosure {
    let fn: UInt
    let context: UnsafeRawPointer?
}

// Explicit ObjC name: without it Swift exports
// _OBJC_CLASS_$__TtC12YingziBridge8YZBridge while ObjC references
// _OBJC_CLASS_$_YZBridge, an undefined flat-namespace symbol that
// made dlopen fail on v1.1.
@objc(YZBridge) final class YZBridge: NSObject {

    /// [[t: seconds, s: text, w: [[start, duration, text], ...]], ...]
    /// from PlayerService.lyrics. `w` carries LyricLine.words
    /// (per-word karaoke timings, LyricsParser.swift:23) when present.
    @objc static func lyricLines(_ service: AnyObject) -> [[String: Any]] {
        guard let stored = childValue(service, "lyrics"),
              let parsed = structWithChild(stored, "lines"),
              let lines = mirrorChildren(parsed)["lines"] else { return [] }
        var out: [[String: Any]] = []
        for element in Mirror(reflecting: lines).children {
            let fields = mirrorChildren(element.value)
            guard let time = fields["time"] as? Double,
                  let text = fields["text"] as? String,
                  !text.isEmpty else { continue }
            var words: [[Any]] = []
            if let rawWords = fields["words"] {
                let array = deepFind(rawWords) { $0.displayStyle == .collection }
                if let array {
                    for word in Mirror(reflecting: array).children {
                        let wf = mirrorChildren(word.value)
                        if let wt = wf["text"] as? String,
                           let start = wf["start"] as? Double,
                           let duration = wf["duration"] as? Double {
                            words.append([start, duration, wt])
                        }
                    }
                }
            }
            out.append(["t": time, "s": text, "w": words])
        }
        return out.sorted { ($0["t"] as? Double ?? 0) < ($1["t"] as? Double ?? 0) }
    }

    /// Live playback position from PlayerService.clock.progress
    /// (PlaybackClock, PlayerService.swift:83/220). The Now Playing
    /// elapsed value is a snapshot that does not advance on its own;
    /// using it froze lyric lookup near the song start (the
    /// 「暂无歌词」+ copyright-line preview). Includes the host
    /// lyrics timing offset (lyricsTimingSteps / 10).
    @objc static func playbackTime(_ service: AnyObject) -> Double {
        var progress: Double?
        if let clock = childValue(service, "clock") {
            progress = deepFind(clock) { $0.subjectType == Double.self } as? Double
        }
        if progress == nil, let stored = childValue(service, "progress") {
            progress = deepFind(stored) { $0.subjectType == Double.self } as? Double
        }
        let steps = intValue(childValue(service, "lyricsTimingSteps")) ?? 0
        return (progress ?? -1) + Double(steps) / 10.0
    }

    /// Host lyrics load state (PlayerService.swift:265/271):
    /// lyricsLoadFailed is set when a finished load found no
    /// lyrics; lyricsSourceLoading while a fetch is in flight.
    /// Lets the UI stay blank while loading and only show
    /// 「暂无歌词」once the host confirms there are none.
    @objc static func lyricsLoadState(_ service: AnyObject) -> [String: Any] {
        ["loading": boolValue(childValue(service, "lyricsSourceLoading")),
         "failed": boolValue(childValue(service, "lyricsLoadFailed"))]
    }

    /// Host native player page visibility
    /// (PlayerService.showNowPlaying, PlayerService.swift:281):
    /// the SwiftUI fullScreenCover behind the landscape chrome
    /// bar. Read so portrait restore can close it and hand over
    /// to the custom player instead of stacking under our bar.
    @objc static func nativePlayerShown(_ service: AnyObject) -> Bool {
        boolValue(childValue(service, "showNowPlaying"))
    }

    /// The host's own lyric clock object
    /// (PlayerService.lyricsCursor, LyricsCursor.swift): anchor +
    /// rate projection with slew-limited drift correction — the
    /// exact time the native karaoke view draws from. Reading
    /// the coarse published clock.progress instead quantized our
    /// wipe to the host's 200ms sampling steps.
    @objc static func lyricsCursor(_ service: AnyObject) -> AnyObject? {
        guard let stored = childValue(service, "lyricsCursor") else {
            return nil
        }
        let found = deepFind(stored) {
            String(describing: $0.subjectType).contains("LyricsCursor")
        }
        return found as AnyObject?
    }

    @objc static func isPlaying(_ service: AnyObject) -> Bool {
        boolValue(childValue(service, "isPlaying"))
    }

    @objc static func currentTrackID(_ service: AnyObject) -> Int {
        guard let stored = childValue(service, "currentTrack"),
              let track = structWithChild(stored, "id"),
              let id = mirrorChildren(track)["id"] as? Int else { return 0 }
        return id
    }

    /// Upcoming rows: playNextList + active queue after currentIndex,
    /// matching PlayerService.upcomingTracks / jumpToUpcoming(at:).
    @objc static func upcomingRows(_ service: AnyObject) -> [[String: Any]] {
        let shuffle = boolValue(childValue(service, "shuffleEnabled"))
        let queue = trackArray(childValue(service,
            shuffle ? "shuffledQueue" : "queue"))
        let inserted = trackArray(childValue(service, "playNextList"))
        let index = intValue(childValue(service, "currentIndex")) ?? -1
        var rows = inserted
        if index + 1 < queue.count {
            // Native upcomingTracks caps the queue tail at 200.
            rows += Array(queue[(index + 1)...].prefix(200))
        }
        return rows
    }

    /// [previous, next] rows for swipe preview (empty dict when
    /// none).
    ///
    /// Next-track rule (user-observed): read the playlist once
    /// after each track starts/loads. If the queue still has a
    /// next track (playNextList head first, then queue after
    /// currentIndex), that is the next track to preload. Only
    /// when the queue has no next do we fall back to the host
    /// FM / daily-recommend upcoming logic (fmUpcoming, which
    /// PlayerService advanceFM pops) to learn what plays next.
    /// `nextSource` tags which branch supplied the row, for logs.
    @objc static func neighborRows(_ service: AnyObject) -> [[String: Any]] {
        let shuffle = boolValue(childValue(service, "shuffleEnabled"))
        let queue = trackArray(childValue(service,
            shuffle ? "shuffledQueue" : "queue"))
        let inserted = trackArray(childValue(service, "playNextList"))
        let index = intValue(childValue(service, "currentIndex")) ?? -1
        let prev: [String: Any] = index > 0 && index - 1 < queue.count
            ? queue[index - 1] : [:]
        var next: [String: Any] = [:]
        var source = "none"
        if let head = inserted.first {
            next = head; source = "playNext"
        } else if index + 1 < queue.count {
            next = queue[index + 1]; source = "queue"
        } else if let fm = trackArray(childValue(service,
                                                 "fmUpcoming")).first {
            next = fm; source = "fmUpcoming"
        }
        if !next.isEmpty { next["nextSource"] = source }
        return [prev, next]
    }

    @objc static func isLiked(_ account: AnyObject, trackID: Int) -> Bool {
        guard trackID != 0,
              let stored = childValue(account, "likedTrackIDs") else {
            return false
        }
        let set = deepFind(stored) { $0.subjectType == Set<Int>.self }
        return (set as? Set<Int>)?.contains(trackID) ?? false
    }

    /// Host AccountStore.toggleLike — updates liked set, toasts and
    /// Now Playing like state itself.
    @objc static func toggleLike(_ account: AnyObject, trackID: Int,
                                 fnPointer: UInt) {
        guard trackID != 0, fnPointer != 0 else { return }
        let thick = YZThickClosure(
            fn: fnPointer,
            context: Unmanaged.passUnretained(account).toOpaque())
        let fn = unsafeBitCast(thick, to: ToggleLikeFn.self)
        Task { @MainActor in
            _ = account  // keep alive until the call lands
            await fn(trackID)
        }
    }

    /// AccountStore.userPlaylists rows (id/name/trackCount).
    @objc static func playlistRows(_ account: AnyObject) -> [[String: Any]] {
        guard let stored = childValue(account, "userPlaylists") else {
            return []
        }
        let array = deepFind(stored) { mirror in
            mirror.displayStyle == .collection &&
            mirror.children.contains {
                mirrorChildren($0.value)["name"] is String &&
                mirrorChildren($0.value)["trackCount"] is Int
            }
        }
        guard let array else { return [] }
        return Mirror(reflecting: array).children.compactMap { element in
            let fields = mirrorChildren(element.value)
            guard let id = fields["id"] as? Int,
                  let name = fields["name"] as? String else { return nil }
            // Native AddToPlaylistContent lists created playlists
            // only; the liked list (specialType 5) is the heart
            // row above, subscribed lists are not save targets.
            if (fields["specialType"] as? Int) == 5 { return nil }
            if (fields["subscribed"] as? Bool) == true { return nil }
            var pic = ""
            if let cover = fields["coverURL"] {
                pic = deepFind(cover) { $0.subjectType == String.self }
                    as? String ?? ""
            }
            return ["id": id, "name": name, "pic": pic,
                    "count": fields["trackCount"] as? Int ?? 0]
        }
    }

    /// Host MusicLibrary.playlistTracks(op:playlistID:trackIDs:).
    @objc static func addToPlaylist(trackID: Int, playlistID: Int,
                                    fnPointer: UInt, context: UInt,
                                    completion: @escaping (Bool, String?) -> Void) {
        guard trackID != 0, playlistID != 0, fnPointer != 0 else {
            completion(false, "trackID=\(trackID) playlistID=\(playlistID) fn=\(fnPointer)")
            return
        }
        // Static method on the MusicLibrary enum: Swift passes the
        // metatype as the closure context (x20). Bitcasting the raw
        // pointer alone left x20 undefined.
        let thick = YZThickClosure(
            fn: fnPointer,
            context: UnsafeRawPointer(bitPattern: context))
        let fn = unsafeBitCast(thick, to: PlaylistTracksFn.self)
        Task { @MainActor in
            do {
                try await fn("add", playlistID, [trackID])
                completion(true, nil)
            } catch {
                completion(false, String(describing: error))
            }
        }
    }

    /// Host MusicLibrary.songComments via shape-resolved symbol.
    @objc static func loadComments(trackID: Int, latest: Bool,
                                   fnPointer: UInt,
                                   context: UInt,
                                   completion: @escaping ([[String: Any]], String?) -> Void) {
        guard trackID != 0, fnPointer != 0 else {
            completion([], "trackID=\(trackID) fn=\(fnPointer)")
            return
        }
        let thick = YZThickClosure(
            fn: fnPointer,
            context: UnsafeRawPointer(bitPattern: context))
        let fn = unsafeBitCast(thick, to: SongCommentsFn.self)
        Task { @MainActor in
            do {
                let page = try await fn(trackID, latest ? .latest : .hot, 0, 0, 30)
                let source = latest ? page.comments
                    : page.hotComments + page.comments
                var seen = Set<Int>()
                let unique = source.filter { seen.insert($0.commentId).inserted }
                let rows = unique.map { c in
                    ["id": c.commentId,
                     "name": c.user.nickname,
                     "avatar": c.user.avatarUrl ?? "",
                     "content": c.content,
                     "time": c.time,
                     "likes": c.likedCount,
                     "liked": c.liked,
                     "replies": c.beReplied.map {
                         ($0.user.map { "@\($0.nickname)：" } ?? "")
                             + ($0.content ?? "原评论已删除")
                     }] as [String: Any]
                }
                completion(rows, nil)
            } catch {
                completion([], String(describing: error))
            }
        }
    }

    /// First NetEase hit for keyword via host AggregateSearch.request
    /// (the locator native SongCommentSources uses). Returns
    /// [id, name] or empty dict.
    @objc static func searchFirstTrack(keyword: String,
                                       provider: String,
                                       fnPointer: UInt,
                                       context: UInt,
                                       completion: @escaping ([String: Any]) -> Void) {
        guard fnPointer != 0, !keyword.isEmpty else {
            completion([:]); return
        }
        let thick = YZThickClosure(
            fn: fnPointer,
            context: UnsafeRawPointer(bitPattern: context))
        let fn = unsafeBitCast(thick, to: AggregateRequestFn.self)
        Task { @MainActor in
            do {
                let page = try await fn(YZMusicProvider(rawValue: provider),
                                        keyword, .songs, 20, 0)
                guard let buffer = page.w0 else { completion([:]); return }
                // Swift array buffer: heap header 16, count, capacity,
                // then elements. Track starts id:Int, name:String.
                let count = buffer.load(fromByteOffset: 16, as: Int.self)
                guard count > 0 else { completion([:]); return }
                let first = buffer.advanced(by: 32)
                let id = first.load(as: Int.self)
                let words = first.load(fromByteOffset: 8,
                                       as: YZStringWords.self)
                let name = unsafeBitCast(words, to: String.self)
                completion(["id": id, "name": name])
            } catch {
                completion(["error": String(describing: error)])
            }
        }
    }
}
