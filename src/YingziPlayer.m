// YingziPlayer — clean-room Coda enhancement dylib.
// Two jobs only:
//   1) Bottom bar: left circle (home), centre capsule (cover/title/
//      play-pause), right circle (library). Native tab bar and the
//      mini-player accessory are hidden; icons are drawn by us in
//      the host's native style (house.fill / library stack glyph,
//      accent #EC4949 when selected).
//   2) Own full-screen player page opened from the capsule: cover,
//      four lyric lines, title/artist sunk above the bar, thin
//      progress. Swipe up/down changes track, capsule toggles
//      play/pause, side circles leave. No grabber, no tap-to-close,
//      no swipe-down close.
// Playback control: PlayerService Swift methods resolved from the
// host binary's symbol table and called through x20 trampolines
// (validated singleton). Track metadata: MPNowPlayingInfoCenter.
// Lyrics/favorite/comment/queue: host native data and functions
// via YingziBridge.swift (Mirror over PlayerService/AccountStore
// models, AccountStore.toggleLike, MusicLibrary.songComments,
// PlayerService.jumpToUpcoming). No lock-screen-lyric dependency.

#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#include <string.h>
#include <stdint.h>

static NSString *const kVersion = @"YingziPlayer v1.7.4";
// v1.6.9 async isolation fix (user: favorite to the playing
// platform crashes; comments blank; how is comment-platform
// capability judged?). Root cause: every host async entry
// point is @MainActor-isolated (MusicLibrary enum,
// AggregateSearch, AccountStore -- verified in Coda source),
// but the bridge typealiases were nonisolated, so the call
// sequence was wrong: comments hung (blank, completion never
// fired), favorite crashed in libswift_Concurrency. All five
// host async types now carry @MainActor. Capability judgment
// IS native data: descriptor endpoints from PluginManager ->
// ScriptPlatform, the same declaration MusicProvider
// .supports(_:) reads, filtered by the native
// SongCommentSources/AddToPlaylistContent rules. Native
// comments are NOT loaded with the song (store is created on
// tap, column task reloads); to match the smooth switch the
// user sees natively, hot comments for the own platform are
// prefetched on track change while the player is open and
// rendered from cache on tap. Watchdogs: a hung load/save
// shows a timeout error instead of blank/stuck saving.
// v1.6.8 native-button hook alignment (user: only the queue
// called native; comments/favorite must hook the native App's
// button behavior, and tapping favorite crashed v1.6.7).
// Crash: v1.6.7 called AccountStore.refreshLibrary on favorite
// OPEN -- native AddToPlaylistContent never does that (it only
// refreshes after save/remove); the crash log is SIGBUS in
// libswift_Concurrency on the main queue. Removed: sections
// read the libraries the host already loaded, like native.
// Comments/favorite platform lists now read the host's own
// capability declarations (PluginManager -> ScriptPlatform
// descriptor endpoints, what MusicProvider.supports reads)
// and apply the native filters exactly: comments =
// SongCommentSources.providers(for:) (own + enabled with
// comments+searchSongs; a platform without comments never
// shows), favorite = AddToPlaylistContent.platforms
// (signed-in+enabled with favoriteChanges||
// playlistTrackAddition, own first; lists gated on
// playlistTrackAddition, liked row on favoriteChanges).
// Comments no longer auto-advance platforms: native
// SongCommentsStore defaults to the track's own platform and
// stays there, showing the error; switching is the user's
// tap on the platform bar. Queue verified: rows are our UI,
// jump/remove are native PlayerService calls.
// v1.6.7 all-platform native data (user screenshots: native
// landscape favorite shows 汽水音乐 section with all its
// playlists, then 酷我音乐「未找到这首歌」; comments show a
// platform switcher + 热门/最新). Ours read only the active
// AccountStore, so most playlists never appeared and comments
// only tried the track ID + netease/qq first-hit search. Now:
// opening favorite calls native AccountStore.refreshLibrary
// (active + AggregateMode other platforms), sections come from
// AggregateMode.libraries + active account, own platform
// first; saving to another platform searches that platform
// (AggregateSearch.request, exact-name match among all hits,
// Track stride from host metadata VWT) for its copy of the
// song. Comments get the native platform bar (user order, own
// included); a platform without the song/comments advances to
// the next, tapping a platform loads only it.
// v1.6.6 native alignment (user: comments tap crashed, favorite
// list/behavior differed from native). Read native portrait +
// landscape NowPlayingView: star toggles playlistTrack over the
// current iPadPanel (closing returns to comments/queue/lyrics),
// comments/queue toggle iPadPanel <-> lyrics and clear the
// playlist panel, queue row tap jumps WITHOUT closing, hot =
// hotComments only / latest = comments only, limit 20, offset/
// before pagination with load-more. Favorite list is native
// created-playlists only (creator == uid; qishui !subscribed),
// liked row carries its playlist name/count/cover, save closes
// only on success. Crash guard: comments/search/playlistTracks
// bind EXACT mangled symbols only -- the v1.6.4 shape/any
// fallback could bind a lookalike function and crash on tap;
// a missing exact symbol shows unavailable instead.
// v1.6.5 fixed player frame (user): the player page is one
// overall frame; tapping star/comments/queue only swaps the
// cover+lyrics region for panel content. Title row, the three
// action buttons (same place, same style), progress and the
// bottom bar never move or change. The v1.6.3/1.6.4 panel
// copied the native landscape layout instead (72pt header with
// the star moved top-right, comments/queue/lyrics utility row
// above the bar), so the buttons jumped -- wrong shell. Panel
// is now transparent over the page's own blurred backdrop and
// confined above the title row; cover/lyrics hide while it is
// open. Comments root cause: static Swift methods mangle with
// a trailing Z (...YaKFZ); the exact names and shape suffixes
// for songComments / AggregateSearch.request / playlistTracks
// all lacked it, so none of them ever resolved. Fixed, plus
// the same-song fallback now also runs on an empty direct
// result and tries QQ after NetEase. Settings page shows the
// version so the installed build is identifiable on device.
// v1.6.4 panel functions actually wired (v1.6.3 form was right,
// comments showed 评论不可用, queue/favorite half-dead). Native
// landscape utility buttons toggle iPadPanel in NowPlayingView;
// comments come from SongCommentsStore(track:), whose locator
// (SongCommentSources) finds the same song on a comment-capable
// platform via AggregateSearch.request -- a plugin track ID alone
// throws unsupported. Also MusicLibrary.songComments may not
// survive as a clean symtab name (only called from the store's
// loader closure, WMO can internalize/clone it), so resolution
// now tries exact, shape, then any containing symbol (preferring
// MusicLibrary, then PlatformCatalogStore.comments with its
// shared instance as context) and logs candidates on failure.
// Comments fall back to the NetEase same-song search; queue rows
// long-press removeUpcoming like native; favorite rows use
// coverURL and drop liked/subscribed duplicates.
// v1.6.3 in-page panels (host native NowPlayingView read-through):
// star/comments/queue no longer present half sheets. Native:
// star (TrackInfoRow) toggles playlistTrack -> AddToPlaylistColumn
// (收藏到歌单 + search + liked/playlist rows, tap closes); bottom
// utility text.bubble/list.bullet toggle iPadPanel comments/queue
// <-> lyrics, quote.bubble back to lyrics; content panel replaces
// artwork/lyrics under a 72pt small-cover header, only the utility
// bar stays at the bottom, pages crossfade 0.24s. Mirrored here:
// panel inside the player page over the same blurred backdrop,
// header + panel title + scroll + utility row, bottom three-button
// bar untouched; same host data/functions as before.
// v1.6.2 backup settings entry: another plugin could grab
// or cover the top-left settings entry, so a two-finger
// long press anywhere in the host window opens our settings
// page too (same openPluginSettings path, duplicate-guarded).
// v1.6.1 settings entry capsule: the plain red 插件 text at
// top-left now wears the same capsule as the host's 完成
// button top-right. Its frame is measured live from that
// button (mirrored to the left, same width/height/center),
// so the pair stays symmetric whatever the host toolbar
// metrics are; glass material + dynamic tint matches the
// white capsule in light mode and adapts in dark.
// v1.6.0 bar during player slide-in: presentation container
// sometimes inserts above the window bar AFTER openPlayer's
// same-runloop re-front; the 0.5s tick then misses the
// ~0.35s slide, so the three buttons vanished until the
// page settled (occasionally, frame-measured). displayTick
// now re-fronts the bar every frame while the player is
// being presented.
// v1.5.99 settings entry fix: v1.5.98 walked only the
// presented chain looking for a UINavigationController and
// set leftBarButtonItem -- the settings sheet root is a
// UIHostingController (NavigationStack inside), so it never
// matched, and SwiftUI rebuilds nav items from toolbar state
// and wipes leftBarButtonItem anyway (original fork learned
// this: entry must be a UIButton direct subview of the nav
// bar). Now: find the visible nav bar titled 设置 inside the
// presented sheet, add the entry as its subview (root page
// only; backItem means subpage, remove), tap pushes our page
// onto the stack found in the sheet, modal fallback if none.
// v1.5.98 autoplay + settings page. Root cause of autoplay
// never firing (device logs, many launches): hostPlaying=0
// but ratePlaying=1 -- the NowPlaying playback rate survives
// from the previous session while the host restores paused,
// and autoplayOnce treated either signal as "already
// playing" and never toggled. Host PlayerService.isPlaying
// is now the only authority (it is false on restore, true
// the moment startPlaying runs); the stale rate is ignored
// for the autoplay decision and the capsule glyph. Readiness
// (service/track/fn) is polled without toggling, the toggle
// itself still fires exactly once. Settings: like the
// original fork, a top-left entry on the host settings page
// pushes our settings page; its one switch (open-app
// autoplay, default on) persists in NSUserDefaults.
static NSString *const kAutoplayDefaultsKey =
    @"YingziPlayer.autoplayOnLaunch";
static BOOL YZAutoplayEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults]
        objectForKey:kAutoplayDefaultsKey];
    return v ? [v boolValue] : YES;
}
// v1.5.97 REVERT per user tradeoff: back to the v1.5.84
// state (rotation good everywhere; native-landscape return
// has a one/few-frame flash, tolerated). Later attempts to
// kill that flash (v1.5.85-96) introduced a whole-screen
// viewpoint rotation on return, which is worse. Only two
// changes on top of v1.5.84: (1) bar goes UNDER the native
// container on manual exit and native return instead of
// bringSubviewToFront, so the three buttons no longer sit
// opaque on the landscape page during the exit crossfade;
// (2) manual enter/exit crossfade 0.55 -> 0.30, matching
// the host native pages' rotation duration.
// v1.5.51 baseline (user-confirmed perfect) + only three fixes:
// 1) native-landscape return gets the manual crossfade
//    transition back (v1.5.52 route, device-verified);
// 2) bottom bar is pre-staged in final narrow form and never
//    hidden/rebuilt/re-morphed on that return (no flash);
// 3) shake ignore windows end with the transition instead of
//    outliving it, so the third shake of a round trip is not
//    swallowed (host cooldown already absorbs double
//    detection). Supported orientations are held portrait
//    after the native return until the next shake, so the
//    host pin cannot late-rotate the interface (black
//    corners). v1.5.78: that portrait hold is NOT released
//    at the next player shake -- releasing it let the host's
//    still-landscape forced mask rotate the interface under
//    the manual page on presentation changes (upside-down /
//    stuck on repeated shakes, native-landscape route only).
//    The hold survives manual round trips and is released
//    only when a tab-page shake passes to the host.
// v1.5.83 (user scheme): the custom player page carries its
// own solidified copy of the three buttons at its bottom,
// pixel-identical and exactly under the window-level bar.
// The window bar still flashes one frame on the landscape->
// portrait landing (presentation container covers it), but
// the in-page copy shows through that frame unchanged, so
// the eye sees no flash. Only the player page needs this:
// other pages revert to the host native landscape bar.
// v1.5.84: on the native-landscape return the window capsule
// showed blank for a beat -- its play icon had been cleared
// in wide (tab-page) form, the return pre-stage never put it
// back, and tick skips refreshBar for the whole return. Both
// capsule icons are now synced synchronously at pre-stage
// (and whenever the in-page copy becomes visible), so the
// dynamic play/pause glyph is present from the first frame.
static NSUInteger gSupportedOverrideMask;
static void YZEnsureSupportedOverrideInstalled(void);
static void YZSetSupportedOverride(NSUInteger mask);
// QQ simple: bar sits low, ~7pt above the safe area (was 18).
static const CGFloat kBarBottomGap = 7;
/// Total whitespace under the bar (safe area + gap) halved
/// (v1.5.13 feedback: library page reserves little at the
/// bottom, bar sat too high). Bar dips into the safe area.
static CGFloat YZBarBottomWhitespace(CGFloat safeBottom) {
    return (safeBottom + kBarBottomGap) / 2;
}
static const CGFloat kBarHeight = 56;
static const CGFloat kSideDiameter = 56;

/// QQ-simple lyric mask (v1.4.5): non-highlighted lines are
/// rendered to an image and Gaussian-blurred into an overlay, so
/// they read as a frosted smear (farther = blurrier + fainter),
/// while the highlighted line stays sharp. The v1.4.4 attempt
/// (CIFilter on label.layer.filters, radius 2) was invisible on
/// device. Core Image classes are looked up at runtime so no
/// extra framework link is needed; if unavailable, a downscale/
/// upscale blur gives the same frosted result. Results are
/// cached per text/font/size/grade; overlays only regenerate
/// when their key changes (updateFullLyrics runs per frame).
static NSMutableDictionary<NSString *, UIImage *> *YZBlurCache(void) {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    return cache;
}

static UIImage *YZCIBlur(UIImage *src, CGFloat radius) {
    Class ciImage = NSClassFromString(@"CIImage");
    Class ciFilter = NSClassFromString(@"CIFilter");
    Class ciContext = NSClassFromString(@"CIContext");
    if (!ciImage || !ciFilter || !ciContext || !src.CGImage) return nil;
    @try {
        id input = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
            ciImage, @selector(imageWithCGImage:), src.CGImage);
        id filter = ((id (*)(id, SEL, NSString *))objc_msgSend)(
            ciFilter, @selector(filterWithName:), @"CIGaussianBlur");
        if (!input || !filter) return nil;
        [filter setValue:input forKey:@"inputImage"];
        [filter setValue:@(radius) forKey:@"inputRadius"];
        id output = [filter valueForKey:@"outputImage"];
        CGRect extent = ((CGRect (*)(id, SEL))objc_msgSend)(
            input, @selector(extent));
        output = ((id (*)(id, SEL, CGRect))objc_msgSend)(
            output, @selector(imageByCroppingToRect:), extent);
        static id sharedCtx;
        if (!sharedCtx) {
            sharedCtx = ((id (*)(id, SEL, id))objc_msgSend)(
                ciContext, @selector(contextWithOptions:), nil);
        }
        id ctx = sharedCtx;
        CGImageRef cg = ((CGImageRef (*)(id, SEL, id, CGRect))objc_msgSend)(
            ctx, @selector(createCGImage:fromRect:), output, extent);
        if (!cg) return nil;
        UIImage *out = [UIImage imageWithCGImage:cg scale:src.scale
            orientation:UIImageOrientationUp];
        CGImageRelease(cg);
        return out;
    } @catch (NSException *e) {
        return nil;
    }
}

/// Frosted fallback / background blur: shrink hard, scale back up
/// with interpolation. Deterministic, no Core Image needed.
static UIImage *YZDownscaleBlur(UIImage *src, CGFloat factor) {
    CGSize size = src.size;
    if (size.width < 2 || size.height < 2) return src;
    CGSize small = CGSizeMake(MAX(2, size.width * factor),
                              MAX(2, size.height * factor));
    UIGraphicsImageRendererFormat *fmt =
        [[UIGraphicsImageRendererFormat alloc] init];
    fmt.scale = 1;
    fmt.opaque = NO;
    UIImage *tiny = [[[UIGraphicsImageRenderer alloc]
        initWithSize:small format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [src drawInRect:CGRectMake(0, 0, small.width, small.height)];
        }];
    return [[[UIGraphicsImageRenderer alloc]
        initWithSize:size format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextSetInterpolationQuality(ctx.CGContext,
                kCGInterpolationHigh);
            [tiny drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
}

static UIImage *YZBlurredTextImage(NSString *text, UIFont *font,
                                   CGSize size, NSTextAlignment align,
                                   CGFloat radius, BOOL centerVertically) {
    if (!text.length || size.width < 4 || size.height < 4) return nil;
    NSString *key = [NSString stringWithFormat:@"%@|%.0f|%.0fx%.0f|%ld|%.0f|%d",
        text, font.pointSize, size.width, size.height,
        (long)align, radius, centerVertically];
    UIImage *cached = YZBlurCache()[key];
    if (cached) return cached;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByWordWrapping;
    NSDictionary *attrs = @{NSFontAttributeName: font,
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSParagraphStyleAttributeName: style};
    CGFloat textHeight = [text boundingRectWithSize:
        CGSizeMake(size.width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:attrs context:nil].size.height;
    textHeight = MIN(textHeight, size.height);
    CGFloat y = centerVertically ? (size.height - textHeight) / 2 : 0;
    UIGraphicsImageRendererFormat *fmt =
        [[UIGraphicsImageRendererFormat alloc] init];
    fmt.scale = [UIScreen mainScreen].scale;
    fmt.opaque = NO;
    UIImage *sharp = [[[UIGraphicsImageRenderer alloc]
        initWithSize:size format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [text drawInRect:CGRectMake(0, y, size.width, textHeight)
                withAttributes:attrs];
        }];
    UIImage *blurred = YZCIBlur(sharp, radius * fmt.scale)
        ?: YZDownscaleBlur(sharp, MAX(0.04, 1.0 / (radius * 2.2)));
    if (blurred) {
        if (YZBlurCache().count > 90) [YZBlurCache() removeAllObjects];
        YZBlurCache()[key] = blurred;
    }
    return blurred;
}

/// Apply graded frost to a lyric label via its overlay image view.
/// distance 0 = highlighted: overlay hidden, label sharp at alpha 1.
/// distance >= 1: label hidden, blurred overlay at the given alpha.
static const char kYZBlurKey;
static void YZApplyLyricBlur(UILabel *label, UIImageView *overlay,
                             NSInteger distance, CGFloat alpha,
                             NSTextAlignment align, BOOL centerVertically) {
    if (!label || !overlay) return;
    overlay.frame = label.frame;
    if (distance <= 0) {
        overlay.hidden = YES;
        label.alpha = 1;
        return;
    }
    // Slight frost only: font-size contrast already separates
    // the highlight row, so non-highlight rows stay clearly
    // readable with a light blur (user feedback v1.5.3).
    CGFloat radius = MIN(1.6, 0.8 + (distance - 1) * 0.5);
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%.0fx%.0f",
        label.text ?: @"", (long)distance,
        label.bounds.size.width, label.bounds.size.height];
    NSString *lastKey = objc_getAssociatedObject(overlay, &kYZBlurKey);
    if (![key isEqualToString:lastKey ?: @""] || !overlay.image) {
        overlay.image = YZBlurredTextImage(label.text ?: @"", label.font,
            label.bounds.size, align, radius, centerVertically);
        objc_setAssociatedObject(overlay, &kYZBlurKey, key,
            OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    if (overlay.image) {
        overlay.hidden = NO;
        overlay.alpha = alpha;
        label.alpha = 0;
    } else {
        // No image (empty text / zero size): plain fade fallback.
        overlay.hidden = YES;
        label.alpha = alpha;
    }
}

/// Blurred full-screen background from a cover: shrink to ~160pt
/// wide and blur hard; the page's material blur + shade sit on top.
static UIImage *YZBlurredBackgroundImage(UIImage *cover) {
    if (!cover) return nil;
    CGFloat w = 160;
    CGFloat h = MAX(160, w * cover.size.height / MAX(cover.size.width, 1));
    UIGraphicsImageRendererFormat *fmt =
        [[UIGraphicsImageRendererFormat alloc] init];
    fmt.scale = 1;
    fmt.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(w, h) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [cover drawInRect:CGRectMake(0, 0, w, h)];
        }];
    return YZCIBlur(small, 22) ?: YZDownscaleBlur(small, 0.08);
}

#pragma mark - Skeleton placeholders

/// Taobao-style loading placeholders for fast swipes with no
/// precached cover/title yet: grey blocks that pulse gently and
/// are filled in place when the real content lands (no layout
/// change, no flash).
static UIView *YZSkeletonBar(NSInteger tag) {
    UIView *bar = [[UIView alloc] init];
    bar.tag = tag;
    bar.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.16];
    bar.layer.cornerRadius = 6;
    bar.userInteractionEnabled = NO;
    bar.hidden = YES;
    return bar;
}

static UIImageView *YZSkeletonNote(NSInteger tag) {
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:44
            weight:UIImageSymbolWeightLight];
    UIImageView *note = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:@"music.note"]
            imageByApplyingSymbolConfiguration:cfg]];
    note.tag = tag;
    note.tintColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.35];
    note.contentMode = UIViewContentModeCenter;
    note.userInteractionEnabled = NO;
    note.hidden = YES;
    return note;
}

/// Immersive cover (v1.5.14, uncropped v1.5.17): the frame is
/// capped at square (height == screen width) and the image is
/// aspectFit, so the cover's full width always lands inside the
/// screen — the old taller-than-wide frame aspectFilled a square
/// cover to the frame height and cropped both sides, pushing
/// cover text off-screen (device feedback). Bottom edge fades
/// with a gradient mask into the bottom-strip-tinted blurred
/// background / lyrics below, so it still reads as one picture.
static void YZLayoutImmersiveCover(UIImageView *cover,
                                   CGFloat width,
                                   CGFloat coverHeight,
                                   CGFloat top) {
    cover.contentMode = UIViewContentModeScaleAspectFit;
    // Shifted below the top safe area (v1.5.19): cover text at
    // the top edge was hidden behind the Dynamic Island / status
    // bar. The vacated strip above is filled by the mirrored
    // blurred top-strip extension (YZCoverTopBlurImage).
    cover.frame = CGRectMake(0, top, width, MIN(coverHeight, width));
    cover.layer.cornerRadius = 0;
    CAGradientLayer *fade;
    if ([cover.layer.mask isKindOfClass:[CAGradientLayer class]]) {
        fade = (CAGradientLayer *)cover.layer.mask;
    } else {
        fade = [CAGradientLayer layer];
        // Long fade at BOTH ends: bottom into lyrics (v1.5.14)
        // and top into the blurred extension above (v1.5.21 —
        // the crisp cover top edge against the blurred strip
        // read as a hard seam / gray bar on light covers).
        fade.colors = @[
            (id)[UIColor clearColor].CGColor,
            (id)[UIColor blackColor].CGColor,
            (id)[UIColor blackColor].CGColor,
            (id)[UIColor clearColor].CGColor];
        fade.locations = @[@0, @0.30, @0.58, @1];
        cover.layer.mask = fade;
    }
    fade.frame = cover.bounds;
}

/// Blurred image of the cover's top strip, stretched (mirrored)
/// into the safe-area strip above the shifted-down cover so the
/// top reads as the same picture continuing up, no seam and no
/// two-region split (v1.5.19 feedback). Cached on the source
/// image pointer: refreshPlayer runs twice a second.
static UIImage *YZCoverTopBlurImage(UIImage *image) {
    if (!image) return nil;
    static __weak UIImage *cachedSource;
    static UIImage *cachedResult;
    if (cachedSource == image && cachedResult) return cachedResult;
    CGImageRef cg = image.CGImage;
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (!w || !h) return nil;
    size_t stripH = MAX(1, h / 6);
    CGImageRef strip = CGImageCreateWithImageInRect(cg,
        CGRectMake(0, 0, w, stripH));
    if (!strip) return nil;
    UIImage *stripImage = [UIImage imageWithCGImage:strip];
    CGImageRelease(strip);
    CGFloat sw = 160;
    CGFloat sh = MAX(24, sw * stripImage.size.height /
                   MAX(stripImage.size.width, 1));
    UIGraphicsImageRendererFormat *fmt =
        [[UIGraphicsImageRendererFormat alloc] init];
    fmt.scale = 1;
    fmt.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(sw, sh) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [stripImage drawInRect:CGRectMake(0, 0, sw, sh)];
        }];
    UIImage *result = YZCIBlur(small, 18) ?:
        YZDownscaleBlur(small, 0.08);
    cachedSource = image;
    cachedResult = result;
    return result;
}

/// Lay out the top extension: fills 0..coverTop and continues
/// well under the cover's top fade zone, mirrored vertically.
/// The cover fades in over it across ~30% of its height, so
/// blurred extension -> crisp cover is one long gradient with
/// no hard edge (v1.5.21, same treatment as the bottom).
static void YZLayoutTopExtension(UIImageView *ext, CGFloat width,
                                 CGFloat coverTop, UIImage *cover) {
    ext.transform = CGAffineTransformIdentity;
    ext.frame = CGRectMake(0, 0, width, coverTop + width * 0.34);
    ext.contentMode = UIViewContentModeScaleToFill;
    ext.clipsToBounds = YES;
    ext.transform = CGAffineTransformMakeScale(1, -1);
    UIImage *blur = YZCoverTopBlurImage(cover);
    if (ext.image != blur) ext.image = blur;
    ext.hidden = blur == nil || coverTop <= 0;
}

/// Average color of the cover's bottom strip, so the lower
/// background is tinted from the cover itself (same hue family)
/// instead of a fixed dark shade — cover + lyrics read as one
/// picture, no two-region seam (v1.5.15 feedback).
static UIColor *YZCoverBottomColor(UIImage *image) {
    if (!image) return nil;
    CGImageRef cg = image.CGImage;
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (!w || !h) return nil;
    size_t stripH = MAX(1, h / 8);
    CGImageRef strip = CGImageCreateWithImageInRect(cg,
        CGRectMake(0, h - stripH, w, stripH));
    if (!strip) return nil;
    unsigned char px[4] = {0, 0, 0, 0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs,
        kCGImageAlphaPremultipliedLast);
    UIColor *color = nil;
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), strip);
        // Darken a touch for lyric contrast, keep the hue.
        color = [UIColor colorWithRed:px[0] / 255.0 * 0.72
                                green:px[1] / 255.0 * 0.72
                                 blue:px[2] / 255.0 * 0.72
                                alpha:1];
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    CGImageRelease(strip);
    return color;
}

static void YZSetSkeletonPulse(UIView *view, BOOL on) {
    if (!view) return;
    if (on) {
        if (![view.layer animationForKey:@"yzSkeletonPulse"]) {
            CABasicAnimation *pulse =
                [CABasicAnimation animationWithKeyPath:@"opacity"];
            pulse.fromValue = @0.55;
            pulse.toValue = @1.0;
            pulse.duration = 0.7;
            pulse.autoreverses = YES;
            pulse.repeatCount = HUGE_VALF;
            [view.layer addAnimation:pulse
                              forKey:@"yzSkeletonPulse"];
        }
    } else {
        [view.layer removeAnimationForKey:@"yzSkeletonPulse"];
    }
}

#pragma mark - Karaoke label (progress-bar wipe)

/// Current lyric line drawn as a progress-bar cover: dim text
/// underneath, bright text clipped to a horizontal front that
/// advances continuously through characters — half a character
/// sung = half of it bright. Per-character alpha (v1.4.4) still
/// read as whole-character jumps on device. sweep is a fractional
/// character position; sweep < 0 draws plain (not singing yet).
@interface YZKaraokeLabel : UILabel
@property (nonatomic, assign) double sweep;
@property (nonatomic, assign) BOOL verticalCenter;
@property (nonatomic, assign) CGFloat lineSpacing;
@end

@implementation YZKaraokeLabel
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _sweep = -1;
        self.contentMode = UIViewContentModeRedraw;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;
    }
    return self;
}
- (void)setSweep:(double)sweep {
    if (fabs(sweep - _sweep) < 0.002) return;
    _sweep = sweep;
    [self setNeedsDisplay];
}
- (void)setText:(NSString *)text {
    if (![text isEqualToString:self.text]) {
        [super setText:text];
        [self setNeedsDisplay];
    }
}
- (void)drawRect:(CGRect)rect {
    NSString *text = self.text ?: @"";
    if (!text.length) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = self.textAlignment;
    style.lineBreakMode = NSLineBreakByWordWrapping;
    style.lineSpacing = self.lineSpacing;
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc]
        initWithString:text attributes:@{
            NSFontAttributeName: self.font,
            NSParagraphStyleAttributeName: style,
            NSForegroundColorAttributeName:
                self.sweep < 0 ? [UIColor whiteColor]
                : [[UIColor whiteColor] colorWithAlphaComponent:0.35]}];
    NSTextStorage *storage = [[NSTextStorage alloc]
        initWithAttributedString:attr];
    NSLayoutManager *lm = [[NSLayoutManager alloc] init];
    NSTextContainer *tc = [[NSTextContainer alloc] initWithSize:
        CGSizeMake(self.bounds.size.width, CGFLOAT_MAX)];
    tc.lineFragmentPadding = 0;
    tc.maximumNumberOfLines = self.numberOfLines;
    tc.lineBreakMode = NSLineBreakByWordWrapping;
    [lm addTextContainer:tc];
    [storage addLayoutManager:lm];
    [lm ensureLayoutForTextContainer:tc];
    CGRect used = [lm usedRectForTextContainer:tc];
    CGPoint origin = CGPointMake(0,
        (self.verticalCenter
            ? (self.bounds.size.height - used.size.height) / 2 : 0)
        - used.origin.y);
    // Snap to the pixel grid: a fractional origin antialiases
    // both layers differently and reads as a shadow edge.
    CGFloat scale = [UIScreen mainScreen].scale;
    origin.x = round(origin.x * scale) / scale;
    origin.y = round(origin.y * scale) / scale;
    NSRange allGlyphs = NSMakeRange(0, lm.numberOfGlyphs);
    [lm drawGlyphsForGlyphRange:allGlyphs atPoint:origin];
    if (self.sweep < 0) return;
    // Clip rects: one per line fragment, right edge at the sweep
    // front (inside a character when mid-character).
    NSMutableArray<NSValue *> *clips = [NSMutableArray array];
    double sweep = self.sweep;
    [lm enumerateLineFragmentsForGlyphRange:allGlyphs
        usingBlock:^(CGRect fragRect, CGRect usedRect,
                     NSTextContainer *container, NSRange glyphRange,
                     BOOL *stop) {
        NSRange charRange = [lm characterRangeForGlyphRange:glyphRange
            actualGlyphRange:nil];
        CGFloat clipRight;
        if (sweep <= (double)charRange.location) {
            clipRight = usedRect.origin.x;
        } else if (sweep >= (double)(charRange.location +
                                     charRange.length)) {
            clipRight = CGRectGetMaxX(usedRect);
        } else {
            NSUInteger idx = (NSUInteger)floor(sweep);
            double frac = sweep - (double)idx;
            NSUInteger glyphIdx =
                [lm glyphIndexForCharacterAtIndex:idx];
            CGRect charRect = [lm boundingRectForGlyphRange:
                NSMakeRange(glyphIdx, 1) inTextContainer:tc];
            clipRight = charRect.origin.x +
                charRect.size.width * (CGFloat)frac;
        }
        // Clip vertically to the full line fragment (plus slack),
        // not the used rect: glyphs extend above the used rect,
        // and clipping there left the dim layer's top edge showing
        // as a shadow above the bright layer.
        // Slack only 2pt (v1.5.48): the old +-8 reached into
        // the next wrapped subline and brightened its left
        // part early -- wrapped highlight looked cut/stacked.
        CGRect clip = CGRectMake(usedRect.origin.x + origin.x,
            fragRect.origin.y + origin.y - 2,
            MAX(0, clipRight - usedRect.origin.x),
            fragRect.size.height + 4);
        if (clip.size.width > 0) {
            [clips addObject:[NSValue valueWithCGRect:clip]];
        }
    }];
    if (clips.count == 0) return;
    // Recolor in place: setAttributedString: invalidates layout
    // and can shift glyphs a few points from the dim layer.
    [storage addAttribute:NSForegroundColorAttributeName
        value:[UIColor whiteColor] range:NSMakeRange(0, text.length)];
    [lm ensureLayoutForTextContainer:tc];
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    CGRect rects[64];
    NSUInteger n = MIN(clips.count, (NSUInteger)64);
    for (NSUInteger i = 0; i < n; i++) rects[i] = clips[i].CGRectValue;
    CGContextClipToRects(ctx, rects, n);
    [lm drawGlyphsForGlyphRange:allGlyphs atPoint:origin];
    CGContextRestoreGState(ctx);
}
@end

#pragma mark - Diagnostics
// Every native chain logs each step (symbol resolved? ids? rows?
// error?) to NSLog and Documents/YingziPlayer.log so a failure
// points at the exact broken step instead of "drawer does nothing".
static void YZLog(NSString *format, ...) {
    va_list args; va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"YingziPlayer %@", line);
    // Synchronous append + fsync: the last line before a crash must
    // survive so the break point is locatable (v1.4 async log lost it).
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    [lock lock];
    NSString *dir = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (dir) {
        NSString *path = [dir stringByAppendingPathComponent:
            @"YingziPlayer.log"];
        NSString *stamp = [NSString stringWithFormat:@"%@ %@\n",
            [NSDate date], line];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            [stamp writeToFile:path atomically:YES
                encoding:NSUTF8StringEncoding error:nil];
        } else {
            [fh seekToEndOfFile];
            [fh writeData:[stamp dataUsingEncoding:NSUTF8StringEncoding]];
            [fh synchronizeFile];
            [fh closeFile];
        }
    }
    [lock unlock];
}

#pragma mark - Swift calling-convention trampolines
// Swift methods take self in x20. These shuffle registers, call,
// and restore the caller's x20/lr.
__asm__(
    ".text\n"
    ".globl _YZSwiftVoid\n.private_extern _YZSwiftVoid\n"
    "_YZSwiftVoid:\n"                 // x0=fn x1=self
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n  mov x20, x1\n  mov x0, #0\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n  ret\n"
    ".globl _YZSwiftBool\n.private_extern _YZSwiftBool\n"
    "_YZSwiftBool:\n"                 // x0=fn x1=self x2=arg
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n  mov x20, x1\n  mov x0, x2\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n  ret\n"
    ".globl _YZSwiftSeek\n.private_extern _YZSwiftSeek\n"
    "_YZSwiftSeek:\n"                 // x0=fn x1=self d0=seconds
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n  mov x20, x1\n"
    "  mov x0, #0\n  mov x1, #0\n"   // nil completion closure
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n  ret\n"
    ".globl _YZSwiftTwoInts\n.private_extern _YZSwiftTwoInts\n"
    "_YZSwiftTwoInts:\n"             // x0=fn x1=self x2=a x3=b
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n  mov x20, x1\n  mov x0, x2\n  mov x1, x3\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n  ret\n"
    ".globl _YZSwiftDoubleGetter\n.private_extern _YZSwiftDoubleGetter\n"
    "_YZSwiftDoubleGetter:\n"       // x0=fn x1=self -> d0
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n  mov x20, x1\n  mov x0, #0\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n  ret\n"
);
extern void YZSwiftVoid(uintptr_t fn, id self);
extern void YZSwiftBool(uintptr_t fn, id self, BOOL arg);
extern void YZSwiftSeek(uintptr_t fn, id self, double seconds);
extern void YZSwiftTwoInts(uintptr_t fn, id self, long a, long b);
extern double YZSwiftDoubleGetter(uintptr_t fn, id self);

#pragma mark - Host binary symbol resolution

static uint32_t YZHostImageIndex(void) {
    static uint32_t cached = 0;
    static BOOL done = NO;
    if (done) return cached;
    done = YES;
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *base = strrchr(name, '/');
        base = base ? base + 1 : name;
        if (strcmp(base, "CodaIOS") == 0 ||
            strstr(name, "CodaIOS.app") != NULL) {
            cached = i;
            return i;
        }
    }
    return 0;
}

static const void *YZFileOffsetToPtr(const struct mach_header_64 *header,
                                     uint32_t fileoff, uintptr_t slide) {
    uintptr_t cursor = (uintptr_t)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (fileoff >= seg->fileoff &&
                fileoff < seg->fileoff + seg->filesize) {
                return (const void *)(seg->vmaddr +
                                      (fileoff - seg->fileoff) + slide);
            }
        }
        cursor += lc->cmdsize;
    }
    return NULL;
}

static BOOL YZSymtab(const struct nlist_64 **outSyms, const char **outStrs,
                     uint32_t *outCount, uint32_t *outStrsize,
                     uintptr_t *outSlide) {
    uint32_t idx = YZHostImageIndex();
    const struct mach_header_64 *header =
        (const struct mach_header_64 *)_dyld_get_image_header(idx);
    if (!header || header->magic != MH_MAGIC_64) return NO;
    uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(idx);
    uintptr_t cursor = (uintptr_t)(header + 1);
    struct symtab_command *symtab = NULL;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SYMTAB) { symtab = (struct symtab_command *)lc; break; }
        cursor += lc->cmdsize;
    }
    if (!symtab || symtab->nsyms == 0) return NO;
    const struct nlist_64 *syms =
        YZFileOffsetToPtr(header, symtab->symoff, slide);
    const char *strs = YZFileOffsetToPtr(header, symtab->stroff, slide);
    if (!syms || !strs) return NO;
    *outSyms = syms; *outStrs = strs;
    *outCount = symtab->nsyms; *outStrsize = symtab->strsize;
    *outSlide = slide;
    return YES;
}

static BOOL YZInTextSegment(uintptr_t addr) {
    uint32_t idx = YZHostImageIndex();
    const struct mach_header_64 *header =
        (const struct mach_header_64 *)_dyld_get_image_header(idx);
    if (!header) return NO;
    uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(idx);
    uintptr_t cursor = (uintptr_t)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (strncmp(seg->segname, "__TEXT", 6) == 0) {
                uintptr_t start = (uintptr_t)seg->vmaddr + slide;
                return addr >= start && addr < start + seg->vmsize;
            }
        }
        cursor += lc->cmdsize;
    }
    return NO;
}

/// Exact symbol lookup; returns runtime address or 0.
static uintptr_t YZLookupSymbol(const char *wanted) {
    const struct nlist_64 *syms; const char *strs;
    uint32_t count, strsize; uintptr_t slide;
    if (!YZSymtab(&syms, &strs, &count, &strsize, &slide)) return 0;
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &syms[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        if (strcmp(strs + nl->n_un.n_strx, wanted) == 0) {
            return (uintptr_t)nl->n_value + slide;
        }
    }
    return 0;
}

static uintptr_t YZLookupSymbolShapeLogged(const char *, const char *,
                                           const char *, const char *);
/// Symbol lookup by prefix + contains + suffix (for methods whose
/// mangled name embeds argument labels we only partially know).
static uintptr_t YZLookupSymbolShape(const char *prefix,
                                     const char *contains,
                                     const char *suffix) {
    return YZLookupSymbolShapeLogged(prefix, contains, suffix, NULL);
}
static uintptr_t YZLookupSymbolShapeLogged(const char *prefix,
                                     const char *contains,
                                     const char *suffix,
                                     const char *label) {
    const struct nlist_64 *syms; const char *strs;
    uint32_t count, strsize; uintptr_t slide;
    if (!YZSymtab(&syms, &strs, &count, &strsize, &slide)) return 0;
    size_t prefixLen = strlen(prefix), suffixLen = strlen(suffix);
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &syms[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        const char *name = strs + nl->n_un.n_strx;
        size_t len = strlen(name);
        if (strncmp(name, prefix, prefixLen) != 0) continue;
        if (contains && !strstr(name, contains)) continue;
        if (strstr(name, "acfU") || strstr(name, "Tg5")) continue;
        if (len < suffixLen ||
            strcmp(name + len - suffixLen, suffix) != 0) continue;
        uintptr_t addr = (uintptr_t)nl->n_value + slide;
        if (YZInTextSegment(addr)) {
            if (label) YZLog(@"symbol %s -> %s", label, name);
            return addr;
        }
    }
    return 0;
}

/// Any symbol containing `contains` and ending `suffix`, scored
/// by `prefer` substring; logs the chosen name, and on failure
/// logs candidate names containing `contains` (any suffix) so a
/// device log shows what the host binary actually exports.
static uintptr_t YZLookupSymbolAny(const char *contains,
                                   const char *suffix,
                                   const char *prefer,
                                   const char *label,
                                   NSString **outName) {
    const struct nlist_64 *syms; const char *strs;
    uint32_t count, strsize; uintptr_t slide;
    if (!YZSymtab(&syms, &strs, &count, &strsize, &slide)) return 0;
    size_t suffixLen = strlen(suffix);
    uintptr_t best = 0; int bestScore = -100; NSString *bestName = nil;
    int logged = 0;
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &syms[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        const char *name = strs + nl->n_un.n_strx;
        if (!strstr(name, contains)) continue;
        size_t len = strlen(name);
        BOOL suffixOK = len >= suffixLen &&
            strcmp(name + len - suffixLen, suffix) == 0;
        if (!suffixOK || strstr(name, "acfU")) {
            if (label && logged < 10) {
                YZLog(@"symbol candidate %s: %s", label, name);
                logged++;
            }
            continue;
        }
        uintptr_t addr = (uintptr_t)nl->n_value + slide;
        if (!YZInTextSegment(addr)) continue;
        int score = 0;
        if (prefer && strstr(name, prefer)) score += 4;
        if (strstr(name, "MusicLibraryO")) score += 2;
        if (strstr(name, "Tg5") || strstr(name, "Ts")) score -= 1;
        if (score > bestScore) {
            bestScore = score; best = addr;
            bestName = [NSString stringWithUTF8String:name];
        }
    }
    if (best && label) YZLog(@"symbol %s -> %@", label, bestName);
    if (outName) *outName = bestName;
    return best;
}

#pragma mark - PlayerService bridge

static uintptr_t gSharedStorage, gToggle, gPrevious, gNext, gSeek, gMetadata,
    gShowNowPlayingSetter, gLyricsCursorTime;
static BOOL gBridgeResolved;

static void YZResolveBridge(void) {
    if (gBridgeResolved) return;
    gBridgeResolved = YES;
    gSharedStorage = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC6sharedACvpZ");
    gToggle = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC15togglePlayPauseyyF");
    gPrevious = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC8previousyyF");
    gNext = YZLookupSymbolShapeLogged("_$s8CodaCore13PlayerServiceC",
                                "advanceToNext", "13userInitiatedySb_tF",
                                "advanceToNext");
    gSeek = YZLookupSymbolShapeLogged("_$s8CodaCore13PlayerServiceC",
                                "4seek2to", "F", "seek");
    gMetadata = YZLookupSymbol("_$s8CodaCore13PlayerServiceCMa");
    gShowNowPlayingSetter = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC14showNowPlayingSbvs");
    gLyricsCursorTime = YZLookupSymbol(
        "_$s8CodaCore12LyricsCursorC12playbackTimeSdvg");
    if (!gLyricsCursorTime) {
        gLyricsCursorTime = YZLookupSymbolShapeLogged(
            "_$s8CodaCore12LyricsCursorC", "12playbackTime",
            "Sdvg", "lyricsCursor.playbackTime");
    }
}

static id YZPlayerService(void) {
    YZResolveBridge();
    if (!gSharedStorage || !gMetadata) return nil;
    id svc = (__bridge id)(*(void **)gSharedStorage);
    if (!svc) return nil;
    uintptr_t p = (uintptr_t)svc;
    if ((p & 0xF) != 0 || p < 0x100000000ULL) return nil;
    typedef void *(*MetadataFn)(long);
    void *expected = ((MetadataFn)gMetadata)(0);
    if (!expected) return nil;
    if (*(void **)p != expected && *(void **)(p + 8) != expected) return nil;
    return svc;
}

static BOOL YZCallVoid(uintptr_t fn) {
    id svc = YZPlayerService();
    if (!svc || !fn || !YZInTextSegment(fn)) return NO;
    YZSwiftVoid(fn, svc);
    return YES;
}
static BOOL YZTogglePlayPause(void) { YZResolveBridge(); return YZCallVoid(gToggle); }
/// Close the host native player page (showNowPlaying = false).
/// Swift property setter: value in x0, self in x20 — the same
/// trampoline advanceToNext(userInitiated:) already uses.
static BOOL YZSetNativePlayerShown(BOOL shown) {
    YZResolveBridge();
    id svc = YZPlayerService();
    if (!svc || !gShowNowPlayingSetter ||
        !YZInTextSegment(gShowNowPlayingSetter)) return NO;
    YZSwiftBool(gShowNowPlayingSetter, svc, shown);
    return YES;
}
static BOOL YZCloseNativePlayer(void) {
    return YZSetNativePlayerShown(NO);
}
/// Open the host native player page (showNowPlaying = true) —
/// landscape counterpart of our custom portrait player, so a
/// shake from the custom player lands on the native player
/// instead of the landscape tab page (v1.5.23).
static BOOL YZOpenNativePlayer(void) {
    return YZSetNativePlayerShown(YES);
}
static BOOL YZPreviousTrack(void)   { YZResolveBridge(); return YZCallVoid(gPrevious); }
static BOOL YZNextTrack(void) {
    YZResolveBridge();
    id svc = YZPlayerService();
    if (!svc || !gNext || !YZInTextSegment(gNext)) return NO;
    YZSwiftBool(gNext, svc, YES);   // userInitiated = true
    return YES;
}
static BOOL YZSeekTo(double seconds) {
    YZResolveBridge();
    id svc = YZPlayerService();
    if (!svc || !gSeek || !YZInTextSegment(gSeek)) return NO;
    YZSwiftSeek(gSeek, svc, seconds);
    return YES;
}

@interface YZBridge : NSObject
+ (NSArray<NSDictionary *> *)lyricLines:(id)service;
+ (double)playbackTime:(id)service;
+ (NSInteger)currentTrackID:(id)service;
+ (BOOL)isPlaying:(id)service;
+ (NSDictionary *)lyricsLoadState:(id)service;
+ (BOOL)nativePlayerShown:(id)service;
+ (id)lyricsCursor:(id)service;
+ (NSArray<NSDictionary *> *)upcomingRows:(id)service;
+ (NSArray<NSDictionary *> *)neighborRows:(id)service;
+ (void)playerAction:(id)service fnPointer:(NSUInteger)fnPointer
                 arg:(NSInteger)arg hasArg:(BOOL)hasArg;
+ (NSDictionary *)playerFlags:(id)service;
+ (BOOL)isLiked:(id)account trackID:(NSInteger)trackID;
+ (void)refreshLibrary:(id)account
    bootstrapFnPointer:(NSUInteger)bootstrapFnPointer
      refreshFnPointer:(NSUInteger)refreshFnPointer
            completion:(void (^)(void))completion;
+ (void)toggleLike:(id)account trackID:(NSInteger)trackID
         fnPointer:(NSUInteger)fnPointer
        completion:(void (^)(void))completion;
+ (NSDictionary *)favoriteInfo:(id)account;
+ (NSString *)currentTrackProvider:(id)service;
+ (NSArray<NSDictionary *> *)favoriteSections:(id)account
                                    aggregate:(id)aggregate
                                pluginManager:(id)pluginManager
                                  ownProvider:(NSString *)ownProvider;
+ (NSArray<NSDictionary *> *)commentProviders:(id)aggregate
                                pluginManager:(id)pluginManager
                                  ownProvider:(NSString *)ownProvider;
+ (BOOL)isLikedAny:(id)account aggregate:(id)aggregate
           trackID:(NSInteger)trackID;
+ (void)searchTracksWithKeyword:(NSString *)keyword
                       provider:(NSString *)provider
                  pluginManager:(id)pluginManager
                      fnPointer:(NSUInteger)fnPointer
                  trackMetadata:(NSUInteger)trackMetadata
                     completion:(void (^)(NSArray<NSDictionary *> *))completion;
+ (void)addToPlaylistTrackID:(NSInteger)trackID
                  playlistID:(NSInteger)playlistID
                    provider:(NSString *)provider
               pluginManager:(id)pluginManager
                   fnPointer:(NSUInteger)fnPointer
                  completion:(void (^)(BOOL, NSString *))completion;
+ (void)createPlaylistWithName:(NSString *)name
                      provider:(NSString *)provider
                 pluginManager:(id)pluginManager
                     fnPointer:(NSUInteger)fnPointer
                    completion:(void (^)(NSInteger,
                                           NSString *))completion;
+ (void)loadCommentsWithTrackID:(NSInteger)trackID
                       provider:(NSString *)provider
                  pluginManager:(id)pluginManager
                        catalog:(id)catalog
                  songFnPointer:(NSUInteger)songFnPointer
                         latest:(BOOL)latest
                         offset:(NSInteger)offset
                         before:(double)before
                      fnPointer:(NSUInteger)fnPointer
                     completion:(void (^)(NSArray<NSDictionary *> *,
                                           NSString *, BOOL,
                                           NSInteger, double))completion;
@end

static uintptr_t gAccountShared, gAccountMetadata, gToggleLikeSym,
    gSongCommentsSym, gJumpUpcoming, gPlaylistTracksSym,
    gMusicLibraryMetadata, gAggregateRequestSym,
    gAggregateSearchMetadata, gRemoveUpcoming, gCatalogShared,
    gCatalogMetadata, gCatalogSongSym,
    gCreatePlaylistSym, gAggregateShared, gAggregateMetadata,
    gPluginManagerShared, gPluginManagerMetadata, gTrackMetadata,
    gBootstrapSym, gRefreshLibrarySym, gAdjustLyricsSym,
    gSetLyricsSym, gToggleShuffleSym, gCycleRepeatSym;
static BOOL gSongCommentsViaCatalog;
static BOOL gNativeResolved;
static void YZResolveNative(void) {
    if (gNativeResolved) return;
    gNativeResolved = YES;
    gAccountShared = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC6sharedACvpZ");
    gAccountMetadata = YZLookupSymbol("_$s8CodaCore12AccountStoreCMa");
    // v1.7.1 root cause (host IPA symtab + device log): an
    // async Swift function VALUE is a thick closure whose fn
    // field points at an AsyncFunctionPointer struct (the
    // ...Tu symbol: relative entry pointer + async context
    // size), NOT at the entry code. Every earlier build passed
    // the entry address; the caller read code bytes as the
    // context size and corrupted the task -- liked-row tap
    // crashed in libswift_Concurrency with a garbage pc, and
    // the other async calls never landed. Also the guessed
    // exact symbols for songComments / playlistTracks /
    // AggregateSearch.request / createPlaylist do not exist
    // in the host binary at all (log: all 0x0; WMO inlined
    // them, only closures/clones remain), hence
    // the unsupported panel. The clean surviving entries are the
    // ScriptPlatform instance methods (search / comments /
    // createPlaylist / updatePlaylistTracks), called with the
    // platform object as self; comments takes a ProviderSong
    // obtained from PlatformCatalogStore.song(id:).
    gToggleLikeSym = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC10toggleLike7trackIDySi_tYaFTu");
    gBootstrapSym = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC9bootstrapyYaFTu");
    gRefreshLibrarySym = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC14refreshLibrary5forceySb_tYaFTu");
    gAdjustLyricsSym = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC18adjustLyricsTiming2byySi_tF");
    if (!gAdjustLyricsSym) gAdjustLyricsSym =
        YZLookupSymbolShapeLogged("_$s8CodaCore13PlayerServiceC",
            "adjustLyricsTiming", "F", "adjustLyricsTiming");
    gSetLyricsSym = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC15setLyricsTiming5stepsySi_tF");
    if (!gSetLyricsSym) gSetLyricsSym =
        YZLookupSymbolShapeLogged("_$s8CodaCore13PlayerServiceC",
            "setLyricsTiming", "F", "setLyricsTiming");
    gToggleShuffleSym = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC13toggleShuffleyyF");
    gCycleRepeatSym = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC15cycleRepeatModeyyF");
    gMusicLibraryMetadata = YZLookupSymbol(
        "_$s8CodaCore12MusicLibraryOMa");
    gSongCommentsSym = YZLookupSymbol(
        "_$s8CodaCore14ScriptPlatformC8comments3for4sort6offset"
        "6before5limitAA16SongCommentsPageVAA08ProviderK0V_"
        "AA0K11CommentSortOSiSdSitYaKFTu");
    gSongCommentsViaCatalog = NO;
    gCatalogShared = YZLookupSymbol(
        "_$s8CodaCore20PlatformCatalogStoreC6sharedACvpZ");
    gCatalogMetadata = YZLookupSymbol(
        "_$s8CodaCore20PlatformCatalogStoreCMa");
    gCatalogSongSym = YZLookupSymbol(
        "_$s8CodaCore20PlatformCatalogStoreC4songyAA12ProviderSongVSiKF");
    gAggregateRequestSym = YZLookupSymbol(
        "_$s8CodaCore14ScriptPlatformC6search_4kind5limit6offset"
        "AA10SearchPageVSS_AA0I4KindOS2itYaKFTu");
    gAggregateSearchMetadata = YZLookupSymbol(
        "_$s8CodaCore15AggregateSearchCMa");
    gRemoveUpcoming = YZLookupSymbolShapeLogged(
        "_$s8CodaCore13PlayerServiceC", "removeUpcoming", "F",
        "removeUpcoming");
    gPlaylistTracksSym = YZLookupSymbol(
        "_$s8CodaCore14ScriptPlatformC20updatePlaylistTracks2id"
        "8trackIDs6addingySi_SaySiGSbtYaKFTu");
    gCreatePlaylistSym = YZLookupSymbol(
        "_$s8CodaCore14ScriptPlatformC14createPlaylist4name"
        "9isPrivateSiSS_SbtYaKFTu");
    gJumpUpcoming = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC14jumpToUpcoming2at8matching"
        "ySi_SitF");
    if (!gJumpUpcoming) {
        gJumpUpcoming = YZLookupSymbolShapeLogged(
            "_$s8CodaCore13PlayerServiceC", "jumpToUpcoming", "F",
            "jumpToUpcoming");
    }
    gAggregateShared = YZLookupSymbol(
        "_$s8CodaCore13AggregateModeC6sharedACvpZ");
    gAggregateMetadata = YZLookupSymbol(
        "_$s8CodaCore13AggregateModeCMa");
    gPluginManagerShared = YZLookupSymbol(
        "_$s8CodaCore13PluginManagerC6sharedACvpZ");
    gPluginManagerMetadata = YZLookupSymbol(
        "_$s8CodaCore13PluginManagerCMa");
    gTrackMetadata = YZLookupSymbol("_$s8CodaCore5TrackVMa");
    YZLog(@"native resolve accountShared=%p accountMeta=%p "
          @"toggleLike=%p songComments=%p viaCatalog=%d "
          @"playlistTracks=%p jumpUpcoming=%p removeUpcoming=%p "
          @"aggregateRequest=%p musicLibraryMeta=%p "
          @"aggregateShared=%p pluginManager=%p trackMeta=%p "
          @"catalogSong=%p createPlaylist=%p bootstrap=%p "
          @"refreshLibrary=%p",
          (void *)gAccountShared, (void *)gAccountMetadata,
          (void *)gToggleLikeSym, (void *)gSongCommentsSym,
          gSongCommentsViaCatalog,
          (void *)gPlaylistTracksSym, (void *)gJumpUpcoming,
          (void *)gRemoveUpcoming, (void *)gAggregateRequestSym,
          (void *)gMusicLibraryMetadata,
          (void *)gAggregateShared, (void *)gPluginManagerShared,
          (void *)gTrackMetadata, (void *)gCatalogSongSym,
          (void *)gCreatePlaylistSym, (void *)gBootstrapSym,
          (void *)gRefreshLibrarySym);
}
static id YZAccountStore(void) {
    YZResolveNative();
    if (!gAccountShared || !gAccountMetadata) return nil;
    id store = (__bridge id)(*(void **)gAccountShared);
    if (!store) return nil;
    uintptr_t p = (uintptr_t)store;
    if ((p & 0xF) != 0 || p < 0x100000000ULL) return nil;
    typedef void *(*MetadataFn)(long);
    void *expected = ((MetadataFn)gAccountMetadata)(0);
    if (!expected) return nil;
    if (*(void **)p != expected && *(void **)(p + 8) != expected) return nil;
    return store;
}

static id YZAggregateMode(void) {
    YZResolveNative();
    if (!gAggregateShared || !gAggregateMetadata) return nil;
    id store = (__bridge id)(*(void **)gAggregateShared);
    if (!store) return nil;
    uintptr_t p = (uintptr_t)store;
    if ((p & 0xF) != 0 || p < 0x100000000ULL) return nil;
    typedef void *(*MetadataFn)(long);
    void *expected = ((MetadataFn)gAggregateMetadata)(0);
    if (!expected) return nil;
    if (*(void **)p != expected && *(void **)(p + 8) != expected)
        return nil;
    return store;
}
static id YZPluginManager(void) {
    YZResolveNative();
    if (!gPluginManagerShared || !gPluginManagerMetadata) return nil;
    id store = (__bridge id)(*(void **)gPluginManagerShared);
    if (!store) return nil;
    uintptr_t p = (uintptr_t)store;
    if ((p & 0xF) != 0 || p < 0x100000000ULL) return nil;
    typedef void *(*MetadataFn)(long);
    void *expected = ((MetadataFn)gPluginManagerMetadata)(0);
    if (!expected) return nil;
    if (*(void **)p != expected && *(void **)(p + 8) != expected)
        return nil;
    return store;
}
static id YZCatalogStore(void) {
    YZResolveNative();
    if (!gCatalogShared || !gCatalogMetadata) return nil;
    id store = (__bridge id)(*(void **)gCatalogShared);
    if (!store) return nil;
    uintptr_t p = (uintptr_t)store;
    if ((p & 0xF) != 0 || p < 0x100000000ULL) return nil;
    typedef void *(*MetadataFn)(long);
    void *expected = ((MetadataFn)gCatalogMetadata)(0);
    if (!expected) return nil;
    if (*(void **)p != expected && *(void **)(p + 8) != expected)
        return nil;
    return store;
}
static NSUInteger YZTrackMetadataPointer(void) {
    YZResolveNative();
    if (!gTrackMetadata) return 0;
    typedef void *(*MetadataFn)(long);
    return (NSUInteger)((MetadataFn)gTrackMetadata)(0);
}

#pragma mark - Settings page

/// Our settings page, pushed from the top-left entry injected
/// into the host settings page (the original fork's route).
/// One switch for now: open-app autoplay. No explanatory
/// small print -- the row label is the explanation.
@interface YZSettingsViewController : UIViewController
@end

@implementation YZSettingsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"影子播放器";
    self.view.backgroundColor =
        [UIColor systemGroupedBackgroundColor];
    UIView *card = [[UIView alloc] init];
    card.backgroundColor =
        [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 12;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    UILabel *label = [[UILabel alloc] init];
    label.text = @"打开自动播放";
    label.font = [UIFont systemFontOfSize:17];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:label];
    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = YZAutoplayEnabled();
    [toggle addTarget:self action:@selector(autoplayToggled:)
        forControlEvents:UIControlEventValueChanged];
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:toggle];
    UILabel *version = [[UILabel alloc] init];
    version.text = kVersion;
    version.font = [UIFont systemFontOfSize:13];
    version.textColor = [UIColor secondaryLabelColor];
    version.textAlignment = NSTextAlignmentCenter;
    version.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:version];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:safe.topAnchor
            constant:20],
        [card.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor
            constant:16],
        [card.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor
            constant:-16],
        [card.heightAnchor constraintEqualToConstant:56],
        [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor
            constant:16],
        [label.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [toggle.trailingAnchor constraintEqualToAnchor:card.trailingAnchor
            constant:-16],
        [toggle.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [version.topAnchor constraintEqualToAnchor:card.bottomAnchor
            constant:16],
        [version.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor
            constant:16],
        [version.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor
            constant:-16],
    ]];
}
- (void)autoplayToggled:(UISwitch *)toggle {
    [[NSUserDefaults standardUserDefaults]
        setBool:toggle.on forKey:kAutoplayDefaultsKey];
    YZLog(@"settings: autoplayOnLaunch=%d", toggle.on);
}
@end

#pragma mark - Lyric capture

@interface YZPlugin : NSObject <UIGestureRecognizerDelegate, UITextFieldDelegate>
@property (nonatomic, weak) UITabBarController *tabs;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, assign) CGFloat barDiameter;
@property (nonatomic, strong) UIButton *leftButton;
@property (nonatomic, strong) UIButton *rightButton;
@property (nonatomic, strong) UIView *capsule;
@property (nonatomic, strong) UIButton *capsulePlay;
@property (nonatomic, copy) NSString *capsulePlaySymbol;
// Away from the player the capsule widens QQ-simple style:
// cover disc + title/artist, progress ring around its border.
// On the player it shrinks back to the single play/pause icon.
@property (nonatomic, strong) UIView *capsuleInfo;
@property (nonatomic, strong) UIImageView *capsuleCover;
@property (nonatomic, strong) UIView *capsuleTitleClip;
@property (nonatomic, strong) UILabel *capsuleTitle;
@property (nonatomic, strong) UILabel *capsuleTitleCopy;
@property (nonatomic, copy) NSString *capsuleMarqueeKey;
@property (nonatomic, strong) UILabel *capsuleArtist;
@property (nonatomic, strong) CAShapeLayer *capsuleRing;
@property (nonatomic, strong) id capsuleArtwork;
@property (nonatomic, assign) CGFloat capsuleTargetWidth;
@property (nonatomic, assign) BOOL capsuleAnimating;
@property (nonatomic, strong) UIViewController *playerVC;
// In-page solidified copy of the three buttons (v1.5.83):
// lives at the custom player page's bottom, exactly under
// the window bar, same geometry/icon. Hidden while the
// player slides in/out so it never doubles the window bar
// mid-animation; shown once settled and throughout the
// landscape-return overlay, which is when the window bar
// flashes.
@property (nonatomic, strong) UIView *playerBar;
@property (nonatomic, strong) UIButton *playerLeftButton;
@property (nonatomic, strong) UIButton *playerRightButton;
@property (nonatomic, strong) UIView *playerCapsule;
@property (nonatomic, strong) UIButton *playerCapsulePlay;
@property (nonatomic, copy) NSString *playerCapsulePlaySymbol;
@property (nonatomic, assign) BOOL fullLyrics;
// In-page panel: 0 none, 1 favorite, 2 comments, 3 queue.
@property (nonatomic, assign) NSInteger panelMode;
@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, assign) NSInteger panelTrackID;
@property (nonatomic, assign) BOOL commentsLatest;
@property (nonatomic, copy) NSString *panelQuery;
// Native panel semantics: favorite overlays the current
// comments/queue/lyrics page; closing it returns there.
@property (nonatomic, assign) NSInteger panelReturnMode;
@property (nonatomic, assign) NSInteger commentsOffset;
@property (nonatomic, assign) double commentsBefore;
@property (nonatomic, assign) BOOL commentsHasMore;
@property (nonatomic, assign) NSInteger commentsSourceID;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *commentsRows;
@property (nonatomic, copy) NSString *panelError;
@property (nonatomic, assign) BOOL panelSaving;
@property (nonatomic, assign) BOOL favoriteRefreshing;
@property (nonatomic, assign) BOOL favoriteToggling;
@property (nonatomic, assign) double favoriteRefreshAt;
@property (nonatomic, copy) NSString *commentsProvider;
@property (nonatomic, strong) NSArray<NSDictionary *> *commentsProviders;
@property (nonatomic, assign) BOOL commentsUnavailable;
@property (nonatomic, assign) NSInteger commentsLoadGeneration;
@property (nonatomic, assign) NSInteger panelSaveGeneration;
// Prefetched hot comments (own platform) for the current track.
@property (nonatomic, assign) NSInteger commentsCacheTrackID;
@property (nonatomic, copy) NSString *commentsCacheProvider;
@property (nonatomic, strong) NSArray<NSDictionary *> *commentsCacheRows;
@property (nonatomic, assign) BOOL commentsCacheHasMore;
@property (nonatomic, assign) NSInteger commentsCacheIncoming;
@property (nonatomic, assign) double commentsCacheLastTime;
@property (nonatomic, assign) NSInteger commentsPrefetchTrackID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *panelMatches;
@property (nonatomic, strong) NSMutableSet<NSString *> *panelMatchMissing;
@property (nonatomic, assign) BOOL panelCreating;
@property (nonatomic, copy) NSString *songTitle;
@property (nonatomic, copy) NSString *songArtist;
@property (nonatomic, assign) double songDuration;
@property (nonatomic, copy) NSString *currentLyric;
@property (nonatomic, copy) NSString *lyricKey;
@property (nonatomic, strong) NSMutableDictionary *lyricCache;
@property (nonatomic, strong) NSArray<NSDictionary *> *hostLyrics;
@property (nonatomic, assign) NSInteger hostLyricsTrackID;
// First time the current track was seen with empty lyrics;
// 「暂无歌词」only after the host confirms a failed load, or
// this grace period passes with no load in flight.
@property (nonatomic, assign) NSInteger lyricsEmptyTrackID;
@property (nonatomic, assign) NSTimeInterval lyricsEmptySince;
@property (nonatomic, assign) BOOL likedOptimistic;
@property (nonatomic, assign) NSInteger likedTrackID;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) double clockAnchorHost;
@property (nonatomic, assign) NSTimeInterval clockAnchorWall;
@property (nonatomic, assign) NSInteger clockAnchorTrack;
// Monotonic lyric clock: last value handed out, and when the
// host clock value last actually changed (stagnation = loading /
// buffering, front must freeze instead of running ahead and
// snapping back).
@property (nonatomic, assign) double clockLastValue;
@property (nonatomic, assign) double clockHostSeenValue;
@property (nonatomic, assign) NSTimeInterval clockHostSeenWall;
@property (nonatomic, copy) NSString *fullLyricsSig;
@property (nonatomic, assign) NSInteger lastFullIndex;
@property (nonatomic, assign) NSInteger lastPreviewIndex;
@property (nonatomic, assign) BOOL previewIndexValid;
@property (nonatomic, assign) NSTimeInterval lastLyricScroll;
@property (nonatomic, assign) NSInteger scrubIndex;
@property (nonatomic, assign) NSTimeInterval scrubHideAt;
// Progress scrub (native logic, v1.5.27): tap does not seek;
// press-and-hold shows the dot, dragging moves it, release seeks.
@property (nonatomic, assign) BOOL progressScrubbing;
@property (nonatomic, assign) double progressScrubFraction;
@property (nonatomic, assign) CGFloat progressScrubStartX;
@property (nonatomic, assign) double progressScrubStartFraction;
@property (nonatomic, assign) BOOL swipeEligible;
@property (nonatomic, assign) BOOL swipeCommitted;
// YES from first follow-finger movement until rebound/commit
// settles: refreshPlayer layout is suspended so its frame
// writes cannot pin content back to the settled position
// mid-drag (only the preview/background appeared to move).
@property (nonatomic, assign) BOOL swipeActive;
@property (nonatomic, assign) CGPoint swipeStart;
@property (nonatomic, assign) BOOL launchSequenceDone;
@property (nonatomic, assign) BOOL autoplayDone;
@property (nonatomic, assign) NSInteger autoplayAttempts;
@property (nonatomic, weak) UIButton *settingsEntryButton;
@property (nonatomic, weak) UILongPressGestureRecognizer *settingsGesture;
// Player was open when the host rotated to landscape (shake-to-
// rotate Cover Flow): suspended until portrait returns.
@property (nonatomic, assign) BOOL landscapeSuspendedPlayer;
// Was in host landscape last tick; on the portrait edge, if the
// native player page was opened from the landscape chrome bar,
// close it and open the custom player instead of leaving the
// native portrait page under our bar.
@property (nonatomic, assign) BOOL wasLandscape;
// Same-page shake rotation: which page landscape is currently
// showing (player vs underlying tab). Seeded from the portrait
// page at landscape entry, then follows the native player
// opening/closing inside landscape; portrait return lands on
// exactly that page, never jumps home<->player on its own.
@property (nonatomic, assign) BOOL landscapePageIsPlayer;
@property (nonatomic, assign) BOOL landscapeNativeWasShown;
@property (nonatomic, assign) NSInteger landscapeTabIndex;
@property (nonatomic, assign) BOOL portraitRestoreToPlayer;
// Deadline for re-asserting showNowPlaying after entering
// landscape from the custom player (rotation can swallow the
// first set); cleared the moment the native page is seen, so
// a deliberate close afterwards is never fought.
@property (nonatomic, assign) NSTimeInterval landscapeNativeOpenUntil;
@property (nonatomic, assign) NSTimeInterval portraitRestoreUntil;
// Full-window snapshot cover for shake-rotation hand-off,
// drawer scheme both ways: to landscape the portrait cover
// slides down revealing the native page rendered underneath;
// back to portrait the portrait layer drawer-pushes up over
// the landscape layer, which is released when the push ends.
@property (nonatomic, strong) UIView *transitionCover;
@property (nonatomic, assign) BOOL transitionDrawerAnimating;
// Return drawer landed: cover stays until the formal player
// presentation settles underneath (removing it at drawer
// completion flashed the still-presented native portrait
// page, v1.5.39 video frame ~3.75s).
@property (nonatomic, assign) BOOL returnDrawerLanded;
// Last in-window portrait player render, cached on the way to
// landscape; the return cover reuses it (off-window renders
// of the player view come out black, v1.5.29 device video).
@property (nonatomic, strong) UIImage *portraitPlayerImage;
@property (nonatomic, assign) NSTimeInterval transitionCoverRemoveAt;
@property (nonatomic, assign) BOOL transitionCoverRemovalScheduled;
@property (nonatomic, assign) NSTimeInterval transitionTickAt;
// Landscape->portrait: portrait drawer-push pending.
@property (nonatomic, assign) BOOL returnDrawerPending;
// Portrait->landscape: slide-down reveal pending.
@property (nonatomic, assign) BOOL landscapeRevealPending;
@property (nonatomic, assign) BOOL manualLandscape;
@property (nonatomic, assign) CGFloat manualAngle;
@property (nonatomic, weak) UIViewController *manualNativeVC;
@property (nonatomic, assign) NSTimeInterval manualEnteredAt;
@property (nonatomic, assign) BOOL manualExiting;
@property (nonatomic, assign) BOOL manualAnimating;
@property (nonatomic, strong) UIImageView *manualSnapshot;
// Manual-landscape state machine hardening (v1.5.49): entering
// and exiting are explicit states, every async step carries a
// generation, and a deadline watchdog guarantees no snapshot,
// restore overlay, rotated native view or swallowed shake can
// outlive the transition that created it.
@property (nonatomic, assign) BOOL manualEntering;
@property (nonatomic, assign) BOOL manualNativeSeen;
@property (nonatomic, assign) NSInteger manualGeneration;
@property (nonatomic, assign) NSTimeInterval manualIgnoreGeometryUntil;
@property (nonatomic, assign) NSTimeInterval manualDeadline;
@property (nonatomic, assign) NSTimeInterval manualSnapshotRemoveAt;
@property (nonatomic, assign) BOOL manualNativeGeometrySaved;
@property (nonatomic, assign) CGRect manualNativeOrigBounds;
@property (nonatomic, assign) CGPoint manualNativeOrigCenter;
@property (nonatomic, assign) CGAffineTransform manualNativeOrigTransform;
@property (nonatomic, assign) CGFloat manualNativeOrigAlpha;
@property (nonatomic, assign) UIViewAutoresizing manualNativeOrigAutoresizing;
// Native-landscape return unification (v1.5.52): shake back
// from the native player opened inside host landscape uses
// the same crossfade as the manual path instead of letting
// the whole interface rotate with the native page sideways.
@property (nonatomic, assign) BOOL nativeReturnActive;
@property (nonatomic, assign) BOOL nativeReturnRotationStarted;
@property (nonatomic, assign) BOOL bypassNextGeometry;
@property (nonatomic, assign) CGFloat nativeReturnAngle;
@property (nonatomic, assign) NSInteger nativeReturnGeneration;
@property (nonatomic, assign) NSTimeInterval nativeReturnDeadline;
// Portrait hold left by a native-landscape return: host's own
// forced mask is still landscape, so supported orientations
// must stay pinned portrait through manual round trips.
@property (nonatomic, assign) BOOL nativePortraitHold;
@property (nonatomic, assign) NSTimeInterval lastPortraitReassertAt;
@property (nonatomic, assign) NSTimeInterval precacheNotBefore;
@property (nonatomic, assign) NSInteger swipeDirection;
@property (nonatomic, strong) NSArray<NSDictionary *> *swipeNeighbors;
@property (nonatomic, assign) BOOL swipeNoPrevious;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *coverCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *bgCache;
// Neighbor precache is keyed by the neighbor rows themselves, not
// the current track: feed/FM sources rewrite fmUpcoming after
// every swipe (and sometimes while the same track keeps playing),
// so a trackID key kept serving the first list's next cover.
@property (nonatomic, copy) NSString *precachedNeighborSig;
@property (nonatomic, assign) NSTimeInterval lastPrecacheCheck;
// Latest neighbor rows read after the current track started and
// the host refreshed the upcoming list; gestures use this
// preloaded pair directly instead of reading at gesture start.
@property (nonatomic, strong) NSArray<NSDictionary *> *cachedNeighbors;
@property (nonatomic, assign) NSInteger lastSeenTrackID;
@property (nonatomic, assign) NSTimeInterval precacheDueAt;
@property (nonatomic, copy) NSString *swipePreviewKey;
@property (nonatomic, assign) NSInteger pendingFromTrackID;
// Swipe-commit placeholder: preview content held on the page until
// host metadata catches up to the target track (flash-back fix).
@property (nonatomic, assign) NSInteger pendingTrackID;
@property (nonatomic, copy) NSString *pendingTitle;
@property (nonatomic, copy) NSString *pendingArtist;
@property (nonatomic, strong) UIImage *pendingCover;
@property (nonatomic, strong) UIImage *tintSourceImage;
@property (nonatomic, strong) UIImage *pendingBackground;
@property (nonatomic, assign) NSTimeInterval pendingUntil;
@property (nonatomic, strong) MPMediaItemArtwork *pendingOldArtwork;
+ (instancetype)shared;
- (void)install;
- (void)tick;
- (void)willTransitionToSize:(CGSize)size coordinator:(id)coordinator;
- (BOOL)handleInterceptedGeometry:(id)preferences;
- (void)correctTransitionCoverRotation;
- (void)layoutTransitionCoverInWindow:(UIWindow *)window;
- (void)noteNowPlayingWrite:(NSDictionary *)info;
- (void)updateCapsuleRing;
- (void)layoutCapsuleInfo;
@end

@implementation YZPlugin
// (UIScrollViewDelegate methods below; conformance is informal.)

+ (instancetype)shared {
    static YZPlugin *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[YZPlugin alloc] init]; });
    return instance;
}

#pragma mark Lyrics

/// Host lock-screen lyrics write the current line into the Now
/// Playing title. A write whose title differs from the song title
/// (and is not empty) is a lyric line; accumulate it per song.
- (void)noteNowPlayingWrite:(NSDictionary *)info {
    NSString *title = info[MPMediaItemPropertyTitle];
    NSString *artist = info[MPMediaItemPropertyArtist];
    double duration =
        [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    double elapsed =
        [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    if (title.length && artist.length &&
        ![title isEqualToString:self.songTitle]) {
        // Could be a new song or a lyric line. A new song also
        // changes artist or duration; a lyric write keeps them.
        BOOL sameSong = [artist isEqualToString:self.songArtist ?: @""]
            && fabs(duration - self.songDuration) < 1.0
            && self.songTitle.length > 0;
        if (sameSong) {
            [self recordLyric:title atElapsed:elapsed];
            return;
        }
    }
    if (title.length) self.songTitle = title;
    if (artist.length) self.songArtist = artist;
    if (duration > 0) self.songDuration = duration;
}

- (void)recordLyric:(NSString *)line atElapsed:(double)elapsed {
    if (!line.length || !self.songTitle.length) return;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%.0f",
        self.songTitle, self.songArtist ?: @"", self.songDuration];
    self.lyricKey = key;
    self.currentLyric = line;
    if (!self.lyricCache) {
        NSDictionary *stored = [[NSUserDefaults standardUserDefaults]
            dictionaryForKey:@"YingziPlayerLyrics"];
        self.lyricCache = stored ? [stored mutableCopy]
                                 : [NSMutableDictionary dictionary];
    }
    NSMutableArray *lines = [self.lyricCache[key] mutableCopy]
        ?: [NSMutableArray array];
    for (NSDictionary *entry in lines) {
        if ([entry[@"s"] isEqualToString:line] &&
            fabs([entry[@"t"] doubleValue] - elapsed) < 2.0) return;
    }
    [lines addObject:@{@"t": @(elapsed), @"s": line}];
    [lines sortUsingComparator:^NSComparisonResult(NSDictionary *a,
                                                   NSDictionary *b) {
        return [a[@"t"] compare:b[@"t"]];
    }];
    while (lines.count > 240) [lines removeObjectAtIndex:0];
    self.lyricCache[key] = [lines copy];
    while (self.lyricCache.count > 30) {
        [self.lyricCache removeObjectForKey:
            self.lyricCache.allKeys.firstObject];
    }
    [[NSUserDefaults standardUserDefaults] setObject:self.lyricCache
                                              forKey:@"YingziPlayerLyrics"];
}

/// Credit/notice lines are not sung. The host parser drops most
/// (LyricsParser.isCredit), but notices like
/// 「该歌曲未经发行方书面授权，禁止上传…」 slip its keyword list and
/// landed as our "next line" while the current row said 暂无歌词.
- (BOOL)isCreditLine:(NSString *)text {
    static NSArray<NSString *> *notices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notices = @[@"未经", @"版权", @"著作权", @"禁止上传",
                    @"禁止转载", @"发行方", @"该歌曲", @"纯音乐",
                    @"请欣赏", @"Lyrics by", @"Composed by"];
    });
    for (NSString *notice in notices) {
        if ([text containsString:notice]) return YES;
    }
    // 「作词：X」style credit roles (host creditRoles, trimmed).
    NSRange colon = [text rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@":："]];
    if (colon.location != NSNotFound && colon.location <= 12) {
        NSString *label = [text substringToIndex:colon.location];
        static NSArray<NSString *> *roles;
        static dispatch_once_t roleOnce;
        dispatch_once(&roleOnce, ^{
            roles = @[@"作词", @"作曲", @"填词", @"词曲", @"编曲",
                      @"制作", @"监制", @"出品", @"混音", @"母带",
                      @"录音", @"发行", @"演唱", @"歌手", @"原唱",
                      @"作者", @"词", @"曲"];
        });
        for (NSString *role in roles) {
            if ([label containsString:role]) return YES;
        }
    }
    return NO;
}

- (void)refreshHostLyrics {
    id svc = YZPlayerService();
    if (!svc) return;
    NSInteger trackID = [YZBridge currentTrackID:svc];
    if (trackID != 0 && trackID == self.hostLyricsTrackID &&
        self.hostLyrics.count > 0) return;
    NSArray<NSDictionary *> *raw = [YZBridge lyricLines:svc];
    NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
    for (NSDictionary *line in raw) {
        if (![self isCreditLine:line[@"s"] ?: @""]) [lines addObject:line];
    }
    if (lines.count > 0 || trackID != self.hostLyricsTrackID) {
        self.hostLyrics = lines;
        self.hostLyricsTrackID = trackID;
        YZLog(@"lyrics track=%ld raw=%lu filtered=%lu",
              (long)trackID, (unsigned long)raw.count,
              (unsigned long)lines.count);
    }
    if (self.hostLyrics.count > 0) {
        self.lyricsEmptyTrackID = 0;
        self.lyricsEmptySince = 0;
    } else if (trackID != 0 && trackID != self.lyricsEmptyTrackID) {
        self.lyricsEmptyTrackID = trackID;
        self.lyricsEmptySince =
            [NSDate timeIntervalSinceReferenceDate];
    }
}

/// YES only when the host has confirmed this track has no
/// lyrics: a finished load failed, or lyrics stayed empty past
/// the grace period with no fetch in flight. While loading (or
/// just after a track change) the lyric area stays blank —
/// showing 「暂无歌词」by default on every switch was wrong.
- (BOOL)lyricsConfirmedEmpty {
    if (self.hostLyrics.count > 0) return NO;
    id svc = YZPlayerService();
    if (!svc) return NO;
    NSDictionary *state = [YZBridge lyricsLoadState:svc];
    if ([state[@"failed"] boolValue]) return YES;
    if ([state[@"loading"] boolValue]) return NO;
    NSInteger trackID = [YZBridge currentTrackID:svc];
    if (trackID == 0 || trackID != self.lyricsEmptyTrackID ||
        self.lyricsEmptySince <= 0) return NO;
    return [NSDate timeIntervalSinceReferenceDate] -
        self.lyricsEmptySince > 6.0;
}

/// Live position from the host clock; Now Playing elapsed is a
/// stale snapshot and froze lookup at the song start.
///
/// The karaoke front must only advance while the track is truly
/// playing. While loading/buffering the host still reports
/// isPlaying (intent) but clock.progress stagnates: the old code
/// extrapolated up to host+1s, then the >0.35 disagreement check
/// resynced back to the host value, so the front ran forward and
/// snapped back over and over (v1.5.5 device feedback). Now:
/// extrapolation is capped just ahead of the host value, a
/// stagnant host clock freezes the front, and the value handed
/// out is monotonic per track — it never retreats except on a
/// real seek (host jump) or track change.
- (double)playbackTime {
    id svc = YZPlayerService();
    // Native mechanism first: the host karaoke view draws from
    // LyricsCursor.playbackTime — anchor + rate projection,
    // slew-corrected on engine samples, frozen (rate 0) while
    // buffering. Reading that same projected time per frame is
    // what makes the wipe continuous; our own extrapolation
    // from the coarse published progress quantized it.
    if (svc && gLyricsCursorTime &&
        YZInTextSegment(gLyricsCursorTime)) {
        id cursor = [YZBridge lyricsCursor:svc];
        if (cursor) {
            double native = YZSwiftDoubleGetter(
                gLyricsCursorTime, cursor);
            if (isfinite(native) && native >= 0 &&
                (self.songDuration <= 0 ||
                 native <= self.songDuration + 60)) {
                static BOOL loggedNativeClock;
                if (!loggedNativeClock) {
                    loggedNativeClock = YES;
                    YZLog(@"lyric clock: native LyricsCursor "
                          @"playbackTime=%.3f", native);
                }
                self.clockLastValue = native;
                return native;
            }
        }
    }
    double host = -1;
    if (svc) host = [YZBridge playbackTime:svc];
    if (host < 0) {
        return [self.nowPlayingInfo[
            MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    }
    NSTimeInterval wall = [NSDate timeIntervalSinceReferenceDate];
    NSInteger track = svc ? [YZBridge currentTrackID:svc] : 0;
    BOOL intent = [self isPlaying] ||
        (svc && [YZBridge isPlaying:svc]);
    if (self.clockAnchorWall == 0 || track != self.clockAnchorTrack) {
        self.clockAnchorHost = host;
        self.clockAnchorWall = wall;
        self.clockAnchorTrack = track;
        self.clockHostSeenValue = host;
        self.clockHostSeenWall = wall;
        self.clockLastValue = host;
        return host;
    }
    // Real seek / restart: host jumped far from where the front
    // sits. Accept it in either direction and re-anchor.
    if (fabs(host - self.clockLastValue) > 1.5) {
        self.clockAnchorHost = host;
        self.clockAnchorWall = wall;
        self.clockHostSeenValue = host;
        self.clockHostSeenWall = wall;
        self.clockLastValue = host;
        return host;
    }
    BOOL hostUpdated = host != self.clockHostSeenValue;
    if (hostUpdated) {
        self.clockHostSeenValue = host;
        self.clockHostSeenWall = wall;
    }
    // Freeze only on a truly stagnant host clock (paused /
    // loading / buffering). The host samples progress every
    // 200ms when its own player page is not shown (33ms when it
    // is), so a short stagnation window must not freeze us.
    BOOL hostStagnant = wall - self.clockHostSeenWall > 1.5;
    if (!intent || hostStagnant) {
        // Keep the anchor glued to the frozen front so resuming
        // does not lurch forward by the buffered duration.
        self.clockAnchorHost = self.clockLastValue;
        self.clockAnchorWall = wall;
        return self.clockLastValue;
    }
    double extrapolated = self.clockAnchorHost +
        (wall - self.clockAnchorWall);
    if (hostUpdated) {
        // Smooth phase lock: pull the anchor a fraction of the
        // error toward the host value instead of re-anchoring in
        // one jump. The old hard cap (host + 0.45) pinned the
        // front between host samples once anchor drift built up
        // over a long run, so the wipe stepped at the host's
        // 200ms sampling rate; returning from background
        // re-anchored via the seek branch and looked smooth
        // again until drift re-accumulated.
        double error = host - extrapolated;
        self.clockAnchorHost += error * 0.25;
        extrapolated = self.clockAnchorHost +
            (wall - self.clockAnchorWall);
    }
    // Soft cap: if we run ahead of the host, slow the front
    // (rate 0.3 on the excess) instead of pinning it, so it
    // keeps covering continuously while the host catches up.
    double ahead = extrapolated - host;
    double value = extrapolated;
    if (ahead > 0.25) {
        value = host + 0.25 + (ahead - 0.25) * 0.3;
    }
    if (value < self.clockLastValue) value = self.clockLastValue;
    self.clockLastValue = value;
    return value;
}

/// Explicit seek from our own UI: re-anchor immediately so the
/// front lands on the target instead of waiting for the host
/// jump to exceed the seek threshold.
- (void)resetClockTo:(double)seconds {
    NSTimeInterval wall = [NSDate timeIntervalSinceReferenceDate];
    self.clockAnchorHost = seconds;
    self.clockAnchorWall = wall;
    self.clockHostSeenValue = seconds;
    self.clockHostSeenWall = wall;
    self.clockLastValue = seconds;
}

- (NSInteger)currentLyricIndex:(double)elapsed {
    // Host line lyrics lead by 0.2s (updateLyricsCursor).
    NSInteger idx = -1;
    for (NSUInteger i = 0; i < self.hostLyrics.count; i++) {
        if ([self.hostLyrics[i][@"t"] doubleValue] <= elapsed + 0.2) {
            idx = (NSInteger)i;
        } else break;
    }
    return idx;
}

- (NSArray<NSString *> *)allLyricLines {
    [self refreshHostLyrics];
    if (self.hostLyrics.count > 0) {
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (NSDictionary *line in self.hostLyrics) {
            [texts addObject:line[@"s"]];
        }
        return texts;
    }
    if (!self.lyricCache) {
        NSDictionary *stored = [[NSUserDefaults standardUserDefaults]
            dictionaryForKey:@"YingziPlayerLyrics"];
        self.lyricCache = stored ? [stored mutableCopy]
                                 : [NSMutableDictionary dictionary];
    }
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSDictionary *entry in self.lyricCache[self.lyricKey ?: @""]) {
        if ([entry[@"s"] isKindOfClass:[NSString class]]) {
            [texts addObject:entry[@"s"]];
        }
    }
    if (texts.count == 0 && self.currentLyric.length) {
        [texts addObject:self.currentLyric];
    }
    return texts;
}

/// [prev, current, next, next2] for the four-line preview:
/// the highlighted row is fixed at row 2 (index 1). Before the
/// first line starts singing, only the bottom two rows show
/// (first two lines, unhighlighted); once singing starts the
/// window rolls up so the current line sits in row 2.
- (NSArray<NSString *> *)previewLines {
    [self refreshHostLyrics];
    NSInteger idx = [self currentLyricIndex:[self playbackTime]];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSInteger row = 0; row < 4; row++) {
        NSInteger i = idx < 0 ? row - 2 : idx + row - 1;
        [out addObject:(i >= 0 && i < (NSInteger)self.hostLyrics.count)
            ? self.hostLyrics[i][@"s"] : @""];
    }
    return out;
}

#pragma mark Karaoke

/// Fractional character position of the karaoke front: word
/// timings when present (linear inside the word being sung, so
/// half a character sung = 0.5), otherwise even spread across
/// the line span. YZKaraokeLabel clips bright text at this
/// front — a progress-bar cover, not per-character jumps.
- (double)karaokeSweepForLine:(NSDictionary *)line
                     nextTime:(double)nextTime
                           at:(double)now {
    NSString *text = line[@"s"] ?: @"";
    double start = [line[@"t"] doubleValue];
    double end = nextTime > start ? nextTime : start + 4;
    double sweep = -1;
    NSArray *words = line[@"w"];
    if ([words isKindOfClass:[NSArray class]] && words.count > 0) {
        NSUInteger charsBefore = 0;
        NSUInteger totalChars = 0;
        for (NSArray *word in words) {
            if (word.count >= 3) totalChars += [word[2] length];
        }
        if (totalChars == text.length && totalChars > 0) {
            sweep = 0;
            for (NSArray *word in words) {
                if (word.count < 3) continue;
                double ws = [word[0] doubleValue];
                double wd = MAX([word[1] doubleValue], 0.01);
                NSUInteger wl = [word[2] length];
                if (now >= ws + wd) {
                    sweep = charsBefore + wl;
                } else if (now > ws) {
                    sweep = charsBefore + wl * (now - ws) / wd;
                    break;
                } else break;
                charsBefore += wl;
            }
        }
    }
    if (sweep < 0) {
        double fraction = MAX(0, MIN(1, (now - start) /
            MAX(end - start, 0.01)));
        sweep = fraction * text.length;
    }
    return sweep;
}

- (void)startDisplayLink {
    if (self.displayLink) return;
    self.displayLink = [CADisplayLink displayLinkWithTarget:self
        selector:@selector(displayTick)];
    self.displayLink.preferredFrameRateRange =
        CAFrameRateRangeMake(60, 120, 120);
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop]
        forMode:NSRunLoopCommonModes];
}

- (void)displayTick {
    // Rotation edges and cover/restore deadlines run at display
    // rate, not on the 0.5s tick: catching the edge a frame late
    // is exactly the flash the cover exists to prevent.
    UIWindow *window = [self hostWindow];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL edge = window &&
        [self isLandscapeWindow:window] != self.wasLandscape;
    BOOL busy = self.transitionCover || self.portraitRestoreUntil > 0;
    if (edge || (busy && now - self.transitionTickAt > 0.1)) {
        self.transitionTickAt = now;
        [self tick];
    }
    if (window) [self layoutTransitionCoverInWindow:window];
    // Player slide-in: keep the bar above the presentation
    // container for the whole animation (see v1.6.0 note).
    if (window && self.bar && self.bar.superview == window &&
        self.playerVC.isBeingPresented) {
        NSArray<UIView *> *subs = window.subviews;
        BOOL covered = subs.lastObject != self.bar &&
            !(self.transitionCover &&
              subs.lastObject == self.transitionCover &&
              subs.count > 1 &&
              subs[subs.count - 2] == self.bar);
        if (covered) {
            [window bringSubviewToFront:self.bar];
            if (self.transitionCover &&
                self.transitionCover.superview == window)
                [window bringSubviewToFront:self.transitionCover];
        }
    }
    [self correctTransitionCoverRotation];
    if (self.returnDrawerLanded && [self isPlayerOpen] &&
        self.portraitRestoreUntil == 0 &&
        self.transitionCoverRemoveAt > now + 0.3) {
        // Formal page settled under the identical cover:
        // remove it shortly, no native page left to flash.
        self.transitionCoverRemoveAt = now + 0.3;
    }
    [self updateTransitionCover];
    if ([self isPlayerOpen]) {
        [self refreshLyricsOnly];
    } else if (self.bar && !self.bar.hidden) {
        // Ring progress around the wide capsule, smooth at
        // display rate; one strokeEnd write per frame.
        [self updateCapsuleRing];
    }
}

#pragma mark Install / tick

- (void)install {
    self.precacheNotBefore =
        [NSDate date].timeIntervalSince1970 + 5.0;
    [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES
        block:^(NSTimer *t) { [[YZPlugin shared] tick]; }];
    // Rotation (incl. host shake-to-rotate) must hand the screen
    // back to the host landscape UI promptly, not on the 0.5s tick.
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIDeviceOrientationDidChangeNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) { [[YZPlugin shared] tick]; }];
    // Foreground return: CADisplayLink was paused and the wall
    // clock kept running, so re-anchor the lyric clock and
    // restart the link at full rate instead of resuming with a
    // stale anchor / throttled frame rate.
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            YZPlugin *plugin = [YZPlugin shared];
            plugin.clockAnchorWall = 0;
            [plugin.displayLink invalidate];
            plugin.displayLink = nil;
            [plugin startDisplayLink];
            YZLog(@"foreground: lyric clock re-anchored");
            [plugin tick];
        }];
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *n) {
            YZPlugin *plugin = [YZPlugin shared];
            [plugin.coverCache removeAllObjects];
            [plugin.bgCache removeAllObjects];
            [YZBlurCache() removeAllObjects];
            YZLog(@"memory warning: image caches cleared");
        }];
    // First frames matter: tick immediately and at 50ms for the
    // first two seconds so the custom bar is in place before the
    // host chrome can flash (previously first tick waited 0.5s).
    [self tick];
    for (int i = 1; i <= 40; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(i * 0.05 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{ [self tick]; });
    }
}

- (UIWindow *)hostWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    return nil;
}

- (UITabBarController *)findTabsIn:(UIViewController *)vc {
    if (!vc) return nil;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        return (UITabBarController *)vc;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UITabBarController *found = [self findTabsIn:child];
        if (found) return found;
    }
    return nil;
}

/// Render a view to a bitmap. snapshotViewAfterScreenUpdates:
/// returns a layer-replica whose contentsGravity is ignored, so
/// aspect-fill never applied and the black cover background
/// showed as black triangles/corners while the window rotated
/// (v1.5.27 device video). A real UIImage in an aspect-fill
/// UIImageView always fills the cover frame, any orientation.
- (UIImage *)renderedImageOfView:(UIView *)view {
    if (!view || view.bounds.size.width < 1 ||
        view.bounds.size.height < 1) return nil;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc]
            initWithSize:view.bounds.size];
    return [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *ctx) {
            [view drawViewHierarchyInRect:view.bounds
                       afterScreenUpdates:NO];
        }];
}

/// Keep the cover exactly filling the window every frame.
/// Autoresizing alone left the image layer at its landscape
/// height after the bounds swapped back to portrait: image
/// pinned to the top, black lower half, duplicated title
/// (v1.5.30 device video, frame-by-frame). Bounds+center (not
/// frame) so an in-flight zoom transform is preserved.
/// Drawer-only rotation hand-off (v1.5.38, full rewrite).
/// Every previous scheme put a snapshot in the rotating
/// window and resized it to the swapped bounds: aspect-fill
/// zoomed the portrait image into the landscape frame --
/// the center-diffusion / double-layer斜切 the user kept
/// seeing frame-by-frame. All of that is deleted: no
/// resizing, no aspect-fill, no scale, no fade, no mirror.
///
/// One scheme only, the same drawer language as tapping the
/// capsule: the snapshot layer keeps its exact visual size
/// and counter-rotates with the interface rotation (inverse
/// of the coordinator targetTransform, animated alongside),
/// so the page the user was looking at stays visually still
/// while the host rotates and relayouts underneath it.
/// Then it leaves like a drawer: to landscape the portrait
/// page slides down off the rendered native page; back to
/// portrait the portrait page drawer-pushes up over the
/// landscape page, which is released when the push ends.
- (void)layoutTransitionCoverInWindow:(UIWindow *)window {
    // Intentionally empty: the cover must never be resized
    // to the window bounds. That resize was the old scheme.
    (void)window;
}

- (UIImageView *)transitionLayerWithImage:(UIImage *)image
                                     size:(CGSize)size
                                   center:(CGPoint)center
                                      tag:(NSInteger)tag {
    UIImageView *layer = [[UIImageView alloc]
        initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    layer.image = image;
    // Exact visual size: scaleToFill is 1:1, never a zoom.
    layer.contentMode = UIViewContentModeScaleToFill;
    layer.clipsToBounds = YES;
    layer.tag = tag;
    layer.center = center;
    return layer;
}

- (void)removeTransitionCoverNow {
    [self.transitionCover removeFromSuperview];
    self.transitionCover = nil;
    self.transitionDrawerAnimating = NO;
    self.returnDrawerLanded = NO;
    self.transitionCoverRemoveAt = 0;
    self.transitionCoverRemovalScheduled = NO;
    self.returnDrawerPending = NO;
    self.landscapeRevealPending = NO;
}

/// Drawer cover in the HOST window (v1.5.42). The own-window
/// scheme (v1.5.39/40) could never be positioned right: the
/// scene rotates the cover window's root view, not the window
/// layer, so the per-frame correction read angle 0, reset the
/// counter-rotation every frame, and the portrait page sat
/// offset covering half the screen over the landscape page
/// (v1.5.40 video, frame-by-frame). In the host window the
/// geometry is exact: portrait-size cover, centered, and the
/// coordinator's own targetTransform inverse animated
/// alongside the system rotation keeps it visually still --
/// no per-frame correction, no guessed curve. To landscape
/// it then slides down off the rendered native page; back to
/// portrait the same cover rotates upright with the interface
/// and is removed once the formal page settles under it.
- (void)showDrawerCoverInWindow:(UIWindow *)window
                     stillImage:(UIImage *)stillImage
                    drawerImage:(UIImage *)drawerImage
                    targetSize:(CGSize)targetSize
                   coordinator:(id)coordinator {
    [self removeTransitionCoverNow];
    if (!stillImage) return;
    CGSize portrait = (targetSize.width < targetSize.height)
        ? targetSize : window.bounds.size;
    if (portrait.width > portrait.height) {
        portrait = CGSizeMake(portrait.height, portrait.width);
    }
    // Square cover, side = long screen edge (v1.5.42): a
    // portrait-size cover in landscape only covered the
    // center band, both sides showed the landscape page --
    // the double-layer residual in the v1.5.42 video. The
    // square covers the whole screen in either orientation;
    // sides are the same image aspect-filled and darkened
    // (extension, like the immersive cover), foreground is
    // the exact portrait page, never zoomed.
    CGFloat side = MAX(portrait.width, portrait.height) + 80;
    CGRect frame = CGRectMake(0, 0, side, side);
    UIView *cover = [[UIView alloc] initWithFrame:frame];
    cover.backgroundColor = [UIColor blackColor];
    cover.userInteractionEnabled = NO;
    cover.clipsToBounds = YES;
    // Blurred sheet ONLY (v1.5.44, video 0d frame-by-frame):
    // the crisp portrait foreground was the斜切/double layer --
    // its readable edges rotating against the landscape page
    // underneath. A full-square blurred sheet has no edges to
    // read: rotation is invisible, then it slides down like a
    // frosted drawer revealing the native landscape page.
    UIImageView *ext = [[UIImageView alloc] initWithFrame:frame];
    ext.image = YZBlurredBackgroundImage(stillImage) ?: stillImage;
    ext.contentMode = UIViewContentModeScaleAspectFill;
    ext.clipsToBounds = YES;
    ext.tag = 2;
    [cover addSubview:ext];
    UIView *dim = [[UIView alloc] initWithFrame:frame];
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    [cover addSubview:dim];
    // Center on the CURRENT window bounds; the coordinator
    // animation below moves it to the target bounds center.
    cover.center = CGPointMake(CGRectGetMidX(window.bounds),
                               CGRectGetMidY(window.bounds));
    // Return trip: the window is still landscape, so start
    // pre-rotated by the coordinator targetTransform -- that
    // is exactly the counter-rotation the go trip ended with,
    // and animating initial * inverse(target) lands identity
    // upright in portrait. Go trip starts identity.
    CGAffineTransform initial = CGAffineTransformIdentity;
    if (drawerImage && coordinator) {
        initial = [coordinator targetTransform];
        cover.transform = initial;
        self.returnDrawerPending = YES;
    }
    [window addSubview:cover];
    self.transitionCover = cover;
    if (coordinator) {
        __weak UIView *weakCover = cover;
        CGPoint targetCenter = CGPointMake(targetSize.width / 2.0,
                                           targetSize.height / 2.0);
        [coordinator animateAlongsideTransition:
            ^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
                UIView *c = weakCover;
                if (!c) return;
                c.transform = CGAffineTransformConcat(initial,
                    CGAffineTransformInvert(ctx.targetTransform));
                c.center = targetCenter;
            } completion:nil];
    }
    self.transitionCoverRemoveAt =
        [NSDate timeIntervalSinceReferenceDate] + 4.0;
    YZLog(@"transition: drawer cover shown drawer=%d",
          drawerImage != nil);
}

/// Per-frame exact counter-rotation: read the cover
/// window's presentation-layer rotation (the system's own
/// in-flight rotation) and apply its inverse to the cover,
/// recentered on the superview. The snapshot page stays
/// visually still while the host rotates underneath; then
/// the drawer slide/push runs in portrait coordinates.
- (void)correctTransitionCoverRotation {
    // Intentionally empty (v1.5.42): the coordinator
    // animateAlongsideTransition in showDrawerCover is the
    // only rotation driver. The old per-frame version read
    // the cover WINDOW layer angle (always 0 -- the scene
    // rotates the root view, not the window) and reset the
    // cover transform to identity every frame, which is what
    // left the page offset half-screen in v1.5.40.
}


/// Manual landscape (v1.5.44, user scheme): intercept the
/// host shake at its geometry request so the INTERFACE never
/// rotates while in the player. We handle the switch: the
/// native player page itself is rotated 90 degrees with
/// swapped bounds -- its layout is pure geometry
/// (width>height && width>=600 = landscape two-column), so
/// this is the true native landscape page, just turned by
/// us. No tab intermediate, no cover斜切, no double layer.
/// Shake again: rotate it back, close it, drawer-open ours.
- (void)resetPlayerViewForReuse {
    [self ensurePlayerVC];
    UIView *view = self.playerVC.view;
    view.alpha = 1;
    view.hidden = NO;
    view.transform = CGAffineTransformIdentity;
    view.userInteractionEnabled = YES;
    UIView *page = [view viewWithTag:7999];
    page.transform = CGAffineTransformIdentity;
    self.swipeActive = NO;
}

- (BOOL)isViewControllerInPresentedChain:(UIViewController *)target {
    if (!target) return NO;
    UIWindow *window = [self hostWindow];
    UIViewController *roots[2] = {
        self.tabs, window.rootViewController
    };
    for (int i = 0; i < 2; i++) {
        UIViewController *vc = roots[i];
        while (vc) {
            if (vc == target) return YES;
            vc = vc.presentedViewController;
        }
    }
    return NO;
}

- (UIViewController *)foreignPresentedVC {
    UIWindow *window = [self hostWindow];
    UIViewController *roots[2] = {
        self.tabs, window.rootViewController
    };
    for (int i = 0; i < 2; i++) {
        UIViewController *vc = roots[i].presentedViewController;
        while (vc) {
            if (vc != self.playerVC) return vc;
            vc = vc.presentedViewController;
        }
    }
    return nil;
}

- (BOOL)restoreOverlayPresent {
    return self.playerVC &&
        !self.playerVC.presentingViewController &&
        [self.playerVC.view.superview isKindOfClass:[UIWindow class]];
}

/// The bar keeps its player-page form (narrow capsule, play
/// icon, no info/ring) through the whole manual-landscape
/// round trip. Keying the form off isPlayerOpen alone made
/// the capsule morph wide while the native page was up and
/// morph back on return -- the bar visibly rebuilt itself
/// and flashed on the way back (v1.5.50, user diagnosis).
- (BOOL)barInPlayerForm {
    return [self isPlayerOpen] || [self restoreOverlayPresent] ||
        self.manualLandscape || self.manualExiting ||
        self.nativeReturnActive;
}

- (void)restoreManualNativeView:(UIViewController *)vc {
    if (!vc) return;
    UIView *view = vc.view;
    [view.layer removeAllAnimations];
    view.transform = CGAffineTransformIdentity;
    if (self.manualNativeGeometrySaved) {
        view.bounds = self.manualNativeOrigBounds;
        view.center = self.manualNativeOrigCenter;
        view.transform = self.manualNativeOrigTransform;
        view.alpha = MAX(self.manualNativeOrigAlpha, 1.0);
        view.autoresizingMask = self.manualNativeOrigAutoresizing;
    } else {
        view.alpha = 1;
        UIWindow *window = [self hostWindow];
        if (window && view.superview == window) {
            view.frame = window.bounds;
        }
    }
    view.hidden = NO;
    view.userInteractionEnabled = YES;
    self.manualNativeGeometrySaved = NO;
}

- (void)clearManualArtifacts {
    [self.manualSnapshot removeFromSuperview];
    self.manualSnapshot = nil;
    self.manualSnapshotRemoveAt = 0;
    [self removeTransitionCoverNow];
}

/// Reopen the custom player after a manual-landscape exit or an
/// aborted entry. Bounded retries; on final failure the restore
/// overlay and every manual artifact are removed so the tab UI
/// is visible and clickable again instead of locked under a
/// full-screen view that is not actually presented.
- (void)recoverToCustomPlayerWithGeneration:(NSInteger)generation {
    __weak typeof(self) weakSelf = self;
    for (int i = 0; i <= 25; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(i * 0.2 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.manualGeneration != generation) return;
            if ([s isPlayerOpen]) {
                s.manualGeneration++;
                s.manualLandscape = NO;
                s.manualEntering = NO;
                s.manualExiting = NO;
                s.manualAnimating = NO;
                s.manualNativeVC = nil;
                s.manualDeadline = 0;
                s.manualIgnoreGeometryUntil =
                    [NSDate timeIntervalSinceReferenceDate] + 0.25;
                [s clearManualArtifacts];
                [s resetPlayerViewForReuse];
                YZLog(@"manual landscape: recovered to custom player");
                [s tick];
                return;
            }
            YZCloseNativePlayer();
            UIViewController *foreign = [s foreignPresentedVC];
            if (foreign && i >= 3) {
                [foreign dismissViewControllerAnimated:NO
                                            completion:nil];
            }
            [s openPlayerAnimated:NO];
            if (i == 25 && ![s isPlayerOpen]) {
                s.manualGeneration++;
                s.manualLandscape = NO;
                s.manualEntering = NO;
                s.manualExiting = NO;
                s.manualAnimating = NO;
                s.manualNativeVC = nil;
                s.manualDeadline = 0;
                s.manualIgnoreGeometryUntil =
                    [NSDate timeIntervalSinceReferenceDate] + 0.25;
                [s clearManualArtifacts];
                [s hideRestoreOverlay];
                [s resetPlayerViewForReuse];
                YZLog(@"manual landscape: recovery fallback, "
                      @"overlay cleared, tab UI released");
                [s tick];
            }
        });
    }
}

/// Abort a manual entry/exit and return to a known state.
/// reopenPlayer=YES lands back on the custom player;
/// NO lands on the underlying tab (native page was closed
/// from inside manual landscape by its own handle).
- (void)abortManualLandscapeWithReason:(NSString *)reason
                          reopenPlayer:(BOOL)reopenPlayer {
    NSInteger generation = ++self.manualGeneration;
    UIViewController *vc = self.manualNativeVC;
    self.manualNativeVC = nil;
    [self restoreManualNativeView:vc];
    YZCloseNativePlayer();
    [self clearManualArtifacts];
    self.manualEntering = NO;
    self.manualAnimating = NO;
    self.manualNativeSeen = NO;
    self.manualDeadline = 0;
    YZLog(@"manual landscape: abort (%@) reopen=%d",
          reason, reopenPlayer);
    if (reopenPlayer) {
        self.manualLandscape = YES;
        self.manualExiting = YES;
        self.manualDeadline =
            [NSDate timeIntervalSinceReferenceDate] + 6.0;
        [self recoverToCustomPlayerWithGeneration:generation];
    } else {
        self.manualLandscape = NO;
        self.manualExiting = NO;
        [self hideRestoreOverlay];
        [self resetPlayerViewForReuse];
        [self tick];
    }
}

- (BOOL)handleInterceptedGeometry:(id)preferences {
    NSUInteger mask = 0;
    @try {
        mask = [[preferences valueForKey:@"interfaceOrientations"]
            unsignedIntegerValue];
    } @catch (NSException *e) {}
    BOOL wantsLandscape = mask &
        (UIInterfaceOrientationMaskLandscapeLeft |
         UIInterfaceOrientationMaskLandscapeRight);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.bypassNextGeometry) {
        self.bypassNextGeometry = NO;
        YZLog(@"native return: own portrait request passes");
        return NO;
    }
    YZLog(@"manual landscape: geometry mask=%lu manual=%d "
          @"entering=%d exiting=%d",
          (unsigned long)mask, self.manualLandscape,
          self.manualEntering, self.manualExiting);
    // Never let a shake reach the host mid-transition: the
    // interface rotating underneath our manual state was what
    // left pages misaligned and later shakes dead (v1.5.48).
    // The ignore window also absorbs the host's double
    // detection (accelerometer + motionEnded) after a switch.
    if (self.manualExiting || self.manualEntering ||
        self.nativeReturnActive ||
        now < self.manualIgnoreGeometryUntil) {
        return YES;
    }
    if (self.manualLandscape) {
        if (now - self.manualEnteredAt < 0.7) return YES;
        if (!self.nativePortraitHold) YZSetSupportedOverride(0);
        [self exitManualLandscape];
        return YES;
    }
    if (self.portraitRestoreUntil > now &&
        ![self restoreOverlayPresent] &&
        ![self isPlayerOpen]) {
        return YES;
    }
    if (![self isPlayerOpen] && ![self restoreOverlayPresent]) {
        // Host-landscape native player (opened from the
        // landscape chrome bar) shaking back to portrait:
        // intercept and run the same crossfade return as the
        // manual path, so both routes look identical.
        UIWindow *window = [self hostWindow];
        if (window && [self isLandscapeWindow:window] &&
            mask && !wantsLandscape &&
            self.landscapePageIsPlayer &&
            [self nativePresentedVC]) {
            [self startNativeLandscapeReturn];
            return YES;
        }
        self.nativePortraitHold = NO;
        YZSetSupportedOverride(0);
        [self refreshSupportedOrientations];
        return NO;
    }
    // Portrait target while portrait: not a shake-to-landscape.
    if (mask && !wantsLandscape) {
        return NO;
    }
    CGFloat angle = (mask & UIInterfaceOrientationMaskLandscapeLeft)
        ? -M_PI_2 : M_PI_2;
    if (self.nativePortraitHold) {
        // Interface must stay portrait for the manual page;
        // clearing the hold here is what let the host rotate
        // underneath it on the native-landscape route.
        YZEnsureSupportedOverrideInstalled();
        YZSetSupportedOverride(UIInterfaceOrientationMaskPortrait);
        [self refreshSupportedOrientations];
    } else {
        YZSetSupportedOverride(0);
    }
    [self enterManualLandscapeWithAngle:angle];
    return YES;
}

- (UIViewController *)nativePresentedVC {
    UIWindow *window = [self hostWindow];
    UIViewController *presented =
        self.tabs.presentedViewController ?:
        window.rootViewController.presentedViewController;
    return (presented && presented != self.playerVC &&
            !presented.isBeingDismissed)
        ? presented : nil;
}

- (void)enterManualLandscapeWithAngle:(CGFloat)angle {
    UIWindow *window = [self hostWindow];
    if (!window || self.manualLandscape || self.manualExiting) return;
    // Start from a known-clean slate: a stale native VC from a
    // previous cycle made every later entry poll return early
    // and leave the snapshot covering the app (v1.5.48).
    if (self.manualNativeVC) {
        [self restoreManualNativeView:self.manualNativeVC];
        self.manualNativeVC = nil;
    }
    [self clearManualArtifacts];
    [self resetPlayerViewForReuse];
    NSInteger generation = ++self.manualGeneration;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    self.manualLandscape = YES;
    self.manualEntering = YES;
    self.manualExiting = NO;
    self.manualAnimating = NO;
    self.manualNativeSeen = NO;
    self.manualEnteredAt = now;
    self.manualIgnoreGeometryUntil = now + 0.65;
    self.manualDeadline = now + 4.0;
    self.manualAngle = angle;
    YZLog(@"manual landscape: enter angle=%.2f", angle);
    // No blurred background (v1.5.46, user scheme). The
    // portrait snapshot does NOT fade out (v1.5.79, user):
    // fading it while the native page was still translucent
    // let the tab page underneath flash through. It stays
    // fully opaque under the rotating native page and is
    // removed only once that page is opaque and covering.
    UIImage *img = [self renderedImageOfView:window];
    UIImageView *snap = [[UIImageView alloc]
        initWithFrame:window.bounds];
    snap.image = img;
    snap.contentMode = UIViewContentModeScaleToFill;
    snap.userInteractionEnabled = NO;
    [window addSubview:snap];
    self.manualSnapshot = snap;
    self.manualSnapshotRemoveAt = now + 3.5;
    self.landscapeRevealPending = NO;
    __weak typeof(self) weakSelf = self;
    [self dismissPlayerAnimated:NO completion:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.manualGeneration != generation ||
            !s.manualEntering) return;
        YZOpenNativePlayer();
        // Wait for the native cover to present, then turn it.
        for (int i = 1; i <= 30; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(i * 0.1 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.manualGeneration != generation ||
                    !s.manualEntering || s.manualNativeVC) return;
                id svc = YZPlayerService();
                BOOL shown = svc &&
                    [YZBridge nativePlayerShown:svc];
                if (shown) s.manualNativeSeen = YES;
                UIViewController *vc = [s nativePresentedVC];
                if (!vc) {
                    if (s.manualNativeSeen && !shown && i >= 5) {
                        [s abortManualLandscapeWithReason:
                            @"native closed during entry"
                            reopenPlayer:NO];
                    } else if (i == 30) {
                        [s abortManualLandscapeWithReason:
                            @"native page never presented"
                            reopenPlayer:YES];
                    }
                    return;
                }
                s.manualNativeVC = vc;
                s.manualNativeSeen = YES;
                s.manualEntering = NO;
                s.manualDeadline = 0;
                UIWindow *w = [s hostWindow];
                CGSize b = w.bounds.size;
                // Save the native view's exact original state;
                // every exit path restores it (alpha included --
                // a reused native page left at alpha 0 covered
                // the app invisibly and ate every tap).
                s.manualNativeOrigBounds = vc.view.bounds;
                s.manualNativeOrigCenter = vc.view.center;
                s.manualNativeOrigTransform = vc.view.transform;
                s.manualNativeOrigAlpha = vc.view.alpha;
                s.manualNativeOrigAutoresizing =
                    vc.view.autoresizingMask;
                s.manualNativeGeometrySaved = YES;
                // Portrait snapshot below the presentation
                // container: still, fading out underneath.
                UIView *container = vc.view.superview;
                while (container && container.superview != w)
                    container = container.superview;
                if (s.manualSnapshot && container)
                    [w insertSubview:s.manualSnapshot
                        belowSubview:container];
                vc.view.bounds = CGRectMake(0, 0, b.height, b.width);
                vc.view.center = CGPointMake(b.width / 2.0,
                                             b.height / 2.0);
                vc.view.transform = CGAffineTransformIdentity;
                vc.view.alpha = 0;
                vc.view.userInteractionEnabled = YES;
                [vc.view layoutIfNeeded];
                s.manualAnimating = YES;
                s.manualSnapshotRemoveAt =
                    [NSDate timeIntervalSinceReferenceDate] + 1.5;
                UIImageView *snap2 = s.manualSnapshot;
                [UIView animateWithDuration:0.30
                    delay:0 options:UIViewAnimationOptionCurveEaseInOut
                    animations:^{
                        vc.view.transform =
                            CGAffineTransformMakeRotation(s.manualAngle);
                        vc.view.alpha = 1;
                        // snap2.alpha stays 1: no fade-out.
                    } completion:^(BOOL finished) {
                        [snap2 removeFromSuperview];
                        if (s.manualSnapshot == snap2) {
                            s.manualSnapshot = nil;
                            s.manualSnapshotRemoveAt = 0;
                        }
                        if (s.manualGeneration == generation &&
                            !s.manualExiting) {
                            s.manualAnimating = NO;
                        }
                    }];
                YZLog(@"manual landscape: crossfade in");
            });
        }
    }];
}

- (void)exitManualLandscape {
    if (!self.manualLandscape || self.manualExiting) return;
    NSInteger generation = ++self.manualGeneration;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    self.manualExiting = YES;
    self.manualEntering = NO;
    self.manualDeadline = now + 6.0;
    self.manualIgnoreGeometryUntil = now + 0.65;
    // manualLandscape stays YES until recovery completes, so
    // geometry requests keep being swallowed and tick never
    // treats this as a fresh portrait page mid-exit.
    YZLog(@"manual landscape: exit");
    [self.manualSnapshot removeFromSuperview];
    self.manualSnapshot = nil;
    self.manualSnapshotRemoveAt = 0;
    UIViewController *vc = self.manualNativeVC;
    __weak typeof(self) weakSelf = self;
    void (^finish)(void) = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.manualGeneration != generation) return;
        // The crossfade already rotated the native page out
        // and faded it to alpha 0. Closing it via
        // showNowPlaying=NO makes the host run its own sheet
        // dismiss, and restoring alpha first (v1.5.50) made
        // that dismiss visible as an extra slide-down of the
        // native portrait page over ours at the very end.
        // Keep the view hidden through the host dismiss and
        // dismiss unanimated ourselves; restore alpha/hidden
        // only once the view is out of the window, so a
        // later native open is never invisible.
        if (vc) {
            vc.view.hidden = YES;
            vc.view.alpha = 0;
        }
        YZCloseNativePlayer();
        if (vc) {
            [vc dismissViewControllerAnimated:NO completion:nil];
        }
        [s restoreManualNativeView:vc];
        if (vc) {
            vc.view.hidden = YES;
            vc.view.alpha = 0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.8 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                if (!vc.view.window) {
                    vc.view.alpha = 1;
                    vc.view.hidden = NO;
                }
            });
        }
        if (s.manualNativeVC == vc) s.manualNativeVC = nil;
        s.manualAnimating = NO;
        [s resetPlayerViewForReuse];
        [s recoverToCustomPlayerWithGeneration:generation];
    };
    if (vc && vc.view.superview &&
        [self isViewControllerInPresentedChain:vc]) {
        // Reverse crossfade: portrait page fades in underneath
        // (restore overlay) while landscape page rotates back
        // and fades out over it. No blurred background.
        UIWindow *w = [self hostWindow];
        if (w) {
            [self showRestoreOverlayInWindow:w];
            // Portrait page shows directly, no fade-in
            // (v1.5.80, user): it is already fully up under
            // the native page rotating/fading out over it.
            self.playerVC.view.alpha = 1;
            // Bar stays mounted in the window the whole round
            // trip; it only fades back in with the player page.
            // Unhiding/rebuilding it after recovery (and the
            // capsule width morph) was the return flash.
            [self layoutBarInWindow:w];
            self.bar.alpha = 1;
            self.bar.hidden = NO;
            UIView *container = vc.view.superview;
            while (container && container.superview != w)
                container = container.superview;
            if (container) {
                [w insertSubview:self.playerVC.view
                    belowSubview:container];
                // Bar under the native container like the
                // page: fronting it put the three buttons
                // fully opaque on the landscape page for
                // the whole exit crossfade.
                [w insertSubview:self.bar
                    belowSubview:container];
            } else {
                [w bringSubviewToFront:self.bar];
            }
        }
        self.manualAnimating = YES;
        [UIView animateWithDuration:0.30 delay:0
            options:UIViewAnimationOptionCurveEaseInOut
            animations:^{
                vc.view.transform = CGAffineTransformIdentity;
                vc.view.alpha = 0;
                // player/bar already alpha 1: no fade-in.
            } completion:^(BOOL finished) {
                finish();
            }];
    } else {
        finish();
    }
}


/// Native-landscape return, unified with the manual path
/// (v1.5.52, user feedback): home/library/explore -> shake to
/// host landscape -> tap chrome bar -> native landscape
/// player -> shake back used to rotate the WHOLE interface
/// with the native page sideways, unlike the player-page
/// route's crossfade. Now intercept that shake too: crossfade
/// in landscape coordinates exactly like exitManualLandscape
/// (native page rotates out + fades, custom player + bar fade
/// in, already upright for the portrait-held phone), close
/// the native page hidden, then request portrait geometry
/// ourselves; willTransitionToSize counter-animates the
/// overlay transform to identity alongside the system
/// rotation so the page stays visually still, and the normal
/// portrait-edge restore presents it formally.
- (void)startNativeLandscapeReturn {
    UIWindow *window = [self hostWindow];
    UIViewController *vc = [self nativePresentedVC];
    if (!window || !vc || self.nativeReturnActive) return;
    CGSize b = window.bounds.size; // landscape W x H
    UIInterfaceOrientation io =
        window.windowScene.interfaceOrientation;
    // Inverse of the manual-entry angle: landscapeRight was
    // simulated by rotating the native page +90 in a portrait
    // window, so portrait content in a landscapeRight window
    // is rotated -90 to sit upright.
    CGFloat angle = (io == UIInterfaceOrientationLandscapeLeft)
        ? M_PI_2 : -M_PI_2;
    NSInteger generation = ++self.nativeReturnGeneration;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    self.nativeReturnActive = YES;
    self.nativeReturnRotationStarted = NO;
    self.nativeReturnAngle = angle;
    self.nativeReturnDeadline = now + 6.0;
    self.manualIgnoreGeometryUntil = now + 0.65;
    YZLog(@"native return: start io=%ld angle=%.2f",
          (long)io, angle);
    // Custom player as restore overlay, portrait-sized and
    // rotated upright under the native page, fading in.
    [self ensurePlayerVC];
    [self resetPlayerViewForReuse];
    self.fullLyrics = NO;
    self.lastFullIndex = -2;
    [self startDisplayLink];
    UIView *page = self.playerVC.view;
    page.autoresizingMask = UIViewAutoresizingNone;
    page.bounds = CGRectMake(0, 0, b.height, b.width);
    page.center = CGPointMake(b.width / 2.0, b.height / 2.0);
    page.transform = CGAffineTransformMakeRotation(angle);
    page.alpha = 1; // direct display, no fade-in (v1.5.80)
    page.hidden = NO;
    UIView *container = vc.view.superview;
    while (container && container.superview != window)
        container = container.superview;
    if (container) {
        [window insertSubview:page belowSubview:container];
    } else {
        [window addSubview:page];
    }
    [self refreshPlayer];
    // Bar in portrait form, rotated with the page, fading in
    // together (never rebuilt after landing: v1.5.50 flash).
    if (!self.bar) [self buildBar];
    if (self.bar.superview != window) [window addSubview:self.bar];
    CGFloat diameter = b.height * 0.15;
    self.barDiameter = diameter;
    self.bar.bounds = CGRectMake(0, 0, b.height, diameter);
    // Portrait bottom centre, mapped into landscape coords:
    // offset from centre along the page's local +y.
    CGFloat dy = b.width / 2.0 -
        YZBarBottomWhitespace(34) - diameter / 2.0;
    CGPoint off = CGPointApplyAffineTransform(
        CGPointMake(0, dy), CGAffineTransformMakeRotation(angle));
    self.bar.center = CGPointMake(b.width / 2.0 + off.x,
                                  b.height / 2.0 + off.y);
    self.bar.transform = CGAffineTransformMakeRotation(angle);
    self.bar.alpha = 1; // direct display, no fade-in
    self.bar.hidden = NO;
    // Pre-stage the bar in its final portrait player form so
    // landing needs no rebuild, morph or info fade -- that
    // refresh was the instant flash on return.
    self.capsuleTargetWidth = b.height * 0.36;
    self.capsule.frame = CGRectMake(
        (b.height - self.capsuleTargetWidth) / 2.0, 0,
        self.capsuleTargetWidth, diameter);
    [self layoutGlassDisc:self.capsule radius:diameter / 2];
    self.capsulePlay.frame = self.capsule.bounds;
    [self layoutCapsuleInfo];
    self.capsuleInfo.alpha = 0;
    self.capsuleRing.opacity = 0;
    self.leftButton.frame = CGRectMake(
        b.height * 0.07, 0, diameter, diameter);
    self.rightButton.frame = CGRectMake(
        b.height * 0.93 - diameter, 0, diameter, diameter);
    for (UIButton *button in @[self.leftButton, self.rightButton]) {
        UIView *disc = [button viewWithTag:7001];
        disc.frame = button.bounds;
        [button viewWithTag:7002].frame = button.bounds;
        [self layoutGlassDisc:disc radius:diameter / 2];
        [button viewWithTag:7002].layer.cornerRadius =
            diameter / 2;
        [button viewWithTag:7002].alpha = 0;
    }
    // The window capsule's icon was cleared while the bar was
    // in wide tab-page form, and tick skips refreshBar for
    // the whole return -- without this the staged capsule is
    // blank until landing (the in-page copy underneath cannot
    // show through the glass disc). Sync both icons now, in
    // the same runloop, before the bar is shown.
    [self syncCapsulePlayIcons];
    {
        UIView *container = vc.view.superview;
        while (container && container.superview != window)
            container = container.superview;
        if (container) {
            [window insertSubview:self.bar
                     belowSubview:container];
        } else {
            self.bar.hidden = YES;
        }
    }
    __weak typeof(self) weakSelf = self;
    // Duration follows the native pages' own rotation
    // (~0.3s frame-measured from the user's recording:
    // library page starts turning ~0.6s, settled ~0.9s),
    // same as the manual path now; the system
    // rotation that follows is the same native ~0.3s.
    [UIView animateWithDuration:0.30 delay:0
        options:UIViewAnimationOptionCurveEaseInOut
        animations:^{
            vc.view.transform =
                CGAffineTransformMakeRotation(angle);
            vc.view.alpha = 0;
            // page/bar already alpha 1: no fade-in.
        } completion:^(BOOL finished) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.nativeReturnGeneration != generation)
                return;
            // Close native hidden, same as manual exit: no
            // visible sheet slide-down over our page.
            vc.view.hidden = YES;
            vc.view.alpha = 0;
            YZCloseNativePlayer();
            [vc dismissViewControllerAnimated:NO completion:nil];
            vc.view.transform = CGAffineTransformIdentity;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.8 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                if (!vc.view.window) {
                    vc.view.alpha = 1;
                    vc.view.hidden = NO;
                }
            });
            [s requestPortraitGeometryWithGeneration:generation
                                               attempt:0];
        }];
}

- (void)requestPortraitGeometryWithGeneration:(NSInteger)generation
                                      attempt:(NSInteger)attempt {
    __weak typeof(self) weakSelf = self;
    UIWindow *window = [self hostWindow];
    UIWindowScene *scene = window.windowScene;
    Class prefsClass = NSClassFromString(
        @"UIWindowSceneGeometryPreferencesIOS");
    if (!scene || !prefsClass) {
        [self abortNativeReturnWithGeneration:generation
                                       reason:@"no scene/prefs"];
        return;
    }
    id prefs = [[prefsClass alloc]
        initWithInterfaceOrientations:
            UIInterfaceOrientationMaskPortrait];
    YZEnsureSupportedOverrideInstalled();
    self.nativePortraitHold = YES;
    YZSetSupportedOverride(UIInterfaceOrientationMaskPortrait);
    [self refreshSupportedOrientations];
    self.bypassNextGeometry = YES;
    YZLog(@"native return: requesting portrait attempt=%ld",
          (long)attempt);
    [scene requestGeometryUpdateWithPreferences:prefs
        errorHandler:^(NSError *error) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.nativeReturnGeneration != generation)
                return;
            s.bypassNextGeometry = NO;
            YZLog(@"native return: portrait request error %@",
                  error);
            if (attempt < 2) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                    (int64_t)(0.5 * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), ^{
                    if (s.nativeReturnGeneration == generation &&
                        s.nativeReturnActive &&
                        [s isLandscapeWindow:[s hostWindow]]) {
                        [s requestPortraitGeometryWithGeneration:
                            generation attempt:attempt + 1];
                    }
                });
            } else {
                [s abortNativeReturnWithGeneration:generation
                    reason:@"portrait request failed"];
            }
        }];
}

/// Give up the unified return and hand control back: overlay
/// removed, bar restored, state cleared. The next shake goes
/// through the host rotation + portrait-edge restore as
/// before, so the user is never stuck sideways.
- (void)abortNativeReturnWithGeneration:(NSInteger)generation
                                 reason:(NSString *)reason {
    if (self.nativeReturnGeneration != generation) return;
    self.nativeReturnGeneration++;
    self.nativeReturnActive = NO;
    self.nativeReturnRotationStarted = NO;
    self.nativeReturnDeadline = 0;
    self.bypassNextGeometry = NO;
    self.nativePortraitHold = NO;
    YZSetSupportedOverride(0);
    [self refreshSupportedOrientations];
    YZLog(@"native return: abort (%@)", reason);
    [self hideRestoreOverlay];
    [self resetPlayerViewForReuse];
    self.bar.transform = CGAffineTransformIdentity;
    self.bar.alpha = 1;
    self.landscapePageIsPlayer = YES;
    [self tick];
}

- (void)refreshSupportedOrientations {
    UIWindow *window = [self hostWindow];
    UIViewController *vc = window.rootViewController;
    while (vc) {
        [vc setNeedsUpdateOfSupportedInterfaceOrientations];
        vc = vc.presentedViewController;
    }
    if (self.tabs && self.tabs != window.rootViewController) {
        [self.tabs setNeedsUpdateOfSupportedInterfaceOrientations];
    }
}

- (void)willTransitionToSize:(CGSize)size
                 coordinator:(id)coordinator {
    UIWindow *window = [self hostWindow];
    if (!window || size.width < 1 || size.height < 1) return;
    BOOL toLandscape = size.width > size.height;
    if (toLandscape == [self isLandscapeWindow:window]) return;
    if (toLandscape) {
        if (![self isPlayerOpen]) return;
        UIImage *img = [self renderedImageOfView:window];
        if (!img) return;
        self.portraitPlayerImage = img;
        [self showDrawerCoverInWindow:window stillImage:img
                          drawerImage:nil targetSize:size
                          coordinator:coordinator];
        self.landscapeRevealPending = YES;
        YZLog(@"transition: pre-cover portrait->landscape");
    } else if (self.nativeReturnActive &&
               !self.nativeReturnRotationStarted) {
        // Unified native return: the custom page is already
        // up, rotated upright in landscape coordinates.
        // Counter-animate its transform to identity alongside
        // the system rotation so it stays visually still
        // while the interface turns under it -- the same
        // still-page crossfade landing as the manual path.
        self.nativeReturnRotationStarted = YES;
        UIView *page = self.playerVC.view;
        UIView *bar = self.bar;
        CGFloat diameter = size.width * 0.15;
        YZLog(@"native return: counter-rotating overlay");
        if (coordinator) {
            [coordinator animateAlongsideTransition:
                ^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
                page.bounds = CGRectMake(0, 0,
                    size.width, size.height);
                page.center = CGPointMake(size.width / 2.0,
                                          size.height / 2.0);
                page.transform = CGAffineTransformIdentity;
                bar.bounds = CGRectMake(0, 0,
                    size.width, diameter);
                bar.center = CGPointMake(size.width / 2.0,
                    size.height -
                    YZBarBottomWhitespace(34) - diameter / 2.0);
                bar.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            page.transform = CGAffineTransformIdentity;
            bar.transform = CGAffineTransformIdentity;
        }
    } else {
        // Return trip: NO cover at all (user scheme v1.5.42).
        // The host already lands directly on the correct
        // portrait page; the extra portrait image pushing up
        // over it and then vanishing was the whole problem.
        // Just clear any cover left from a quick shake-back
        // and let tick restore the same page underneath.
        [self removeTransitionCoverNow];
        YZLog(@"transition: landscape->portrait direct, no cover");
    }
}

/// To landscape: native page rendered underneath, portrait
/// page slides down off it like dismissing the drawer.
/// Slide direction is the portrait page's visual down,
/// i.e. its local +y mapped through the counter-rotation.
- (void)startLandscapeRevealInWindow:(UIWindow *)window {
    if (!self.landscapeRevealPending || !self.transitionCover)
        return;
    self.landscapeRevealPending = NO;
    UIView *cover = self.transitionCover;
    (void)window;
    // Slide the COVER itself (opaque, clipsToBounds): sliding
    // the image inside it would reveal only black. Direction
    // is the portrait page's visual down: local +y mapped
    // through the cover's final counter-rotation, which is
    // physical down in either landscape direction.
    CGPoint down = CGPointApplyAffineTransform(
        CGPointMake(0, cover.bounds.size.height + 40),
        cover.transform);
    CGPoint end = CGPointMake(cover.center.x + down.x,
                              cover.center.y + down.y);
    self.transitionDrawerAnimating = YES;
    self.transitionCoverRemoveAt =
        [NSDate timeIntervalSinceReferenceDate] + 4.0;
    YZLog(@"transition: landscape reveal slide-down");
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.5 delay:0.15
        options:UIViewAnimationOptionCurveEaseInOut
        animations:^{ cover.center = end; }
        completion:^(BOOL finished) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf.transitionCover == cover) {
                [strongSelf removeTransitionCoverNow];
            } else {
                [cover removeFromSuperview];
            }
        }];
}

- (void)startReturnDrawerInWindow:(UIWindow *)window {
    if (!self.returnDrawerPending || !self.transitionCover)
        return;
    self.returnDrawerPending = NO;
    (void)window;
    // No second drawer layer (v1.5.42): the cover itself is
    // the portrait page, already rotating upright with the
    // interface over the landscape page. The old dimmed
    // backdrop + identical drawer pushed over it was the
    // double-layer the user kept seeing. Just mark landed;
    // displayTick removes the cover once the formal page
    // has settled underneath (identical page, no flash).
    self.transitionDrawerAnimating = NO;
    self.returnDrawerLanded = YES;
    self.transitionCoverRemoveAt =
        [NSDate timeIntervalSinceReferenceDate] + 4.0;
    YZLog(@"transition: return cover landed");
}

- (void)scheduleTransitionCoverRemovalAfter:(NSTimeInterval)delay {
    // Safety net only; the drawer animations remove the
    // cover themselves. Never cut a pending drawer short.
    if (!self.transitionCover || self.returnDrawerPending ||
        self.landscapeRevealPending ||
        self.transitionDrawerAnimating ||
        self.transitionCoverRemovalScheduled) return;
    self.transitionCoverRemovalScheduled = YES;
    self.transitionCoverRemoveAt =
        [NSDate timeIntervalSinceReferenceDate] + delay;
}

- (void)updateTransitionCover {
    if (!self.transitionCover ||
        self.transitionCoverRemoveAt == 0 ||
        [NSDate timeIntervalSinceReferenceDate] <
            self.transitionCoverRemoveAt) return;
    YZLog(@"transition: cover safety removal");
    [self removeTransitionCoverNow];
}
/// Manual landscape rotates the native page view, but the
/// interface stays portrait, so a system menu presented from
/// the native more button renders portrait over the landscape
/// page (user screenshot, v1.7.3). Rotate the menu platter
/// itself by the same angle and clamp it inside the window.
- (void)rotateMenuPlattersInWindow:(UIWindow *)window
                         excluding:(UIView *)excluded {
    NSMutableArray<UIView *> *stack =
        [NSMutableArray arrayWithArray:window.subviews];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view == excluded) continue;
        NSString *cls = NSStringFromClass([view class]);
        BOOL isPlatter =
            [cls containsString:@"ContextMenuPlatter"] ||
            [cls containsString:@"_UIMenuView"] ||
            [cls containsString:@"MenuPlatter"];
        if (isPlatter && view.bounds.size.width > 80 &&
            view.bounds.size.height > 80) {
            CGFloat want = sin(self.manualAngle);
            if (fabs(view.transform.b - want) > 0.01) {
                CGSize win = window.bounds.size;
                CGSize size = view.bounds.size;
                CGPoint center = view.center;
                // Rotated footprint swaps width/height.
                center.x = MAX(size.height / 2.0,
                    MIN(win.width - size.height / 2.0, center.x));
                center.y = MAX(size.width / 2.0,
                    MIN(win.height - size.width / 2.0, center.y));
                view.center = center;
                view.transform =
                    CGAffineTransformMakeRotation(self.manualAngle);
                YZLog(@"manual landscape: rotated menu %@ "
                      @"frame=%@", cls,
                      NSStringFromCGRect(view.frame));
            }
            continue;
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

- (void)tick {
    UIWindow *window = [self hostWindow];
    if (!window) return;
    if (!self.tabs) {
        self.tabs = [self findTabsIn:window.rootViewController];
        if (!self.tabs) return;
    }
    [self injectSettingsEntryIfNeeded:window];
    [self installSettingsGestureIfNeeded:window];
    // Manual-landscape watchdog + state hygiene (v1.5.49).
    // Every path out of manual landscape -- shake-back, native
    // handle close, entry failure, stuck exit -- must restore
    // the native view, drop snapshot/overlay artifacts and
    // clear state, or the next shake and the whole tab UI
    // inherit the wreckage.
    {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.manualSnapshot && !self.manualAnimating &&
            self.manualSnapshotRemoveAt > 0 &&
            now > self.manualSnapshotRemoveAt) {
            [self.manualSnapshot removeFromSuperview];
            self.manualSnapshot = nil;
            self.manualSnapshotRemoveAt = 0;
            YZLog(@"manual landscape: stale snapshot removed");
        }
        if (!self.manualLandscape && !self.manualExiting &&
            self.manualSnapshot) {
            [self.manualSnapshot removeFromSuperview];
            self.manualSnapshot = nil;
            self.manualSnapshotRemoveAt = 0;
        }
        if ((self.manualEntering || self.manualExiting) &&
            self.manualDeadline > 0 && now > self.manualDeadline) {
            YZLog(@"manual landscape: watchdog deadline hit "
                  @"entering=%d exiting=%d",
                  self.manualEntering, self.manualExiting);
            [self abortManualLandscapeWithReason:@"watchdog"
                                    reopenPlayer:YES];
            return;
        }
        if (self.manualLandscape && !self.manualEntering &&
            !self.manualExiting && !self.manualAnimating) {
            UIViewController *mvc = self.manualNativeVC;
            id svc = YZPlayerService();
            BOOL shown = svc &&
                [YZBridge nativePlayerShown:svc];
            BOOL inChain =
                [self isViewControllerInPresentedChain:mvc];
            if (!mvc || !inChain || mvc.isBeingDismissed ||
                !mvc.view.superview) {
                // Native page closed from inside manual
                // landscape (its handle) or vanished: restore
                // its view for reuse, clear state, land on the
                // underlying tab with the bar back.
                [self abortManualLandscapeWithReason:
                    @"native closed inside" reopenPlayer:NO];
                return;
            }
            if (shown) {
                // Keep停在横屏播放页: host layout passes can
                // reset the presented view frame/transform;
                // re-assert swapped bounds + rotation + alpha
                // while manual landscape is active.
                CGSize b = window.bounds.size;
                if (fabs(mvc.view.bounds.size.width - b.height) > 1 ||
                    fabs(mvc.view.bounds.size.height - b.width) > 1 ||
                    fabs(mvc.view.center.x - b.width / 2.0) > 1 ||
                    fabs(mvc.view.center.y - b.height / 2.0) > 1 ||
                    fabs(mvc.view.transform.b -
                         sin(self.manualAngle)) > 0.01 ||
                    mvc.view.alpha < 0.99 ||
                    !mvc.view.userInteractionEnabled) {
                    mvc.view.bounds =
                        CGRectMake(0, 0, b.height, b.width);
                    mvc.view.center = CGPointMake(b.width / 2.0,
                                                  b.height / 2.0);
                    mvc.view.transform =
                        CGAffineTransformMakeRotation(
                            self.manualAngle);
                    mvc.view.alpha = 1;
                    mvc.view.userInteractionEnabled = YES;
                }
            }
            [self rotateMenuPlattersInWindow:window
                                   excluding:mvc.view];
        }
    }
    if ([self isLandscapeWindow:window]) {
        if (self.manualLandscape || self.manualExiting) {
            // Leaked host rotation under the manual page
            // (native-landscape route): never run landscape
            // navigation over it -- re-pin portrait and ask
            // the scene back, throttled. Manual state and
            // the rotated native page stay untouched.
            NSTimeInterval now2 =
                [NSDate timeIntervalSinceReferenceDate];
            if (now2 - self.lastPortraitReassertAt > 1.0) {
                self.lastPortraitReassertAt = now2;
                self.nativePortraitHold = YES;
                YZEnsureSupportedOverrideInstalled();
                YZSetSupportedOverride(
                    UIInterfaceOrientationMaskPortrait);
                [self refreshSupportedOrientations];
                Class prefsClass = NSClassFromString(
                    @"UIWindowSceneGeometryPreferencesIOS");
                UIWindowScene *scene = window.windowScene;
                if (scene && prefsClass) {
                    id prefs = [[prefsClass alloc]
                        initWithInterfaceOrientations:
                            UIInterfaceOrientationMaskPortrait];
                    self.bypassNextGeometry = YES;
                    YZLog(@"manual landscape: leaked rotation, "
                          @"re-asserting portrait");
                    [scene requestGeometryUpdateWithPreferences:prefs
                        errorHandler:^(NSError *error) {
                            self.bypassNextGeometry = NO;
                            YZLog(@"manual landscape: portrait "
                                  @"re-assert error %@", error);
                        }];
                }
            }
            return;
        }
        if (self.nativeReturnActive) {
            // Unified return in flight: do not hide the bar,
            // suspend the player or follow landscape nav --
            // the crossfade owns the screen until portrait.
            if ([NSDate timeIntervalSinceReferenceDate] >
                    self.nativeReturnDeadline &&
                self.nativeReturnDeadline > 0) {
                [self abortNativeReturnWithGeneration:
                    self.nativeReturnGeneration
                    reason:@"watchdog"];
            }
            return;
        }
        if (!self.wasLandscape) {
            // Landscape entry: seed the landscape page from the
            // portrait page being left (player stays player,
            // home/library/explore stays that tab).
            self.landscapePageIsPlayer = [self isPlayerOpen];
            self.landscapeTabIndex = self.tabs.selectedIndex;
            id svc0 = YZPlayerService();
            self.landscapeNativeWasShown = svc0 &&
                [YZBridge nativePlayerShown:svc0];
            YZLog(@"landscape: entry pageIsPlayer=%d tab=%ld "
                  @"nativeShown=%d", self.landscapePageIsPlayer,
                  (long)self.landscapeTabIndex,
                  self.landscapeNativeWasShown);
        }
        self.wasLandscape = YES;
        // Host landscape (Cover Flow + its own chrome bar) lives
        // in the main window; our full-screen modal player and
        // window-level bar covered it. Suspend both, remember
        // the player was open, leave native chrome as-is.
        if (!self.bar.hidden) self.bar.hidden = YES;
        if ([self isPlayerOpen]) {
            self.landscapeSuspendedPlayer = YES;
            YZLog(@"landscape: suspending custom player + bar");
            // Cover was built pre-rotation in
            // willTransitionToSize; no fallback cover here --
            // a snapshot taken after the bounds swap is the
            // old zoomed scheme.
            if (self.transitionCover)
                self.landscapeRevealPending = YES;
            [self dismissPlayerAnimated:NO completion:nil];
            // Same page in landscape = native player page.
            // v1.5.22 only remembered the page and left the
            // user on the landscape tab; actually open it.
            self.landscapePageIsPlayer = YES;
            self.landscapeNativeOpenUntil =
                [NSDate timeIntervalSinceReferenceDate] + 3.0;
            YZLog(@"landscape: opening native player setter=%d",
                  YZOpenNativePlayer());
        }
        // Follow navigation inside landscape: native player
        // opened from the chrome bar = player page; closing it
        // again = back to the underlying tab page.
        id svc = YZPlayerService();
        // Dual signal: the showNowPlaying flag OR a foreign
        // presented page (the native player cover). Either one
        // means landscape is on the player page right now.
        UIViewController *presented =
            self.tabs.presentedViewController ?:
            window.rootViewController.presentedViewController;
        BOOL foreignPresented = presented &&
            presented != self.playerVC;
        BOOL nativeShown = (svc &&
            [YZBridge nativePlayerShown:svc]) || foreignPresented;
        if (nativeShown) {
            self.landscapeNativeOpenUntil = 0;
            // Any native-shown signal starts the reveal
            // (v1.5.44): waiting only for a presented VC left
            // the cover sitting sideways over landscape when
            // the native page is a SwiftUI overlay.
            [self startLandscapeRevealInWindow:window];
            if (!self.landscapeNativeWasShown) {
                YZLog(@"landscape: native player opened");
            }
            self.landscapePageIsPlayer = YES;
        } else if (self.landscapeNativeOpenUntil > 0 &&
                   [NSDate timeIntervalSinceReferenceDate] <
                       self.landscapeNativeOpenUntil) {
            // Entered landscape from the custom player but the
            // native page has not appeared yet: rotation may
            // have swallowed the first set, re-assert.
            YZOpenNativePlayer();
        } else if (self.landscapeNativeWasShown) {
            // Native player closed inside landscape: page is
            // the underlying tab again, in real time.
            YZLog(@"landscape: native player closed");
            self.landscapePageIsPlayer = NO;
            self.landscapeSuspendedPlayer = NO;
            self.landscapeNativeOpenUntil = 0;
        }
        self.landscapeNativeWasShown = nativeShown;
        // Keep the tab live too: switching tabs in landscape
        // must land portrait on that same tab, not the tab
        // captured at landscape entry.
        if (!self.landscapePageIsPlayer) {
            self.landscapeTabIndex = self.tabs.selectedIndex;
        }
        return;
    }
    // Host modal/sheet (settings etc.) presented: hide our bar
    // so it does not cover the sheet's bottom. Our own player
    // (and sheets it presents) keeps the bar. Generic presented-
    // chain check, not tied to any specific host page.
    BOOL foreignModal = NO;
    if (![self isPlayerOpen]) {
        UIViewController *presented =
            window.rootViewController.presentedViewController;
        while (presented) {
            if (presented != self.playerVC) {
                foreignModal = YES;
                break;
            }
            presented = presented.presentedViewController;
        }
        if (!foreignModal) {
            presented = self.tabs.presentedViewController;
            if (presented && presented != self.playerVC) {
                foreignModal = YES;
            }
        }
    }
    self.bar.hidden = foreignModal && !self.manualExiting &&
        !self.nativeReturnActive &&
        !(self.portraitRestoreUntil > 0 &&
          self.portraitRestoreToPlayer);
    if (!self.manualExiting && self.bar.alpha < 1) self.bar.alpha = 1;
    [self startDisplayLink];
    // Do not scan/mutate host bottom views while a manual
    // landscape page or foreign modal owns the screen; the
    // mini-player accessory only needs hiding on our pages.
    if (!foreignModal && !self.manualLandscape &&
        !self.manualExiting) {
        [self hideNativeChrome];
    }
    if (!self.nativeReturnActive) {
        // During the native return the bar is pre-staged and
        // counter-rotating with the page; layout/refresh here
        // reset its frame and flashed it.
        [self layoutBarInWindow:window];
        [self refreshBar];
    }
    if (self.wasLandscape) {
        self.wasLandscape = NO;
        if (self.nativeReturnActive) {
            // Landed portrait from the unified return: overlay
            // already identity-transformed by the coordinator
            // animation; clear state and let the restore below
            // present the same page formally.
            self.nativeReturnActive = NO;
            self.nativeReturnRotationStarted = NO;
            self.nativeReturnDeadline = 0;
            self.playerVC.view.transform =
                CGAffineTransformIdentity;
            self.playerVC.view.alpha = 1;
            self.bar.transform = CGAffineTransformIdentity;
            self.bar.alpha = 1;
            self.bar.hidden = NO;
            self.manualIgnoreGeometryUntil =
                [NSDate timeIntervalSinceReferenceDate] + 0.25;
            YZLog(@"native return: landed portrait");
        }
        id svc = YZPlayerService();
        BOOL nativeShown = svc &&
            [YZBridge nativePlayerShown:svc];
        // Land on the same page landscape was showing: player
        // page -> custom player; tab page -> that same tab
        // (restore the tab captured at landscape entry, the
        // host may have moved it), native player closed.
        UIViewController *presentedNow =
            self.tabs.presentedViewController ?:
            window.rootViewController.presentedViewController;
        BOOL foreignNow = presentedNow &&
            presentedNow != self.playerVC;
        self.landscapeNativeOpenUntil = 0;
        self.portraitRestoreToPlayer =
            self.landscapePageIsPlayer || nativeShown || foreignNow;
        if (!self.portraitRestoreToPlayer &&
            self.tabs.selectedIndex != self.landscapeTabIndex) {
            self.tabs.selectedIndex = self.landscapeTabIndex;
        }
        if (self.portraitRestoreToPlayer) {
            // Cover the window with the player page NOW, before
            // closing the native cover underneath it.
            [self showRestoreOverlayInWindow:window];
            // Snapshot cover on top of the overlay: the formal
            // presentation below re-parents the player view and
            // flashed a frame; the frozen copy hides that, then
            // fades onto the identical live page (v1.5.25). A
            // cover left from a quick shake-back is kept as-is.
            if (self.transitionCover) {
                // Refresh the frozen cover from the live page
                // just attached above: the cached image may be
                // a track behind (song changed in landscape).
                // Render with the cover hidden so it does not
                // photograph itself; in-window renders are the
                // ones that come out correct (v1.5.29 black).
                self.playerVC.view.frame = window.bounds;
                [self refreshPlayer];
                [window layoutIfNeeded];
                self.transitionCover.hidden = YES;
                UIImage *fresh =
                    [self renderedImageOfView:window];
                self.transitionCover.hidden = NO;
                UIImageView *imgView = (UIImageView *)
                    [self.transitionCover viewWithTag:1];
                if (fresh && imgView) imgView.image = fresh;
                UIImageView *backdropView = (UIImageView *)
                    [self.transitionCover viewWithTag:2];
                if (fresh && backdropView) backdropView.image = fresh;
                if (self.transitionCover.superview == window) [window bringSubviewToFront:self.transitionCover];
            }
        } else if (self.transitionCover) {
            // Quick shake-back onto a tab page: cover already
            // masks the hand-off, just let it fade once settled.
            [self scheduleTransitionCoverRemovalAfter:0.3];
        }
        if (self.portraitRestoreToPlayer) {
            [self startReturnDrawerInWindow:window];
        }
        self.portraitRestoreUntil =
            [NSDate timeIntervalSinceReferenceDate] + 3.0;
        YZLog(@"portrait: nativeShown=%d suspended=%d "
              @"pageIsPlayer=%d tab=%ld, restoring %@",
              nativeShown, self.landscapeSuspendedPlayer,
              self.landscapePageIsPlayer,
              (long)self.landscapeTabIndex,
              self.portraitRestoreToPlayer
                  ? @"custom player" : @"same tab");
        self.landscapeSuspendedPlayer = NO;
    }
    if (self.portraitRestoreUntil > 0) {
        id svc = YZPlayerService();
        BOOL nativeShown = svc &&
            [YZBridge nativePlayerShown:svc];
        UIViewController *presented = self.tabs.presentedViewController;
        BOOL foreignPresented = presented &&
            presented != self.playerVC;
        if (nativeShown) {
            YZLog(@"portrait: closing native player setter=%d",
                  YZCloseNativePlayer());
        }
        if (foreignPresented && ![self isPlayerOpen]) {
            [presented dismissViewControllerAnimated:NO
                                          completion:nil];
        }
        BOOL cleared = !nativeShown && !foreignPresented;
        BOOL timedOut = [NSDate timeIntervalSinceReferenceDate] >
            self.portraitRestoreUntil;
        if (self.portraitRestoreToPlayer &&
            self.playerVC.view.superview == window) {
            self.playerVC.view.frame = window.bounds;
            [self refreshPlayer];
            if (self.bar.superview == window) {
                [window bringSubviewToFront:self.bar];
            }
        }
        if (cleared || timedOut) {
            self.portraitRestoreUntil = 0;
            if (self.portraitRestoreToPlayer &&
                ![self isPlayerOpen] &&
                !self.tabs.presentedViewController) {
                YZLog(@"portrait: opening custom player "
                      @"(cleared=%d timedOut=%d)", cleared, timedOut);
                // Unanimated: overlay already shows this exact
                // page, presentation must not slide or flash.
                [self openPlayerAnimated:NO];
                UIWindow *w = [self hostWindow];
                if (w && self.transitionCover) {
                    if (self.transitionCover.superview == w) [w bringSubviewToFront:self.transitionCover];
                }
                // Cover removal is scheduled from the
                // presentation completion (openPlayerAnimated),
                // after the live page has settled under it;
                // scheduling here faded mid-presentation and
                // flashed (v1.5.26).
            } else if (!self.portraitRestoreToPlayer) {
                [self hideRestoreOverlay];
                // Same tab page as landscape: stay put, just
                // make sure no player (ours or native) covers it.
                if ([self isPlayerOpen]) {
                    [self dismissPlayerAnimated:NO completion:nil];
                }
                [self refreshBar];
            }
        }
    }
    // Orphan restore overlay: a full-screen player view stuck
    // in the window without being presented intercepts every
    // tap on the tab UI. Outside an active restore/manual exit
    // it has no business existing.
    if ([self restoreOverlayPresent] && !self.manualExiting &&
        !self.manualLandscape && !self.nativeReturnActive &&
        self.portraitRestoreUntil == 0) {
        YZLog(@"portrait: orphan restore overlay removed");
        [self hideRestoreOverlay];
        [self resetPlayerViewForReuse];
    }
    if ([self isPlayerOpen]) [self refreshPlayer];
    [self launchSequenceIfNeeded];
}

/// Launch behavior: land on the custom player page and start
/// playback once the host queue/session restore completes.
/// Runs once per process; waits for the tab UI + active app so
/// host initialization is not disturbed. Autoplay goes through
/// PlayerService.togglePlayPause (the host's only play entry;
/// restored sessions re-resolve inside it) after checking the
/// host isPlaying state, so an already-playing track is never
/// paused. Native foreground playback is not subject to
/// web-style autoplay limits; AVAudioSession is host-managed.
- (void)launchSequenceIfNeeded {
    if (self.launchSequenceDone) return;
    if (UIApplication.sharedApplication.applicationState !=
        UIApplicationStateActive) return;
    if (!self.tabs || !self.tabs.view.window) return;
    self.launchSequenceDone = YES;
    // Neighbor precache (Mirror over the restoring queue) waits
    // until startup has settled.
    self.precacheNotBefore =
        [NSDate date].timeIntervalSince1970 + 5.0;
    YZLog(@"launch: main UI ready, opening player; autoplay=%d",
          YZAutoplayEnabled());
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![self isPlayerOpen] &&
            !self.tabs.presentedViewController) {
            [self openPlayer];
        }
    });
    if (YZAutoplayEnabled()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(2.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [self autoplayAttempt];
        });
    } else {
        self.autoplayDone = YES;
        YZLog(@"autoplay: disabled in settings, skipping");
    }
}

/// Autoplay: poll readiness, toggle exactly once. v1.4
/// retried togglePlayPause every 2s while the host was still
/// asynchronously re-resolving the restored session; repeated
/// toggles racing that state machine corrupted a Swift
/// concurrency continuation (SIGBUS). Polling here never
/// toggles -- it only re-checks service/track/fn readiness --
/// and the single toggle fires when all are ready and the
/// host is not playing. Decision authority is the host
/// isPlaying alone: device logs showed the NowPlaying rate
/// surviving from the previous session (ratePlaying=1,
/// hostPlaying=0) and the old either-signal check therefore
/// never toggled at all.
- (void)autoplayAttempt {
    if (self.autoplayDone) return;
    if (!YZAutoplayEnabled()) {
        self.autoplayDone = YES;
        YZLog(@"autoplay: disabled in settings, skipping");
        return;
    }
    YZResolveBridge();
    id svc = YZPlayerService();
    NSInteger trackID = svc ? [YZBridge currentTrackID:svc] : 0;
    BOOL hostPlaying = svc && [YZBridge isPlaying:svc];
    BOOL fnOK = gToggle && YZInTextSegment(gToggle);
    self.autoplayAttempts += 1;
    YZLog(@"autoplay attempt=%ld svc=%p fnOK=%d track=%ld "
          @"hostPlaying=%d ratePlaying=%d",
          (long)self.autoplayAttempts, svc, fnOK, (long)trackID,
          hostPlaying, [self isPlaying]);
    if (hostPlaying) {
        // Host/user already started playback; never toggle.
        self.autoplayDone = YES;
        YZLog(@"autoplay: already playing, no toggle");
        return;
    }
    if (!svc || !fnOK || trackID == 0) {
        if (self.autoplayAttempts >= 12) {
            self.autoplayDone = YES;
            YZLog(@"autoplay: gave up after %ld attempts "
                  @"(svc/fn/track not ready)",
                  (long)self.autoplayAttempts);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(1.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [self autoplayAttempt];
        });
        return;
    }
    self.autoplayDone = YES;
    YZLog(@"autoplay: toggling once");
    YZTogglePlayPause();
    YZLog(@"autoplay: toggle returned");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id s2 = YZPlayerService();
        YZLog(@"autoplay verify hostPlaying=%d ratePlaying=%d",
              s2 && [YZBridge isPlaying:s2], [self isPlaying]);
    });
}

/// Settings entry, original-fork route: a top-left button on
/// the host settings page opens our settings page. The sheet
/// root is a UIHostingController wrapping a NavigationStack
/// (the nav controller is a CHILD inside it, never on the
/// presented chain), and SwiftUI rebuilds navigation items
/// from toolbar state, wiping any leftBarButtonItem we set.
/// So the entry is a UIButton added as a direct subview of
/// the visible navigation bar titled 设置 -- SwiftUI's nav
/// item rebuilds do not touch bar subviews. Root page only:
/// a backItem means a pushed subpage (or our own page), and
/// the entry is removed so it never covers the back button.
/// Backup entry: two-finger long press anywhere in the host
/// window opens plugin settings, in case another plugin
/// grabs/covers the settings-page entry. Installed once on
/// the window (tick re-checks; window swap re-installs).
- (void)installSettingsGestureIfNeeded:(UIWindow *)window {
    if (self.settingsGesture &&
        self.settingsGesture.view == window) return;
    [self.settingsGesture.view
        removeGestureRecognizer:self.settingsGesture];
    UILongPressGestureRecognizer *g =
        [[UILongPressGestureRecognizer alloc]
            initWithTarget:self
                    action:@selector(handleSettingsGesture:)];
    g.name = @"YingziPlayer.settingsGesture";
    g.numberOfTouchesRequired = 2;
    g.minimumPressDuration = 0.6;
    g.allowableMovement = 30;
    g.cancelsTouchesInView = NO;
    g.delegate = self;
    [window addGestureRecognizer:g];
    self.settingsGesture = g;
    YZLog(@"settings: two-finger long-press backup installed");
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:
        (UIGestureRecognizer *)other {
    return gesture == self.settingsGesture;
}

- (void)handleSettingsGesture:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    YZLog(@"settings: two-finger long press");
    [self openPluginSettings:g];
}

- (void)injectSettingsEntryIfNeeded:(UIWindow *)window {
    UIViewController *presented = nil;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) {
        vc = vc.presentedViewController;
        if (vc != self.playerVC) presented = vc;
    }
    if (!presented && self.tabs.presentedViewController &&
        self.tabs.presentedViewController != self.playerVC) {
        presented = self.tabs.presentedViewController;
    }
    NSInteger budget = 3000;
    UINavigationBar *bar = presented
        ? [self settingsNavBarInView:presented.view budget:&budget]
        : nil;
    if (!bar || bar.backItem) {
        if (self.settingsEntryButton) {
            [self.settingsEntryButton removeFromSuperview];
            self.settingsEntryButton = nil;
        }
        return;
    }
    UIButton *entry = self.settingsEntryButton;
    if (!entry || entry.superview != bar) {
        [entry removeFromSuperview];
        entry = [UIButton buttonWithType:UIButtonTypeCustom];
        [entry setTitle:@"插件" forState:UIControlStateNormal];
        UIColor *red = [UIColor colorWithRed:0.925
                                       green:0.286
                                        blue:0.286
                                       alpha:1.0];
        [entry setTitleColor:red forState:UIControlStateNormal];
        [entry setTitleColor:[red colorWithAlphaComponent:0.55]
                    forState:UIControlStateHighlighted];
        entry.titleLabel.font =
            [UIFont systemFontOfSize:17
                              weight:UIFontWeightSemibold];
        // Capsule glass, same recipe family as the bottom bar
        // discs but tinted to the host toolbar capsule: near
        // white in light mode, lifted gray in dark.
        UIVisualEffectView *glass = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:
                UIBlurEffectStyleSystemMaterial]];
        glass.tag = 7010;
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask =
            UIViewAutoresizingFlexibleWidth |
            UIViewAutoresizingFlexibleHeight;
        glass.layer.masksToBounds = YES;
        glass.contentView.layer.masksToBounds = YES;
        glass.contentView.backgroundColor =
            [UIColor colorWithDynamicProvider:
                ^UIColor *(UITraitCollection *traits) {
                    return traits.userInterfaceStyle ==
                            UIUserInterfaceStyleDark
                        ? [UIColor colorWithWhite:1.0 alpha:0.16]
                        : [UIColor colorWithWhite:1.0 alpha:0.72];
                }];
        [entry insertSubview:glass atIndex:0];
        entry.layer.shadowColor = [UIColor blackColor].CGColor;
        entry.layer.shadowOpacity = 0.10;
        entry.layer.shadowRadius = 6;
        entry.layer.shadowOffset = CGSizeMake(0, 1);
        [entry addTarget:self
                  action:@selector(openPluginSettings:)
        forControlEvents:UIControlEventTouchUpInside];
        entry.autoresizingMask =
            UIViewAutoresizingFlexibleRightMargin |
            UIViewAutoresizingFlexibleBottomMargin;
        [bar addSubview:entry];
        self.settingsEntryButton = entry;
        YZLog(@"settings: entry injected as nav bar subview");
    }
    // Mirror the host 完成 capsule: same size and vertical
    // center, same inset from the left edge as it keeps from
    // the right. Re-measured every tick (idempotent) so a
    // late-appearing toolbar button or rotation re-aligns.
    CGRect done = [self doneCapsuleFrameInBar:bar];
    CGRect f;
    if (!CGRectIsEmpty(done)) {
        f = CGRectMake(bar.bounds.size.width - CGRectGetMaxX(done),
                       done.origin.y,
                       done.size.width, done.size.height);
    } else {
        f = CGRectMake(16, 0, 64, 48);
        f.origin.y = MAX(0, (44.0 - f.size.height) / 2.0);
    }
    if (!CGRectEqualToRect(entry.frame, f)) entry.frame = f;
    CGFloat radius = f.size.height / 2.0;
    UIVisualEffectView *glass = [entry viewWithTag:7010];
    glass.frame = entry.bounds;
    glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.contentView.layer.cornerRadius = radius;
    glass.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    entry.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:entry.bounds
            cornerRadius:radius].CGPath;
    [entry bringSubviewToFront:entry.titleLabel];
    [bar bringSubviewToFront:entry];
}

/// Frame (in bar coordinates) of the host's 完成 capsule at
/// top-right, measured from its label's control ancestor.
/// Empty when not found / implausible; caller falls back.
- (CGRect)doneCapsuleFrameInBar:(UINavigationBar *)bar {
    NSMutableArray<UIView *> *stack =
        [NSMutableArray arrayWithObject:bar];
    NSInteger budget = 400;
    while (stack.count && budget-- > 0) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (v == self.settingsEntryButton) continue;
        if ([v isKindOfClass:[UILabel class]] &&
            [((UILabel *)v).text isEqualToString:@"完成"]) {
            UIView *host = v;
            while (host.superview && host.superview != bar &&
                   ![host isKindOfClass:[UIControl class]])
                host = host.superview;
            CGRect f = [host convertRect:host.bounds toView:bar];
            if (f.size.width >= 48 && f.size.width <= 96 &&
                f.size.height >= 36 && f.size.height <= 58 &&
                CGRectGetMidX(f) > bar.bounds.size.width / 2.0)
                return f;
            // Label only: pad to capsule metrics around it.
            CGRect lf = [v convertRect:v.bounds toView:bar];
            if (lf.size.width > 0 &&
                CGRectGetMidX(lf) > bar.bounds.size.width / 2.0) {
                CGFloat h = 48;
                return CGRectMake(CGRectGetMidX(lf) - 32,
                                  CGRectGetMidY(lf) - h / 2.0,
                                  64, h);
            }
            return CGRectZero;
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return CGRectZero;
}

/// Visible nav bar whose title is 设置 (topItem.title, or the
/// large-title label SwiftUI renders inside the bar).
- (UINavigationBar *)settingsNavBarInView:(UIView *)view
                                   budget:(NSInteger *)budget {
    if (!view || *budget <= 0) return nil;
    (*budget)--;
    if ([view isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *bar = (UINavigationBar *)view;
        if (bar.window && !bar.hidden && bar.alpha > 0.01 &&
            [self navBarShowsSettings:bar]) return bar;
    }
    for (UIView *sub in view.subviews) {
        UINavigationBar *found =
            [self settingsNavBarInView:sub budget:budget];
        if (found) return found;
    }
    return nil;
}

- (BOOL)navBarShowsSettings:(UINavigationBar *)bar {
    if ([bar.topItem.title isEqualToString:@"设置"]) return YES;
    NSMutableArray<UIView *> *stack =
        [NSMutableArray arrayWithObject:bar];
    NSInteger budget = 300;
    while (stack.count && budget-- > 0) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if ([v isKindOfClass:[UILabel class]] &&
            [((UILabel *)v).text isEqualToString:@"设置"])
            return YES;
        [stack addObjectsFromArray:v.subviews];
    }
    return NO;
}

/// Nav controller inside the presented sheet (child of the
/// hosting root), for pushing our settings page.
- (UINavigationController *)navControllerIn:(UIViewController *)vc
                                      depth:(NSInteger)depth {
    if (!vc || depth > 6) return nil;
    if ([vc isKindOfClass:[UINavigationController class]])
        return (UINavigationController *)vc;
    for (UIViewController *child in vc.childViewControllers) {
        UINavigationController *found =
            [self navControllerIn:child depth:depth + 1];
        if (found) return found;
    }
    return nil;
}

- (void)openPluginSettings:(id)sender {
    UIWindow *window = [self hostWindow];
    UIViewController *top = nil;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) {
        vc = vc.presentedViewController;
        if (vc != self.playerVC) top = vc;
    }
    if (!top) top = self.tabs.presentedViewController;
    // Duplicate guard (backup gesture can fire while our page
    // is already open): never stack a second settings page.
    UINavigationController *existingNav =
        [self navControllerIn:top depth:0];
    if ([existingNav.topViewController
            isKindOfClass:[YZSettingsViewController class]] ||
        [top isKindOfClass:[YZSettingsViewController class]]) {
        YZLog(@"settings: already open, ignoring");
        return;
    }
    YZSettingsViewController *settings =
        [[YZSettingsViewController alloc] init];
    UINavigationController *nav = [self navControllerIn:top depth:0];
    if (nav) {
        [nav pushViewController:settings animated:YES];
        YZLog(@"settings: pushed onto host stack");
        return;
    }
    // No stack to push onto: present our own sheet so the
    // switch is always reachable.
    settings.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                 target:self
                                 action:@selector(closePluginSettings:)];
    UINavigationController *own = [[UINavigationController alloc]
        initWithRootViewController:settings];
    UIViewController *presenter = top;
    if (!presenter && self.playerVC.view.window)
        presenter = self.playerVC;
    [(presenter ?: window.rootViewController)
        presentViewController:own animated:YES completion:nil];
    YZLog(@"settings: presented modally (no host stack)");
}

- (void)closePluginSettings:(id)sender {
    UIWindow *window = [self hostWindow];
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController)
        vc = vc.presentedViewController;
    [vc dismissViewControllerAnimated:YES completion:nil];
}

- (void)hideNativeChrome {
    UITabBarController *tabs = self.tabs;
    SEL sel = NSSelectorFromString(@"setTabBarHidden:animated:");
    if ([tabs respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(tabs, sel, YES, NO);
    }
    tabs.tabBar.hidden = YES;
    // Mini-player accessory: a wide short view near the bottom of
    // the tab controller's view, not ours, not the tab bar itself.
    CGFloat height = tabs.view.bounds.size.height;
    NSMutableArray<UIView *> *stack =
        [NSMutableArray arrayWithObject:tabs.view];
    NSInteger budget = 3000;
    while (stack.count && budget-- > 0) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (v == self.bar) continue;
        CGRect f = [v convertRect:v.bounds toView:tabs.view];
        if (v != tabs.view && v != tabs.tabBar &&
            f.size.width > 220 && f.size.height >= 36 &&
            f.size.height <= 90 &&
            CGRectGetMaxY(f) > height - 140 &&
            CGRectGetMinY(f) > height - 220) {
            // Only the shallowest such view: don't descend into it.
            if (v.superview == tabs.view ||
                v.superview.superview == tabs.view) {
                v.alpha = 0;
                v.userInteractionEnabled = NO;
                continue;
            }
        }
        for (UIView *sub in v.subviews) [stack addObject:sub];
    }
}

#pragma mark Bottom bar
// Style follows the host custom branch's own PlayerTabBar
// (GlassTabBar.swift f2c7791): 56pt circles, 12pt spacing,
// 12pt horizontal margin, 6pt bottom margin above the safe area,
// ultraThinMaterial, house outline 22pt regular, 26pt face icon,
// capsule shows only play/pause 22pt semibold, selected circle
// gets a primary 0.35 stroke and full opacity (0.75 otherwise).

/// Bar disc: outer plain view carries border + shadow (shadowPath
/// set at layout to the exact circle/capsule), inner visual-effect
/// view is clipped to the same radius. Putting shadow on the
/// effect view itself (masksToBounds=NO) left its square backdrop
/// unclipped — a square gray base showed around circle/capsule in
/// both light and dark mode (v1.5.3 feedback).
- (UIView *)glassViewWithRadius:(CGFloat)radius {
    UIView *outer = [[UIView alloc] init];
    outer.backgroundColor = [UIColor clearColor];
    outer.layer.cornerRadius = radius;
    outer.layer.cornerCurve = kCACornerCurveContinuous;
    outer.layer.masksToBounds = NO;
    outer.layer.borderWidth = 1;
    outer.layer.borderColor =
        [UIColor colorWithWhite:0.55 alpha:0.85].CGColor;
    outer.layer.shadowColor = [UIColor blackColor].CGColor;
    outer.layer.shadowOpacity = 0.18;
    outer.layer.shadowRadius = 8;
    outer.layer.shadowOffset = CGSizeMake(0, 2);
    UIVisualEffectView *glass = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:
            UIBlurEffectStyleSystemMaterial]];
    glass.tag = 7003;
    glass.userInteractionEnabled = NO;
    glass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    glass.contentView.layer.cornerRadius = radius;
    glass.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    glass.contentView.layer.masksToBounds = YES;
    // Light-gray solid disc: milky glass vanished into white
    // pages in light mode; gray reads on white and dark alike.
    glass.contentView.backgroundColor =
        [UIColor colorWithWhite:0.80 alpha:0.94];
    [outer addSubview:glass];
    return outer;
}

- (void)layoutGlassDisc:(UIView *)disc radius:(CGFloat)radius {
    disc.layer.cornerRadius = radius;
    disc.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:disc.bounds
            cornerRadius:radius].CGPath;
    UIVisualEffectView *glass = [disc viewWithTag:7003];
    glass.frame = disc.bounds;
    glass.layer.cornerRadius = radius;
    glass.contentView.layer.cornerRadius = radius;
}

/// Face outline icon, same geometry as the host FaceIcon.
- (UIImage *)faceIcon {
    static UIImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGFloat side = 26;
        UIGraphicsBeginImageContextWithOptions(
            CGSizeMake(side, side), NO, 0);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGFloat line = MAX(1.4, side * 0.06);
        [[UIColor blackColor] setStroke];
        [[UIColor blackColor] setFill];
        CGContextSetLineWidth(ctx, line);
        CGContextStrokeEllipseInRect(ctx,
            CGRectInset(CGRectMake(0, 0, side, side), line / 2, line / 2));
        CGFloat eye = side * 0.09;
        for (int i = 0; i < 2; i++) {
            CGFloat cx = side / 2 + (i == 0 ? -side * 0.17 : side * 0.17);
            CGFloat cy = side / 2 - side * 0.10;
            CGContextFillEllipseInRect(ctx,
                CGRectMake(cx - eye / 2, cy - eye / 2, eye, eye));
        }
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextAddArc(ctx, side / 2, side * 0.52, side * 0.22,
                        25 * M_PI / 180, 155 * M_PI / 180, 0);
        CGContextStrokePath(ctx);
        UIImage *drawn = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        icon = [drawn imageWithRenderingMode:
            UIImageRenderingModeAlwaysTemplate];
    });
    return icon;
}

- (UIButton *)roundButtonWithImage:(UIImage *)image action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[image imageWithRenderingMode:
        UIImageRenderingModeAlwaysTemplate]
        forState:UIControlStateNormal];
    // Explicit dark tint: the glass disc is light in both traits,
    // while labelColor resolves white over the dark player page.
    button.tintColor = [UIColor colorWithWhite:0.12 alpha:0.9];
    UIView *disc = [self glassViewWithRadius:kSideDiameter / 2];
    disc.tag = 7001;
    disc.userInteractionEnabled = NO;
    [button insertSubview:disc atIndex:0];
    UIView *ring = [[UIView alloc] init];
    ring.tag = 7002;
    ring.userInteractionEnabled = NO;
    ring.layer.cornerRadius = kSideDiameter / 2;
    ring.layer.borderWidth = 1;
    ring.layer.borderColor =
        [UIColor colorWithWhite:0.12 alpha:0.9].CGColor;
    ring.alpha = 0;
    [button addSubview:ring];
    [button addTarget:self action:action
        forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildBar {
    UIView *bar = [[UIView alloc] init];
    bar.backgroundColor = [UIColor clearColor];

    UIImageSymbolConfiguration *houseConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:22
            weight:UIImageSymbolWeightRegular];
    self.leftButton = [self roundButtonWithImage:
        [[UIImage systemImageNamed:@"house"]
            imageByApplyingSymbolConfiguration:houseConfig]
        action:@selector(handleLeftTap)];
    [bar addSubview:self.leftButton];

    self.rightButton = [self roundButtonWithImage:[self faceIcon]
        action:@selector(handleRightTap)];
    [bar addSubview:self.rightButton];

    UIView *capsule = [self glassViewWithRadius:kBarHeight / 2];
    [bar addSubview:capsule];
    self.capsule = capsule;
    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    play.tintColor = [UIColor colorWithWhite:0.12 alpha:0.9];
    [play addTarget:self action:@selector(handleCapsuleTap)
        forControlEvents:UIControlEventTouchUpInside];
    [capsule addSubview:play];
    self.capsulePlay = play;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleCapsulePan:)];
    [capsule addGestureRecognizer:pan];

    UIView *info = [[UIView alloc] init];
    info.userInteractionEnabled = NO;
    info.alpha = 0;
    [capsule addSubview:info];
    self.capsuleInfo = info;
    UIImageView *cover = [[UIImageView alloc] init];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.backgroundColor = [UIColor colorWithWhite:0.65 alpha:1];
    [info addSubview:cover];
    self.capsuleCover = cover;
    UIView *titleClip = [[UIView alloc] init];
    titleClip.clipsToBounds = YES;
    titleClip.userInteractionEnabled = NO;
    [info addSubview:titleClip];
    self.capsuleTitleClip = titleClip;
    UILabel *title = [[UILabel alloc] init];
    title.font = [UIFont systemFontOfSize:15
        weight:UIFontWeightSemibold];
    title.textColor = [UIColor colorWithWhite:0.12 alpha:0.95];
    title.lineBreakMode = NSLineBreakByClipping;
    [titleClip addSubview:title];
    self.capsuleTitle = title;
    UILabel *titleCopy = [[UILabel alloc] init];
    titleCopy.font = title.font;
    titleCopy.textColor = title.textColor;
    titleCopy.lineBreakMode = NSLineBreakByClipping;
    titleCopy.hidden = YES;
    [titleClip addSubview:titleCopy];
    self.capsuleTitleCopy = titleCopy;
    UILabel *artist = [[UILabel alloc] init];
    artist.font = [UIFont systemFontOfSize:12
        weight:UIFontWeightRegular];
    artist.textColor = [UIColor colorWithWhite:0.12 alpha:0.55];
    artist.lineBreakMode = NSLineBreakByTruncatingTail;
    [info addSubview:artist];
    self.capsuleArtist = artist;
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.fillColor = [UIColor clearColor].CGColor;
    ring.strokeColor =
        [UIColor colorWithRed:0.10 green:0.78 blue:0.62 alpha:1].CGColor;
    ring.lineWidth = 2.5;
    ring.lineCap = kCALineCapRound;
    ring.strokeEnd = 0;
    ring.opacity = 0;
    [capsule.layer addSublayer:ring];
    self.capsuleRing = ring;

    self.bar = bar;
}

- (void)layoutBarInWindow:(UIWindow *)window {
    if (!self.bar) [self buildBar];
    if (self.bar.superview != window) [window addSubview:self.bar];
    // Only re-order when something actually covers the bar:
    // bringSubviewToFront on every 0.5s tick re-composites the
    // glass discs and reads as a one-frame refresh flash,
    // most visible right after landing back in portrait.
    if (window.subviews.lastObject != self.bar)
        [window bringSubviewToFront:self.bar];

    CGFloat width = window.bounds.size.width;
    CGFloat height = window.bounds.size.height;
    CGFloat safeBottom = window.safeAreaInsets.bottom;
    // QQ simple proportions: circles 15% of width, capsule 36%,
    // side margins 7%, large gaps, bar lifted above safe area.
    CGFloat diameter = width * 0.15;
    // Player: narrow 36% play/pause capsule (QQ proportions).
    // Other pages: widen to 54% for cover + title/artist;
    // gaps to the side circles shrink to ~2.5% like QQ simple.
    CGFloat capsuleWidth = width *
        ([self barInPlayerForm] ? 0.36 : 0.54);
    CGFloat margin = width * 0.07;
    CGFloat barY = height - YZBarBottomWhitespace(safeBottom) - diameter;
    CGRect barFrame = CGRectMake(0, barY, width, diameter);
    if (!CGRectEqualToRect(self.bar.frame, barFrame))
        self.bar.frame = barFrame;
    self.barDiameter = diameter;

    CGRect leftFrame = CGRectMake(margin, 0, diameter, diameter);
    if (!CGRectEqualToRect(self.leftButton.frame, leftFrame))
        self.leftButton.frame = leftFrame;
    CGRect rightFrame =
        CGRectMake(width - margin - diameter, 0, diameter, diameter);
    if (!CGRectEqualToRect(self.rightButton.frame, rightFrame))
        self.rightButton.frame = rightFrame;
    for (UIButton *button in @[self.leftButton, self.rightButton]) {
        UIView *disc = [button viewWithTag:7001];
        UIView *ring = [button viewWithTag:7002];
        if (!CGRectEqualToRect(disc.frame, button.bounds) ||
            !CGRectEqualToRect(ring.frame, button.bounds)) {
            disc.frame = button.bounds;
            ring.frame = button.bounds;
            [self layoutGlassDisc:disc radius:diameter / 2];
            ring.layer.cornerRadius = diameter / 2;
        }
        if (button.subviews.firstObject != disc)
            [button sendSubviewToBack:disc];
        if (button.imageView &&
            button.subviews.lastObject != button.imageView)
            [button bringSubviewToFront:button.imageView];
    }
    CGFloat capsuleX = (width - capsuleWidth) / 2;
    CGRect capsuleFrame =
        CGRectMake(capsuleX, 0, capsuleWidth, diameter);
    BOOL widthChanged =
        fabs(self.capsuleTargetWidth - capsuleWidth) > 1;
    BOOL firstLayout = self.capsuleTargetWidth == 0;
    self.capsuleTargetWidth = capsuleWidth;
    void (^applyCapsule)(void) = ^{
        self.capsule.frame = capsuleFrame;
        [self layoutGlassDisc:self.capsule radius:diameter / 2];
        self.capsulePlay.frame = self.capsule.bounds;
        [self layoutCapsuleInfo];
    };
    if (widthChanged && !firstLayout) {
        // Info/ring are laid out at final bounds; fade them out
        // during the width morph so text/ring don't overflow the
        // still-expanding capsule, fade back on completion.
        self.capsuleAnimating = YES;
        self.capsuleInfo.alpha = 0;
        self.capsuleRing.opacity = 0;
        [UIView animateWithDuration:0.28 delay:0
            options:UIViewAnimationOptionCurveEaseInOut |
                UIViewAnimationOptionBeginFromCurrentState
            animations:applyCapsule completion:^(BOOL done) {
                self.capsuleAnimating = NO;
                [self refreshBar];
            }];
    } else if (!CGRectEqualToRect(self.capsule.frame, capsuleFrame)) {
        applyCapsule();
    }
    if (self.capsule.subviews.lastObject != self.capsulePlay)
        [self.capsule bringSubviewToFront:self.capsulePlay];
}


/// Cover disc + title/artist inside the wide capsule; frames
/// follow the capsule bounds so the width animation carries them.
- (void)layoutCapsuleInfo {
    CGRect b = self.capsule.bounds;
    self.capsuleInfo.frame = b;
    CGFloat coverSide = b.size.height - 12;
    self.capsuleCover.frame =
        CGRectMake(6, 6, coverSide, coverSide);
    self.capsuleCover.layer.cornerRadius = coverSide / 2;
    CGFloat textX = 6 + coverSide + 10;
    CGFloat textWidth = MAX(0, b.size.width - textX - 14);
    CGFloat midY = b.size.height / 2;
    self.capsuleTitleClip.frame =
        CGRectMake(textX, midY - 21, textWidth, 20);
    [self updateCapsuleMarquee];
    self.capsuleArtist.frame =
        CGRectMake(textX, midY + 1, textWidth, 16);
    // Ring path: capsule perimeter starting top-centre,
    // clockwise, so progress sweeps like QQ simple's border.
    CGFloat inset = 1.25;
    CGRect r = CGRectInset(b, inset, inset);
    CGFloat radius = r.size.height / 2;
    CGFloat cx = CGRectGetMidX(r);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(cx, CGRectGetMinY(r))];
    [path addLineToPoint:
        CGPointMake(CGRectGetMaxX(r) - radius, CGRectGetMinY(r))];
    [path addArcWithCenter:CGPointMake(
            CGRectGetMaxX(r) - radius, CGRectGetMidY(r))
        radius:radius startAngle:-M_PI_2 endAngle:M_PI_2
        clockwise:YES];
    [path addLineToPoint:
        CGPointMake(CGRectGetMinX(r) + radius, CGRectGetMaxY(r))];
    [path addArcWithCenter:CGPointMake(
            CGRectGetMinX(r) + radius, CGRectGetMidY(r))
        radius:radius startAngle:M_PI_2 endAngle:M_PI_2 * 3
        clockwise:YES];
    [path closePath];
    self.capsuleRing.path = path.CGPath;
    self.capsuleRing.frame = b;
}

/// Long capsule title: horizontal marquee instead of tail
/// truncation. Two copies of the label inside a clip view
/// translate left by (text width + gap) and loop seamlessly;
/// short titles sit still. Keyed by title+clip width so the
/// 0.5s refresh / layout passes never restart a running loop.
- (void)updateCapsuleMarquee {
    if (!self.capsuleTitleClip) return;
    CGFloat clipW = self.capsuleTitleClip.bounds.size.width;
    NSString *title = self.capsuleTitle.text ?: @"";
    if (clipW < 40) return;
    NSString *key = [NSString stringWithFormat:@"%@|%.0f",
                     title, clipW];
    if ([key isEqualToString:self.capsuleMarqueeKey]) return;
    self.capsuleMarqueeKey = key;
    [self.capsuleTitle.layer removeAnimationForKey:@"marquee"];
    [self.capsuleTitleCopy.layer removeAnimationForKey:@"marquee"];
    self.capsuleTitle.transform = CGAffineTransformIdentity;
    self.capsuleTitleCopy.transform = CGAffineTransformIdentity;
    CGFloat textW = ceil([title sizeWithAttributes:
        @{NSFontAttributeName: self.capsuleTitle.font}].width);
    CGFloat h = self.capsuleTitleClip.bounds.size.height;
    if (textW <= clipW) {
        self.capsuleTitle.frame = CGRectMake(0, 0, clipW, h);
        self.capsuleTitleCopy.hidden = YES;
        return;
    }
    CGFloat gap = 40;
    self.capsuleTitle.frame = CGRectMake(0, 0, textW, h);
    self.capsuleTitleCopy.text = title;
    self.capsuleTitleCopy.hidden = NO;
    self.capsuleTitleCopy.frame =
        CGRectMake(textW + gap, 0, textW, h);
    CGFloat dist = textW + gap;
    CABasicAnimation *anim =
        [CABasicAnimation animationWithKeyPath:
            @"transform.translation.x"];
    anim.fromValue = @0;
    anim.toValue = @(-dist);
    anim.duration = dist / 32.0; // ~32pt/s, readable pace
    anim.repeatCount = HUGE_VALF;
    anim.beginTime = CACurrentMediaTime() + 1.2;
    anim.fillMode = kCAFillModeBackwards;
    anim.timingFunction = [CAMediaTimingFunction
        functionWithName:kCAMediaTimingFunctionLinear];
    [self.capsuleTitle.layer addAnimation:anim forKey:@"marquee"];
    [self.capsuleTitleCopy.layer addAnimation:[anim copy]
                                       forKey:@"marquee"];
}

/// Progress fraction -> ring stroke. Cheap enough per frame.
- (void)updateCapsuleRing {
    if (!self.capsuleRing || self.capsuleRing.opacity == 0) return;
    double duration = self.songDuration;
    if (duration <= 0) {
        duration = [self.nowPlayingInfo[
            MPMediaItemPropertyPlaybackDuration] doubleValue];
    }
    double fraction = duration > 0
        ? MAX(0, MIN(1, [self playbackTime] / duration)) : 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.capsuleRing.strokeEnd = fraction;
    [CATransaction commit];
}

- (NSDictionary *)nowPlayingInfo {
    return [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
}

- (BOOL)isPlaying {
    NSNumber *rate =
        self.nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate];
    return rate.doubleValue > 0;
}

/// Play/pause glyph on BOTH capsules (window bar + in-page
/// solidified copy), kept identical so whichever one is
/// visible in a given frame shows the same icon. Only touch
/// a button image when the symbol actually changes or the
/// image is missing: re-setting the same image every tick
/// forced a redraw of the capsule (the return refresh
/// flash), but a cached symbol with a cleared image (wide
/// tab-page form nils the window icon) must be restored.
- (void)syncCapsulePlayIcons {
    // Host isPlaying is authoritative; the NowPlaying rate
    // can be stale from the previous session at launch and
    // showed a pause glyph over a paused track.
    id svc = YZPlayerService();
    BOOL playing = svc ? [YZBridge isPlaying:svc]
                       : [self isPlaying];
    NSString *symbol =
        playing ? @"pause.fill" : @"play.fill";
    UIButton *buttons[2] = {self.capsulePlay,
                            self.playerCapsulePlay};
    NSString *cached[2] = {self.capsulePlaySymbol,
                           self.playerCapsulePlaySymbol};
    for (int i = 0; i < 2; i++) {
        UIButton *button = buttons[i];
        if (!button) continue;
        if ([symbol isEqualToString:cached[i]] &&
            [button imageForState:UIControlStateNormal])
            continue;
        if (i == 0) self.capsulePlaySymbol = symbol;
        else self.playerCapsulePlaySymbol = symbol;
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration
                configurationWithPointSize:22
                weight:UIImageSymbolWeightSemibold];
        [button setImage:
            [[UIImage systemImageNamed:symbol]
                imageByApplyingSymbolConfiguration:config]
            forState:UIControlStateNormal];
    }
}

- (void)refreshBar {
    BOOL playerOpen = [self barInPlayerForm];
    if (playerOpen) {
        if (self.capsuleMarqueeKey) {
            self.capsuleMarqueeKey = nil;
            [self.capsuleTitle.layer
                removeAnimationForKey:@"marquee"];
            [self.capsuleTitleCopy.layer
                removeAnimationForKey:@"marquee"];
        }
        [self syncCapsulePlayIcons];
    } else {
        // Wide capsule: cover + title/artist, tap still opens
        // the player; no play icon competing with the text.
        if (self.capsulePlaySymbol) {
            self.capsulePlaySymbol = nil;
            [self.capsulePlay setImage:nil
                forState:UIControlStateNormal];
        }
        NSDictionary *info = self.nowPlayingInfo;
        NSString *title = self.songTitle.length
            ? self.songTitle : info[MPMediaItemPropertyTitle];
        NSString *artist = self.songArtist.length
            ? self.songArtist : info[MPMediaItemPropertyArtist];
        if (![self.capsuleTitle.text isEqualToString:title ?: @""]) {
            self.capsuleTitle.text = title ?: @"";
        }
        if (![self.capsuleArtist.text isEqualToString:artist ?: @""]) {
            self.capsuleArtist.text = artist ?: @"";
        }
        [self updateCapsuleMarquee];
        id artwork = info[MPMediaItemPropertyArtwork];
        if (artwork && artwork != self.capsuleArtwork) {
            self.capsuleArtwork = artwork;
            self.capsuleCover.image =
                [(MPMediaItemArtwork *)artwork
                    imageWithSize:CGSizeMake(120, 120)];
        }
    }
    if (self.capsuleAnimating) {
        NSInteger selected = self.tabs.selectedIndex;
        if (self.leftButton.alpha != 1) self.leftButton.alpha = 1;
        if (self.rightButton.alpha != 1) self.rightButton.alpha = 1;
        CGFloat la = (!playerOpen && selected == 0) ? 0.35 : 0;
        CGFloat ra = (!playerOpen && selected == 2) ? 0.35 : 0;
        if ([self.leftButton viewWithTag:7002].alpha != la)
            [self.leftButton viewWithTag:7002].alpha = la;
        if ([self.rightButton viewWithTag:7002].alpha != ra)
            [self.rightButton viewWithTag:7002].alpha = ra;
        return;
    }
    CGFloat infoAlpha = playerOpen ? 0 : 1;
    if (fabs(self.capsuleInfo.alpha - infoAlpha) > 0.01) {
        [UIView animateWithDuration:0.2 animations:^{
            self.capsuleInfo.alpha = infoAlpha;
        }];
    }
    float ringOpacity = playerOpen ? 0 : 1;
    if (self.capsuleRing.opacity != ringOpacity)
        self.capsuleRing.opacity = ringOpacity;
    if (!playerOpen) [self updateCapsuleRing];

    NSInteger selected = self.tabs.selectedIndex;
    BOOL leftSelected = !playerOpen && selected == 0;
    BOOL rightSelected = !playerOpen && selected == 2;
    // Disc opacity never changes with selection (whole-button
    // alpha made the unselected side wash out); selection shows
    // only via the ring stroke below.
    if (self.leftButton.alpha != 1) self.leftButton.alpha = 1;
    if (self.rightButton.alpha != 1) self.rightButton.alpha = 1;
    CGFloat la = leftSelected ? 0.35 : 0;
    CGFloat ra = rightSelected ? 0.35 : 0;
    if ([self.leftButton viewWithTag:7002].alpha != la)
        [self.leftButton viewWithTag:7002].alpha = la;
    if ([self.rightButton viewWithTag:7002].alpha != ra)
        [self.rightButton viewWithTag:7002].alpha = ra;
}

- (void)handleLeftTap  { [self selectTab:0]; }
/// Magnifier: close our player, land on host explore tab
/// (index 1 = search). Bar shows neither side selected there.
- (void)handleSearchTap {
    YZLog(@"search tap: open explore tab");
    self.fullLyrics = NO;
    [self selectTab:1];
}
- (void)handleRightTap { [self selectTab:2]; }

- (void)selectTab:(NSInteger)index {
    if ([self isPlayerOpen]) {
        // Switch the underlying tab FIRST, while the full-screen
        // player still covers it, lay the target out, then let
        // the player slide DOWN off it (animated dismiss): the
        // reverse of the capsule tap sliding the player up,
        // which the user approved, and the target page is what
        // the slide reveals -- never the previous tab (the old
        // dismiss-then-switch order flashed it for a beat).
        self.tabs.selectedIndex = index;
        [self.tabs.selectedViewController.view layoutIfNeeded];
        [self.tabs.view layoutIfNeeded];
        [self dismissPlayerAnimated:YES completion:nil];
        [self refreshBar];
    } else if (self.tabs.selectedIndex == index) {
        UIViewController *vc = self.tabs.selectedViewController;
        NSMutableArray<UIView *> *stack =
            [NSMutableArray arrayWithObject:vc.view];
        while (stack.count) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:[UIScrollView class]]) {
                UIScrollView *scroll = (UIScrollView *)v;
                [scroll setContentOffset:
                    CGPointMake(0, -scroll.adjustedContentInset.top)
                    animated:YES];
                break;
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    } else {
        self.tabs.selectedIndex = index;
    }
}

/// Capsule: away from the player it opens the player; on the
/// player it toggles play/pause (host PlayerTabBar logic).
- (void)handleCapsuleTap {
    if ([self isPlayerOpen]) YZTogglePlayPause();
    else [self openPlayer];
}

/// Live check: is there really no previous track? The cached
/// neighbor pair can lag a track change, and an empty prev row
/// means the host previous() is a no-op (first track in list) --
/// swiping down must rebound, not fake a switch with a skeleton
/// page for the same song (device feedback v1.5.81).
- (BOOL)liveHasNoPreviousTrack {
    id svc = YZPlayerService();
    if (!svc) return NO;
    NSArray<NSDictionary *> *rows = [YZBridge neighborRows:svc];
    return rows.count == 2 && rows[0].count == 0;
}

- (void)handleCapsulePan:(UIPanGestureRecognizer *)pan {
    if (pan.state != UIGestureRecognizerStateEnded) return;
    CGPoint t = [pan translationInView:self.capsule];
    if (fabs(t.x) > 48 && fabs(t.x) > fabs(t.y) * 1.5) {
        if (t.x < 0) YZNextTrack();
        else if (![self liveHasNoPreviousTrack]) YZPreviousTrack();
    } else if (t.y < -40 && ![self isPlayerOpen]) {
        [self openPlayer];
    }
}

#pragma mark Player page

- (BOOL)isLandscapeWindow:(UIWindow *)window {
    if (!window) return NO;
    // Bounds, not device orientation: host shake-to-rotate flips
    // the interface geometry even with orientation lock on.
    return window.bounds.size.width > window.bounds.size.height;
}

- (BOOL)isPlayerOpen {
    return self.playerVC.presentingViewController != nil &&
           !self.playerVC.isBeingDismissed;
}

- (void)ensurePlayerVC {
    if (!self.playerVC) {
        UIViewController *vc = [[UIViewController alloc] init];
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        self.playerVC = vc;
        [self buildPlayerView:vc.view];
    }
}

/// Portrait-return cover: attach the player view straight to
/// the window the moment portrait is detected, so the user
/// lands on the player page directly — no intermediate tab
/// page showing while the native cover is closed underneath,
/// no slide-up afterwards (v1.5.24). Removed right before the
/// formal unanimated presentation of the same view.
- (void)showRestoreOverlayInWindow:(UIWindow *)window {
    [self ensurePlayerVC];
    if ([self isPlayerOpen]) return;
    [self resetPlayerViewForReuse];
    self.fullLyrics = NO;
    self.lastFullIndex = -2;
    [self startDisplayLink];
    self.playerVC.view.frame = window.bounds;
    self.playerVC.view.autoresizingMask =
        UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [window addSubview:self.playerVC.view];
    [self refreshPlayer];
    if (self.bar.superview == window) {
        [window bringSubviewToFront:self.bar];
    }
}

- (void)hideRestoreOverlay {
    if (![self isPlayerOpen] &&
        [self.playerVC.view.superview isKindOfClass:
            [UIWindow class]]) {
        [self.playerVC.view removeFromSuperview];
    }
    if (![self isPlayerOpen]) {
        self.playerVC.view.alpha = 1;
        self.playerVC.view.transform = CGAffineTransformIdentity;
        self.playerVC.view.userInteractionEnabled = YES;
    }
}

- (void)openPlayer {
    [self openPlayerAnimated:YES];
}

- (void)openPlayerAnimated:(BOOL)animated {
    if ([self isLandscapeWindow:[self hostWindow]]) return;
    if ([self isPlayerOpen] || [self foreignPresentedVC]) return;
    [self ensurePlayerVC];
    [self resetPlayerViewForReuse];
    // If the player view is up as the restore overlay, leave
    // it mounted: presentation re-parents the same view, so
    // the page never leaves the screen. Removing it first
    // exposed the home tab for a frame (v1.5.50 return flash).
    if (![self restoreOverlayPresent]) [self hideRestoreOverlay];
    self.fullLyrics = NO;
    self.lastFullIndex = -2;
    [self startDisplayLink];
    // Animated slide-in: copy stays hidden until settled
    // (completion refresh shows it under the window bar).
    // Unanimated (landscape-return landing): the overlay is
    // already showing it; keep it up through presentation.
    if (animated) self.playerBar.hidden = YES;
    else [self updatePlayerBarVisibility];
    __weak typeof(self) weakSelf = self;
    [self.tabs presentViewController:self.playerVC animated:animated
        completion:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [strongSelf refreshPlayer];
            UIWindow *window = [strongSelf hostWindow];
            if (window && strongSelf.bar.superview == window) {
                [window bringSubviewToFront:strongSelf.bar];
            }
            if (window && strongSelf.transitionCover) {
                if (strongSelf.transitionCover.superview == window) [window bringSubviewToFront:strongSelf.transitionCover];
                [strongSelf scheduleTransitionCoverRemovalAfter:0.65];
            }
        }];
    // Presentation inserts its container above the window-level
    // bar synchronously, but the completion above runs a frame
    // later: on the unanimated portrait-return presentation the
    // bar was covered for that frame, then popped back -- the
    // instant three-button refresh flash after shake-back.
    // Re-front it in the same runloop, before any render.
    UIWindow *window = [self hostWindow];
    if (window && self.bar.superview == window &&
        window.subviews.lastObject != self.bar) {
        [window bringSubviewToFront:self.bar];
        if (self.transitionCover &&
            self.transitionCover.superview == window)
            [window bringSubviewToFront:self.transitionCover];
    }
}

- (void)dismissPlayerAnimated:(BOOL)animated
                   completion:(void (^)(void))completion {
    if (![self isPlayerOpen]) {
        // Not presented but possibly stuck as a restore overlay
        // in the window: removing it is the dismiss.
        [self hideRestoreOverlay];
        [self resetPlayerViewForReuse];
        if (completion) completion();
        return;
    }
    if (animated) self.playerBar.hidden = YES;
    [self.playerVC.presentingViewController
        dismissViewControllerAnimated:animated completion:completion];
}

- (void)buildPlayerView:(UIView *)root {
    root.backgroundColor = [UIColor blackColor];
    UIImageView *bg = [[UIImageView alloc] init];
    bg.tag = 8000;
    bg.contentMode = UIViewContentModeScaleAspectFill;
    bg.clipsToBounds = YES;
    [root addSubview:bg];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:
            UIBlurEffectStyleSystemUltraThinMaterialDark]];
    blur.tag = 8001;
    blur.userInteractionEnabled = NO;
    [root addSubview:blur];
    UIView *shade = [[UIView alloc] init];
    shade.tag = 8002;
    shade.backgroundColor =
        [[UIColor blackColor] colorWithAlphaComponent:0.25];
    shade.userInteractionEnabled = NO;
    [root addSubview:shade];
    UIImageView *topExt = [[UIImageView alloc] init];
    topExt.tag = 8003;
    topExt.userInteractionEnabled = NO;
    [root addSubview:topExt];

    UIImageView *cover = [[UIImageView alloc] init];
    cover.tag = 8010;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 12;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.backgroundColor = [UIColor tertiarySystemFillColor];
    [root addSubview:cover];
    [root addSubview:YZSkeletonNote(8011)];

    UIView *lyricArea = [[UIView alloc] init];
    lyricArea.tag = 8020;
    lyricArea.clipsToBounds = YES;
    [root addSubview:lyricArea];
    // Rows live in a container so a line change can slide the
    // whole group up one row (full-lyrics style) instead of
    // swapping text in place.
    UIView *lyricRows = [[UIView alloc] init];
    lyricRows.tag = 8029;
    [lyricArea addSubview:lyricRows];
    for (NSUInteger i = 0; i < 4; i++) {
        // Row 1 is the highlight row: karaoke wipe label. Other
        // rows get a blurred-image overlay (tags 8025+i) applied
        // in refreshPlayer once text/frame are known.
        UILabel *label = i == 1
            ? [[YZKaraokeLabel alloc] init] : [[UILabel alloc] init];
        if (i == 1) { ((YZKaraokeLabel *)label).verticalCenter = YES;
            ((YZKaraokeLabel *)label).lineSpacing = 4; }
        label.tag = 8021 + (NSInteger)i;
        label.textColor = [UIColor whiteColor];
        // Highlight row reads several sizes larger than the
        // frosted rows; during the slide-up the old snapshot
        // crossfades with the new group, so a line growing into
        // the highlight (or shrinking out of it) transitions
        // smoothly instead of jumping size.
        label.font = i == 1
            ? [UIFont systemFontOfSize:28 weight:UIFontWeightBold]
            : [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        label.numberOfLines = 2;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.textAlignment = NSTextAlignmentLeft;
        [lyricRows addSubview:label];
        UIImageView *frost = [[UIImageView alloc] init];
        frost.tag = 8025 + (NSInteger)i;
        frost.hidden = YES;
        frost.userInteractionEnabled = NO;
        [lyricRows addSubview:frost];
    }
    UITapGestureRecognizer *lyricTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLyricTap:)];
    [lyricArea addGestureRecognizer:lyricTap];

    UIScrollView *full = [[UIScrollView alloc] init];
    full.tag = 8030;
    full.hidden = YES;
    full.showsVerticalScrollIndicator = NO;
    full.delegate = (id<UIScrollViewDelegate>)self;
    [root addSubview:full];
    UITapGestureRecognizer *blankTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLyricTap:)];
    [full addGestureRecognizer:blankTap];

    // Lyric scrub overlay (QQ/Kuwo style): while dragging full
    // lyrics, a play button + dashed line at screen center mark
    // the aligned line; tapping the button seeks to that line,
    // tapping anywhere else returns to the cover page.
    UIView *scrub = [[UIView alloc] init];
    scrub.tag = 8090;
    scrub.hidden = YES;
    scrub.userInteractionEnabled = YES;
    CAShapeLayer *dash = [CAShapeLayer layer];
    dash.name = @"yzDash";
    dash.strokeColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.7].CGColor;
    dash.lineWidth = 1;
    dash.lineDashPattern = @[@5, @5];
    [scrub.layer addSublayer:dash];
    UIButton *scrubPlay = [UIButton buttonWithType:UIButtonTypeSystem];
    scrubPlay.tag = 8091;
    UIImageSymbolConfiguration *playCfg =
        [UIImageSymbolConfiguration configurationWithPointSize:17
            weight:UIImageSymbolWeightSemibold];
    [scrubPlay setImage:[[UIImage systemImageNamed:@"play.fill"]
        imageByApplyingSymbolConfiguration:playCfg]
        forState:UIControlStateNormal];
    scrubPlay.tintColor = [UIColor whiteColor];
    scrubPlay.backgroundColor =
        [[UIColor blackColor] colorWithAlphaComponent:0.35];
    scrubPlay.layer.cornerRadius = 20;
    scrubPlay.layer.borderWidth = 1;
    scrubPlay.layer.borderColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.7].CGColor;
    [scrubPlay addTarget:self action:@selector(handleScrubPlayTap)
        forControlEvents:UIControlEventTouchUpInside];
    [scrub addSubview:scrubPlay];
    [root addSubview:scrub];

    UILabel *title = [[UILabel alloc] init];
    title.tag = 8040;
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    title.numberOfLines = 1;
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    [root addSubview:title];
    UILabel *artist = [[UILabel alloc] init];
    artist.tag = 8041;
    artist.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    artist.font = [UIFont systemFontOfSize:14];
    artist.numberOfLines = 1;
    artist.lineBreakMode = NSLineBreakByTruncatingTail;
    [root addSubview:artist];
    [root addSubview:YZSkeletonBar(8042)];
    [root addSubview:YZSkeletonBar(8043)];

    // Thin progress: 24pt hit area, 3pt line.
    UIView *track = [[UIView alloc] init];
    track.tag = 8050;
    [root addSubview:track];
    UIView *line = [[UIView alloc] init];
    line.tag = 8051;
    line.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.25];
    line.layer.cornerRadius = 1.5;
    line.userInteractionEnabled = NO;
    [track addSubview:line];
    UIView *fill = [[UIView alloc] init];
    fill.tag = 8052;
    fill.backgroundColor = [UIColor whiteColor];
    fill.layer.cornerRadius = 1.5;
    [line addSubview:fill];
    // Scrub dot: hidden until press-and-hold (native logic).
    UIView *dot = [[UIView alloc] init];
    dot.tag = 8053;
    dot.backgroundColor = [UIColor whiteColor];
    dot.layer.cornerRadius = 7;
    dot.layer.shadowColor = [UIColor blackColor].CGColor;
    dot.layer.shadowOpacity = 0.35;
    dot.layer.shadowRadius = 3;
    dot.layer.shadowOffset = CGSizeMake(0, 1);
    dot.hidden = YES;
    dot.userInteractionEnabled = NO;
    [track addSubview:dot];
    // Native progress logic (v1.5.27): a tap does NOT seek.
    // Press-and-hold brings up the dot, dragging moves it to
    // any position, releasing seeks. One long-press recognizer
    // covers hold + drag + release; allowableMovement is
    // unbounded so the drag is not cancelled mid-scrub.
    UILongPressGestureRecognizer *scrubGesture =
        [[UILongPressGestureRecognizer alloc]
            initWithTarget:self
                    action:@selector(handleProgressGesture:)];
    scrubGesture.minimumPressDuration = 0.18;
    scrubGesture.allowableMovement = CGFLOAT_MAX;
    [track addGestureRecognizer:scrubGesture];

    // Favorite / comments / queue, right of the title row.
    NSArray<NSString *> *actionIcons =
        @[@"star", @"list.bullet", @"ellipsis"];
    SEL actionSelectors[3] = {@selector(handleFavoriteTap),
        @selector(handleQueueTap), @selector(handleMoreTap)};
    for (NSUInteger i = 0; i < 3; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = 8060 + (NSInteger)i;
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration
                configurationWithPointSize:(i == 0 ? 22 : 20)
                weight:(i == 0 ? UIImageSymbolWeightRegular
                               : UIImageSymbolWeightMedium)];
        [button setImage:[[UIImage systemImageNamed:actionIcons[i]]
            imageByApplyingSymbolConfiguration:cfg]
            forState:UIControlStateNormal];
        button.tintColor = [[UIColor whiteColor]
            colorWithAlphaComponent:(i == 0 ? 1 : 0.65)];
        [button addTarget:self action:actionSelectors[i]
            forControlEvents:UIControlEventTouchUpInside];
        if (i == 2) {
            // Native more (ellipsis) menu, built at presentation
            // so shuffle/repeat/lyrics state is current.
            button.showsMenuAsPrimaryAction = YES;
            __weak __typeof(self) weakSelf = self;
            button.menu = [UIMenu menuWithTitle:@""
                children:@[[UIDeferredMenuElement
                    uncachedElementWithProvider:
                    ^(void (^completion)(NSArray<UIMenuElement *> *)) {
                        completion([weakSelf moreMenuElements]);
                    }]]];
        }
        [root addSubview:button];
    }

    UIView *preview = [[UIView alloc] init];
    preview.tag = 8070;
    preview.hidden = YES;
    preview.backgroundColor = [UIColor blackColor];
    // Preview carries its own blurred background + shade (same
    // stack as the main page) so the incoming page is whole
    // while sliding — previously plain black until the track
    // finished loading (v1.4.4 device feedback).
    UIImageView *previewBg = [[UIImageView alloc] init];
    previewBg.tag = 8074;
    previewBg.contentMode = UIViewContentModeScaleAspectFill;
    previewBg.clipsToBounds = YES;
    previewBg.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [preview addSubview:previewBg];
    UIVisualEffectView *previewBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:
            UIBlurEffectStyleSystemUltraThinMaterialDark]];
    previewBlur.tag = 8075;
    previewBlur.userInteractionEnabled = NO;
    previewBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [preview addSubview:previewBlur];
    UIView *previewShade = [[UIView alloc] init];
    previewShade.tag = 8076;
    previewShade.backgroundColor =
        [[UIColor blackColor] colorWithAlphaComponent:0.25];
    previewShade.userInteractionEnabled = NO;
    previewShade.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [preview addSubview:previewShade];
    UIImageView *previewTopExt = [[UIImageView alloc] init];
    previewTopExt.tag = 8069;
    previewTopExt.userInteractionEnabled = NO;
    [preview addSubview:previewTopExt];
    UIImageView *previewCover = [[UIImageView alloc] init];
    previewCover.tag = 8071;
    previewCover.contentMode = UIViewContentModeScaleAspectFill;
    previewCover.clipsToBounds = YES;
    previewCover.layer.cornerRadius = 12;
    [preview addSubview:previewCover];
    // Preview mirrors the main page pixel for pixel (same cover
    // frame, title row, action icons, progress line) so the
    // swipe reads as one fixed page sliding, with no size jump
    // or centered title flash at commit (v1.4.5 feedback).
    previewCover.layer.cornerCurve = kCACornerCurveContinuous;
    [preview addSubview:YZSkeletonNote(8081)];
    [preview addSubview:YZSkeletonBar(8082)];
    [preview addSubview:YZSkeletonBar(8083)];
    UILabel *previewTitle = [[UILabel alloc] init];
    previewTitle.tag = 8072;
    previewTitle.textColor = [UIColor whiteColor];
    previewTitle.font = [UIFont systemFontOfSize:19
        weight:UIFontWeightSemibold];
    previewTitle.numberOfLines = 1;
    previewTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [preview addSubview:previewTitle];
    UILabel *previewArtist = [[UILabel alloc] init];
    previewArtist.tag = 8073;
    previewArtist.textColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    previewArtist.font = [UIFont systemFontOfSize:14];
    previewArtist.numberOfLines = 1;
    previewArtist.lineBreakMode = NSLineBreakByTruncatingTail;
    [preview addSubview:previewArtist];
    NSArray<NSString *> *previewIcons =
        @[@"star", @"list.bullet", @"ellipsis"];
    for (NSUInteger i = 0; i < 3; i++) {
        UIImageView *icon = [[UIImageView alloc] init];
        icon.tag = 8077 + (NSInteger)i;
        icon.contentMode = UIViewContentModeCenter;
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration
                configurationWithPointSize:(i == 0 ? 22 : 20)
                weight:(i == 0 ? UIImageSymbolWeightRegular
                               : UIImageSymbolWeightMedium)];
        icon.image = [[UIImage systemImageNamed:previewIcons[i]]
            imageByApplyingSymbolConfiguration:cfg];
        icon.tintColor = [[UIColor whiteColor]
            colorWithAlphaComponent:(i == 0 ? 1 : 0.65)];
        [preview addSubview:icon];
    }
    UIView *previewLine = [[UIView alloc] init];
    previewLine.tag = 8080;
    previewLine.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.25];
    previewLine.layer.cornerRadius = 1.5;
    [preview addSubview:previewLine];
    [root addSubview:preview];

    // Top-right magnifier: opens host explore (search) tab.
    // Cover shifted down (safeTop+60) to reserve this corner.
    UIButton *search = [UIButton buttonWithType:UIButtonTypeSystem];
    search.tag = 8095;
    UIImageSymbolConfiguration *searchCfg =
        [UIImageSymbolConfiguration configurationWithPointSize:22
            weight:UIImageSymbolWeightSemibold];
    [search setImage:[[UIImage systemImageNamed:@"magnifyingglass"]
        imageByApplyingSymbolConfiguration:searchCfg]
        forState:UIControlStateNormal];
    search.tintColor = [UIColor whiteColor];
    search.layer.shadowColor = [UIColor blackColor].CGColor;
    search.layer.shadowOpacity = 0.35;
    search.layer.shadowRadius = 4;
    search.layer.shadowOffset = CGSizeMake(0, 1);
    [search addTarget:self action:@selector(handleSearchTap)
        forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:search];

    // Whole-page container (v1.5.17): every main-page view
    // (background stack, cover, lyrics, title, progress,
    // actions) lives in one container so a swipe transforms
    // the entire page as a unit. Transforming each content
    // view separately let the 0.5s refreshPlayer frame writes
    // pin content to its settled layout while only the
    // preview/background moved (device feedback). Preview and
    // the search button stay outside: preview is the incoming
    // page, search keeps its fixed corner during a swipe.
    UIView *page = [[UIView alloc] initWithFrame:root.bounds];
    page.tag = 7999;
    page.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    NSArray<UIView *> *built = [root.subviews copy];
    [root insertSubview:page atIndex:0];
    for (UIView *v in built) {
        if (v.tag == 8070 || v.tag == 8095) continue;
        [page addSubview:v];
    }

    UIPanGestureRecognizer *swipe = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePlayerSwipe:)];
    swipe.cancelsTouchesInView = NO;
    [root addGestureRecognizer:swipe];

    // Solidified in-page three buttons (v1.5.83, user scheme):
    // a second, identical bar fixed at the player page's
    // bottom, exactly overlapping the window-level bar from
    // underneath. On the landscape->portrait landing the
    // window bar is covered/repainted for one frame (the
    // instant refresh flash); this copy is inside the page,
    // so that frame shows the same buttons unchanged and the
    // flash is invisible. Outside the page container so a
    // swipe slide never carries it; topmost in the page so
    // the preview/search never cover it. Same actions as the
    // window bar, so taps still work in any frame the window
    // bar is covered.
    UIView *playerBar = [[UIView alloc] init];
    playerBar.backgroundColor = [UIColor clearColor];
    playerBar.hidden = YES;
    UIImageSymbolConfiguration *houseConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:22
            weight:UIImageSymbolWeightRegular];
    self.playerLeftButton = [self roundButtonWithImage:
        [[UIImage systemImageNamed:@"house"]
            imageByApplyingSymbolConfiguration:houseConfig]
        action:@selector(handleLeftTap)];
    [playerBar addSubview:self.playerLeftButton];
    self.playerRightButton = [self roundButtonWithImage:[self faceIcon]
        action:@selector(handleRightTap)];
    [playerBar addSubview:self.playerRightButton];
    UIView *playerCapsule = [self glassViewWithRadius:kBarHeight / 2];
    [playerBar addSubview:playerCapsule];
    self.playerCapsule = playerCapsule;
    UIButton *playerPlay = [UIButton buttonWithType:UIButtonTypeSystem];
    playerPlay.tintColor = [UIColor colorWithWhite:0.12 alpha:0.9];
    [playerPlay addTarget:self action:@selector(handleCapsuleTap)
        forControlEvents:UIControlEventTouchUpInside];
    [playerCapsule addSubview:playerPlay];
    self.playerCapsulePlay = playerPlay;
    UIPanGestureRecognizer *playerPan =
        [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleCapsulePan:)];
    [playerCapsule addGestureRecognizer:playerPan];
    [root addSubview:playerBar];
    self.playerBar = playerBar;
}

/// Lay the in-page button copy out with the exact same
/// formulas as layoutBarInWindow's portrait player form
/// (circles 15% width, narrow 36% capsule, 7% margins, same
/// bottom whitespace), so it sits pixel-for-pixel under the
/// window bar. Idempotent: unchanged frames are not rewritten
/// (rewrites repaint, which is the flash being masked).
- (void)layoutPlayerBar {
    if (!self.playerBar || !self.playerVC) return;
    UIView *root = self.playerVC.view;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    if (width <= 0 || height <= 0) return;
    // In the native-landscape return the page is portrait-
    // sized inside a landscape window and the window bar is
    // staged with a 34pt safe bottom; match that staging, or
    // the copy would sit a few points off during the return.
    UIWindow *window = root.window;
    CGFloat safeBottom = (window &&
        window.bounds.size.width > window.bounds.size.height)
        ? 34 : (window ? window.safeAreaInsets.bottom
                        : root.safeAreaInsets.bottom);
    CGFloat diameter = width * 0.15;
    CGFloat margin = width * 0.07;
    CGFloat barY = height - YZBarBottomWhitespace(safeBottom) - diameter;
    CGRect barFrame = CGRectMake(0, barY, width, diameter);
    if (!CGRectEqualToRect(self.playerBar.frame, barFrame))
        self.playerBar.frame = barFrame;
    CGRect leftFrame = CGRectMake(margin, 0, diameter, diameter);
    if (!CGRectEqualToRect(self.playerLeftButton.frame, leftFrame))
        self.playerLeftButton.frame = leftFrame;
    CGRect rightFrame =
        CGRectMake(width - margin - diameter, 0, diameter, diameter);
    if (!CGRectEqualToRect(self.playerRightButton.frame, rightFrame))
        self.playerRightButton.frame = rightFrame;
    for (UIButton *button in
         @[self.playerLeftButton, self.playerRightButton]) {
        UIView *disc = [button viewWithTag:7001];
        UIView *ring = [button viewWithTag:7002];
        if (!CGRectEqualToRect(disc.frame, button.bounds) ||
            !CGRectEqualToRect(ring.frame, button.bounds)) {
            disc.frame = button.bounds;
            ring.frame = button.bounds;
            [self layoutGlassDisc:disc radius:diameter / 2];
            ring.layer.cornerRadius = diameter / 2;
        }
        if (button.subviews.firstObject != disc)
            [button sendSubviewToBack:disc];
        if (button.imageView &&
            button.subviews.lastObject != button.imageView)
            [button bringSubviewToFront:button.imageView];
    }
    CGFloat capsuleWidth = width * 0.36;
    CGRect capsuleFrame = CGRectMake(
        (width - capsuleWidth) / 2, 0, capsuleWidth, diameter);
    if (!CGRectEqualToRect(self.playerCapsule.frame, capsuleFrame)) {
        self.playerCapsule.frame = capsuleFrame;
        [self layoutGlassDisc:self.playerCapsule radius:diameter / 2];
        self.playerCapsulePlay.frame = self.playerCapsule.bounds;
    }
    if (self.playerCapsule.subviews.lastObject != self.playerCapsulePlay)
        [self.playerCapsule bringSubviewToFront:self.playerCapsulePlay];
    // No bring-to-front here: the copy is built last in the
    // page (only the top-right search button is re-fronted by
    // refreshPlayer, nowhere near the bottom), and reordering
    // every refresh would fight that and repaint.
}

/// Show the in-page copy only while the player page is
/// settled on screen (formally presented, or up as the
/// landscape-return overlay): during the slide-in/out it
/// would ride the page and double the fixed window bar.
- (void)updatePlayerBarVisibility {
    if (!self.playerBar) return;
    BOOL settled = [self restoreOverlayPresent] ||
        self.manualExiting || self.nativeReturnActive ||
        ([self isPlayerOpen] && !self.playerVC.isBeingPresented &&
         !self.playerVC.isBeingDismissed);
    if (settled) {
        [self layoutPlayerBar];
        // The copy may become visible on a route where
        // refreshBar never ran in player form (native-
        // landscape return): make sure its dynamic icon is
        // present and current before it shows through.
        [self syncCapsulePlayIcons];
    }
    if (self.playerBar.hidden == settled)
        self.playerBar.hidden = !settled;
}

- (void)handleLyricTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    if (self.fullLyrics &&
        [tap.view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *full = (UIScrollView *)tap.view;
        if (full.isDragging) return;
        // Any tap outside the scrub play button returns to the
        // cover page (no tap-line-to-seek anymore).
        [self hideLyricScrub];
    }
    self.fullLyrics = !self.fullLyrics;
    if (self.fullLyrics) self.lastFullIndex = -2;
    // 180ms crossfade between cover page and full lyrics,
    // no hard cut (v1.5.16 feedback).
    [UIView transitionWithView:self.playerVC.view duration:0.18
        options:UIViewAnimationOptionTransitionCrossDissolve |
                UIViewAnimationOptionAllowUserInteraction
        animations:^{ [self refreshPlayer]; }
        completion:nil];
}

- (void)hideLyricScrub {
    UIView *scrub = [self.playerVC.view viewWithTag:8090];
    scrub.hidden = YES;
    self.scrubHideAt = 0;
}

- (void)handleScrubPlayTap {
    if (self.scrubIndex < 0 ||
        self.scrubIndex >= (NSInteger)self.hostLyrics.count) return;
    double time = [self.hostLyrics[self.scrubIndex][@"t"] doubleValue];
    YZLog(@"lyrics scrub seek line=%ld time=%.2f",
          (long)self.scrubIndex, time);
    YZSeekTo(time);
    [self resetClockTo:time];
    [self hideLyricScrub];
    self.lastFullIndex = -2;   // recenter on the line
    self.lastLyricScroll = 0;
    [self updateFullLyrics:[self.playerVC.view viewWithTag:8030]];
}

/// Position/show the scrub overlay for the line nearest the
/// screen-center anchor; called while dragging and per frame
/// until the hide deadline (3s after scrolling stops).
- (void)updateLyricScrub:(UIScrollView *)full {
    UIView *root = self.playerVC.view;
    UIView *scrub = [root viewWithTag:8090];
    if (!scrub || !self.fullLyrics || full.hidden ||
        self.hostLyrics.count == 0) {
        scrub.hidden = YES;
        return;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL active = full.isDragging || full.isDecelerating ||
        (self.scrubHideAt > 0 && now < self.scrubHideAt);
    if (!active) {
        scrub.hidden = YES;
        return;
    }
    // Overlay is only a 44pt strip at screen center so it never
    // blocks lyric scrolling/taps elsewhere.
    CGFloat screenCenter = root.bounds.size.height * 0.5;
    scrub.frame = CGRectMake(0, screenCenter - 22,
                             root.bounds.size.width, 44);
    CGFloat centerY = 22;
    CGFloat contentCenter = full.contentOffset.y +
        (screenCenter - full.frame.origin.y);
    NSInteger best = 0;
    CGFloat bestDist = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < self.hostLyrics.count; i++) {
        UIView *label = [full viewWithTag:8100 + (NSInteger)i];
        if (!label) continue;
        CGFloat dist = fabs(CGRectGetMidY(label.frame) - contentCenter);
        if (dist < bestDist) { bestDist = dist; best = (NSInteger)i; }
    }
    self.scrubIndex = best;
    for (CALayer *layer in scrub.layer.sublayers) {
        if ([layer.name isEqualToString:@"yzDash"]) {
            CAShapeLayer *dash = (CAShapeLayer *)layer;
            UIBezierPath *path = [UIBezierPath bezierPath];
            [path moveToPoint:CGPointMake(64, centerY)];
            [path addLineToPoint:
                CGPointMake(scrub.bounds.size.width - 24, centerY)];
            dash.path = path.CGPath;
        }
    }
    [scrub viewWithTag:8091].frame =
        CGRectMake(16, centerY - 20, 40, 40);
    scrub.hidden = NO;
    [root bringSubviewToFront:scrub];
}

/// Follow-finger vertical swipe (short-video feel): the whole
/// page tracks the finger, the neighboring track preview slides
/// in from the opposite edge, release past threshold flings the
/// page out and changes track, otherwise it springs back.
- (void)applySwipeOffset:(CGFloat)dy root:(UIView *)root {
    // One transform on the whole-page container: background,
    // cover, lyrics, title and controls all track the finger
    // together (v1.5.17). The incoming preview slides in from
    // the opposite edge in the same animation block, so page
    // and preview stay glued edge to edge.
    UIView *page = [root viewWithTag:7999];
    page.transform = CGAffineTransformMakeTranslation(0, dy);
    UIView *preview = [root viewWithTag:8070];
    CGFloat height = root.bounds.size.height;
    CGFloat width = root.bounds.size.width;
    preview.frame = CGRectMake(0, dy < 0 ? height + dy : -height + dy,
                               width, height);
}

/// Identity of the current neighbor pair. Feed/FM sources rewrite
/// the upcoming list after every swipe, so precache validity must
/// follow the rows, not the playing track.
- (NSString *)neighborSignature:(NSArray<NSDictionary *> *)rows
                        trackID:(NSInteger)trackID {
    NSMutableString *sig = [NSMutableString stringWithFormat:@"%ld",
                            (long)trackID];
    for (NSDictionary *row in rows) {
        [sig appendFormat:@"|%ld:%@",
            (long)[row[@"id"] integerValue],
            [row[@"pic"] isKindOfClass:[NSString class]]
                ? row[@"pic"] : @""];
    }
    return sig;
}

/// Pre-download neighbor covers so swipe preview never waits on
/// the network. Lyrics load after the switch (host pipeline),
/// they never block the gesture.
///
/// Trigger point (user-corrected): NOT at gesture start. Each
/// track that starts playing/loading makes the host refresh the
/// upcoming list; once that refresh has landed we read the next
/// track from the refreshed list and preload its preview
/// (cover/title/blurred background). Gestures then use the
/// preloaded pair directly. A slow signature re-check remains as
/// a safety net for list rewrites during the same track.
- (void)precacheNeighborCovers {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now < self.precacheNotBefore) return;
    id svc = YZPlayerService();
    if (!svc) return;
    NSInteger trackID = [YZBridge currentTrackID:svc];
    if (trackID == 0) return;   // queue not restored; don't read neighbors
    if (trackID != self.lastSeenTrackID) {
        // New track started: the host refreshes fmUpcoming/queue
        // as it loads. Wait a beat for that refresh to land, then
        // read the next track from the refreshed list.
        self.lastSeenTrackID = trackID;
        self.precacheDueAt = now + 0.8;
        self.precachedNeighborSig = nil;
        YZLog(@"track started %ld, neighbor preload due",
              (long)trackID);
        return;
    }
    BOOL due = self.precacheDueAt > 0 && now >= self.precacheDueAt;
    if (!due && now - self.lastPrecacheCheck < 2.0) return;
    self.lastPrecacheCheck = now;
    if (due) self.precacheDueAt = 0;
    [self precacheNeighborRows:[YZBridge neighborRows:svc]
                       trackID:trackID];
}

- (void)precacheNeighborRows:(NSArray<NSDictionary *> *)rows
                     trackID:(NSInteger)trackID {
    self.cachedNeighbors = rows;
    NSString *sig = [self neighborSignature:rows trackID:trackID];
    if ([sig isEqualToString:self.precachedNeighborSig]) return;
    YZLog(@"neighbor preload next=%@ source=%@",
          rows.count == 2 ? rows[1][@"name"] : nil,
          rows.count == 2 ? rows[1][@"nextSource"] : nil);
    self.precachedNeighborSig = sig;
    if (!self.coverCache) self.coverCache = [NSMutableDictionary dictionary];
    if (!self.bgCache) self.bgCache = [NSMutableDictionary dictionary];
    // Pics of the live neighbors must survive cache eviction.
    NSMutableSet<NSString *> *keep = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        if ([row[@"pic"] isKindOfClass:[NSString class]]) {
            [keep addObject:row[@"pic"]];
        }
    }
    for (NSDictionary *row in rows) {
        NSString *pic = row[@"pic"];
        if (![pic isKindOfClass:[NSString class]] || !pic.length) continue;
        if (self.coverCache[pic]) {
            if (!self.bgCache[pic]) {
                self.bgCache[pic] =
                    YZBlurredBackgroundImage(self.coverCache[pic]);
            }
            continue;
        }
        NSURL *url = [NSURL URLWithString:pic];
        if (!url) continue;
        [[[NSURLSession sharedSession] dataTaskWithURL:url
            completionHandler:^(NSData *data, NSURLResponse *r,
                                NSError *e) {
            if (!data) return;
            UIImage *image = [UIImage imageWithData:data];
            if (!image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.coverCache[pic] = image;
                // Blurred background ready before the swipe starts.
                if (!self.bgCache) {
                    self.bgCache = [NSMutableDictionary dictionary];
                }
                self.bgCache[pic] = YZBlurredBackgroundImage(image);
                while (self.coverCache.count > 12) {
                    NSString *old = nil;
                    for (NSString *key in self.coverCache) {
                        if (![keep containsObject:key]) { old = key; break; }
                    }
                    if (!old) break;
                    [self.coverCache removeObjectForKey:old];
                    [self.bgCache removeObjectForKey:old];
                }
            });
        }] resume];
    }
}

- (void)prepareSwipePreview:(NSInteger)direction root:(UIView *)root {
    // direction: -1 = next (swipe up), +1 = previous (swipe down)
    UIView *preview = [root viewWithTag:8070];
    NSDictionary *row = self.swipeNeighbors.count == 2
        ? self.swipeNeighbors[direction < 0 ? 1 : 0] : nil;
    // Regenerate whenever the target row changes, not only when
    // the direction flips: the host may have rewritten the
    // upcoming list since the preview was last built.
    NSString *key = [NSString stringWithFormat:@"%ld|%ld|%@",
        (long)direction, (long)[row[@"id"] integerValue],
        [row[@"pic"] isKindOfClass:[NSString class]] ? row[@"pic"] : @""];
    if ([key isEqualToString:self.swipePreviewKey]) return;
    self.swipePreviewKey = key;
    self.swipeDirection = direction;
    // Fast swipe with nothing precached (or no neighbor row at
    // all) still slides a whole page in: skeleton cover block +
    // title bars, filled in place when real content lands —
    // never a blank/black page (v1.5.5 feedback).
    preview.hidden = NO;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    CGFloat safeTop = root.safeAreaInsets.top;
    CGFloat safeBottom = root.window
        ? root.window.safeAreaInsets.bottom : root.safeAreaInsets.bottom;
    CGFloat barTop = height - YZBarBottomWhitespace(safeBottom) - width * 0.15;
    CGFloat progressY = barTop - 18;
    CGFloat titleRowY = progressY - 62;
    CGFloat coverHeight = MAX(300, titleRowY - 150);
    // Whole-page blurred background from the precached cover, so
    // the incoming page never shows a black stage. No cover yet:
    // dark skeleton fill under the same blur/shade stack.
    preview.frame = root.bounds;
    for (NSNumber *tag in @[@8074, @8075, @8076]) {
        [preview viewWithTag:tag.integerValue].frame = preview.bounds;
    }
    NSString *pic = row[@"pic"];
    UIImageView *previewBg = [preview viewWithTag:8074];
    previewBg.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.08];
    previewBg.image = [pic isKindOfClass:[NSString class]]
        ? (self.bgCache[pic] ?: self.coverCache[pic]) : nil;
    UIColor *previewTint = YZCoverBottomColor(
        [pic isKindOfClass:[NSString class]]
            ? self.coverCache[pic] : nil);
    [preview viewWithTag:8076].backgroundColor = previewTint
        ? [previewTint colorWithAlphaComponent:0.55]
        : [[UIColor blackColor] colorWithAlphaComponent:0.25];
    UIImageView *cover = [preview viewWithTag:8071];
    YZLayoutImmersiveCover(cover, width, coverHeight, safeTop);
    YZLayoutTopExtension([preview viewWithTag:8069], width, safeTop,
        [pic isKindOfClass:[NSString class]]
            ? self.coverCache[pic] : nil);
    cover.image = [pic isKindOfClass:[NSString class]]
        ? self.coverCache[pic] : nil;
    cover.alpha = 1;
    cover.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.12];
    UIImageView *note = [preview viewWithTag:8081];
    note.frame = cover.frame;
    note.hidden = cover.image != nil;
    YZSetSkeletonPulse(cover, cover.image == nil);
    YZSetSkeletonPulse(note, cover.image == nil);
    if (!cover.image &&
        [pic isKindOfClass:[NSString class]] && pic.length) {
        NSURL *url = [NSURL URLWithString:pic];
        if (url) {
            [[[NSURLSession sharedSession] dataTaskWithURL:url
                completionHandler:^(NSData *data, NSURLResponse *r,
                                    NSError *e) {
                if (!data) return;
                UIImage *image = [UIImage imageWithData:data];
                if (!image) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!self.coverCache)
                        self.coverCache = [NSMutableDictionary dictionary];
                    if (!self.bgCache)
                        self.bgCache = [NSMutableDictionary dictionary];
                    self.coverCache[pic] = image;
                    self.bgCache[pic] = YZBlurredBackgroundImage(image);
                    // Only paint if this preview still targets the
                    // same row; a stale download must not overwrite
                    // a preview rebuilt for the refreshed queue.
                    // Fill the skeleton in place with a crossfade:
                    // same frame, no layout jump.
                    if ([key isEqualToString:self.swipePreviewKey]) {
                        [UIView transitionWithView:cover duration:0.25
                            options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{
                                cover.image = image;
                                previewBg.image = self.bgCache[pic];
                                YZLayoutTopExtension(
                                    [preview viewWithTag:8069],
                                    width, safeTop, image);
                            } completion:nil];
                        note.hidden = YES;
                        YZSetSkeletonPulse(cover, NO);
                        YZSetSkeletonPulse(note, NO);
                    }
                    // Swipe already committed and the main page is
                    // holding a skeleton for this target: fill it.
                    if (self.pendingTrackID ==
                            [row[@"id"] integerValue] &&
                        !self.pendingCover) {
                        self.pendingCover = image;
                        self.pendingBackground =
                            self.bgCache[pic];
                        [self refreshPlayer];
                    }
                });
            }] resume];
        }
    }
    UILabel *title = [preview viewWithTag:8072];
    title.frame = CGRectMake(24, titleRowY, width - 48 - 150, 26);
    title.text = row[@"name"];
    UILabel *artist = [preview viewWithTag:8073];
    artist.frame = CGRectMake(24, titleRowY + 27, width - 48 - 150, 20);
    artist.text = row[@"artist"];
    UIView *titleBar = [preview viewWithTag:8082];
    titleBar.frame = CGRectMake(24, titleRowY + 4,
                                MIN(180, width - 48 - 150), 18);
    titleBar.hidden = title.text.length > 0;
    YZSetSkeletonPulse(titleBar, !titleBar.hidden);
    UIView *artistBar = [preview viewWithTag:8083];
    artistBar.frame = CGRectMake(24, titleRowY + 30, 110, 14);
    artistBar.hidden = artist.text.length > 0;
    YZSetSkeletonPulse(artistBar, !artistBar.hidden);
    for (NSUInteger i = 0; i < 3; i++) {
        [preview viewWithTag:8077 + (NSInteger)i].frame =
            CGRectMake(width - 24 - 150 + 50 * i, titleRowY, 44, 44);
    }
    [preview viewWithTag:8080].frame =
        CGRectMake(24, progressY + 0.5, width - 48, 3);
}

- (void)handlePlayerSwipe:(UIPanGestureRecognizer *)pan {
    if (self.fullLyrics || self.panelMode) return;   // panel/lyrics scroll wins
    UIView *view = pan.view;
    CGFloat height = view.bounds.size.height;
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint start = [pan locationInView:view];
        self.swipeStart = start;
        self.swipeCommitted = NO;
        self.swipeDirection = 0;
        self.swipePreviewKey = nil;
        // Bottom band (title/progress/bar) keeps its touches.
        self.swipeEligible = start.y < height - 170;
        self.swipeNoPrevious = self.swipeEligible &&
            [self liveHasNoPreviousTrack];
        if (self.swipeEligible) {
            // Use the pair preloaded when this track started and
            // the host refreshed the upcoming list; do not read
            // the queue at gesture start.
            self.swipeNeighbors = self.cachedNeighbors;
        }
        return;
    }
    if (!self.swipeEligible || self.swipeCommitted) return;
    UIView *preview = [view viewWithTag:8070];
    CGPoint now = [pan locationInView:view];
    CGFloat dy = now.y - self.swipeStart.y;
    CGFloat dx = now.x - self.swipeStart.x;
    if (pan.state == UIGestureRecognizerStateChanged) {
        if (fabs(dy) < fabs(dx) * 1.2 && fabs(dy) < 24) return;
        NSInteger direction = dy < 0 ? -1 : 1;
        self.swipeActive = YES;
        if (direction > 0 && self.swipeNoPrevious) {
            // No previous track: rubber-band only. No skeleton
            // preview pretending a switch is coming; release
            // rebounds to the same song.
            preview.hidden = YES;
            self.swipePreviewKey = nil;
            self.swipeDirection = direction;
            [self applySwipeOffset:MIN(dy * 0.3, 100) root:view];
            return;
        }
        [self prepareSwipePreview:direction root:view];
        // No neighbor in queue (daily-recommend style sources
        // prepare the next track only after this one ends) must
        // not lock the swipe: the page still follows the finger
        // over the blurred background and commits through the
        // same advance/previous path as capsule horizontal swipe.
        [self applySwipeOffset:dy root:view];
        return;
    }
    if (pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.35 delay:0
            usingSpringWithDamping:0.85 initialSpringVelocity:0
            options:UIViewAnimationOptionCurveEaseOut |
                    UIViewAnimationOptionBeginFromCurrentState
            animations:^{
                [self applySwipeOffset:0 root:view];
            } completion:^(BOOL finished) {
                // Preview stays alive until the rebound settles;
                // tearing it down early flashed a frame at the
                // settle point (device feedback).
                preview.hidden = YES;
                self.swipePreviewKey = nil;
                self.swipeDirection = 0;
                self.swipeActive = NO;
            }];
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded) return;
    CGFloat velocity = [pan velocityInView:view].y;
    BOOL commit = fabs(dy) > fabs(dx) &&
        (fabs(dy) > 90 || fabs(velocity) > 600);
    if (commit && dy > 0 &&
        (self.swipeNoPrevious || [self liveHasNoPreviousTrack])) {
        commit = NO;   // rebound: there is no previous track
        YZLog(@"swipe down rebound: no previous track");
    }
    if (!commit) {
        [UIView animateWithDuration:0.4 delay:0
            usingSpringWithDamping:0.8
            initialSpringVelocity:fabs(velocity) / MAX(height, 1)
            options:UIViewAnimationOptionCurveEaseOut |
                    UIViewAnimationOptionBeginFromCurrentState
            animations:^{
                [self applySwipeOffset:0 root:view];
            } completion:^(BOOL finished) {
                preview.hidden = YES;
                self.swipePreviewKey = nil;
                self.swipeDirection = 0;
                self.swipeActive = NO;
            }];
        return;
    }
    self.swipeCommitted = YES;
    NSInteger direction = dy < 0 ? -1 : 1;
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleLight];
    [gen impactOccurred];
    [UIView animateWithDuration:0.28 delay:0
        options:UIViewAnimationOptionCurveEaseOut |
                UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            [self applySwipeOffset:direction * height root:view];
        } completion:^(BOOL finished) {
            // Hold the preview (next/prev cover+title) as the page
            // content until host metadata reaches the target track.
            // Refreshing straight from Now Playing here flashed the
            // OLD cover/title back for a beat (host artwork lags).
            // Pending aligns to the preloaded preview row; if the
            // host lands elsewhere, refreshPlayer abandons it.
            NSDictionary *row = self.swipeNeighbors.count == 2
                ? self.swipeNeighbors[direction < 0 ? 1 : 0] : nil;
            self.pendingFromTrackID = self.lastSeenTrackID;
            if (row.count > 0) {
                self.pendingTrackID = [row[@"id"] integerValue];
                self.pendingTitle = row[@"name"];
                self.pendingArtist = row[@"artist"];
                NSString *pic = row[@"pic"];
                UIImageView *previewCover = [preview viewWithTag:8071];
                self.pendingCover = previewCover.image
                    ?: ([pic isKindOfClass:[NSString class]]
                        ? self.coverCache[pic] : nil);
                UIImageView *previewBg = [preview viewWithTag:8074];
                self.pendingBackground = previewBg.image
                    ?: ([pic isKindOfClass:[NSString class]]
                        ? self.bgCache[pic] : nil)
                    ?: (self.pendingCover
                        ? YZBlurredBackgroundImage(self.pendingCover)
                        : nil);
                // Main background takes the preview's blurred
                // image BEFORE the preview hides: no black frame
                // between swipe commit and host metadata landing.
                if (self.pendingBackground) {
                    UIImageView *mainBg = [view viewWithTag:8000];
                    mainBg.frame = view.bounds;
                    mainBg.image = self.pendingBackground;
                }
                self.pendingUntil =
                    [NSDate timeIntervalSinceReferenceDate] + 5;
                // Artwork object at commit time: handover waits
                // until the host swaps in a different one, since
                // title/trackID update before the cover does.
                self.pendingOldArtwork =
                    self.nowPlayingInfo[MPMediaItemPropertyArtwork];
                YZLog(@"swipe commit pending track=%ld title=%@",
                      (long)self.pendingTrackID, self.pendingTitle);
            } else {
                // No neighbor row known (fast swipe / feed source):
                // hold skeleton placeholders on the main page
                // until the host lands on the new track (the
                // abandon path in refreshPlayer) or timeout.
                self.pendingTrackID = -1;
                self.pendingTitle = nil;
                self.pendingArtist = nil;
                self.pendingCover = nil;
                self.pendingBackground = nil;
                self.pendingUntil =
                    [NSDate timeIntervalSinceReferenceDate] + 5;
                self.pendingOldArtwork =
                    self.nowPlayingInfo[MPMediaItemPropertyArtwork];
                YZLog(@"swipe commit pending skeleton (no neighbor)");
            }
            if (direction < 0) YZNextTrack(); else YZPreviousTrack();
            [self applySwipeOffset:0 root:view];
            preview.hidden = YES;
            self.swipeDirection = 0;
            self.swipePreviewKey = nil;
            self.swipeActive = NO;
            // Queue is about to change again; force the next
            // precache check to re-read instead of throttling.
            self.lastPrecacheCheck = 0;
            // Preview layout is pixel-identical to the main page,
            // so swapping preview -> main at offset 0 is invisible.
            // The old 70pt settle-in re-entry made the whole page
            // flash/jump after every commit (v1.4.5 feedback).
            [self refreshPlayer];
        }];
}

- (void)handleProgressGesture:(UILongPressGestureRecognizer *)gesture {
    UIView *track = gesture.view;
    if (!track || track.bounds.size.width <= 0) return;
    UIView *dot = [track viewWithTag:8053];
    UIView *fill = [track viewWithTag:8052];
    CGFloat width = track.bounds.size.width;
    double duration = self.songDuration;
    if (duration <= 0) {
        duration = [self.nowPlayingInfo[
            MPMediaItemPropertyPlaybackDuration] doubleValue];
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        // Hold: dot appears at the current progress head.
        double elapsed = [self playbackTime];
        double fraction = duration > 0
            ? MAX(0, MIN(1, elapsed / duration)) : 0;
        self.progressScrubbing = YES;
        self.progressScrubFraction = fraction;
        self.progressScrubStartFraction = fraction;
        self.progressScrubStartX =
            [gesture locationInView:track].x;
        dot.frame = CGRectMake(width * fraction - 7, 5, 14, 14);
        dot.hidden = NO;
        dot.transform = CGAffineTransformMakeScale(0.6, 0.6);
        [UIView animateWithDuration:0.15 animations:^{
            dot.transform = CGAffineTransformIdentity;
        }];
    } else if (gesture.state == UIGestureRecognizerStateChanged &&
               self.progressScrubbing) {
        // Drag: dot + fill follow the finger relative to where
        // the hold started, so pressing away from the head does
        // not jump the position.
        CGFloat dx = [gesture locationInView:track].x -
            self.progressScrubStartX;
        double fraction = MAX(0, MIN(1,
            self.progressScrubStartFraction + dx / width));
        self.progressScrubFraction = fraction;
        dot.frame = CGRectMake(width * fraction - 7, 5, 14, 14);
        fill.frame = CGRectMake(0, 0, width * fraction, 3);
    } else if (gesture.state == UIGestureRecognizerStateEnded &&
               self.progressScrubbing) {
        // Release: seek to the dot, dot goes away.
        self.progressScrubbing = NO;
        dot.hidden = YES;
        if (duration > 0) {
            double target = self.progressScrubFraction * duration;
            YZSeekTo(target);
            [self resetClockTo:target];
        }
        [self refreshPlayer];
    } else if (gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        self.progressScrubbing = NO;
        dot.hidden = YES;
        [self refreshPlayer];
    }
}

- (void)refreshPlayer {
    // Suspended while a swipe/rebound/commit is in flight: frame
    // writes here would fight the container transform and the
    // preview teardown, pinning content and flashing a frame.
    if (self.swipeActive) return;
    UIView *root = self.playerVC.view;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    if (width <= 0 || height <= 0) return;
    CGFloat safeTop = root.safeAreaInsets.top;
    CGFloat safeBottom = root.window
        ? root.window.safeAreaInsets.bottom : root.safeAreaInsets.bottom;
    CGFloat barTop = height - YZBarBottomWhitespace(safeBottom) - width * 0.15;
    [root viewWithTag:7999].frame = root.bounds;
    [self updatePlayerBarVisibility];

    NSDictionary *info = self.nowPlayingInfo;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    UIImage *coverImage = artwork
        ? [artwork imageWithSize:CGSizeMake(width, width)] : nil;
    // Flash-back guard: while a swipe target is pending, stale host
    // metadata (old cover/title) must not overwrite the preview
    // content. Hand over only when the host track ID matches the
    // target; artwork may still lag one beat after that, so keep
    // the pending cover until real artwork for the new track lands.
    BOOL pendingActive = self.pendingTrackID != 0 &&
        [NSDate timeIntervalSinceReferenceDate] < self.pendingUntil;
    if (pendingActive) {
        NSInteger hostTrackID = [self currentTrackID];
        if (hostTrackID != 0 &&
            hostTrackID != self.pendingTrackID &&
            hostTrackID != self.pendingFromTrackID) {
            // Host landed on a different track than the preview
            // target (feed list rewritten under us): drop the
            // placeholder now instead of holding a wrong title.
            YZLog(@"swipe pending abandoned target=%ld host=%ld",
                  (long)self.pendingTrackID, (long)hostTrackID);
            self.pendingTrackID = 0;
            self.pendingCover = nil;
            self.pendingBackground = nil;
            self.pendingOldArtwork = nil;
            pendingActive = NO;
        } else if (hostTrackID == self.pendingTrackID && coverImage &&
            artwork != self.pendingOldArtwork) {
            YZLog(@"swipe pending handover track=%ld",
                  (long)self.pendingTrackID);
            self.pendingTrackID = 0;
            self.pendingCover = nil;
            self.pendingBackground = nil;
            self.pendingOldArtwork = nil;
            pendingActive = NO;
        } else if (self.pendingCover) {
            coverImage = self.pendingCover;
        } else {
            // Pending target with no precached cover: skeleton
            // block, never the previous track's cover.
            coverImage = nil;
        }
    } else if (self.pendingTrackID != 0) {
        self.pendingTrackID = 0;   // timed out; host wins again
        self.pendingCover = nil;
        self.pendingBackground = nil;
        self.pendingOldArtwork = nil;
    }
    UIImageView *bg = [root viewWithTag:8000];
    bg.frame = root.bounds;
    // Pending: background is the preview's pre-blurred image;
    // after handover the host cover (blurred by the material
    // view above it) takes over seamlessly.
    UIImage *bgImage = (pendingActive && self.pendingBackground)
        ? self.pendingBackground : coverImage;
    if (bgImage && bg.image != bgImage) bg.image = bgImage;
    [root viewWithTag:8001].frame = root.bounds;
    UIView *shade = [root viewWithTag:8002];
    shade.frame = root.bounds;
    if (bgImage && bgImage != self.tintSourceImage) {
        self.tintSourceImage = bgImage;
        UIColor *tint = YZCoverBottomColor(bgImage);
        shade.backgroundColor = tint
            ? [tint colorWithAlphaComponent:0.55]
            : [[UIColor blackColor] colorWithAlphaComponent:0.25];
    }
    UIView *searchButton = [root viewWithTag:8095];
    searchButton.frame = CGRectMake(width - 16 - 44, safeTop + 4, 44, 44);
    searchButton.hidden = self.fullLyrics;
    [root bringSubviewToFront:searchButton];

    CGFloat progressY = barTop - 18;
    CGFloat titleRowY = progressY - 62;
    BOOL fullLyrics = self.fullLyrics;

    UIImageView *cover = [root viewWithTag:8010];
    // Immersive: full-width cover over the upper screen; its
    // faded bottom runs behind the top lyric rows.
    CGFloat coverHeight = MAX(300, titleRowY - 150);
    YZLayoutImmersiveCover(cover, width, coverHeight, safeTop);
    // Panel open: only the cover+lyrics region is swapped for
    // panel content; title/buttons/progress/bar stay put.
    cover.hidden = fullLyrics || self.panelMode != 0;
    UIImageView *topExt = [root viewWithTag:8003];
    YZLayoutTopExtension(topExt, width, safeTop, coverImage);
    if (fullLyrics || self.panelMode != 0) topExt.hidden = YES;
    if (coverImage && cover.image != coverImage) {
        if (cover.image == nil) {
            // Filling a skeleton: crossfade in place, same
            // frame, no flash/jump.
            [UIView transitionWithView:cover duration:0.25
                options:UIViewAnimationOptionTransitionCrossDissolve
                animations:^{ cover.image = coverImage; }
                completion:nil];
        } else {
            cover.image = coverImage;
        }
    } else if (!coverImage && pendingActive) {
        cover.image = nil;
    }
    cover.backgroundColor =
        [[UIColor whiteColor] colorWithAlphaComponent:0.12];
    UIImageView *coverNote = [root viewWithTag:8011];
    coverNote.frame = cover.frame;
    coverNote.hidden = fullLyrics || self.panelMode != 0 ||
        cover.image != nil;
    YZSetSkeletonPulse(cover, !fullLyrics && !self.panelMode &&
        cover.image == nil);
    YZSetSkeletonPulse(coverNote, !coverNote.hidden);

    UIView *lyricArea = [root viewWithTag:8020];
    CGFloat lyricTop = coverHeight - 70;
    lyricArea.frame = CGRectMake(0, lyricTop, width,
                                 MAX(0, titleRowY - lyricTop - 8));
    lyricArea.hidden = fullLyrics || self.panelMode != 0;
    NSArray<NSString *> *lines = [self previewLines];
    CGFloat labelHeight = lyricArea.bounds.size.height / 4.0;
    UIView *lyricRows = [lyricArea viewWithTag:8029];
    if (!lyricRows.layer.animationKeys.count)
        lyricRows.frame = lyricArea.bounds;
    NSInteger previewIdx = [self currentLyricIndex:[self playbackTime]];
    BOOL slideUp = !fullLyrics && self.previewIndexValid &&
        previewIdx == self.lastPreviewIndex + 1 && labelHeight > 0 &&
        !lyricRows.layer.animationKeys.count;
    UIView *lyricSnapshot = nil;
    if (slideUp) {
        lyricSnapshot = [lyricRows snapshotViewAfterScreenUpdates:NO];
        lyricSnapshot.frame = lyricRows.frame;
        lyricSnapshot.userInteractionEnabled = NO;
        [lyricArea addSubview:lyricSnapshot];
    }
    if (previewIdx >= 0) {
        self.lastPreviewIndex = previewIdx;
        self.previewIndexValid = YES;
    } else {
        self.previewIndexValid = NO;
    }
    // Wrapped lines get their real height (v1.5.48): equal
    // quarters clipped the 28pt highlight when it wrapped to
    // two sublines (needs ~72pt, slot was ~45) and it stacked
    // over the next row. Highlight row stays anchored at the
    // second slot; rows above/below shift around it.
    CGFloat rowH[4], rowY[4];
    for (NSUInteger i = 0; i < 4; i++) {
        UILabel *label = [lyricArea viewWithTag:8021 + (NSInteger)i];
        NSString *t = i < lines.count ? lines[i] : @"";
        if (i == 1 && label.text.length) t = label.text;
        NSMutableParagraphStyle *ps =
            [[NSMutableParagraphStyle alloc] init];
        ps.lineBreakMode = NSLineBreakByWordWrapping;
        ps.lineSpacing = i == 1 ? 4 : 2;
        CGFloat th = t.length ? [t boundingRectWithSize:
            CGSizeMake(width - 48, CGFLOAT_MAX)
            options:NSStringDrawingUsesLineFragmentOrigin
            attributes:@{NSFontAttributeName: label.font,
                         NSParagraphStyleAttributeName: ps}
            context:nil].size.height : 0;
        CGFloat maxH = label.font.lineHeight * 2 +
            (i == 1 ? 4 : 2) + 6;
        rowH[i] = MIN(maxH, MAX(labelHeight, ceil(th) + 6));
    }
    rowY[1] = labelHeight;
    rowY[0] = rowY[1] - rowH[0];
    rowY[2] = rowY[1] + rowH[1];
    rowY[3] = rowY[2] + rowH[2];
    for (NSUInteger i = 0; i < 4; i++) {
        UILabel *label = [lyricArea viewWithTag:8021 + (NSInteger)i];
        label.frame = CGRectMake(24, rowY[i],
                                 width - 48, rowH[i]);
        NSString *text = i < lines.count ? lines[i] : @"";
        if (i == 2 && text.length == 0) {
            text = [self lyricsConfirmedEmpty] ? @"暂无歌词" : @"";
        }
        if (i == 1) {
            // Karaoke wipe owns the current row (refreshLyricsOnly);
            // plain text only before the first line / no lyrics.
            NSInteger idx = [self currentLyricIndex:[self playbackTime]];
            YZKaraokeLabel *karaoke = (YZKaraokeLabel *)label;
            if (idx < 0) {
                karaoke.sweep = -1;
                karaoke.text = text;
            }
            karaoke.alpha = 1;
            [lyricArea viewWithTag:8025 + (NSInteger)i].hidden = YES;
        } else {
            if (![label.text isEqualToString:text]) label.text = text;
            // QQ frost: adjacent rows blurrier/fainter than the
            // highlight, the far row more so.
            NSInteger distance = i == 3 ? 2 : 1;
            YZApplyLyricBlur(label,
                [lyricArea viewWithTag:8025 + (NSInteger)i],
                distance, i == 3 ? 0.55 : 0.72,
                NSTextAlignmentLeft, YES);
        }
    }

    if (lyricSnapshot) {
        // Whole group rolls up first/simultaneously: the new
        // group starts one row low (next line sitting at row 3)
        // and slides up while the old snapshot slides up and
        // fades. The incoming line becomes the highlight DURING
        // the roll — it starts at frosted-row size/clarity and
        // grows to full highlight as it lands on row 2 — instead
        // of switching to highlight in place before scrolling.
        lyricRows.transform =
            CGAffineTransformMakeTranslation(0, labelHeight);
        UILabel *incoming = [lyricArea viewWithTag:8022];
        CGFloat rowWidth = MAX(0, width - 48);
        CGFloat startScale = 0.72;
        incoming.transform = CGAffineTransformMake(
            startScale, 0, 0, startScale,
            -(1 - startScale) * rowWidth / 2, 0);
        incoming.alpha = 0.6;
        [UIView animateWithDuration:0.45 delay:0
            options:UIViewAnimationOptionCurveEaseInOut |
                    UIViewAnimationOptionAllowUserInteraction
            animations:^{
                lyricRows.transform = CGAffineTransformIdentity;
                lyricSnapshot.transform =
                    CGAffineTransformMakeTranslation(0, -labelHeight);
                lyricSnapshot.alpha = 0;
                incoming.transform = CGAffineTransformIdentity;
                incoming.alpha = 1;
            } completion:^(BOOL finished) {
                incoming.transform = CGAffineTransformIdentity;
                incoming.alpha = 1;
                [lyricSnapshot removeFromSuperview];
            }];
    }

    UIScrollView *full = [root viewWithTag:8030];
    full.hidden = !fullLyrics;
    if (fullLyrics) {
        full.frame = CGRectMake(0, safeTop + 24, width,
                                MAX(0, titleRowY - safeTop - 32));
        [self layoutFullLyrics:full];
    }

    UILabel *title = [root viewWithTag:8040];
    UILabel *artist = [root viewWithTag:8041];
    title.frame = CGRectMake(24, titleRowY, width - 48 - 150, 26);
    artist.frame = CGRectMake(24, titleRowY + 27, width - 48 - 150, 20);
    for (NSUInteger i = 0; i < 3; i++) {
        [root viewWithTag:8060 + (NSInteger)i].frame =
            CGRectMake(width - 24 - 150 + 50 * i, titleRowY, 44, 44);
    }
    [self refreshFavoriteButton];
    // Pending with no known title/artist: skeleton bars instead
    // of the previous track's name.
    NSString *songTitle = pendingActive
        ? (self.pendingTitle ?: @"") : (self.songTitle ?: @"");
    if (![title.text isEqualToString:songTitle]) title.text = songTitle;
    NSString *songArtist = pendingActive
        ? (self.pendingArtist ?: @"") : (self.songArtist ?: @"");
    if (![artist.text isEqualToString:songArtist]) {
        artist.text = songArtist;
    }
    UIView *titleBar = [root viewWithTag:8042];
    titleBar.frame = CGRectMake(24, titleRowY + 4,
                                MIN(180, width - 48 - 150), 18);
    titleBar.hidden = songTitle.length > 0;
    YZSetSkeletonPulse(titleBar, !titleBar.hidden);
    UIView *artistBar = [root viewWithTag:8043];
    artistBar.frame = CGRectMake(24, titleRowY + 30, 110, 14);
    artistBar.hidden = songArtist.length > 0;
    YZSetSkeletonPulse(artistBar, !artistBar.hidden);

    UIView *track = [root viewWithTag:8050];
    track.frame = CGRectMake(24, progressY - 10, width - 48, 24);
    UIView *line = [root viewWithTag:8051];
    line.frame = CGRectMake(0, 10.5, width - 48, 3);
    double duration = [info[MPMediaItemPropertyPlaybackDuration]
        doubleValue];
    if (duration <= 0) duration = self.songDuration;
    double elapsed = [self playbackTime];
    double fraction = duration > 0
        ? MAX(0, MIN(1, elapsed / duration)) : 0;
    if (!self.progressScrubbing) {
        [root viewWithTag:8052].frame =
            CGRectMake(0, 0, track.bounds.size.width * fraction, 3);
    }

    UIWindow *window = [self hostWindow];
    if (window && self.bar.superview == window) {
        [window bringSubviewToFront:self.bar];
    }
    [self precacheNeighborCovers];
    // Comments button cut (user, v1.7.3): no comment prefetch.
    // Keep account libraries loading early so the star state
    // and direct like are right on first entry.
    if (CACurrentMediaTime() - self.favoriteRefreshAt > 120)
        [self refreshFavoriteLibrary];
    [self layoutPanel];
}

#pragma mark Favorite / comments / queue (host native)

- (NSInteger)currentTrackID {
    id svc = YZPlayerService();
    return svc ? [YZBridge currentTrackID:svc] : 0;
}

- (void)refreshFavoriteButton {
    UIButton *button = [self.playerVC.view viewWithTag:8060];
    if (!button) return;
    NSInteger trackID = [self currentTrackID];
    BOOL liked = NO;
    if (trackID != 0 && trackID == self.likedTrackID) {
        liked = self.likedOptimistic;
    } else {
        id account = YZAccountStore();
        liked = account && [YZBridge isLikedAny:account
                                       aggregate:YZAggregateMode()
                                         trackID:trackID];
        self.likedTrackID = trackID;
        self.likedOptimistic = liked;
    }
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:22
            weight:UIImageSymbolWeightRegular];
    [button setImage:[[UIImage systemImageNamed:
        liked ? @"star.fill" : @"star"]
        imageByApplyingSymbolConfiguration:cfg]
        forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
}

// Panel switching inside the fixed player frame: only the
// cover+lyrics region swaps, 0.24s fade. Panel lives in the
// player root OUTSIDE the swipe page container (7999) so
// track-swipe transforms never move it; title row, action
// buttons, progress and bottom bar stay exactly as they are.

// Native: star toggles playlistTrack over the current page;
// comments/queue toggle iPadPanel <-> lyrics, clearing playlist.
// Favorite = lock-screen like mechanism (user, v1.7.3):
// MPRemoteCommandCenter.likeCommand handler calls
// AccountStore.toggleLike(currentTrack.id), which routes to
// the track's own platform and toggles its liked list. The
// star does exactly that -- no playlist panel.
- (void)handleFavoriteTap {
    if (self.favoriteToggling) return;
    YZResolveNative();
    id account = YZAccountStore();
    NSInteger trackID = [self currentTrackID];
    if (!account || !trackID || !gToggleLikeSym) {
        YZLog(@"favorite direct unavailable account=%p track=%ld sym=%p",
              account, (long)trackID, (void *)gToggleLikeSym);
        return;
    }
    BOOL wasLiked = [YZBridge isLikedAny:account
                               aggregate:YZAggregateMode()
                                 trackID:trackID];
    self.favoriteToggling = YES;
    self.likedTrackID = trackID;
    self.likedOptimistic = !wasLiked;
    [self refreshFavoriteButton];
    YZLog(@"favorite direct tap track=%ld own=%@ was=%d",
          (long)trackID, [self ownProvider], wasLiked);
    [YZBridge toggleLike:account trackID:trackID
               fnPointer:(NSUInteger)gToggleLikeSym
              completion:^{
        self.favoriteToggling = NO;
        BOOL nowLiked = [YZBridge isLikedAny:account
                                   aggregate:YZAggregateMode()
                                     trackID:trackID];
        YZLog(@"favorite direct done track=%ld liked=%d",
              (long)trackID, nowLiked);
        self.likedTrackID = trackID;
        self.likedOptimistic = nowLiked;
        [self refreshFavoriteButton];
    }];
}
- (void)handleMoreTap {
    // Menu is the button's primary action; nothing here.
}
- (NSArray<UIMenuElement *> *)moreMenuElements {
    YZResolveNative();
    id svc = YZPlayerService();
    NSDictionary *flags = svc ? [YZBridge playerFlags:svc] : @{};
    BOOL shuffle = [flags[@"shuffle"] boolValue];
    NSString *repeat = flags[@"repeat"] ?: @"";
    __weak __typeof(self) weakSelf = self;
    UIAction *earlier = [UIAction
        actionWithTitle:@"歌词 -0.2s"
                  image:[UIImage systemImageNamed:@"arrow.left"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf playerAction:gAdjustLyricsSym arg:-2 hasArg:YES
                         label:@"adjustLyricsTiming -2"];
    }];
    UIAction *reset = [UIAction
        actionWithTitle:@"歌词还原"
                  image:[UIImage systemImageNamed:@"arrow.counterclockwise"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf playerAction:gSetLyricsSym arg:0 hasArg:YES
                         label:@"setLyricsTiming 0"];
    }];
    UIAction *later = [UIAction
        actionWithTitle:@"歌词 +0.2s"
                  image:[UIImage systemImageNamed:@"arrow.right"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf playerAction:gAdjustLyricsSym arg:2 hasArg:YES
                         label:@"adjustLyricsTiming +2"];
    }];
    UIMenu *lyrics = [UIMenu
        menuWithTitle:@"歌词调节"
                image:[UIImage systemImageNamed:@"quote.bubble"]
           identifier:nil options:0
             children:@[earlier, reset, later]];
    UIAction *shuffleAction = [UIAction
        actionWithTitle:@"随机播放"
                  image:[UIImage systemImageNamed:@"shuffle"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf playerAction:gToggleShuffleSym arg:0 hasArg:NO
                         label:@"toggleShuffle"];
    }];
    shuffleAction.state = shuffle ? UIMenuElementStateOn
                                  : UIMenuElementStateOff;
    NSString *repeatTitle = [repeat containsString:@"one"]
        ? @"单曲循环" : [repeat containsString:@"all"]
        ? @"列表循环" : @"循环关闭";
    UIAction *repeatAction = [UIAction
        actionWithTitle:repeatTitle
                  image:[UIImage systemImageNamed:@"repeat"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf playerAction:gCycleRepeatSym arg:0 hasArg:NO
                         label:@"cycleRepeatMode"];
    }];
    UIAction *queue = [UIAction
        actionWithTitle:@"播放列表"
                  image:[UIImage systemImageNamed:@"list.bullet"]
             identifier:nil handler:^(__kindof UIAction *a) {
        [weakSelf handleQueueTap];
    }];
    YZLog(@"more menu shuffle=%d repeat=%@ adjust=%p set=%p "
          @"shuffleSym=%p repeatSym=%p", shuffle, repeat,
          (void *)gAdjustLyricsSym, (void *)gSetLyricsSym,
          (void *)gToggleShuffleSym, (void *)gCycleRepeatSym);
    return @[lyrics, shuffleAction, repeatAction, queue];
}
- (void)playerAction:(uintptr_t)sym arg:(NSInteger)arg
              hasArg:(BOOL)hasArg label:(NSString *)label {
    id svc = YZPlayerService();
    YZLog(@"player action %@ sym=%p svc=%p", label,
          (void *)sym, svc);
    if (!svc || !sym) return;
    [YZBridge playerAction:svc fnPointer:(NSUInteger)sym
                       arg:arg hasArg:hasArg];
}
- (void)handleQueueTap {
    self.panelReturnMode = 0;
    [self togglePanel:self.panelMode == 3 ? 0 : 3];
}
- (void)handlePanelCloseTap {
    // Favorite close (X / save) returns to the page under it.
    [self togglePanel:self.panelMode == 1 ? self.panelReturnMode : 0];
}


- (NSString *)ownProvider {
    id svc = YZPlayerService();
    return svc ? [YZBridge currentTrackProvider:svc] : @"netease";
}
- (NSString *)providerDisplayName:(NSString *)provider {
    NSDictionary *names = @{@"netease": @"网易云音乐",
        @"qq": @"QQ音乐", @"kugou": @"酷狗音乐",
        @"qishui": @"汽水音乐", @"bodian": @"波点音乐",
        @"kuwo": @"酷我音乐"};
    return names[provider] ?: provider ?: @"";
}
static NSString *YZNormalizeTitle(NSString *title) {
    NSMutableString *out = [NSMutableString string];
    NSString *lower = [title lowercaseString] ?: @"";
    NSCharacterSet *keep =
        [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if ([keep characterIsMember:c] || c > 0x2E7F)
            [out appendFormat:@"%C", c];
    }
    return out;
}
/// The song's ID on `provider`: own platform is the track
/// itself; another platform is found by native
/// AggregateSearch.request and matched by exact normalized
/// title among ALL hits (native SongCommentSources /
/// AddToPlaylistContent target search; first-hit guessing
/// saved/read the wrong song). Cached per panel track.
- (void)resolveTargetForProvider:(NSString *)provider
                      completion:(void (^)(NSInteger, NSString *))completion {
    NSInteger trackID = [self currentTrackID];
    if (!provider.length || [provider isEqualToString:[self ownProvider]]) {
        completion(trackID, nil);
        return;
    }
    NSNumber *cached = self.panelMatches[provider];
    if (cached) { completion(cached.integerValue, nil); return; }
    if ([self.panelMatchMissing containsObject:provider]) {
        completion(0, [NSString stringWithFormat:@"%@没有找到这首歌",
            [self providerDisplayName:provider]]);
        return;
    }
    YZResolveNative();
    if (!gAggregateRequestSym || !YZPluginManager()) {
        completion(0, @"当前音乐平台暂不支持此功能");
        return;
    }
    NSString *keyword = [NSString stringWithFormat:@"%@ %@",
        self.songTitle ?: @"", self.songArtist ?: @""];
    NSInteger panelTrack = self.panelTrackID;
    YZLog(@"target search provider=%@ keyword=%@", provider, keyword);
    [YZBridge searchTracksWithKeyword:keyword provider:provider
        pluginManager:YZPluginManager()
        fnPointer:(NSUInteger)gAggregateRequestSym
        trackMetadata:YZTrackMetadataPointer()
        completion:^(NSArray<NSDictionary *> *hits) {
        if (self.panelTrackID != panelTrack) return;
        NSString *want = YZNormalizeTitle(self.songTitle ?: @"");
        NSInteger found = 0;
        NSString *foundName = nil;
        for (NSDictionary *hit in hits) {
            if (hit[@"error"]) continue;
            NSString *name = hit[@"name"] ?: @"";
            if ([YZNormalizeTitle(name) isEqualToString:want] &&
                want.length) {
                found = [hit[@"id"] integerValue];
                foundName = name;
                break;
            }
        }
        if (!found) {
            // Containment fallback only when one side is a
            // near-complete version of the other (suffix tags).
            for (NSDictionary *hit in hits) {
                if (hit[@"error"]) continue;
                NSString *name = hit[@"name"] ?: @"";
                NSString *norm = YZNormalizeTitle(name);
                if (want.length >= 4 && norm.length >= 4 &&
                    ([norm containsString:want] ||
                     [want containsString:norm]) &&
                    MIN(norm.length, want.length) * 10 >=
                        MAX(norm.length, want.length) * 7) {
                    found = [hit[@"id"] integerValue];
                    foundName = name;
                    break;
                }
            }
        }
        if (!found) {
            // Third pass (v1.7.0): native ranks by title+artist+
            // duration; we only read titles, and exact/containment
            // rejected same-song hits with suffix tags, so other
            // platforms always said 没有找到这首歌. Accept a hit
            // sharing a title prefix, else the search's own top
            // hit for the title+artist keyword.
            for (NSDictionary *hit in hits) {
                if (hit[@"error"]) continue;
                NSString *norm = YZNormalizeTitle(hit[@"name"] ?: @"");
                NSUInteger shared = MIN(norm.length, want.length);
                if (shared >= 4 &&
                    [[norm substringToIndex:4]
                        isEqualToString:[want substringToIndex:4]]) {
                    found = [hit[@"id"] integerValue];
                    foundName = hit[@"name"];
                    break;
                }
            }
            if (!found) {
                for (NSDictionary *hit in hits) {
                    if (hit[@"error"]) continue;
                    if ([hit[@"id"] integerValue]) {
                        found = [hit[@"id"] integerValue];
                        foundName = hit[@"name"];
                        break;
                    }
                }
            }
        }
        NSMutableArray *hitNames = [NSMutableArray array];
        for (NSDictionary *hit in hits)
            [hitNames addObject:hit[@"error"] ?: hit[@"name"] ?: @"?"];
        YZLog(@"target search provider=%@ hits=%lu found=%ld name=%@ all=%@",
              provider, (unsigned long)hits.count, (long)found,
              foundName, [hitNames componentsJoinedByString:@"|"]);
        if (found) {
            if (!self.panelMatches)
                self.panelMatches = [NSMutableDictionary dictionary];
            self.panelMatches[provider] = @(found);
            completion(found, nil);
        } else {
            if (!self.panelMatchMissing)
                self.panelMatchMissing = [NSMutableSet set];
            [self.panelMatchMissing addObject:provider];
            completion(0, [NSString stringWithFormat:
                @"%@没有找到这首歌",
                [self providerDisplayName:provider]]);
        }
    }];
}

- (void)refreshFavoriteLibrary {
    if (self.favoriteRefreshing) return;
    id account = YZAccountStore();
    if (!account || (!gBootstrapSym && !gRefreshLibrarySym)) return;
    self.favoriteRefreshing = YES;
    self.favoriteRefreshAt = CACurrentMediaTime();
    YZLog(@"favorite refresh start bootstrap=%p refresh=%p",
          (void *)gBootstrapSym, (void *)gRefreshLibrarySym);
    [YZBridge refreshLibrary:account
        bootstrapFnPointer:(NSUInteger)gBootstrapSym
          refreshFnPointer:(NSUInteger)gRefreshLibrarySym
                completion:^{
        self.favoriteRefreshing = NO;
        YZLog(@"favorite refresh done mode=%ld", (long)self.panelMode);
        [self refreshFavoriteButton];
        if (self.panelMode == 1 && !self.panelCreating &&
            !self.panelSaving && !self.panelQuery.length) {
            [self buildPanelContent];
        }
    }];
}

- (void)togglePanel:(NSInteger)mode {
    YZResolveNative();
    NSInteger target = mode;
    self.panelMode = target;
    self.panelQuery = @"";
    self.panelError = nil;
    self.panelCreating = NO;
    if (target == 2) {
        self.commentsOffset = 0;
        self.commentsBefore = 0;
        self.commentsHasMore = NO;
        self.commentsSourceID = 0;
        self.commentsRows = [NSMutableArray array];
        self.commentsProvider = [self ownProvider];
        self.commentsProviders = [YZBridge
            commentProviders:YZAggregateMode()
            pluginManager:YZPluginManager()
            ownProvider:self.commentsProvider];
        self.commentsUnavailable = NO;
    }
    if (target == 1) {
        // First entry can precede the host launch bootstrap:
        // sections then read empty libraries and the entries
        // change after visiting the library tab (user, v1.7.1;
        // device log lists=0 then lists=1). Ask the host to
        // bootstrap/refresh (gated, force=false) and rebuild
        // the panel when the data lands. The v1.6.7 crash
        // blamed on refreshLibrary was the async entry-address
        // bug fixed by the Tu symbols in v1.7.1.
        YZLog(@"favorite tap track=%ld own=%@ pluginManager=%p",
              (long)[self currentTrackID], [self ownProvider],
              YZPluginManager());
        [self refreshFavoriteLibrary];
    }
    if (target) self.fullLyrics = NO;
    UIView *panel = [self ensurePanel];
    YZLog(@"panel toggle mode=%ld track=%ld", (long)target,
          (long)[self currentTrackID]);
    if (target) {
        if (self.panelTrackID != [self currentTrackID]) {
            self.panelMatches = [NSMutableDictionary dictionary];
            self.panelMatchMissing = [NSMutableSet set];
        }
        self.panelTrackID = [self currentTrackID];
        [self buildPanelContent];
        panel.hidden = NO;
        panel.alpha = 0;
        [self layoutPanel];
        [UIView animateWithDuration:0.24 animations:^{
            panel.alpha = 1;
        }];
    } else {
        [UIView animateWithDuration:0.24 animations:^{
            panel.alpha = 0;
        } completion:^(BOOL finished) {
            if (!self.panelMode) panel.hidden = YES;
        }];
    }
    [self refreshPlayer];
    [self refreshPanelButtonStates];
}

// Native selected state: white 0.16 rounded fill behind the
// active star/comments/queue button, icon full white.
- (void)refreshPanelButtonStates {
    UIView *root = self.playerVC.view;
    for (NSInteger i = 0; i < 3; i++) {
        UIButton *button = [root viewWithTag:8060 + i];
        if (!button) continue;
        BOOL selected = (i == 1 && self.panelMode == 3);
        button.backgroundColor = selected
            ? [[UIColor whiteColor] colorWithAlphaComponent:0.16]
            : [UIColor clearColor];
        button.layer.cornerRadius = 10;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        if (i > 0) {
            button.tintColor = [[UIColor whiteColor]
                colorWithAlphaComponent:selected ? 1 : 0.65];
        }
    }
}

// Fixed-frame panel (v1.6.5, user scheme): the player page is
// one overall frame. The panel is transparent, lives only in
// the cover+lyrics region above the title row, and borrows the
// page's own blurred backdrop. Title row, star/comments/queue
// buttons (same place, same style), progress and bottom bar
// are never touched; tapping the same button again returns to
// cover+lyrics. No mini header, no utility row.
- (UIView *)ensurePanel {
    if (self.panelView) return self.panelView;
    UIView *root = self.playerVC.view;
    UIView *panel = [[UIView alloc] initWithFrame:root.bounds];
    panel.tag = 8200;
    panel.hidden = YES;
    panel.backgroundColor = [UIColor clearColor];
    UILabel *panelTitle = [[UILabel alloc] init];
    panelTitle.tag = 8220;
    panelTitle.textColor = [UIColor whiteColor];
    panelTitle.font = [UIFont systemFontOfSize:20
        weight:UIFontWeightBold];
    [panel addSubview:panelTitle];
    UILabel *panelSub = [[UILabel alloc] init];
    panelSub.tag = 8221;
    panelSub.textColor = [[UIColor whiteColor]
        colorWithAlphaComponent:0.55];
    panelSub.font = [UIFont systemFontOfSize:13
        weight:UIFontWeightMedium];
    [panel addSubview:panelSub];
    UISegmentedControl *sort = [[UISegmentedControl alloc]
        initWithItems:@[@"热门", @"最新"]];
    sort.tag = 8222;
    sort.selectedSegmentIndex = 0;
    [sort addTarget:self action:@selector(handleCommentSort:)
        forControlEvents:UIControlEventValueChanged];
    [panel addSubview:sort];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.tag = 8223;
    UIImageSymbolConfiguration *closeCfg =
        [UIImageSymbolConfiguration configurationWithPointSize:16
            weight:UIFontWeightSemibold];
    [close setImage:[[UIImage systemImageNamed:@"xmark"]
        imageByApplyingSymbolConfiguration:closeCfg]
        forState:UIControlStateNormal];
    close.tintColor = [UIColor whiteColor];
    close.backgroundColor = [[UIColor whiteColor]
        colorWithAlphaComponent:0.08];
    close.layer.cornerRadius = 18;
    [close addTarget:self action:@selector(handlePanelCloseTap)
        forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:close];
    // Native create-playlist plus, left of close.
    UIButton *plus = [UIButton buttonWithType:UIButtonTypeSystem];
    plus.tag = 8225;
    [plus setImage:[[UIImage systemImageNamed:@"plus"]
        imageByApplyingSymbolConfiguration:
            [UIImageSymbolConfiguration
                configurationWithPointSize:20
                weight:UIImageSymbolWeightSemibold]]
        forState:UIControlStateNormal];
    plus.tintColor = [UIColor whiteColor];
    plus.backgroundColor = [[UIColor whiteColor]
        colorWithAlphaComponent:0.08];
    plus.layer.cornerRadius = 18;
    [plus addTarget:self action:@selector(handlePanelCreateTap)
        forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:plus];
    UITextField *search = [[UITextField alloc] init];
    search.tag = 8224;
    search.placeholder = @"搜索歌单";
    search.textColor = [UIColor whiteColor];
    search.tintColor = [UIColor whiteColor];
    search.backgroundColor = [[UIColor blackColor]
        colorWithAlphaComponent:0.18];
    search.layer.cornerRadius = 22;
    UIImageView *mag = [[UIImageView alloc]
        initWithFrame:CGRectMake(0, 0, 36, 20)];
    mag.image = [UIImage systemImageNamed:@"magnifyingglass"];
    mag.tintColor = [[UIColor whiteColor]
        colorWithAlphaComponent:0.6];
    mag.contentMode = UIViewContentModeCenter;
    search.leftView = mag;
    search.leftViewMode = UITextFieldViewModeAlways;
    search.clearButtonMode = UITextFieldViewModeWhileEditing;
    search.attributedPlaceholder = [[NSAttributedString alloc]
        initWithString:@"搜索歌单" attributes:@{
            NSForegroundColorAttributeName:
                [[UIColor whiteColor] colorWithAlphaComponent:0.6]}];
    search.returnKeyType = UIReturnKeySearch;
    search.delegate = self;
    [search addTarget:self action:@selector(handlePanelSearch:)
        forControlEvents:UIControlEventEditingChanged];
    [panel addSubview:search];
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.tag = 8230;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [panel addSubview:scroll];
    [root addSubview:panel];
    self.panelView = panel;
    return panel;
}

- (void)layoutPanel {
    if (!self.panelView || !self.panelMode) return;
    UIView *root = self.playerVC.view;
    UIView *panel = self.panelView;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    if (width <= 0) return;
    // Track changed under an open panel: native follows the new
    // track (playlistTrack / comments store recreated).
    NSInteger trackID = [self currentTrackID];
    if (trackID != 0 && trackID != self.panelTrackID) {
        self.panelTrackID = trackID;
        self.panelMatches = [NSMutableDictionary dictionary];
        self.panelMatchMissing = [NSMutableSet set];
        if (self.panelMode == 2) {
            self.commentsOffset = 0;
            self.commentsBefore = 0;
            self.commentsHasMore = NO;
            self.commentsSourceID = 0;
            self.commentsRows = [NSMutableArray array];
            self.commentsProvider = [self ownProvider];
            self.commentsProviders = [YZBridge
                commentProviders:YZAggregateMode()
                pluginManager:YZPluginManager()
                ownProvider:self.commentsProvider];
            self.commentsUnavailable = NO;
        }
        [self buildPanelContent];
    }
    CGFloat safeTop = root.safeAreaInsets.top;
    CGFloat safeBottom = root.window
        ? root.window.safeAreaInsets.bottom : root.safeAreaInsets.bottom;
    CGFloat inset = 24;
    // Same geometry refreshPlayer uses for the fixed frame:
    // panel ends where the title row begins, never over it.
    CGFloat barTop = height - YZBarBottomWhitespace(safeBottom) -
        width * 0.15;
    CGFloat titleRowY = barTop - 18 - 62;
    panel.frame = CGRectMake(0, 0, width, titleRowY);
    CGFloat titleY = safeTop + 56;
    UILabel *panelTitle = [panel viewWithTag:8220];
    panelTitle.frame = CGRectMake(inset, titleY, 180, 28);
    panelTitle.text = self.panelMode == 1 ? @"收藏到歌单"
        : self.panelMode == 2 ? @"歌曲评论" : @"待播清单";
    UILabel *panelSub = [panel viewWithTag:8221];
    panelSub.frame = CGRectMake(inset, titleY + 28, 180, 18);
    UISegmentedControl *sort = [panel viewWithTag:8222];
    sort.frame = CGRectMake(width - inset - 164, titleY, 164, 32);
    sort.hidden = self.panelMode != 2;
    sort.enabled = !self.commentsUnavailable;
    sort.selectedSegmentIndex = self.commentsLatest ? 1 : 0;
    UIButton *close = [panel viewWithTag:8223];
    close.frame = CGRectMake(width - inset - 36, titleY - 2, 36, 36);
    close.hidden = self.panelMode != 1;
    UIButton *plus = [panel viewWithTag:8225];
    plus.frame = CGRectMake(width - inset - 36 - 44, titleY - 2, 36, 36);
    plus.hidden = self.panelMode != 1 || !gCreatePlaylistSym;
    panelSub.hidden = self.panelMode == 3 ? NO
        : !(self.panelMode == 1 && self.panelError.length);
    if (self.panelMode == 1 && self.panelError.length) {
        panelSub.text = self.panelError;
        panelSub.frame = CGRectMake(inset, titleY + 28,
                                    width - inset * 2, 18);
    }
    UITextField *search = [panel viewWithTag:8224];
    CGFloat scrollTop = titleY + 44;
    search.hidden = self.panelMode != 1;
    if (self.panelMode == 1) {
        search.frame = CGRectMake(inset, scrollTop,
                                  width - inset * 2, 44);
        scrollTop += 56;
    }
    if (self.panelMode == 3) scrollTop = titleY + 52;
    UIScrollView *scroll = [panel viewWithTag:8230];
    scroll.frame = CGRectMake(0, scrollTop, width,
                              MAX(0, titleRowY - scrollTop - 8));
    [root bringSubviewToFront:panel];
    // Magnifier keeps its fixed corner above the panel region.
    UIView *searchButton = [root viewWithTag:8095];
    if (searchButton) [root bringSubviewToFront:searchButton];
}

- (void)panelLoadImage:(NSString *)url into:(UIImageView *)view {
    if (!url.length) return;
    NSString *key = url;
    objc_setAssociatedObject(view, "yzImgURL", key,
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIImage *cached = self.coverCache[key];
    if (cached) { view.image = cached; return; }
    __weak UIImageView *weakView = view;
    [[[NSURLSession sharedSession]
        dataTaskWithURL:[NSURL URLWithString:url]
        completionHandler:^(NSData *data, NSURLResponse *resp,
                            NSError *err) {
        if (!data) return;
        UIImage *image = [UIImage imageWithData:data];
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.coverCache)
                self.coverCache = [NSMutableDictionary dictionary];
            self.coverCache[key] = image;
            UIImageView *v = weakView;
            if (v && [objc_getAssociatedObject(v, "yzImgURL")
                          isEqual:key])
                v.image = image;
        });
    }] resume];
}

- (UILabel *)panelLabel:(NSString *)text size:(CGFloat)size
                 weight:(UIFontWeight)weight alpha:(CGFloat)alpha {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = [[UIColor whiteColor]
        colorWithAlphaComponent:alpha];
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

- (void)buildPanelContent {
    UIView *panel = [self ensurePanel];
    UIScrollView *scroll = [panel viewWithTag:8230];
    for (UIView *sub in [scroll.subviews copy])
        [sub removeFromSuperview];
    scroll.contentOffset = CGPointZero;
    if (self.panelMode == 1) [self buildFavoritePanel:scroll];
    else if (self.panelMode == 2) [self buildCommentsPanel:scroll];
    else if (self.panelMode == 3) [self buildQueuePanel:scroll];
    [self layoutPanel];
}

- (void)buildFavoritePanel:(UIScrollView *)scroll {
    id account = YZAccountStore();
    NSInteger trackID = [self currentTrackID];
    CGFloat width = self.playerVC.view.bounds.size.width;
    CGFloat inset = 24;
    CGFloat y = 4;
    NSString *query = self.panelQuery ?: @"";
    NSString *own = [self ownProvider];
    NSArray<NSDictionary *> *sections = account
        ? [YZBridge favoriteSections:account
                           aggregate:YZAggregateMode()
                       pluginManager:YZPluginManager()
                         ownProvider:own] : @[];
    NSUInteger totalLists = 0;
    for (NSDictionary *section in sections)
        totalLists += [section[@"playlists"] count];
    YZLog(@"favorite panel track=%ld own=%@ sections=%lu lists=%lu",
          (long)trackID, own,
          (unsigned long)sections.count, (unsigned long)totalLists);
    for (NSDictionary *section in sections)
        YZLog(@"favorite section provider=%@ lists=%lu liked=%@ "
              @"features=%@", section[@"provider"],
              (unsigned long)[section[@"playlists"] count],
              section[@"liked"] ? @"yes" : @"no",
              section[@"features"]);
    if (self.panelCreating) {
        NSString *activeName = @"";
        NSDictionary *info = account
            ? [YZBridge favoriteInfo:account] : @{};
        activeName = [self providerDisplayName:info[@"provider"]];
        UILabel *cap = [self panelLabel:
            [NSString stringWithFormat:@"在%@新建歌单", activeName]
            size:13 weight:UIFontWeightSemibold alpha:0.6];
        cap.frame = CGRectMake(inset, y, width - inset * 2, 18);
        [scroll addSubview:cap];
        y += 22;
        UITextField *name = [[UITextField alloc]
            initWithFrame:CGRectMake(inset, y, width - inset * 2 - 96, 44)];
        name.tag = 8240;
        name.placeholder = @"歌单名称";
        name.textColor = [UIColor whiteColor];
        name.tintColor = [UIColor whiteColor];
        name.font = [UIFont systemFontOfSize:16
            weight:UIFontWeightSemibold];
        name.delegate = self;
        name.returnKeyType = UIReturnKeyDone;
        [scroll addSubview:name];
        UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
        cancel.frame = CGRectMake(width - inset - 88, y, 44, 44);
        [cancel setImage:[UIImage systemImageNamed:@"xmark"]
            forState:UIControlStateNormal];
        cancel.tintColor = [UIColor whiteColor];
        [cancel addTarget:self action:@selector(handlePanelCreateCancel)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:cancel];
        UIButton *confirm = [UIButton buttonWithType:UIButtonTypeSystem];
        confirm.frame = CGRectMake(width - inset - 44, y, 44, 44);
        [confirm setImage:[UIImage systemImageNamed:@"checkmark"]
            forState:UIControlStateNormal];
        confirm.tintColor = [UIColor whiteColor];
        [confirm addTarget:self action:@selector(handlePanelCreateConfirm)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:confirm];
        y += 52;
        UIView *sep = [[UIView alloc] initWithFrame:
            CGRectMake(inset, y, width - inset * 2, 0.5)];
        sep.backgroundColor = [[UIColor whiteColor]
            colorWithAlphaComponent:0.08];
        [scroll addSubview:sep];
        y += 8;
        [name becomeFirstResponder];
    }
    if (sections.count == 0) {
        UILabel *empty = [self panelLabel:
            @"登录音乐平台后即可收藏歌曲"
            size:15 weight:UIFontWeightRegular alpha:0.6];
        empty.frame = CGRectMake(inset, 40, width - inset * 2, 24);
        empty.textAlignment = NSTextAlignmentCenter;
        [scroll addSubview:empty];
        scroll.contentSize = CGSizeMake(width, 120);
        return;
    }
    BOOL showsHeaders = sections.count > 1 ||
        ![sections.firstObject[@"provider"] isEqualToString:own];
    for (NSDictionary *section in sections) {
        NSString *provider = section[@"provider"] ?: @"";
        NSDictionary *likedRow = section[@"liked"];
        NSString *likedName = likedRow[@"name"] ?: @"我喜欢的音乐";
        NSArray<NSDictionary *> *playlists =
            section[@"playlists"] ?: @[];
        NSMutableArray<NSDictionary *> *shownLists =
            [NSMutableArray array];
        for (NSDictionary *playlist in playlists) {
            NSString *name = playlist[@"name"] ?: @"";
            if (!query.length ||
                [name rangeOfString:query
                    options:NSCaseInsensitiveSearch].location !=
                    NSNotFound)
                [shownLists addObject:playlist];
        }
        BOOL showsLiked = !query.length ||
            [likedName rangeOfString:query
                options:NSCaseInsensitiveSearch].location !=
                NSNotFound;
        if (query.length && !showsLiked && shownLists.count == 0)
            continue;
        if (showsHeaders) {
            NSString *status = @"";
            if (![provider isEqualToString:own]) {
                status = [self.panelMatchMissing containsObject:provider]
                    ? @"未找到这首歌"
                    : self.panelMatches[provider]
                        ? @"已匹配到同一首歌" : @"";
            }
            UILabel *header = [self panelLabel:
                status.length
                    ? [NSString stringWithFormat:@"%@  %@",
                        section[@"name"] ?: provider, status]
                    : (section[@"name"] ?: provider)
                size:14 weight:UIFontWeightSemibold alpha:0.85];
            header.frame = CGRectMake(inset, y + 10,
                                      width - inset * 2, 20);
            [scroll addSubview:header];
            y += 38;
        }
        if (showsLiked) {
            NSNumber *target = [provider isEqualToString:own]
                ? @(trackID) : self.panelMatches[provider];
            BOOL liked = target && account &&
                [YZBridge isLikedAny:account
                           aggregate:YZAggregateMode()
                             trackID:target.integerValue];
            NSString *detail = likedRow
                ? [NSString stringWithFormat:@"%@ 首%@",
                    likedRow[@"count"] ?: @0,
                    liked ? @" · 已包含这首歌" : @""]
                : (liked ? @"红心歌曲 · 已包含这首歌" : @"红心歌曲");
            UIButton *row = [self panelRowY:y width:width
                name:likedName detail:detail
                pic:likedRow[@"pic"] heart:!likedRow checked:liked];
            objc_setAssociatedObject(row, "yzProvider", provider,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [row addTarget:self action:@selector(handleLikedRowTap:)
                forControlEvents:UIControlEventTouchUpInside];
            [scroll addSubview:row];
            y += 64;
        }
        for (NSDictionary *playlist in shownLists) {
            UIButton *row = [self panelRowY:y width:width
                name:playlist[@"name"] ?: @""
                detail:[NSString stringWithFormat:@"%@ 首",
                    playlist[@"count"] ?: @0]
                pic:playlist[@"pic"] heart:NO checked:NO];
            objc_setAssociatedObject(row, "yzPlaylistID",
                playlist[@"id"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(row, "yzPlaylistName",
                playlist[@"name"] ?: @"",
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(row, "yzProvider", provider,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [row addTarget:self action:@selector(handlePlaylistRowTap:)
                forControlEvents:UIControlEventTouchUpInside];
            [scroll addSubview:row];
            y += 64;
        }
        if (!query.length && playlists.count == 0 &&
            !showsHeaders && !self.panelCreating) {
            UILabel *empty = [self panelLabel:@"还没有创建歌单"
                size:15 weight:UIFontWeightRegular alpha:0.6];
            empty.frame = CGRectMake(inset, y + 36,
                                     width - inset * 2, 24);
            empty.textAlignment = NSTextAlignmentCenter;
            [scroll addSubview:empty];
            y += 100;
        }
    }
    scroll.contentSize = CGSizeMake(width, y + 20);
}

- (void)handlePanelCreateTap {
    self.panelCreating = YES;
    [self buildPanelContent];
}
- (void)handlePanelCreateCancel {
    self.panelCreating = NO;
    [self buildPanelContent];
}
- (void)handlePanelCreateConfirm {
    if (self.panelSaving) return;
    UITextField *name = [[self.panelView viewWithTag:8230]
        viewWithTag:8240];
    NSString *title = [name.text
        stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!title.length) {
        self.panelError = @"请输入歌单名称";
        [self layoutPanel];
        return;
    }
    YZResolveNative();
    if (!gCreatePlaylistSym) {
        self.panelError = @"新建歌单不可用";
        [self layoutPanel];
        return;
    }
    self.panelSaving = YES;
    id account0 = YZAccountStore();
    NSDictionary *info0 = account0
        ? [YZBridge favoriteInfo:account0] : @{};
    NSString *active0 = info0[@"provider"] ?: [self ownProvider];
    [YZBridge createPlaylistWithName:title
        provider:active0
        pluginManager:YZPluginManager()
        fnPointer:(NSUInteger)gCreatePlaylistSym
        completion:^(NSInteger playlistID, NSString *error) {
        YZLog(@"createPlaylist id=%ld error=%@",
              (long)playlistID, error);
        if (!playlistID) {
            self.panelSaving = NO;
            self.panelError = [NSString stringWithFormat:
                @"收藏失败：%@", error ?: @"未能创建歌单"];
            [self layoutPanel];
            return;
        }
        id account = YZAccountStore();
        NSDictionary *info = account
            ? [YZBridge favoriteInfo:account] : @{};
        NSString *active = info[@"provider"] ?: [self ownProvider];
        [self resolveTargetForProvider:active
            completion:^(NSInteger targetID, NSString *error) {
            if (!targetID) {
                self.panelSaving = NO;
                self.panelError = error;
                [self layoutPanel];
                return;
            }
            [self saveTrack:targetID toPlaylist:playlistID
                       name:title provider:active];
        }];
    }];
}

/// Native save: close only after the add succeeds; failure
/// stays on the panel with the error visible.
- (void)saveTrack:(NSInteger)trackID toPlaylist:(NSInteger)playlistID
             name:(NSString *)name provider:(NSString *)provider {
    if (!gPlaylistTracksSym) {
        self.panelSaving = NO;
        self.panelError = @"收藏不可用";
        [self layoutPanel];
        return;
    }
    NSInteger generation = ++self.panelSaveGeneration;
    YZLog(@"addToPlaylist start track=%ld playlist=%ld",
          (long)trackID, (long)playlistID);
    [YZBridge addToPlaylistTrackID:trackID
        playlistID:playlistID
        provider:provider
        pluginManager:YZPluginManager()
        fnPointer:(NSUInteger)gPlaylistTracksSym
        completion:^(BOOL ok, NSString *error) {
        YZLog(@"addToPlaylist ok=%d error=%@", ok, error);
        if (self.panelSaveGeneration != generation) return;
        self.panelSaving = NO;
        if (ok) {
            self.panelCreating = NO;
            [self handlePanelCloseTap];
        } else {
            self.panelError = [NSString stringWithFormat:
                @"收藏失败：%@", error ?: @"未知错误"];
            [self layoutPanel];
        }
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!self.panelSaving ||
            self.panelSaveGeneration != generation) return;
        self.panelSaveGeneration++;
        self.panelSaving = NO;
        self.panelError = @"收藏超时，请重试";
        YZLog(@"addToPlaylist timeout track=%ld playlist=%ld",
              (long)trackID, (long)playlistID);
        [self layoutPanel];
    });
}

- (UIButton *)panelRowY:(CGFloat)y width:(CGFloat)width
                   name:(NSString *)name detail:(NSString *)detail
                    pic:(NSString *)pic heart:(BOOL)heart
                checked:(BOOL)checked {
    CGFloat inset = 24;
    UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
    row.frame = CGRectMake(0, y, width, 64);
    UIImageView *art = [[UIImageView alloc]
        initWithFrame:CGRectMake(inset, 8, 48, 48)];
    art.contentMode = UIViewContentModeScaleAspectFill;
    art.clipsToBounds = YES;
    art.layer.cornerRadius = 9;
    art.layer.cornerCurve = kCACornerCurveContinuous;
    art.backgroundColor = heart
        ? [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1]
        : [[UIColor whiteColor] colorWithAlphaComponent:0.12];
    art.userInteractionEnabled = NO;
    if (heart) {
        UIImageView *icon = [[UIImageView alloc]
            initWithFrame:art.bounds];
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration configurationWithPointSize:22
                weight:UIFontWeightRegular];
        icon.image = [[UIImage systemImageNamed:@"heart.fill"]
            imageByApplyingSymbolConfiguration:cfg];
        icon.tintColor = [UIColor whiteColor];
        icon.contentMode = UIViewContentModeCenter;
        [art addSubview:icon];
    } else {
        [self panelLoadImage:pic into:art];
    }
    [row addSubview:art];
    UILabel *nameLabel = [self panelLabel:name size:16
        weight:UIFontWeightSemibold alpha:1];
    nameLabel.frame = CGRectMake(inset + 62, 12,
                                 width - inset * 2 - 62 - 50, 22);
    [row addSubview:nameLabel];
    UILabel *detailLabel = [self panelLabel:detail size:13
        weight:UIFontWeightRegular alpha:0.6];
    detailLabel.frame = CGRectMake(inset + 62, 36,
                                   width - inset * 2 - 62 - 50, 18);
    [row addSubview:detailLabel];
    if (checked) {
        UIImageView *check = [[UIImageView alloc] initWithFrame:
            CGRectMake(width - inset - 44, 10, 44, 44)];
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration configurationWithPointSize:25
                weight:UIFontWeightRegular];
        check.image = [[UIImage systemImageNamed:
            @"checkmark.circle.fill"]
            imageByApplyingSymbolConfiguration:cfg];
        check.tintColor = [UIColor colorWithRed:0.925 green:0.286
                                           blue:0.286 alpha:1];
        check.contentMode = UIViewContentModeCenter;
        [row addSubview:check];
    }
    UIView *sep = [[UIView alloc] initWithFrame:
        CGRectMake(inset, 63.5, width - inset * 2, 0.5)];
    sep.backgroundColor = [[UIColor whiteColor]
        colorWithAlphaComponent:0.08];
    sep.userInteractionEnabled = NO;
    [row addSubview:sep];
    return row;
}

- (void)handlePanelSearch:(UITextField *)field {
    self.panelQuery = field.text ?: @"";
    if (self.panelMode == 1) {
        UIScrollView *scroll = [self.panelView viewWithTag:8230];
        for (UIView *sub in [scroll.subviews copy])
            [sub removeFromSuperview];
        [self buildFavoritePanel:scroll];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)handleLikedRowTap:(UIButton *)row {
    if (self.panelSaving) return;
    YZResolveNative();
    id account = YZAccountStore();
    NSString *provider =
        objc_getAssociatedObject(row, "yzProvider") ?: [self ownProvider];
    if (!account || !gToggleLikeSym) {
        self.panelError = @"收藏不可用";
        [self layoutPanel];
        return;
    }
    self.panelSaving = YES;
    [self resolveTargetForProvider:provider
        completion:^(NSInteger trackID, NSString *error) {
        if (!trackID) {
            self.panelSaving = NO;
            self.panelError = error;
            [self layoutPanel];
            if (self.panelMode == 1) [self buildPanelContent];
            return;
        }
        BOOL wasLiked = [YZBridge isLikedAny:account
                                   aggregate:YZAggregateMode()
                                     trackID:trackID];
        YZLog(@"liked row tap provider=%@ track=%ld was=%d",
              provider, (long)trackID, wasLiked);
        NSInteger generation = ++self.panelSaveGeneration;
        [YZBridge toggleLike:account trackID:trackID
                   fnPointer:(NSUInteger)gToggleLikeSym
                  completion:^{
            if (self.panelSaveGeneration != generation) return;
            self.panelSaving = NO;
            BOOL nowLiked = [YZBridge isLikedAny:account
                                       aggregate:YZAggregateMode()
                                         trackID:trackID];
            YZLog(@"toggleLike done track=%ld liked=%d",
                  (long)trackID, nowLiked);
            if ([provider isEqualToString:[self ownProvider]]) {
                self.likedTrackID = trackID;
                self.likedOptimistic = nowLiked;
                [self refreshFavoriteButton];
            }
            if (nowLiked != wasLiked) [self handlePanelCloseTap];
            else if (self.panelMode == 1) [self buildPanelContent];
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(20 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!self.panelSaving ||
                self.panelSaveGeneration != generation) return;
            self.panelSaveGeneration++;
            self.panelSaving = NO;
            self.panelError = @"收藏超时，请重试";
            YZLog(@"toggleLike timeout track=%ld", (long)trackID);
            [self layoutPanel];
        });
    }];
}

- (void)handlePlaylistRowTap:(UIButton *)row {
    if (self.panelSaving) return;
    YZResolveNative();
    NSInteger playlistID =
        [objc_getAssociatedObject(row, "yzPlaylistID") integerValue];
    NSString *name = objc_getAssociatedObject(row, "yzPlaylistName");
    NSString *provider =
        objc_getAssociatedObject(row, "yzProvider") ?: [self ownProvider];
    YZLog(@"playlist row tap provider=%@ playlist=%ld sym=%p",
          provider, (long)playlistID, (void *)gPlaylistTracksSym);
    self.panelSaving = YES;
    [self resolveTargetForProvider:provider
        completion:^(NSInteger trackID, NSString *error) {
        if (!trackID) {
            self.panelSaving = NO;
            self.panelError = error;
            [self layoutPanel];
            if (self.panelMode == 1) [self buildPanelContent];
            return;
        }
        [self saveTrack:trackID toPlaylist:playlistID name:name
               provider:provider];
    }];
}

- (void)handleCommentSort:(UISegmentedControl *)sort {
    BOOL latest = sort.selectedSegmentIndex == 1;
    if (latest == self.commentsLatest) return;  // native select()
    self.commentsLatest = latest;
    self.commentsOffset = 0;
    self.commentsBefore = 0;
    self.commentsHasMore = NO;
    self.commentsRows = [NSMutableArray array];
    if (self.panelMode == 2) [self buildPanelContent];
}
- (void)handleCommentsReload {
    self.commentsOffset = 0;
    self.commentsBefore = 0;
    self.commentsHasMore = NO;
    self.commentsRows = [NSMutableArray array];
    if (self.panelMode == 2) [self buildPanelContent];
}
- (void)handleCommentsLoadMore {
    if (!self.commentsHasMore || self.panelMode != 2) return;
    UIScrollView *scroll = [self.panelView viewWithTag:8230];
    if (!scroll) return;
    [self loadCommentsTrackID:self.commentsSourceID
                     provider:self.commentsProvider
                       scroll:scroll
                   panelTrack:self.panelTrackID];
}

- (CGFloat)addCommentProviderChips:(UIScrollView *)scroll
                             width:(CGFloat)width {
    if (self.commentsProviders.count <= 1) return 0;
    CGFloat x = 24;
    CGFloat y = 2;
    for (NSDictionary *info in self.commentsProviders) {
        NSString *provider = info[@"provider"] ?: @"";
        NSString *name = info[@"name"] ?: provider;
        BOOL selected = [provider isEqualToString:self.commentsProvider];
        BOOL missing = [self.panelMatchMissing containsObject:provider];
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
        CGFloat chipWidth = MAX(52,
            [name sizeWithAttributes:@{NSFontAttributeName:
                [UIFont systemFontOfSize:13
                    weight:UIFontWeightSemibold]}].width + 24);
        if (x + chipWidth > width - 24) { x = 24; y += 44; }
        chip.frame = CGRectMake(x, y, chipWidth, 36);
        [chip setTitle:name forState:UIControlStateNormal];
        chip.titleLabel.font = [UIFont systemFontOfSize:13
            weight:UIFontWeightSemibold];
        [chip setTitleColor:[[UIColor whiteColor]
            colorWithAlphaComponent:selected ? 1 : missing ? 0.25 : 0.55]
            forState:UIControlStateNormal];
        chip.backgroundColor = selected
            ? [[UIColor whiteColor] colorWithAlphaComponent:0.18]
            : [UIColor clearColor];
        chip.layer.cornerRadius = 18;
        chip.layer.cornerCurve = kCACornerCurveContinuous;
        chip.enabled = !missing || selected;
        objc_setAssociatedObject(chip, "yzProvider", provider,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [chip addTarget:self action:@selector(handleCommentProviderTap:)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:chip];
        x += chipWidth + 8;
    }
    return y + 44;
}

- (void)handleCommentProviderTap:(UIButton *)chip {
    NSString *provider = objc_getAssociatedObject(chip, "yzProvider");
    if (!provider.length ||
        [provider isEqualToString:self.commentsProvider]) return;
    self.commentsProvider = provider;
    self.commentsOffset = 0;
    self.commentsBefore = 0;
    self.commentsHasMore = NO;
    self.commentsSourceID = 0;
    self.commentsRows = [NSMutableArray array];
    self.panelError = nil;
    [self buildPanelContent];
}


/// Native creates SongCommentsStore on tap and reloads then;
/// comments are not loaded with the song. Prefetch the own
/// platform's hot page on track change (player open) so the
/// tap renders instantly, like the native switch feels.
- (void)prefetchCommentsIfNeeded {
    YZResolveNative();
    NSInteger trackID = [self currentTrackID];
    if (trackID == 0 || !gSongCommentsSym || !gCatalogSongSym ||
        trackID == self.commentsPrefetchTrackID ||
        trackID == self.commentsCacheTrackID) return;
    self.commentsPrefetchTrackID = trackID;
    NSString *provider = [self ownProvider];
    YZLog(@"comments prefetch track=%ld provider=%@",
          (long)trackID, provider);
    [YZBridge loadCommentsWithTrackID:trackID
        provider:provider
        pluginManager:YZPluginManager()
        catalog:YZCatalogStore()
        songFnPointer:(NSUInteger)gCatalogSongSym
        latest:NO offset:0 before:0
        fnPointer:(NSUInteger)gSongCommentsSym
        completion:^(NSArray<NSDictionary *> *rows, NSString *error,
                     BOOL hasMore, NSInteger incoming, double lastTime) {
        YZLog(@"comments prefetch done track=%ld rows=%lu error=%@",
              (long)trackID, (unsigned long)rows.count, error);
        // Keep the track marked: retrying every refresh tick
        // would hammer a platform without comments. Tapping
        // the panel still loads (and shows the native error).
        if (error) return;
        self.commentsCacheTrackID = trackID;
        self.commentsCacheProvider = provider;
        self.commentsCacheRows = rows;
        self.commentsCacheHasMore = hasMore;
        self.commentsCacheIncoming = incoming;
        self.commentsCacheLastTime = lastTime;
        // Panel already open on this track waiting: render now.
        if (self.panelMode == 2 && self.panelTrackID == trackID &&
            !self.commentsLatest &&
            [self.commentsProvider isEqualToString:provider] &&
            self.commentsRows.count == 0) {
            [self buildPanelContent];
        }
    }];
}

- (void)buildCommentsPanel:(UIScrollView *)scroll {
    YZResolveNative();
    NSInteger trackID = [self currentTrackID];
    CGFloat width = self.playerVC.view.bounds.size.width;
    CGFloat inset = 24;
    if (!self.commentsProvider.length) {
        self.commentsProvider = [self ownProvider];
        self.commentsProviders = [YZBridge
            commentProviders:YZAggregateMode()
            pluginManager:YZPluginManager()
            ownProvider:self.commentsProvider];
    }
    CGFloat chipsHeight = [self addCommentProviderChips:scroll
                                                  width:width];
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:
            UIActivityIndicatorViewStyleMedium];
    spinner.color = [UIColor whiteColor];
    spinner.center = CGPointMake(width / 2, chipsHeight + 70);
    [spinner startAnimating];
    [scroll addSubview:spinner];
    UILabel *loading = [self panelLabel:@"" size:15
        weight:UIFontWeightRegular alpha:0.6];
    loading.frame = CGRectMake(inset, chipsHeight + 40,
                               width - inset * 2, 48);
    loading.numberOfLines = 0;
    loading.textAlignment = NSTextAlignmentCenter;
    [scroll addSubview:loading];
    scroll.contentSize = CGSizeMake(width, chipsHeight + 140);
    YZLog(@"comments panel track=%ld own=%@ provider=%@ "
          @"providers=%@ latest=%d sym=%p",
          (long)trackID, [self ownProvider], self.commentsProvider,
          self.commentsProviders,
          self.commentsLatest, (void *)gSongCommentsSym);
    if (trackID == 0 || !gSongCommentsSym || !gCatalogSongSym ||
        !YZPluginManager() || !YZCatalogStore()) {
        [spinner stopAnimating];
        loading.text = @"当前音乐平台暂不支持此功能";
        return;
    }
    // Prefetched hot page for this track/platform: render now.
    if (!self.commentsLatest && self.commentsOffset == 0 &&
        self.commentsCacheTrackID == trackID &&
        [self.commentsCacheProvider
            isEqualToString:self.commentsProvider] &&
        self.commentsCacheRows) {
        self.commentsRows = [self.commentsCacheRows mutableCopy];
        self.commentsOffset = self.commentsCacheIncoming;
        self.commentsBefore = self.commentsOffset >= 5000
            ? self.commentsCacheLastTime : 0;
        self.commentsHasMore = self.commentsCacheHasMore;
        self.commentsSourceID = trackID;
        self.commentsUnavailable = NO;
        YZLog(@"comments cache hit track=%ld rows=%lu",
              (long)trackID,
              (unsigned long)self.commentsRows.count);
        [self renderCommentsRows:self.commentsRows error:nil
                          scroll:scroll width:width];
        return;
    }
    NSInteger generation = ++self.commentsLoadGeneration;
    [self loadCommentsProvider:self.commentsProvider
                        scroll:scroll panelTrack:trackID];
    // Watchdog: never leave a blank panel on a hung load.
    __weak UIScrollView *weakScroll = scroll;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.panelMode != 2 || self.panelTrackID != trackID ||
            self.commentsLoadGeneration != generation ||
            self.commentsRows.count) return;
        UIScrollView *s = weakScroll;
        if (!s) return;
        YZLog(@"comments load timeout track=%ld provider=%@",
              (long)trackID, self.commentsProvider);
        [self renderCommentsRows:@[]
                           error:@"评论加载超时"
                          scroll:s width:width];
    });
}

/// Native SongCommentsStore: defaults to the track's own
/// platform and STAYS there -- no auto-advance. A platform
/// without the song shows "X没有找到这首歌" (isUnavailable, no
/// reload button); switching platforms is the user's tap on
/// the platform bar (native select(platform:)).
- (void)loadCommentsProvider:(NSString *)provider
                      scroll:(UIScrollView *)scroll
                  panelTrack:(NSInteger)panelTrack {
    CGFloat width = self.playerVC.view.bounds.size.width;
    __weak UIScrollView *weakScroll = scroll;
    [self resolveTargetForProvider:provider
        completion:^(NSInteger targetID, NSString *error) {
        if (self.panelMode != 2 ||
            self.panelTrackID != panelTrack) return;
        UIScrollView *scroll2 = weakScroll;
        if (!scroll2) return;
        if (!targetID) {
            self.commentsUnavailable = YES;
            [self renderCommentsRows:@[] error:error
                              scroll:scroll2 width:width];
            return;
        }
        self.commentsUnavailable = NO;
        [self loadCommentsTrackID:targetID provider:provider
                           scroll:scroll2
                       panelTrack:panelTrack];
    }];
}

- (void)loadCommentsTrackID:(NSInteger)trackID
                   provider:(NSString *)provider
                     scroll:(UIScrollView *)scroll
                 panelTrack:(NSInteger)panelTrack {
    CGFloat width = self.playerVC.view.bounds.size.width;
    __weak UIScrollView *weakScroll = scroll;
    [YZBridge loadCommentsWithTrackID:trackID
        provider:provider
        pluginManager:YZPluginManager()
        catalog:YZCatalogStore()
        songFnPointer:(NSUInteger)gCatalogSongSym
        latest:self.commentsLatest
        offset:self.commentsOffset
        before:self.commentsBefore
        fnPointer:(NSUInteger)gSongCommentsSym
        completion:^(NSArray<NSDictionary *> *rows, NSString *error,
                     BOOL hasMore, NSInteger incoming, double lastTime) {
        YZLog(@"comments loaded provider=%@ track=%ld rows=%lu "
              @"error=%@ hasMore=%d incoming=%ld",
              provider, (long)trackID, (unsigned long)rows.count,
              error, hasMore, (long)incoming);
        if (self.panelMode != 2 ||
            self.panelTrackID != panelTrack) return;
        UIScrollView *scroll = weakScroll;
        if (!scroll) return;
        if (!error) {
            self.commentsSourceID = trackID;
            NSMutableSet *seen = [NSMutableSet set];
            for (NSDictionary *old in self.commentsRows)
                [seen addObject:old[@"id"] ?: @0];
            for (NSDictionary *row in rows)
                if (![seen containsObject:row[@"id"] ?: @0])
                    [self.commentsRows addObject:row];
            self.commentsOffset += incoming;
            self.commentsBefore = self.commentsOffset >= 5000
                ? lastTime : 0;
            self.commentsHasMore = hasMore;
        }
        [self renderCommentsRows:self.commentsRows error:error
                          scroll:scroll width:width];
    }];
}

- (void)renderCommentsRows:(NSArray<NSDictionary *> *)rows
                     error:(NSString *)error
                    scroll:(UIScrollView *)scroll
                     width:(CGFloat)width {
    CGFloat inset = 24;
    for (UIView *sub in [scroll.subviews copy])
        [sub removeFromSuperview];
    CGFloat y = 12;
    if (rows.count == 0) {
        UILabel *empty = [self panelLabel:
            error ?: @"还没有评论，来说说你的感受吧"
            size:15 weight:UIFontWeightRegular alpha:0.6];
        empty.frame = CGRectMake(inset, 40,
                                 width - inset * 2, 48);
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        [scroll addSubview:empty];
        y = 100;
        if (error && !self.commentsUnavailable) {
            UIButton *reload = [UIButton
                buttonWithType:UIButtonTypeSystem];
            [reload setTitle:@"重新加载"
                forState:UIControlStateNormal];
            reload.tintColor = [UIColor whiteColor];
            reload.frame = CGRectMake(width / 2 - 60, y, 120, 44);
            [reload addTarget:self
                action:@selector(handleCommentsReload)
                forControlEvents:UIControlEventTouchUpInside];
            [scroll addSubview:reload];
            y += 54;
        }
    }
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateStyle = NSDateFormatterMediumStyle;
    fmt.timeStyle = NSDateFormatterNoStyle;
    for (NSDictionary *row in rows) {
        UIImageView *avatar = [[UIImageView alloc]
            initWithFrame:CGRectMake(inset, y, 34, 34)];
        avatar.contentMode = UIViewContentModeScaleAspectFill;
        avatar.clipsToBounds = YES;
        avatar.layer.cornerRadius = 17;
        avatar.backgroundColor = [[UIColor whiteColor]
            colorWithAlphaComponent:0.12];
        [self panelLoadImage:row[@"avatar"] into:avatar];
        [scroll addSubview:avatar];
        UILabel *name = [self panelLabel:row[@"name"] ?: @""
            size:13 weight:UIFontWeightSemibold alpha:0.7];
        name.frame = CGRectMake(inset + 46, y,
                                width - inset * 2 - 46 - 70, 18);
        [scroll addSubview:name];
        double time = [row[@"time"] doubleValue];
        UILabel *date = [self panelLabel:time > 0
            ? [fmt stringFromDate:
                [NSDate dateWithTimeIntervalSince1970:time / 1000]]
            : @"" size:11 weight:UIFontWeightRegular alpha:0.4];
        date.frame = CGRectMake(inset + 46, y + 18,
                                width - inset * 2 - 46 - 70, 15);
        [scroll addSubview:date];
        UILabel *likes = [self panelLabel:
            [NSString stringWithFormat:@"%@", row[@"likes"] ?: @0]
            size:12 weight:UIFontWeightRegular
            alpha:[row[@"liked"] boolValue] ? 1 : 0.5];
        likes.frame = CGRectMake(width - inset - 70, y, 44, 20);
        likes.textAlignment = NSTextAlignmentRight;
        [scroll addSubview:likes];
        UIImageView *thumb = [[UIImageView alloc] initWithFrame:
            CGRectMake(width - inset - 22, y + 1, 18, 18)];
        thumb.image = [UIImage systemImageNamed:
            [row[@"liked"] boolValue]
                ? @"hand.thumbsup.fill" : @"hand.thumbsup"];
        thumb.tintColor = [[UIColor whiteColor]
            colorWithAlphaComponent:
                [row[@"liked"] boolValue] ? 1 : 0.5];
        thumb.contentMode = UIViewContentModeScaleAspectFit;
        [scroll addSubview:thumb];
        y += 40;
        UILabel *content = [[UILabel alloc] init];
        content.text = row[@"content"] ?: @"";
        content.font = [UIFont systemFontOfSize:15];
        content.textColor = [[UIColor whiteColor]
            colorWithAlphaComponent:0.9];
        content.numberOfLines = 0;
        CGSize size = [content sizeThatFits:
            CGSizeMake(width - inset * 2 - 46, CGFLOAT_MAX)];
        content.frame = CGRectMake(inset + 46, y,
            width - inset * 2 - 46, size.height);
        [scroll addSubview:content];
        y += size.height + 8;
        for (NSString *reply in row[@"replies"] ?: @[]) {
            UILabel *replyLabel = [[UILabel alloc] init];
            replyLabel.text = reply;
            replyLabel.font = [UIFont systemFontOfSize:13];
            replyLabel.textColor = [[UIColor whiteColor]
                colorWithAlphaComponent:0.55];
            replyLabel.numberOfLines = 0;
            CGSize rsize = [replyLabel sizeThatFits:
                CGSizeMake(width - inset * 2 - 46 - 24,
                           CGFLOAT_MAX)];
            replyLabel.frame = CGRectMake(inset + 46 + 12, y + 8,
                width - inset * 2 - 46 - 24, rsize.height);
            UIView *replyBg = [[UIView alloc] initWithFrame:
                CGRectMake(inset + 46, y,
                    width - inset * 2 - 46, rsize.height + 16)];
            replyBg.backgroundColor = [[UIColor whiteColor]
                colorWithAlphaComponent:0.06];
            replyBg.layer.cornerRadius = 8;
            [scroll addSubview:replyBg];
            [scroll addSubview:replyLabel];
            y += rsize.height + 24;
        }
        y += 16;
    }
    if (self.commentsHasMore && rows.count) {
        UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
        [more setTitle:@"加载更多" forState:UIControlStateNormal];
        more.tintColor = [UIColor whiteColor];
        more.frame = CGRectMake(inset, y, width - inset * 2, 44);
        [more addTarget:self action:@selector(handleCommentsLoadMore)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:more];
        y += 54;
    }
    scroll.contentSize = CGSizeMake(width, y + 20);
}

- (void)buildQueuePanel:(UIScrollView *)scroll {
    id svc = YZPlayerService();
    NSArray<NSDictionary *> *rows =
        svc ? [YZBridge upcomingRows:svc] : @[];
    CGFloat width = self.playerVC.view.bounds.size.width;
    CGFloat inset = 24;
    UILabel *sub = [self.panelView viewWithTag:8221];
    sub.text = [NSString stringWithFormat:@"%lu 首歌曲",
        (unsigned long)rows.count];
    YZLog(@"queue panel rows=%lu jumpSym=%p",
          (unsigned long)rows.count, (void *)gJumpUpcoming);
    CGFloat y = 4;
    if (rows.count == 0) {
        UILabel *empty = [self panelLabel:
            [self currentTrackID] == 0
                ? @"播放队列是空的" : @"没有待播歌曲"
            size:15 weight:UIFontWeightRegular alpha:0.55];
        empty.frame = CGRectMake(inset, 40, width - inset * 2, 24);
        empty.textAlignment = NSTextAlignmentCenter;
        [scroll addSubview:empty];
        y = 100;
    }
    for (NSUInteger i = 0; i < rows.count; i++) {
        UIButton *row = [self panelRowY:y width:width
            name:rows[i][@"name"] ?: @""
            detail:rows[i][@"artist"] ?: @""
            pic:rows[i][@"pic"] heart:NO checked:NO];
        row.tag = 9000 + (NSInteger)i;
        objc_setAssociatedObject(row, "yzTrackID", rows[i][@"id"],
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addTarget:self action:@selector(handleQueueRowTap:)
            forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *lp =
            [[UILongPressGestureRecognizer alloc]
                initWithTarget:self
                action:@selector(handleQueueRowLongPress:)];
        lp.minimumPressDuration = 0.5;
        [row addGestureRecognizer:lp];
        [scroll addSubview:row];
        y += 64;
    }
    scroll.contentSize = CGSizeMake(width, y + 20);
}

/// Native queue row context menu: 从待播清单移除
/// (PlayerService.removeUpcoming(at:matching:)).
- (void)handleQueueRowLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    YZResolveNative();
    UIButton *row = (UIButton *)lp.view;
    id svc = YZPlayerService();
    NSInteger index = row.tag - 9000;
    NSInteger trackID =
        [objc_getAssociatedObject(row, "yzTrackID") integerValue];
    YZLog(@"queue row longpress index=%ld track=%ld sym=%p",
          (long)index, (long)trackID, (void *)gRemoveUpcoming);
    if (svc && gRemoveUpcoming && YZInTextSegment(gRemoveUpcoming)) {
        YZSwiftTwoInts(gRemoveUpcoming, svc, index, trackID);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.15 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            if (self.panelMode == 3) [self buildPanelContent];
        });
    }
}

- (void)handleQueueRowTap:(UIButton *)row {
    YZResolveNative();
    id svc = YZPlayerService();
    NSInteger index = row.tag - 9000;
    NSInteger trackID =
        [objc_getAssociatedObject(row, "yzTrackID") integerValue];
    YZLog(@"queue row tap index=%ld track=%ld sym=%p",
          (long)index, (long)trackID, (void *)gJumpUpcoming);
    // Native queue tap jumps and the panel stays open,
    // rows reconcile to the new upcoming list.
    if (svc && gJumpUpcoming && YZInTextSegment(gJumpUpcoming)) {
        YZSwiftTwoInts(gJumpUpcoming, svc, index, trackID);
        YZLog(@"jumpToUpcoming called index=%ld track=%ld",
              (long)index, (long)trackID);
        self.panelTrackID = [self currentTrackID];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.3 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            if (self.panelMode == 3) {
                self.panelTrackID = [self currentTrackID];
                [self buildPanelContent];
            }
        });
    }
}



/// Full-screen lyrics, QQ-simple scale (user: 36pt was too big):
/// 29pt bold, 18pt row spacing, 28pt horizontal padding, current
/// row anchored at 50% of the viewport (screen center), distance
/// future max(0.30, 0.58 - 0.055*d), karaoke wipe on the active row.
- (void)layoutFullLyrics:(UIScrollView *)full {
    [self refreshHostLyrics];
    NSString *signature = [NSString stringWithFormat:
        @"%ld|%lu|%@|%d|%.0fx%.0f",
        (long)self.hostLyricsTrackID,
        (unsigned long)self.hostLyrics.count,
        self.hostLyrics.firstObject[@"s"] ?: @"",
        [self lyricsConfirmedEmpty],
        full.bounds.size.width, full.bounds.size.height];
    CGFloat width = full.bounds.size.width;
    if (width <= 0) return;
    if (![signature isEqualToString:self.fullLyricsSig ?: @""]) {
        self.fullLyricsSig = signature;
        self.lastFullIndex = -2;
        for (UIView *sub in [full.subviews copy]) [sub removeFromSuperview];
        CGFloat fontSize = 29;
        UIFont *font = [UIFont systemFontOfSize:fontSize
            weight:UIFontWeightBold];
        CGFloat y = full.bounds.size.height * 0.60;
        if (self.hostLyrics.count == 0 &&
            [self lyricsConfirmedEmpty]) {
            UILabel *empty = [[UILabel alloc] initWithFrame:
                CGRectMake(28, y, width - 56, 48)];
            empty.text = @"暂无歌词";
            empty.textAlignment = NSTextAlignmentCenter;
            empty.textColor =
                [[UIColor whiteColor] colorWithAlphaComponent:0.6];
            empty.font = [UIFont systemFontOfSize:20
                weight:UIFontWeightSemibold];
            [full addSubview:empty];
            y += 73;
        }
        for (NSUInteger i = 0; i < self.hostLyrics.count; i++) {
            YZKaraokeLabel *label = [[YZKaraokeLabel alloc] init];
            label.tag = 8100 + (NSInteger)i;
            label.numberOfLines = 0;
            label.lineBreakMode = NSLineBreakByWordWrapping;
            label.textAlignment = NSTextAlignmentCenter;
            label.font = font;
            label.lineSpacing = 6;
            label.textColor = [UIColor whiteColor];
            label.text = self.hostLyrics[i][@"s"];
            // Measure with the same paragraph style the karaoke
            // draw uses (v1.5.48): sizeThatFits ignored the
            // wrapped subline spacing, so long lines got short
            // frames and the next row crowded/overlapped them.
            NSMutableParagraphStyle *ps =
                [[NSMutableParagraphStyle alloc] init];
            ps.alignment = NSTextAlignmentCenter;
            ps.lineBreakMode = NSLineBreakByWordWrapping;
            ps.lineSpacing = 6;
            CGFloat th = [label.text boundingRectWithSize:
                CGSizeMake(width - 56, CGFLOAT_MAX)
                options:NSStringDrawingUsesLineFragmentOrigin
                attributes:@{NSFontAttributeName: font,
                             NSParagraphStyleAttributeName: ps}
                context:nil].size.height;
            label.frame = CGRectMake(28, y, width - 56,
                MAX(ceil(th) + 4, fontSize * 1.2));
            [full addSubview:label];
            UIImageView *frost = [[UIImageView alloc] init];
            frost.tag = 20000 + (NSInteger)i;
            frost.frame = label.frame;
            frost.hidden = YES;
            frost.userInteractionEnabled = NO;
            [full addSubview:frost];
            y += label.frame.size.height + 18;
        }
        full.contentSize = CGSizeMake(width,
            y + full.bounds.size.height * 0.5);
    }
    [self updateFullLyrics:full];
}

- (void)updateFullLyrics:(UIScrollView *)full {
    if (full.hidden) return;
    [self updateLyricScrub:full];
    double now = [self playbackTime];
    NSInteger idx = [self currentLyricIndex:now];
    NSInteger anchor = MAX(idx, 0);
    // Visible window (+margin) so frost images only render for
    // lines near the viewport, not the whole song every frame.
    CGRect visible = CGRectInset(
        CGRectMake(0, full.contentOffset.y, full.bounds.size.width,
                   full.bounds.size.height), 0, -240);
    for (NSUInteger i = 0; i < self.hostLyrics.count; i++) {
        YZKaraokeLabel *label =
            (YZKaraokeLabel *)[full viewWithTag:8100 + (NSInteger)i];
        if (!label) continue;
        UIImageView *frost =
            (UIImageView *)[full viewWithTag:20000 + (NSInteger)i];
        NSInteger distance = (NSInteger)i - anchor;
        if ((NSInteger)i == idx) {
            double next = i + 1 < self.hostLyrics.count
                ? [self.hostLyrics[i + 1][@"t"] doubleValue] : 0;
            label.text = self.hostLyrics[i][@"s"];
            label.sweep = [self karaokeSweepForLine:self.hostLyrics[i]
                nextTime:next at:now];
            frost.hidden = YES;
            label.alpha = 1;
        } else {
            label.sweep = -1;
            if (!CGRectIntersectsRect(label.frame, visible)) {
                frost.hidden = YES;
                label.alpha = 0;
                continue;
            }
            // Full lyrics stay sharp — switching to full screen
            // is for reading every line; only opacity separates
            // the current line. Frost is preview-only.
            frost.hidden = YES;
            label.alpha = distance < 0 ? 0.30
                : MAX(0.30, 0.58 - fabs((double)distance) * 0.055);
        }
    }
    if (idx != self.lastFullIndex) {
        NSInteger previousIndex = self.lastFullIndex;
        self.lastFullIndex = idx;
        UILabel *current = [full viewWithTag:8100 + anchor];
        BOOL browsing = full.isDragging || full.isDecelerating ||
            [NSDate timeIntervalSinceReferenceDate] -
                self.lastLyricScroll < 4;
        if (current && !browsing) {
            // Anchor at true screen center, not viewport center:
            // the lyrics viewport starts below the safe area.
            // Before the first line starts, it rests middle-lower
            // (~60% of screen) and rolls up into the center anchor
            // as singing begins; the highlighted line then stays
            // centered while lyrics scroll upward from the bottom.
            CGFloat anchorRatio = idx < 0 ? 0.60 : 0.5;
            CGFloat screenAnchor = full.superview
                ? full.superview.bounds.size.height * anchorRatio -
                      full.frame.origin.y
                : full.bounds.size.height * anchorRatio;
            CGFloat target = MAX(0, CGRectGetMidY(current.frame) -
                screenAnchor);
            // First positioning (enter page / track change) jumps
            // straight to center; later line changes animate.
            [full setContentOffset:CGPointMake(0, target)
                          animated:previousIndex != -2];
        }
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    self.lastLyricScroll = [NSDate timeIntervalSinceReferenceDate];
    self.scrubHideAt = 0;
    [self updateLyricScrub:(UIScrollView *)scrollView];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView.isDragging || scrollView.isDecelerating) {
        self.lastLyricScroll = [NSDate timeIntervalSinceReferenceDate];
        [self updateLyricScrub:(UIScrollView *)scrollView];
    }
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView
                  willDecelerate:(BOOL)decelerate {
    self.lastLyricScroll = [NSDate timeIntervalSinceReferenceDate];
    if (!decelerate) {
        // Keep button/dashed line 3s after stopping (QQ behavior).
        self.scrubHideAt =
            [NSDate timeIntervalSinceReferenceDate] + 3;
    }
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    self.lastLyricScroll = [NSDate timeIntervalSinceReferenceDate];
    self.scrubHideAt = [NSDate timeIntervalSinceReferenceDate] + 3;
}

/// Light per-frame refresh: preview karaoke, full-lyric wipe and
/// progress fill only (no layout, no bridge mirror walks).
- (void)refreshLyricsOnly {
    UIView *root = self.playerVC.view;
    if (!root) return;
    double now = [self playbackTime];
    if (self.fullLyrics) {
        [self updateFullLyrics:[root viewWithTag:8030]];
    } else {
        UIView *lyricArea = [root viewWithTag:8020];
        NSInteger idx = [self currentLyricIndex:now];
        // Line change must start the group slide in the SAME
        // frame the highlight text changes. This per-frame path
        // used to swap the karaoke text instantly while the
        // slide waited for the 0.5s tick's refreshPlayer, so the
        // next line first switched in place, then scrolled up
        // (order reversed, user feedback). refreshPlayer
        // snapshots the old group and starts the slide; only
        // then do we write the new highlight text, which rolls
        // into row 2 with the group.
        if (idx >= 0 && self.previewIndexValid &&
            idx == self.lastPreviewIndex + 1) {
            [self refreshPlayer];
            lyricArea = [root viewWithTag:8020];
        }
        YZKaraokeLabel *current =
            (YZKaraokeLabel *)[lyricArea viewWithTag:8022];
        if (current && idx >= 0 &&
            idx < (NSInteger)self.hostLyrics.count) {
            double next = idx + 1 < (NSInteger)self.hostLyrics.count
                ? [self.hostLyrics[idx + 1][@"t"] doubleValue] : 0;
            current.text = self.hostLyrics[idx][@"s"];
            current.sweep = [self karaokeSweepForLine:
                self.hostLyrics[idx] nextTime:next at:now];
            // Don't stomp the slide-in alpha/transform transition
            // (incoming line grows into the highlight mid-roll).
            if (!current.layer.animationKeys.count) current.alpha = 1;
        } else if (current) {
            current.sweep = -1;
        }
    }
    UIView *track = [root viewWithTag:8050];
    double duration = self.songDuration;
    if (!self.progressScrubbing && duration > 0 &&
        track.bounds.size.width > 0) {
        [root viewWithTag:8052].frame = CGRectMake(0, 0,
            track.bounds.size.width *
                MAX(0, MIN(1, now / duration)), 3);
    }
}

@end

#pragma mark - Now Playing write capture

static void (*gOrigSetNowPlayingInfo)(id, SEL, NSDictionary *);
static void YZSetNowPlayingInfo(id self_, SEL _cmd, NSDictionary *info) {
    if (info) [[YZPlugin shared] noteNowPlayingWrite:info];
    gOrigSetNowPlayingInfo(self_, _cmd, info);
}

#pragma mark - Early native chrome hiding

/// v1.4.2-diag crash root cause: viewWillAppear:/viewDidLayoutSubviews
/// are UIViewController methods UITabBarController does not override,
/// so class_getInstanceMethod returned the SUPERCLASS Method and
/// method_setImplementation replaced it for EVERY view controller.
/// YZTabLayout then sent -tabBar to plain VCs during layout ->
/// unrecognized-selector NSException -> SIGABRT (frame YZTabLayout+60).
/// Fix: class_addMethod installs the override on UITabBarController
/// only; the inherited IMP stays the original to call through.
/// Plus isKindOfClass guard and @try/@catch: the plugin must never
/// crash the host from a layout/appear callback. Hiding only sets
/// hidden/alpha (no setTabBarHidden:, no tick) so no layout recursion
/// is triggered from inside layout.
static void (*gOrigTabWillAppear)(id, SEL, BOOL);
static void YZTabWillAppear(id self_, SEL _cmd, BOOL animated) {
    gOrigTabWillAppear(self_, _cmd, animated);
    @try {
        if (![self_ isKindOfClass:[UITabBarController class]]) return;
        UITabBarController *tabs = (UITabBarController *)self_;
        if (!tabs.tabBar.hidden) tabs.tabBar.hidden = YES;
        if (tabs.tabBar.alpha != 0) tabs.tabBar.alpha = 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            @try { [[YZPlugin shared] tick]; } @catch (NSException *e) {
                YZLog(@"tick exception: %@", e);
            }
        });
    } @catch (NSException *e) {
        YZLog(@"YZTabWillAppear exception: %@", e);
    }
}

static void (*gOrigWillTransition)(id, SEL, CGSize, id);
static void YZWillTransition(id self_, SEL _cmd, CGSize size,
                             id coordinator) {
    // Pre-cover before rotation exposes the intermediate page.
    // Guarded to our tabs/player/root only; orig always called.
    @try {
        YZPlugin *plugin = [YZPlugin shared];
        UIViewController *vc = (UIViewController *)self_;
        if (vc == plugin.tabs || vc == plugin.playerVC ||
            vc == vc.view.window.rootViewController) {
            [plugin willTransitionToSize:size coordinator:coordinator];
        }
    } @catch (NSException *e) {
        YZLog(@"YZWillTransition exception: %@", e);
    }
    gOrigWillTransition(self_, _cmd, size, coordinator);
    @try {
        if (coordinator) {
            [coordinator animateAlongsideTransition:nil
                completion:^(id ctx) {
                    [[YZPlugin shared] tick];
                }];
        }
    } @catch (NSException *e) {}
}

static void (*gOrigTabLayout)(id, SEL);
static void YZTabLayout(id self_, SEL _cmd) {
    gOrigTabLayout(self_, _cmd);
    @try {
        if (![self_ isKindOfClass:[UITabBarController class]]) return;
        UITabBarController *tabs = (UITabBarController *)self_;
        if (!tabs.tabBar.hidden) tabs.tabBar.hidden = YES;
        if (tabs.tabBar.alpha != 0) tabs.tabBar.alpha = 0;
    } @catch (NSException *e) {
        YZLog(@"YZTabLayout exception: %@", e);
    }
}

/// Install `imp` as cls's own override of `sel`, returning the
/// previous (possibly inherited) IMP. Never mutates a superclass
/// Method object.
static IMP YZInstallOverride(Class cls, SEL sel, IMP imp) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NULL;
    IMP orig = method_getImplementation(method);
    if (class_addMethod(cls, sel, imp,
                        method_getTypeEncoding(method))) {
        return orig; // override added to cls only
    }
    // cls already defines sel itself: safe to replace in place.
    method_setImplementation(method, imp);
    return orig;
}


/// Intercept the host shake-to-rotate at its geometry
/// request (v1.5.44): in the player, swallow it and handle
/// the switch ourselves (manual landscape); everywhere else
/// the host rotates as before.
static void (*gOrigRequestGeometry)(id, SEL, id, id);
static void YZRequestGeometry(id self_, SEL _cmd, id prefs,
                              id errorHandler) {
    BOOL handled = NO;
    @try {
        handled = [[YZPlugin shared]
            handleInterceptedGeometry:prefs];
    } @catch (NSException *e) {
        YZLog(@"YZRequestGeometry exception: %@", e);
    }
    if (!handled) gOrigRequestGeometry(self_, _cmd, prefs,
                                       errorHandler);
}

/// Supported-orientations override, held portrait after a
/// native-landscape return until the next shake. Installed
/// on the host delegate class and UIApplication.delegate
/// (SwiftUI adaptor); unpinned, original host behaviour is
/// forwarded untouched.
static UIInterfaceOrientationMask (*gOrigSupportedOrientations)(
    id, SEL, UIApplication *, UIWindow *);
static UIInterfaceOrientationMask YZSupportedOrientations(
    id self_, SEL _cmd, UIApplication *app, UIWindow *window) {
    if (gSupportedOverrideMask) {
        return (UIInterfaceOrientationMask)gSupportedOverrideMask;
    }
    if (gOrigSupportedOrientations) {
        return gOrigSupportedOrientations(self_, _cmd, app, window);
    }
    @try {
        id wrapped = [self_ valueForKey:@"delegate"];
        if (wrapped && wrapped != self_ &&
            [wrapped respondsToSelector:_cmd]) {
            return ((UIInterfaceOrientationMask (*)
                (id, SEL, UIApplication *, UIWindow *))
                objc_msgSend)(wrapped, _cmd, app, window);
        }
    } @catch (NSException *e) {}
    return UIInterfaceOrientationMaskAllButUpsideDown;
}
static void YZSetSupportedOverride(NSUInteger mask) {
    if (gSupportedOverrideMask != mask) {
        gSupportedOverrideMask = mask;
        YZLog(@"orientation sync: supported override mask=%lu",
              (unsigned long)mask);
    }
}
static void YZEnsureSupportedOverrideInstalled(void) {
    static BOOL installed;
    if (installed) return;
    SEL sel = @selector(application:
        supportedInterfaceOrientationsForWindow:);
    Class cls = Nil;
    int count = objc_getClassList(NULL, 0);
    if (count > 0) {
        __unsafe_unretained Class *classes =
            (__unsafe_unretained Class *)malloc(sizeof(Class) * count);
        count = objc_getClassList(classes, count);
        for (int i = 0; i < count; i++) {
            NSString *name = NSStringFromClass(classes[i]);
            if ([name hasSuffix:@"DownloadAppDelegate"] &&
                class_getInstanceMethod(classes[i], sel)) {
                cls = classes[i];
                break;
            }
        }
        free(classes);
    }
    BOOL anyInstalled = NO;
    NSMutableArray<Class> *targets = [NSMutableArray array];
    if (cls) [targets addObject:cls];
    id delegate = UIApplication.sharedApplication.delegate;
    if (delegate && [delegate class] != cls)
        [targets addObject:[delegate class]];
    for (Class target in targets) {
        Method method = class_getInstanceMethod(target, sel);
        IMP orig = NULL;
        if (method) {
            orig = YZInstallOverride(target, sel,
                                     (IMP)YZSupportedOrientations);
            if (orig && !gOrigSupportedOrientations)
                gOrigSupportedOrientations =
                    (UIInterfaceOrientationMask (*)
                     (id, SEL, UIApplication *, UIWindow *))orig;
        } else if (class_addMethod(target, sel,
                       (IMP)YZSupportedOrientations, "Q@:@@")) {
            orig = (IMP)1;
        }
        if (orig) {
            anyInstalled = YES;
            YZLog(@"orientation sync: override installed on %@",
                  NSStringFromClass(target));
        }
    }
    installed = anyInstalled;
}

#pragma mark - Entry


__attribute__((constructor))
static void YZInit(void) {
    NSString *exe = NSProcessInfo.processInfo.processName;
    NSString *path = NSBundle.mainBundle.executablePath ?: @"";
    BOOL isCoda = [exe isEqualToString:@"CodaIOS"] ||
                  [path containsString:@"CodaIOS.app"] ||
                  [path containsString:@"LiveContainer"];
    if (!isCoda) return;
    NSLog(@"%@ loaded", kVersion);
    YZLog(@"constructor: installing tab controller overrides");
    Method method = class_getInstanceMethod(
        [MPNowPlayingInfoCenter class],
        @selector(setNowPlayingInfo:));
    if (method) {
        gOrigSetNowPlayingInfo =
            (void (*)(id, SEL, NSDictionary *))method_getImplementation(method);
        method_setImplementation(method, (IMP)YZSetNowPlayingInfo);
    }
    // Override before any host UI appears: native tab bar is
    // hidden inside viewWillAppear, before first display.
    // YZInstallOverride adds the override to UITabBarController
    // only (see crash note above); never touch UIViewController.
    gOrigTabWillAppear = (void (*)(id, SEL, BOOL))YZInstallOverride(
        [UITabBarController class], @selector(viewWillAppear:),
        (IMP)YZTabWillAppear);
    gOrigTabLayout = (void (*)(id, SEL))YZInstallOverride(
        [UITabBarController class], @selector(viewDidLayoutSubviews),
        (IMP)YZTabLayout);
    // Intentionally on UIViewController (it defines the method;
    // orig is always called through, body identity-guarded) so
    // the pre-rotation cover lands whichever VC the host
    // forwards the transition to first.
    gOrigWillTransition =
        (void (*)(id, SEL, CGSize, id))YZInstallOverride(
            [UIViewController class],
            @selector(viewWillTransitionToSize:
                      withTransitionCoordinator:),
            (IMP)YZWillTransition);

    gOrigRequestGeometry =
        (void (*)(id, SEL, id, id))YZInstallOverride(
            [UIWindowScene class],
            @selector(requestGeometryUpdateWithPreferences:
                      errorHandler:),
            (IMP)YZRequestGeometry);
    [[YZPlugin shared] install];
}
