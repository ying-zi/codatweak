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

// Host entry points are @MainActor-isolated (MusicLibrary,
// AggregateSearch, AccountStore all @MainActor in Coda source).
// The function TYPE must carry that isolation: calling an
// isolated async function through a nonisolated type generates
// the wrong call sequence (no executor hop/argument), which
// hung comments blank and crashed favorite in
// libswift_Concurrency (SIGBUS, garbage pc). All host async
// typealiases below are @MainActor for exactly this reason.
private typealias PlaylistTracksFn = @MainActor @convention(swift)
    (String, Int, [Int]) async throws -> Void

private typealias SongCommentsFn = @MainActor @convention(swift)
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
private typealias AggregateRequestFn = @MainActor @convention(swift)
    (YZMusicProvider, String, YZSearchKind, Int, Int) async throws -> YZSearchPageRaw
private struct YZStringWords { var a: UInt64; var b: UInt64 }

// AccountStore.toggleLike(trackID:) async — NOT imported by mangled
// name: a silgen import creates a flat-namespace bind (incl. the Tu
// thunk) that dyld must resolve at load time and fails the whole
// dylib if absent. ObjC resolves the host symbol at runtime and
// passes the pointer; we rebuild the thick closure (fn + context,
// context = account in x20, matching the method's self) by hand.
private typealias ToggleLikeFn = @MainActor (Int) async -> Void
private struct YZThickClosure {
    let fn: UInt
    let context: UnsafeRawPointer?
}

// v1.7.0 root-cause fix: a thick Swift closure's context is a
// heap object the caller retains/releases when the closure value
// is copied (captured into Task, held across suspension). The
// static host methods (MusicLibrary.*, AggregateSearch.request)
// were bitcast with context = the type's metadata pointer.
// swift_retain on enum metadata corrupts its second word;
// the call then hangs (comments empty) or resumes at a garbage
// pc in libswift_Concurrency (favorite SIGBUS, pc=0xb765626d).
// Those static methods never read Self (all member access is
// resolved directly in Coda source), so the context only has
// to be a real heap object that survives retain/release.
private final class YZStaticContext {}
private let yzStaticContext = YZStaticContext()
private func yzStaticThick(_ fnPointer: UInt) -> YZThickClosure {
    YZThickClosure(fn: fnPointer,
                   context: Unmanaged.passUnretained(yzStaticContext)
                       .toOpaque())
}

// Explicit ObjC name: without it Swift exports
// _OBJC_CLASS_$__TtC12YingziBridge8YZBridge while ObjC references
// _OBJC_CLASS_$_YZBridge, an undefined flat-namespace symbol that
// made dlopen fail on v1.1.

// MARK: - Aggregate (all signed-in platforms) native data
//
// Native AddToPlaylistContent does NOT read only the active
// account: platforms = AggregateMode.providers (every signed-in,
// enabled platform that can save), own platform first, each with
// AccountStore.createdPlaylists(on:) -- the active account's
// userPlaylists for the active platform and
// AggregateMode.libraries[provider].playlists for the rest
// (loaded by AggregateMode.refresh, which
// AccountStore.refreshLibrary also runs). Reading only
// AccountStore.userPlaylists showed one platform's lists --
// the user's screenshot shows 汽水音乐 section first, then
// 酷我音乐「未找到这首歌」. Same for comments:
// SongCommentSources.providers(for:) is every enabled platform
// with comments+search in the user's order, own included.

private func providerRaw(_ value: Any) -> String? {
    if let raw = value as? String { return raw }
    if let raw = mirrorChildren(value)["rawValue"] as? String {
        return raw
    }
    return nil
}

private func providerList(_ value: Any?) -> [String] {
    guard let value else { return [] }
    let found = deepFind(value) { mirror in
        (mirror.displayStyle == .collection ||
         mirror.displayStyle == .set) &&
        mirror.children.contains { providerRaw($0.value) != nil }
    }
    guard let found else { return [] }
    return Mirror(reflecting: found).children.compactMap {
        providerRaw($0.value)
    }
}

private func providerName(_ raw: String) -> String {
    switch raw {
    case "netease": return "网易云音乐"
    case "qq": return "QQ音乐"
    case "kugou": return "酷狗音乐"
    case "qishui": return "汽水音乐"
    case "bodian": return "波点音乐"
    case "kuwo": return "酷我音乐"
    default: return raw
    }
}

private func playlistFieldsList(_ value: Any?) -> [[String: Any]] {
    guard let value else { return [] }
    let array = deepFind(value) { mirror in
        mirror.displayStyle == .collection &&
        mirror.children.contains {
            mirrorChildren($0.value)["name"] is String &&
            mirrorChildren($0.value)["trackCount"] is Int
        }
    }
    guard let array else { return [] }
    return Mirror(reflecting: array).children.map {
        mirrorChildren($0.value)
    }
}

private func playlistRow(_ fields: [String: Any]) -> [String: Any]? {
    guard let id = fields["id"] as? Int,
          let name = fields["name"] as? String else { return nil }
    var pic = ""
    if let cover = fields["coverURL"] {
        pic = deepFind(cover) { $0.subjectType == String.self }
            as? String ?? ""
    }
    return ["id": id, "name": name, "pic": pic,
            "count": fields["trackCount"] as? Int ?? 0]
}

private func likedIDList(_ value: Any?) -> [Int] {
    guard let value else { return [] }
    let set = deepFind(value) { $0.subjectType == Set<Int>.self }
    return Array((set as? Set<Int>) ?? [])
}

/// One platform section exactly as native AddToPlaylistContent
/// builds it: liked row + created playlists only.
private func favoriteSection(provider: String, userID: String?,
                             playlists: [[String: Any]],
                             likedIDs: [Int]) -> [String: Any] {
    var liked: [String: Any]? = nil
    var created: [[String: Any]] = []
    let uid = userID.flatMap(Int.init)
    for fields in playlists {
        guard let row = playlistRow(fields) else { continue }
        if (fields["specialType"] as? Int) == 5 {
            if liked == nil { liked = row }
            continue
        }
        let subscribed = (fields["subscribed"] as? Bool) == true
        if subscribed { continue }
        var creatorID: Int? = nil
        if let creator = fields["creator"],
           let creatorStruct = structWithChild(creator, "userId") {
            creatorID = mirrorChildren(creatorStruct)["userId"] as? Int
        }
        // Native isCreated: qishui !subscribed; NetEase creator
        // must be the account; other platforms' creator ids are
        // catalog-internal, subscribed already separates saved
        // lists, so a non-subscribed list with a creator is own.
        let isCreated: Bool
        if provider == "qishui" {
            isCreated = true
        } else if provider == "netease" {
            isCreated = uid != nil && creatorID == uid
        } else {
            isCreated = creatorID != nil || uid == nil
        }
        if isCreated { created.append(row) }
    }
    var section: [String: Any] = [
        "provider": provider, "name": providerName(provider),
        "playlists": created, "likedIDs": likedIDs,
    ]
    if let liked { section["liked"] = liked }
    return section
}

private struct AggregateInfo {
    var order: [String] = []
    var disabled: Set<String> = []
    var libraries: [String: (userID: String,
                              playlists: [[String: Any]],
                              likedIDs: [Int])] = [:]
}

private func aggregateInfo(_ aggregate: AnyObject?) -> AggregateInfo {
    var info = AggregateInfo()
    guard let aggregate else { return info }
    info.order = providerList(childValue(aggregate, "order"))
    info.disabled = Set(providerList(
        childValue(aggregate, "disabledProviders")))
    if let stored = childValue(aggregate, "libraries"),
       let dict = deepFind(stored, match: {
           $0.displayStyle == .dictionary
       }) {
        for element in Mirror(reflecting: dict).children {
            let pair = mirrorChildren(element.value)
            guard let key = pair["key"],
                  let raw = providerRaw(key),
                  let library = pair["value"] else { continue }
            let fields = mirrorChildren(library)
            info.libraries[raw] = (
                userID: fields["userID"] as? String ?? "",
                playlists: playlistFieldsList(fields["playlists"]),
                likedIDs: likedIDList(fields["likedIDs"]))
        }
    }
    return info
}


/// Native capability declaration per platform, read from the
/// host's own registry objects: PluginManager.platforms ->
/// ScriptPlatform.descriptorBox.current (PlatformDescriptor) ->
/// endpoints keys (MusicServiceFeature). This is exactly what
/// MusicProvider.supports(_:) reads (descriptor.endpoints[f]);
/// guessing capabilities by platform name showed comment chips
/// for platforms with no comments (user, v1.6.7).
private func platformFeatures(_ pluginManager: AnyObject?)
    -> [String: Set<String>] {
    var out: [String: Set<String>] = [:]
    guard let pluginManager,
          let stored = childValue(pluginManager, "platforms"),
          let dict = deepFind(stored, match: {
              $0.displayStyle == .dictionary
          }) else { return out }
    for element in Mirror(reflecting: dict).children {
        let pair = mirrorChildren(element.value)
        guard let platform = pair["value"] else { continue }
        // ScriptPlatform: descriptorBox.current is the descriptor;
        // fall back to any child struct carrying endpoints.
        var descriptor: Any? = nil
        if let box = childValue(platform, "descriptorBox") {
            descriptor = structWithChild(box, "endpoints")
        }
        if descriptor == nil {
            descriptor = structWithChild(platform, "endpoints")
        }
        let fields = descriptor.map(mirrorChildren) ?? [:]
        guard let providerValue = fields["provider"],
              let raw = providerRaw(providerValue),
              let endpoints = fields["endpoints"] else { continue }
        var features: Set<String> = []
        if let epDict = deepFind(endpoints, match: {
            $0.displayStyle == .dictionary
        }) {
            for entry in Mirror(reflecting: epDict).children {
                let kv = mirrorChildren(entry.value)
                if let key = kv["key"] {
                    features.insert(String(describing: key))
                }
            }
        }
        out[raw] = features
    }
    return out
}

private func accountProvider(_ account: AnyObject) -> String {
    guard let stored = childValue(account, "provider"),
          let raw = deepFind(stored, match: {
              $0.subjectType == String.self
          }) as? String else { return "" }
    return raw
}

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
                                 fnPointer: UInt,
                                 completion: @escaping () -> Void) {
        guard trackID != 0, fnPointer != 0 else { completion(); return }
        let thick = YZThickClosure(
            fn: fnPointer,
            context: Unmanaged.passUnretained(account).toOpaque())
        let fn = unsafeBitCast(thick, to: ToggleLikeFn.self)
        Task { @MainActor in
            _ = account  // keep alive until the call lands
            await fn(trackID)
            completion()
        }
    }

    /// Native AddToPlaylistContent data for the active account:
    /// liked row (flagged specialType 5 playlist when present) and
    /// created playlists only -- AccountStore.createdPlaylists:
    /// qishui keeps !liked && !subscribed, every other platform
    /// keeps creator == profile userId && !liked. Subscribed and
    /// other people's lists are not save targets.
    @objc static func favoriteInfo(_ account: AnyObject) -> [String: Any] {
        var provider = ""
        if let stored = childValue(account, "provider"),
           let raw = deepFind(stored, match: { $0.subjectType == String.self }) as? String {
            provider = raw
        }
        var uid: Int? = nil
        if let stored = childValue(account, "profile"),
           let profile = structWithChild(stored, "userId") {
            uid = mirrorChildren(profile)["userId"] as? Int
        }
        guard let stored = childValue(account, "userPlaylists"),
              let array = deepFind(stored, match: { mirror in
                  mirror.displayStyle == .collection &&
                  mirror.children.contains {
                      mirrorChildren($0.value)["name"] is String &&
                      mirrorChildren($0.value)["trackCount"] is Int
                  }
              }) else {
            return ["loggedIn": uid != nil, "provider": provider,
                    "playlists": [[String: Any]]()]
        }
        var liked: [String: Any]? = nil
        var created: [[String: Any]] = []
        for element in Mirror(reflecting: array).children {
            let fields = mirrorChildren(element.value)
            guard let id = fields["id"] as? Int,
                  let name = fields["name"] as? String else { continue }
            var pic = ""
            if let cover = fields["coverURL"] {
                pic = deepFind(cover) { $0.subjectType == String.self }
                    as? String ?? ""
            }
            let row: [String: Any] = ["id": id, "name": name, "pic": pic,
                "count": fields["trackCount"] as? Int ?? 0]
            let isLikedList = (fields["specialType"] as? Int) == 5
            if isLikedList {
                if liked == nil { liked = row }
                continue
            }
            let subscribed = (fields["subscribed"] as? Bool) == true
            if provider == "qishui" {
                if !subscribed { created.append(row) }
            } else if let uid {
                var creatorID: Int? = nil
                if let creator = fields["creator"],
                   let creatorStruct = structWithChild(creator, "userId") {
                    creatorID = mirrorChildren(creatorStruct)["userId"] as? Int
                }
                if creatorID == uid { created.append(row) }
            }
        }
        var out: [String: Any] = ["loggedIn": uid != nil,
                                  "provider": provider,
                                  "playlists": created]
        if let liked { out["liked"] = liked }
        return out
    }

    /// Host MusicLibrary.playlistTracks(op:playlistID:trackIDs:).
    @objc static func addToPlaylist(op: String, trackID: Int, playlistID: Int,
                                    fnPointer: UInt, context: UInt,
                                    completion: @escaping (Bool, String?) -> Void) {
        guard trackID != 0, playlistID != 0, fnPointer != 0 else {
            completion(false, "trackID=\(trackID) playlistID=\(playlistID) fn=\(fnPointer)")
            return
        }
        // Static method on the MusicLibrary enum: Swift passes the
        // metatype as the closure context (x20). Bitcasting the raw
        // pointer alone left x20 undefined.
        _ = context
        let fn = unsafeBitCast(yzStaticThick(fnPointer),
                               to: PlaylistTracksFn.self)
        Task { @MainActor in
            do {
                try await fn(op, playlistID, [trackID])
                completion(true, nil)
            } catch {
                completion(false, String(describing: error))
            }
        }
    }

    /// Host MusicLibrary.createPlaylist(name:isPrivate:) -> Int?
    /// Exact-symbol only in ObjC; a missing symbol disables the
    /// plus button instead of binding a lookalike function.
    @objc static func createPlaylist(name: String, fnPointer: UInt,
                                     context: UInt,
                                     completion: @escaping (Int, String?) -> Void) {
        guard !name.isEmpty, fnPointer != 0 else {
            completion(0, "name/fn missing"); return
        }
        typealias CreateFn = @MainActor @convention(swift)
            (String, Bool) async throws -> Int?
        _ = context
        let fn = unsafeBitCast(yzStaticThick(fnPointer),
                               to: CreateFn.self)
        Task { @MainActor in
            do {
                let id = try await fn(name, false)
                completion(id ?? 0, id == nil ? "未能创建歌单" : nil)
            } catch {
                completion(0, String(describing: error))
            }
        }
    }

    /// Host MusicLibrary.songComments via exact symbol only.
    @objc static func loadComments(trackID: Int, latest: Bool,
                                   offset: Int, before: Double,
                                   fnPointer: UInt,
                                   context: UInt,
                                   completion: @escaping ([[String: Any]], String?, Bool, Int, Double) -> Void) {
        guard trackID != 0, fnPointer != 0 else {
            completion([], "trackID=\(trackID) fn=\(fnPointer)", false, 0, 0)
            return
        }
        _ = context
        let fn = unsafeBitCast(yzStaticThick(fnPointer),
                               to: SongCommentsFn.self)
        Task { @MainActor in
            do {
                // Native SongCommentsStore: limit 20 (loader default),
                // hot shows hotComments ONLY, latest comments ONLY
                // (SongCommentsPage.items(for:)); hasMore =
                // !unique.isEmpty && (more ?? hasMore ?? count>=20).
                let page = try await fn(trackID, latest ? .latest : .hot,
                                        offset, before, 20)
                let source = latest ? page.comments : page.hotComments
                var seen = Set<Int>()
                let unique = source.filter { seen.insert($0.commentId).inserted }
                let hasMore = !unique.isEmpty &&
                    (page.more ?? page.hasMore ?? (source.count >= 20))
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
                completion(rows, nil, hasMore, source.count,
                           source.last?.time ?? 0)
            } catch {
                completion([], String(describing: error), false, 0, 0)
            }
        }
    }


    /// Track's own platform (Track.provider: platformSong
    /// reference case, netease when there is no platform song).
    @objc static func currentTrackProvider(_ service: AnyObject) -> String {
        guard let stored = childValue(service, "currentTrack"),
              let track = structWithChild(stored, "id"),
              let song = mirrorChildren(track)["platformSong"],
              let songStruct = structWithChild(song, "reference"),
              let reference = mirrorChildren(songStruct)["reference"]
        else { return "netease" }
        // Enum case name: associated-value cases expose it as
        // the child label, plain cases describe as the name.
        if let label = Mirror(reflecting: reference).children.first?.label,
           label != "netease" {
            if label == "plugin" {
                let found = deepFind(reference) { mirror in
                    String(describing: mirror.subjectType)
                        .contains("MusicProvider") &&
                    mirror.children.contains {
                        $0.label == "rawValue"
                    }
                }
                if let found, let raw = providerRaw(found) {
                    return raw
                }
            }
            return label
        }
        let described = String(describing: reference)
        for known in ["netease", "qq", "kugou", "qishui", "bodian"]
        where described.hasPrefix(known) {
            return known
        }
        return "netease"
    }

    /// All-platform favorite sections, own platform first, then
    /// the user's platform order (native AddToPlaylistContent).
    @objc static func favoriteSections(_ account: AnyObject,
                                       aggregate: AnyObject?,
                                       pluginManager: AnyObject?,
                                       ownProvider: String)
        -> [[String: Any]] {
        let active = accountProvider(account)
        var uid: Int? = nil
        if let stored = childValue(account, "profile"),
           let profile = structWithChild(stored, "userId") {
            uid = mirrorChildren(profile)["userId"] as? Int
        }
        let info = aggregateInfo(aggregate)
        let features = platformFeatures(pluginManager)
        // Native AddToPlaylistContent.platforms: AggregateMode
        // .providers (signed-in + enabled, user order) filtered
        // to supportsFavoriteChanges || playlistTrackAddition,
        // own platform first. Signed-in here = active uid, or a
        // loaded AggregateMode library for that platform.
        func signedIn(_ provider: String) -> Bool {
            provider == active ? uid != nil
                : !(info.libraries[provider]?.userID.isEmpty ?? true)
        }
        func canSave(_ provider: String) -> Bool {
            guard let f = features[provider] else {
                // No descriptor read: keep the section rather
                // than hide a signed-in platform outright.
                return true
            }
            return f.contains("favoriteChanges") ||
                f.contains("playlistTrackAddition")
        }
        var order = info.order.filter {
            !info.disabled.contains($0) && signedIn($0) && canSave($0)
        }
        if order.isEmpty, signedIn(active) { order = [active] }
        order = order.filter { $0 == ownProvider } +
            order.filter { $0 != ownProvider }
        var sections: [[String: Any]] = []
        for provider in order where !provider.isEmpty {
            // Native gates: playlists only with
            // playlistTrackAddition, liked row only with
            // favoriteChanges.
            let f = features[provider]
            let showsLists = f?.contains("playlistTrackAddition") ?? true
            let showsLiked = f?.contains("favoriteChanges") ?? true
            var section: [String: Any]
            if provider == active {
                guard uid != nil else { continue }
                section = favoriteSection(
                    provider: provider,
                    userID: uid.map(String.init),
                    playlists: showsLists ? playlistFieldsList(
                        childValue(account, "userPlaylists")) : [],
                    likedIDs: likedIDList(
                        childValue(account, "likedTrackIDs")))
            } else if let library = info.libraries[provider] {
                section = favoriteSection(
                    provider: provider, userID: library.userID,
                    playlists: showsLists ? library.playlists : [],
                    likedIDs: library.likedIDs)
            } else { continue }
            if !showsLiked { section["liked"] = nil }
            section["features"] = Array(f ?? []).sorted()
            sections.append(section)
        }
        return sections
    }

    /// Native SongCommentSources.providers(for:) exactly:
    /// searchProviders (= user order) filtered to the track's
    /// own platform, plus enabled platforms whose descriptor
    /// declares BOTH comments and searchSongs. A platform with
    /// no comments capability never appears (user, v1.6.7:
    /// native only shows a platform that has comments).
    @objc static func commentProviders(_ aggregate: AnyObject?,
                                       pluginManager: AnyObject?,
                                       ownProvider: String)
        -> [[String: Any]] {
        let info = aggregateInfo(aggregate)
        let features = platformFeatures(pluginManager)
        var order = info.order.filter { provider in
            if provider == ownProvider { return true }
            guard !info.disabled.contains(provider),
                  let f = features[provider] else { return false }
            return f.contains("comments") &&
                f.contains("searchSongs")
        }
        if !order.contains(ownProvider) {
            order.insert(ownProvider, at: 0)
        }
        if order.isEmpty { order = [ownProvider] }
        return order.map {
            ["provider": $0, "name": providerName($0),
             "features": Array(features[$0] ?? []).sorted()]
        }
    }

    @objc static func isLikedAny(_ account: AnyObject,
                                 aggregate: AnyObject?,
                                 trackID: Int) -> Bool {
        if isLiked(account, trackID: trackID) { return true }
        let info = aggregateInfo(aggregate)
        return info.libraries.values.contains {
            $0.likedIDs.contains(trackID)
        }
    }

    /// All song hits (id+name) from host AggregateSearch.request.
    /// Track stride comes from the host Track metadata's value
    /// witness table (size/stride words), so every hit can be
    /// matched by name instead of blindly taking the first.
    /// The SearchPage value is leaked, never destroyed with a
    /// guessed layout.
    @objc static func searchTracks(keyword: String,
                                   provider: String,
                                   fnPointer: UInt,
                                   context: UInt,
                                   trackMetadata: UInt,
                                   completion: @escaping ([[String: Any]]) -> Void) {
        guard fnPointer != 0, !keyword.isEmpty else {
            completion([]); return
        }
        _ = context
        let fn = unsafeBitCast(yzStaticThick(fnPointer),
                               to: AggregateRequestFn.self)
        Task { @MainActor in
            do {
                let page = try await fn(
                    YZMusicProvider(rawValue: provider),
                    keyword, .songs, 20, 0)
                guard let buffer = page.w0 else {
                    completion([]); return
                }
                let count = buffer.load(fromByteOffset: 16,
                                        as: Int.self)
                guard count > 0, count <= 200 else {
                    completion([]); return
                }
                var stride = 0
                if trackMetadata != 0,
                   let meta = UnsafeRawPointer(
                       bitPattern: trackMetadata) {
                    // VWT sits one word before the metadata;
                    // stride is its 10th word.
                    let vwt = meta.load(fromByteOffset: -8,
                                        as: UnsafeRawPointer?.self)
                    if let vwt {
                        stride = vwt.load(fromByteOffset: 72,
                                          as: Int.self)
                    }
                }
                if stride < 32 || stride > 2048 { stride = 0 }
                var rows: [[String: Any]] = []
                let hits = stride == 0 ? 1 : min(count, 20)
                for i in 0..<hits {
                    let element = buffer.advanced(
                        by: 32 + i * stride)
                    let id = element.load(as: Int.self)
                    let words = element.load(
                        fromByteOffset: 8, as: YZStringWords.self)
                    let name = unsafeBitCast(words, to: String.self)
                    if id != 0 {
                        rows.append(["id": id, "name": name])
                    }
                }
                completion(rows)
            } catch {
                completion([["error": String(describing: error)]])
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
        _ = context
        let fn = unsafeBitCast(yzStaticThick(fnPointer),
                               to: AggregateRequestFn.self)
        Task { @MainActor in
            do {
                let page = try await fn(YZMusicProvider(rawValue: provider),
                                        keyword, .songs, 20, 0)
                guard let buffer = page.w0 else { completion([:]); return }
                // Swift array buffer: heap header 16, count, capacity,
                // then elements. Track starts id:Int, name:String.
                let count = buffer.load(fromByteOffset: 16, as: Int.self)
                guard count > 0, count <= 200 else { completion([:]); return }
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
