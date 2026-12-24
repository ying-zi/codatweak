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

static NSString *const kVersion = @"YingziPlayer v1.5.75";
// Portrait pin deadline (v1.5.54): while in the future the app
// delegate's supported orientations are forced to portrait.
// Defined/used by the swizzle at the bottom of this file.
static NSTimeInterval gPortraitPinUntil;
static void YZEnsureOrientationPinInstalled(void);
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
+ (BOOL)isLiked:(id)account trackID:(NSInteger)trackID;
+ (void)toggleLike:(id)account trackID:(NSInteger)trackID
         fnPointer:(NSUInteger)fnPointer;
+ (NSArray<NSDictionary *> *)playlistRows:(id)account;
+ (void)addToPlaylistWithTrackID:(NSInteger)trackID
                      playlistID:(NSInteger)playlistID
                       fnPointer:(NSUInteger)fnPointer
                         context:(NSUInteger)context
                      completion:(void (^)(BOOL, NSString *))completion;
+ (void)loadCommentsWithTrackID:(NSInteger)trackID
                      fnPointer:(NSUInteger)fnPointer
                        context:(NSUInteger)context
                     completion:(void (^)(NSArray<NSDictionary *> *,
                                           NSString *))completion;
@end

static uintptr_t gAccountShared, gAccountMetadata, gToggleLikeSym,
    gSongCommentsSym, gJumpUpcoming, gPlaylistTracksSym,
    gMusicLibraryMetadata;
static BOOL gNativeResolved;
static void YZResolveNative(void) {
    if (gNativeResolved) return;
    gNativeResolved = YES;
    gAccountShared = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC6sharedACvpZ");
    gAccountMetadata = YZLookupSymbol("_$s8CodaCore12AccountStoreCMa");
    gToggleLikeSym = YZLookupSymbol(
        "_$s8CodaCore12AccountStoreC10toggleLike7trackIDySi_tYaF");
    gMusicLibraryMetadata = YZLookupSymbol(
        "_$s8CodaCore12MusicLibraryOMa");
    gSongCommentsSym = YZLookupSymbolShapeLogged(
        "_$s8CodaCore12MusicLibraryO", "12songComments", "YaKF",
        "songComments");
    gPlaylistTracksSym = YZLookupSymbol(
        "_$s8CodaCore12MusicLibraryO14playlistTracks2op10playlistID"
        "8trackIDsySS_SiSaySiGtYaKF");
    if (!gPlaylistTracksSym) {
        gPlaylistTracksSym = YZLookupSymbolShapeLogged(
            "_$s8CodaCore12MusicLibraryO", "14playlistTracks", "YaKF",
            "playlistTracks");
    }
    gJumpUpcoming = YZLookupSymbol(
        "_$s8CodaCore13PlayerServiceC14jumpToUpcoming2at8matching"
        "ySi_SitF");
    if (!gJumpUpcoming) {
        gJumpUpcoming = YZLookupSymbolShapeLogged(
            "_$s8CodaCore13PlayerServiceC", "jumpToUpcoming", "F",
            "jumpToUpcoming");
    }
    YZLog(@"native resolve accountShared=%p accountMeta=%p "
          @"toggleLike=%p songComments=%p playlistTracks=%p "
          @"jumpUpcoming=%p musicLibraryMeta=%p",
          (void *)gAccountShared, (void *)gAccountMetadata,
          (void *)gToggleLikeSym, (void *)gSongCommentsSym,
          (void *)gPlaylistTracksSym, (void *)gJumpUpcoming,
          (void *)gMusicLibraryMetadata);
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

/// MusicLibrary enum metatype, passed as the static-method closure
/// context (x20). Raw-pointer bitcasts left x20 undefined.
static NSUInteger YZMusicLibraryContext(void) {
    YZResolveNative();
    if (!gMusicLibraryMetadata) return 0;
    typedef void *(*MetadataFn)(long);
    void *meta = ((MetadataFn)gMusicLibraryMetadata)(0);
    return (NSUInteger)meta;
}

#pragma mark - Lyric capture

@interface YZPlugin : NSObject
@property (nonatomic, weak) UITabBarController *tabs;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, assign) CGFloat barDiameter;
@property (nonatomic, strong) UIButton *leftButton;
@property (nonatomic, strong) UIButton *rightButton;
@property (nonatomic, strong) UIView *capsule;
@property (nonatomic, strong) UIButton *capsulePlay;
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
@property (nonatomic, assign) NSInteger capsuleMorphGeneration;
// Bar stability under rapid shaking (v1.5.59): layout/refresh
// are called from the 0.5s tick and every orientation event;
// re-applying identical frames/images/alpha each time made
// the three buttons flash-refresh, and a morph started from
// landscape-basis geometry flew the capsule in from the right.
@property (nonatomic, assign) CGFloat lastBarWindowWidth;
@property (nonatomic, assign) NSInteger lastBarPlayState;
@property (nonatomic, assign) CGFloat lastCapsuleInfoAlpha;
@property (nonatomic, assign) NSTimeInterval lastOrientationRefreshAt;
@property (nonatomic, strong) UIViewController *playerVC;
@property (nonatomic, assign) BOOL fullLyrics;
@property (nonatomic, copy) NSString *songTitle;
@property (nonatomic, copy) NSString *songArtist;
@property (nonatomic, assign) double songDuration;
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
@property (nonatomic, assign) NSTimeInterval transitionTickAt;
// SINGLE orientation truth (v1.5.65, user scheme): the player
// page and every other page share ONE landscape/portrait
// state, and the host interface is always synced to it.
// Player landscape => host landscape (closing the player
// lands on a landscape tab); player portrait => host
// portrait (home/library/explore are portrait). A shake on
// ANY page flips this one state and the host request passes
// through, so host and player can never hold opposite
// orientations. The old simulated-landscape route (host
// portrait, native page rotated by us) is deleted: it was
// exactly the split state that desynced on the other route.
@property (nonatomic, assign) BOOL playerLandscape;
@property (nonatomic, assign) NSTimeInterval orientationAcceptedAt;
@property (nonatomic, assign) NSTimeInterval orientationSyncAt;
// Native-landscape return: shake back from the native
// player inside host landscape stages the custom portrait
// page under it and lets the host's own portrait rotation
// land both on the same portrait state.
@property (nonatomic, assign) BOOL nativeReturnActive;
@property (nonatomic, assign) BOOL nativeReturnRotationStarted;
@property (nonatomic, assign) BOOL bypassNextGeometry;
@property (nonatomic, assign) NSTimeInterval bypassGeometryUntil;
@property (nonatomic, assign) NSInteger nativeReturnGeneration;
@property (nonatomic, assign) NSTimeInterval nativeReturnDeadline;
@property (nonatomic, assign) NSTimeInterval portraitPinUntil;
@property (nonatomic, assign) NSTimeInterval snapshotStagedAt;
@property (nonatomic, assign) NSTimeInterval lastTransitionAt;
@property (nonatomic, assign) CGSize lastTransitionSize;
// Rotation animation ownership (v1.5.66, frame-by-frame
// recording): portrait player -> landscape used to open the
// native page while our modal was still up; the host tore
// our modal down first, revealing the album tab page, then
// rotated diagonally over it, and repeated open asserts
// stacked a second native lyric layer. One snapshot now
// covers the whole handoff, native opens exactly once, and
// heavy tick work freezes until the rotation settles.
@property (nonatomic, strong) UIView *rotationSnapshot;
// v1.5.68: portrait->landscape handoff deferred until the
// rotation LANDS. Opening native before rotating presented
// the native PORTRAIT page first (snapshot sat under the
// presentation container, invisible), then it rotated.
@property (nonatomic, assign) BOOL pendingLandscapeHandoff;
// v1.5.69: snapshot stays until native page is actually
// visible, then fades (fixed-delay fade revealed the tab
// page between dismiss and native presentation, 9.0s).
@property (nonatomic, assign) NSTimeInterval nativeFadeDeadline;
// v1.5.70: NO rigid cover rides the rotation. Frame-by-frame
// (44s recording) every portrait->landscape showed the
// snapshot diagonal with black corners, then the landscape
// tab, then native; every staged return showed a diagonal
// split. Window subviews rotate WITH the interface in the
// guest, so any rigid portrait cover must diagonal. Pages
// themselves re-layout during system rotation (native pages
// never show black corners), so: custom page rides the
// rotation to landscape, native page rides it back to
// portrait, and the snapshot cover is taken only AFTER
// landing, in target coordinates, to hide the page swap.
@property (nonatomic, assign) BOOL pendingPortraitHandoff;
@property (nonatomic, assign) NSTimeInterval portraitHandoffAt;
@property (nonatomic, assign) NSTimeInterval portraitFadeDeadline;
@property (nonatomic, strong) UIView *rotationBackdrop;
@property (nonatomic, assign) NSTimeInterval orientationTransitionUntil;
@property (nonatomic, assign) NSTimeInterval lastNativeOpenAssertAt;
@property (nonatomic, assign) BOOL nativeOpenRequested;
@property (nonatomic, assign) NSTimeInterval precacheNotBefore;
@property (nonatomic, assign) NSInteger swipeDirection;
@property (nonatomic, strong) NSArray<NSDictionary *> *swipeNeighbors;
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
- (void)pinPortraitOrientationsForSeconds:(NSTimeInterval)seconds;
- (void)refreshSupportedOrientations;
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
    if (title.length && artist.length &&
        ![title isEqualToString:self.songTitle]) {
        // Could be a new song or a lyric line. A new song also
        // changes artist or duration; a lyric write keeps them.
        BOOL sameSong = [artist isEqualToString:self.songArtist ?: @""]
            && fabs(duration - self.songDuration) < 1.0
            && self.songTitle.length > 0;
        // Lock-screen lyric write: not a new song; keep
        // songTitle intact. Lyrics come from the host bridge.
        if (sameSong) return;
    }
    if (title.length) self.songTitle = title;
    if (artist.length) self.songArtist = artist;
    if (duration > 0) self.songDuration = duration;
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
    // v1.5.73: handoff crossfade starts the frame the
    // incoming page is presented, not on the 0.5s tick --
    // waiting for the tick held the cover ~0.5s (the blank
    // flash in the recording).
    BOOL busy = self.portraitRestoreUntil > 0 ||
        self.nativeFadeDeadline > 0 ||
        self.portraitFadeDeadline > 0 ||
        self.pendingLandscapeHandoff ||
        self.pendingPortraitHandoff;
    if (self.rotationSnapshot) [self keepRotationCoverFront];
    if (edge || (busy && now - self.transitionTickAt > 0.05)) {
        self.transitionTickAt = now;
        [self tick];
    }
    if ([self isPlayerOpen] && now >=
            self.orientationTransitionUntil) {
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

/// Reset the custom player view to a known-clean state.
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
/// icon, no info/ring) while the portrait player page is up
/// or staged for the landscape->portrait landing. Keying the
/// form off isPlayerOpen alone made the capsule morph wide
/// mid-return and back -- the bar visibly rebuilt itself and
/// flashed (v1.5.50, user diagnosis).
- (BOOL)barInPlayerForm {
    return [self isPlayerOpen] || [self restoreOverlayPresent] ||
        self.nativeReturnActive;
}

- (void)refreshSupportedOrientations {
    // Coalesce: pin re-asserts fire on every swallowed
    // geometry request during rapid shaking; each refresh
    // forces UIKit orientation re-evaluation and a full
    // layout pass over the host tree, which re-drew our bar
    // as a visible flash (user suspicion, verified: this
    // was the only whole-tree invalidation in the return
    // path). Once per 0.3s is plenty for UIKit to re-read
    // the pin; pin set/release still land within that.
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastOrientationRefreshAt < 0.3) return;
    self.lastOrientationRefreshAt = now;
    UIWindow *window = [self hostWindow];
    // Root + tabs + presented chain only. The recursive
    // child walk (v1.5.56) invalidated every hosting
    // controller in the app on each call; UIKit consults
    // the root/presented controllers for orientations.
    NSMutableArray<UIViewController *> *stack =
        [NSMutableArray array];
    if (window.rootViewController)
        [stack addObject:window.rootViewController];
    if (self.tabs && self.tabs != window.rootViewController)
        [stack addObject:self.tabs];
    while (stack.count) {
        UIViewController *controller = stack.lastObject;
        [stack removeLastObject];
        if (@available(iOS 16.0, *)) {
            [controller
                setNeedsUpdateOfSupportedInterfaceOrientations];
        }
        if (controller.presentedViewController)
            [stack addObject:controller.presentedViewController];
    }
}

- (void)pinPortraitOrientationsForSeconds:(NSTimeInterval)seconds {
    if (self.playerLandscape) return;
    YZEnsureOrientationPinInstalled();
    NSTimeInterval until =
        [NSDate timeIntervalSinceReferenceDate] + seconds;
    self.portraitPinUntil = until;
    gPortraitPinUntil = until;
    [self refreshSupportedOrientations];
    YZLog(@"native return: portrait orientations pinned %.1fs",
          seconds);
    // Hand supported orientations back to the host once the
    // guard window closes, unless a newer pin superseded us.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)((seconds + 0.05) * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.portraitPinUntil != until) return;
        if (s.nativeReturnActive || s.playerLandscape) return;
        s.portraitPinUntil = 0;
        gPortraitPinUntil = 0;
        [s refreshSupportedOrientations];
        YZLog(@"native return: portrait pin released");
    });
}

- (void)setPlayerLandscape:(BOOL)landscape reason:(NSString *)reason {
    if (self.playerLandscape == landscape) return;
    self.playerLandscape = landscape;
    YZLog(@"orientation: player+host -> %@ (%@)",
          landscape ? @"landscape" : @"portrait", reason);
}

- (void)clearPortraitPin {
    if (self.portraitPinUntil == 0 && gPortraitPinUntil == 0) return;
    self.portraitPinUntil = 0;
    gPortraitPinUntil = 0;
    // Bypass the refresh coalesce: UIKit must re-read
    // supported orientations before the landscape request
    // that follows executes, or the stale portrait pin
    // blocks the rotation we just accepted.
    self.lastOrientationRefreshAt = 0;
    [self refreshSupportedOrientations];
}

/// Ask the host scene to rotate to the shared orientation.
/// Only used to repair a mismatch (autorotate leak, failed
/// rotation); shakes themselves pass the host's own request
/// through untouched, so the host shake controller's state
/// (forcedMask/geometryObservation) stays authoritative for
/// the switch it started.
- (void)syncHostOrientationToPlayerWithReason:(NSString *)reason {
    UIWindow *window = [self hostWindow];
    if (!window || self.nativeReturnActive ||
        self.pendingLandscapeHandoff ||
        self.pendingPortraitHandoff ||
        self.portraitRestoreUntil >
            [NSDate timeIntervalSinceReferenceDate]) return;
    if ([self isLandscapeWindow:window] == self.playerLandscape)
        return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // A just-accepted shake rotation may not have landed yet;
    // do not pile a second request on top of it.
    if (now - self.orientationAcceptedAt < 1.2) return;
    if (now - self.orientationSyncAt < 1.2) return;
    self.orientationSyncAt = now;
    if (self.playerLandscape) [self clearPortraitPin];
    Class prefsClass = NSClassFromString(
        @"UIWindowSceneGeometryPreferencesIOS");
    UIWindowScene *scene = window.windowScene;
    if (!prefsClass || !scene) return;
    UIInterfaceOrientationMask mask = self.playerLandscape
        ? UIInterfaceOrientationMaskLandscape
        : UIInterfaceOrientationMaskPortrait;
    id prefs = ((id (*)(id, SEL, UIInterfaceOrientationMask))
        objc_msgSend)([prefsClass alloc],
            @selector(initWithInterfaceOrientations:), mask);
    if (!prefs) return;
    self.bypassNextGeometry = YES;
    self.bypassGeometryUntil = now + 1.0;
    YZLog(@"orientation: sync host to %@ (%@)",
          self.playerLandscape ? @"landscape" : @"portrait",
          reason);
    [scene requestGeometryUpdateWithPreferences:prefs
        errorHandler:^(NSError *error) {
            YZLog(@"orientation: sync request failed %@",
                  error.localizedDescription);
        }];
}

/// Square cover backdrop UNDER the root view, staged the
/// moment a shake is accepted: mid-rotation the interface
/// rectangle leaves the corners uncovered (black corners in
/// every recording); a square larger than the long edge
/// fills them with blurred cover instead. Removed with the
/// handoff cover, or by watchdog on direct rotations.
- (void)stageCornerBackdrop {
    UIWindow *window = [self hostWindow];
    if (!window || self.rotationBackdrop) return;
    CGSize b = window.bounds.size;
    UIImageView *backdrop = [[UIImageView alloc] init];
    CGFloat side = MAX(b.width, b.height) + 160;
    backdrop.bounds = CGRectMake(0, 0, side, side);
    backdrop.center = CGPointMake(b.width / 2.0, b.height / 2.0);
    backdrop.autoresizingMask = UIViewAutoresizingNone;
    backdrop.contentMode = UIViewContentModeScaleAspectFill;
    backdrop.clipsToBounds = YES;
    UIImage *cover = self.capsuleCover.image ?: self.pendingCover;
    backdrop.image = YZBlurredBackgroundImage(cover) ?: cover;
    backdrop.backgroundColor =
        YZCoverBottomColor(cover) ?: [UIColor blackColor];
    backdrop.userInteractionEnabled = NO;
    [window insertSubview:backdrop atIndex:0];
    self.rotationBackdrop = backdrop;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(2.5 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf.rotationBackdrop == backdrop &&
            !strongSelf.rotationSnapshot &&
            !strongSelf.pendingLandscapeHandoff &&
            !strongSelf.pendingPortraitHandoff) {
            [backdrop removeFromSuperview];
            strongSelf.rotationBackdrop = nil;
        }
    });
}

/// Force one geometry request to the shared orientation,
/// bypassing the sync guards: log 06:00:03 the accepted
/// portrait request never rotated the host (native page had
/// just opened) and only the host's second detection 2s
/// later did. Retry once the rotation should have started.
- (void)forceSyncHostOrientationWithReason:(NSString *)reason {
    UIWindow *window = [self hostWindow];
    if (!window) return;
    if ([self isLandscapeWindow:window] == self.playerLandscape)
        return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.orientationSyncAt < 0.8) return;
    self.orientationSyncAt = now;
    if (self.playerLandscape) [self clearPortraitPin];
    Class prefsClass = NSClassFromString(
        @"UIWindowSceneGeometryPreferencesIOS");
    UIWindowScene *scene = window.windowScene;
    if (!prefsClass || !scene) return;
    UIInterfaceOrientationMask mask = self.playerLandscape
        ? UIInterfaceOrientationMaskLandscape
        : UIInterfaceOrientationMaskPortrait;
    id prefs = ((id (*)(id, SEL, UIInterfaceOrientationMask))
        objc_msgSend)([prefsClass alloc],
            @selector(initWithInterfaceOrientations:), mask);
    if (!prefs) return;
    self.bypassNextGeometry = YES;
    self.bypassGeometryUntil = now + 1.0;
    YZLog(@"orientation: retry host to %@ (%@)",
          self.playerLandscape ? @"landscape" : @"portrait",
          reason);
    [scene requestGeometryUpdateWithPreferences:prefs
        errorHandler:^(NSError *error) {
            YZLog(@"orientation: retry request failed %@",
                  error.localizedDescription);
        }];
}

/// Render a view to a bitmap (v1.5.51 helper, restored):
/// snapshotViewAfterScreenUpdates: is a layer replica whose
/// contentsGravity is ignored; a real UIImage in a
/// scale-to-fill view is exact 1:1 at the staged size.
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

- (void)keepRotationCoverFront {
    UIWindow *window = [self hostWindow];
    if (!window) return;
    CGPoint center = CGPointMake(window.bounds.size.width / 2.0,
                                 window.bounds.size.height / 2.0);
    if (self.rotationBackdrop) self.rotationBackdrop.center = center;
    if (self.rotationSnapshot) {
        // Recenter every frame: window bounds swap at rotation
        // start, and a cover anchored to the old bounds left
        // the tab page peeking out on one side.
        self.rotationSnapshot.center = center;
        [window bringSubviewToFront:self.rotationSnapshot];
    }
}

/// v1.5.74 (user: kill the intermediate page for good): the
/// cover is staged BEFORE the rotation starts and before any
/// presentation change, and it is a SQUARE larger than the
/// long edge with the outgoing page drawn centered at natural
/// size over blurred cover. Whatever the window bounds do
/// mid-rotation, the square covers the whole screen: no tab
/// page, no native portrait form, no blank layer can show
/// between the outgoing and incoming player pages. The page
/// swap happens underneath it and it crossfades (v1.5.51
/// language) only once the incoming page is fully settled.
- (void)stageRotationSnapshot {
    UIWindow *window = [self hostWindow];
    if (!window) return;
    if (self.rotationSnapshot) {
        [self keepRotationCoverFront];
        return;
    }
    UIImage *winImg = [self renderedImageOfView:window];
    UIImage *coverImg = self.capsuleCover.image ?: self.pendingCover;
    UIImage *blur = YZBlurredBackgroundImage(coverImg) ?: coverImg;
    CGSize b = window.bounds.size;
    CGFloat side = MAX(b.width, b.height) + 160;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(side, side)];
    UIImage *img = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *ctx) {
            [(YZCoverBottomColor(coverImg) ?: [UIColor blackColor])
                setFill];
            UIRectFill(CGRectMake(0, 0, side, side));
            if (blur) {
                CGFloat scale = MAX(side / MAX(blur.size.width, 1),
                                    side / MAX(blur.size.height, 1));
                CGSize ds = CGSizeMake(blur.size.width * scale,
                                       blur.size.height * scale);
                [blur drawInRect:CGRectMake((side - ds.width) / 2.0,
                    (side - ds.height) / 2.0, ds.width, ds.height)];
            }
            if (winImg) {
                // Natural size, centered: at the staged bounds
                // this lands pixel-exact on the window rect.
                [winImg drawInRect:CGRectMake(
                    (side - winImg.size.width) / 2.0,
                    (side - winImg.size.height) / 2.0,
                    winImg.size.width, winImg.size.height)];
            }
        }];
    UIImageView *snap = [[UIImageView alloc] init];
    snap.contentMode = UIViewContentModeScaleToFill;
    snap.clipsToBounds = YES;
    snap.image = img;
    snap.backgroundColor =
        YZCoverBottomColor(coverImg) ?: [UIColor blackColor];
    if (!self.rotationBackdrop) [self stageCornerBackdrop];
    snap.bounds = CGRectMake(0, 0, side, side);
    snap.center = CGPointMake(b.width / 2.0, b.height / 2.0);
    snap.autoresizingMask = UIViewAutoresizingNone;
    snap.userInteractionEnabled = NO;
    [window addSubview:snap];
    self.rotationSnapshot = snap;
    self.snapshotStagedAt =
        [NSDate timeIntervalSinceReferenceDate];
    YZLog(@"orientation: cover staged before swap, "
          @"no intermediate page");
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(4.0 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf.rotationSnapshot == snap &&
            !strongSelf.pendingLandscapeHandoff &&
            !strongSelf.pendingPortraitHandoff &&
            strongSelf.nativeFadeDeadline == 0 &&
            strongSelf.portraitFadeDeadline == 0) {
            [strongSelf clearRotationSnapshot];
            YZLog(@"orientation: snapshot watchdog removed");
        }
    });
}

- (void)finishLandscapeHandoff {
    if (!self.pendingLandscapeHandoff) return;
    self.pendingLandscapeHandoff = NO;
    UIWindow *window = [self hostWindow];
    if (!window || ![self isLandscapeWindow:window]) {
        // Rotation never landed: stay on the custom page.
        [self clearRotationSnapshot];
        self.bar.hidden = NO;
        [self refreshPlayer];
        YZLog(@"orientation: landscape handoff aborted, "
              @"still portrait");
        return;
    }
    // Landed landscape FIRST, swap pages only now: native
    // opens directly in landscape form, its portrait form
    // never exists on screen. Snapshot taken NOW, in
    // landscape coordinates, covers dismiss+open and fades
    // over the native sheet entry; it never rotates.
    [self stageRotationSnapshot];
    self.landscapeSuspendedPlayer = YES;
    [self dismissPlayerAnimated:NO completion:nil];
    self.nativeOpenRequested = YES;
    self.lastNativeOpenAssertAt =
        [NSDate timeIntervalSinceReferenceDate];
    YZLog(@"orientation: landed landscape, opening native "
          @"setter=%d", YZOpenNativePlayer());
    // Keep covering until tick sees the native page actually
    // presented (or deadline): fading on a fixed delay
    // revealed the recommendation tab between dismissing
    // ours and native appearing (9.0/13.0s recording).
    self.nativeFadeDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 2.5;
    // Presentation container is inserted above window
    // subviews; re-front the cover before the next frame
    // composites so the tab page under the native sheet
    // entry never shows.
    dispatch_async(dispatch_get_main_queue(), ^{
        [self keepRotationCoverFront];
    });
    YZLog(@"orientation: snapshot held until native visible");
}

- (void)clearRotationSnapshot {
    self.nativeFadeDeadline = 0;
    self.portraitFadeDeadline = 0;
    [self.rotationSnapshot removeFromSuperview];
    self.rotationSnapshot = nil;
    [self.rotationBackdrop removeFromSuperview];
    self.rotationBackdrop = nil;
}

/// Every shake, on the player page or any other page, flips
/// the ONE shared orientation and the host's own geometry
/// request passes through: host interface and player page
/// rotate together and can never disagree. We only stage
/// the custom page under the native landscape player on the
/// way back to portrait, and swallow the host's late second
/// detection flipping straight back inside its cooldown.
- (BOOL)handleInterceptedGeometry:(id)preferences {
    NSUInteger mask = 0;
    @try {
        mask = [[preferences valueForKey:@"interfaceOrientations"]
            unsignedIntegerValue];
    } @catch (NSException *e) {}
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.bypassNextGeometry) {
        self.bypassNextGeometry = NO;
        if (now < self.bypassGeometryUntil) {
            YZLog(@"orientation: own sync request passes");
            return NO;
        }
        // Stale bypass: fall through and judge this request
        // on its own merits instead of spending it blindly.
    }
    if (!mask) return NO;
    BOOL wantsLandscape = mask &
        (UIInterfaceOrientationMaskLandscapeLeft |
         UIInterfaceOrientationMaskLandscapeRight);
    UIWindow *window = [self hostWindow];
    BOOL hostLandscape = window &&
        [self isLandscapeWindow:window];
    YZLog(@"orientation: geometry mask=%lu wants=%@ host=%@ "
          @"player=%@",
          (unsigned long)mask,
          wantsLandscape ? @"landscape" : @"portrait",
          hostLandscape ? @"landscape" : @"portrait",
          self.playerLandscape ? @"landscape" : @"portrait");
    // Late second detection (accelerometer + motionEnded):
    // a flip back within the host's own 1.2s shake cooldown
    // of the accepted switch is the same shake, not a new
    // intention. Swallow it and keep the shared state.
    if (wantsLandscape != self.playerLandscape &&
        now - self.orientationAcceptedAt < 0.9) {
        YZLog(@"orientation: late flip-back swallowed");
        if (!self.playerLandscape) {
            [self pinPortraitOrientationsForSeconds:1.4];
        }
        return YES;
    }
    if (self.portraitRestoreUntil > now &&
        wantsLandscape && !self.nativeReturnActive) {
        // Log 05:52:20-23: swallowing this shake left host
        // landscape while state flipped portrait, then sync
        // was rejected (supported landscapeRight). Cancel the
        // restore and let this same request rotate the host.
        BOOL wasPlayer = self.portraitRestoreToPlayer ||
            [self restoreOverlayPresent] || [self isPlayerOpen];
        self.portraitRestoreUntil = 0;
        self.pendingPortraitHandoff = NO;
        [self clearRotationSnapshot];
        [self setPlayerLandscape:YES reason:@"shake during restore"];
        self.orientationAcceptedAt = now;
        self.orientationTransitionUntil = now + 0.9;
        [self clearPortraitPin];
        if (wasPlayer) {
            self.landscapePageIsPlayer = YES;
            [self stageRotationSnapshot];
            self.pendingLandscapeHandoff = YES;
            self.nativeOpenRequested = NO;
            self.bar.hidden = YES;
            YZLog(@"orientation: restore cancelled, player rides rotation under cover");
        }
        return NO;
    }
    if (self.nativeReturnActive) {
        // Shake mid-return: flip the shared state now, defer
        // the host rotation until the return lands (tick
        // syncs the mismatch). Letting it through here would
        // rotate the interface under the staged overlay.
        [self setPlayerLandscape:wantsLandscape
            reason:@"shake during return"];
        self.orientationAcceptedAt = now;
        if (wantsLandscape) [self clearPortraitPin];
        YZLog(@"orientation: flip deferred until return lands");
        return YES;
    }
    // Accept: shared state flips first, host request passes.
    [self setPlayerLandscape:wantsLandscape reason:@"shake"];
    self.orientationAcceptedAt = now;
    self.orientationTransitionUntil = now + 0.9;
    [self stageCornerBackdrop];
    if (wantsLandscape) {
        if (self.pendingPortraitHandoff) {
            // Flip back mid-return: the landscape cover must
            // not stay over the landscape page it came from.
            self.pendingPortraitHandoff = NO;
            [self clearRotationSnapshot];
        }
        [self clearPortraitPin];
        if ([self isPlayerOpen] || [self restoreOverlayPresent] ||
            self.portraitRestoreToPlayer) {
            // Player page stays the player page across the
            // rotation: open the native landscape page now,
            // tick suspends the custom portrait page under
            // it as the host lands landscape. No tab page in
            // between, one shared landscape state.
            self.landscapePageIsPlayer = YES;
            self.landscapeNativeOpenUntil = now + 3.0;
            // Cover the handoff BEFORE touching presentation:
            // opening native over our modal made the host
            // dismiss us first (album page revealed, 0.5s in
            // the recording), then rotate over it diagonally.
            // Snapshot stays visually still and fades with
            // the coordinator; underneath, our modal leaves
            // and native opens exactly once.
            // v1.5.68: do NOT dismiss/open native yet.
            // Opening native in portrait presented its
            // portrait form, waited, then rotated (user:
            // still identical). Custom page + snapshot ride
            // the rotation; finishLandscapeHandoff swaps
            // pages after landing, native opens landscape.
            // v1.5.70: no snapshot before rotation (rigid
            // cover = diagonal + black corners, every
            // cycle in the 44s recording). Our modal page
            // re-layouts through the system rotation like a
            // native page; cover is taken after landing.
            // Cover FIRST, while the portrait player (bar
            // included) is still the whole screen: rotation,
            // dismiss and native open all happen under it.
            [self stageRotationSnapshot];
            self.bar.hidden = YES;
            self.pendingLandscapeHandoff = YES;
            self.nativeOpenRequested = NO;
            YZLog(@"orientation: custom page rides rotation "
                  @"under cover, handoff after landing");
        }
        return NO;
    }
    if (self.pendingLandscapeHandoff) {
        self.pendingLandscapeHandoff = NO;
        [self clearRotationSnapshot];
        self.bar.hidden = NO;
        [self refreshPlayer];
        YZLog(@"orientation: landscape handoff cancelled "
              @"by flip back");
        return NO;
    }
    // Back to portrait. If the native landscape player is up,
    // stage the custom portrait page under it; the host
    // rotation then lands player+host portrait together.
    if (hostLandscape && ![self isPlayerOpen]) {
        UIViewController *nativeVC = [self nativePresentedVC];
        id svc = YZPlayerService();
        BOOL nativeShown = nativeVC != nil || (svc &&
            [YZBridge nativePlayerShown:svc]);
        if (nativeShown) {
            self.landscapePageIsPlayer = YES;
            // v1.5.70: native page rides the rotation back
            // (re-layouts, no diagonal split); swap to the
            // custom page after landing under a snapshot
            // taken in portrait coordinates.
            [self stageRotationSnapshot];
            self.pendingPortraitHandoff = YES;
            self.portraitHandoffAt = now;
            YZLog(@"native return: native page rides "
                  @"rotation under cover, handoff after landing");
        }
    }
    return NO;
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

/// Landed portrait with the native page up: snapshot it in
/// portrait coordinates, then let the tick restore close
/// native and present the custom page under the cover.
- (void)finishPortraitHandoff {
    if (!self.pendingPortraitHandoff) return;
    self.pendingPortraitHandoff = NO;
    UIWindow *window = [self hostWindow];
    if (!window || [self isLandscapeWindow:window]) {
        YZLog(@"native return: handoff aborted, still landscape");
        return;
    }
    [self stageRotationSnapshot];
    self.portraitFadeDeadline =
        [NSDate timeIntervalSinceReferenceDate] + 2.5;
    // Bar present from the first portrait frame (recording:
    // bar missing ~0.5s after landing at 20.5/24.5/42.5s).
    if (!self.bar) [self buildBar];
    self.bar.hidden = NO;
    self.bar.alpha = 1;
    self.bar.transform = CGAffineTransformIdentity;
    [self layoutBarInWindow:window];
    [self refreshBar];
    if (self.bar.superview == window)
        [window bringSubviewToFront:self.bar];
    YZLog(@"native return: landed portrait, cover staged, "
          @"swapping to custom page");
    [self tick];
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
    [self setPlayerLandscape:
        [self isLandscapeWindow:[self hostWindow]]
        reason:@"native return abort"];
    YZLog(@"native return: abort (%@)", reason);
    // The crossfade rotated/faded the native page out; an
    // abort that left it rotated+hidden poisoned the next
    // entry from any route (page sideways/upside down).
    UIViewController *nvc = [self nativePresentedVC];
    if (nvc) {
        [nvc.view.layer removeAllAnimations];
        nvc.view.transform = CGAffineTransformIdentity;
        nvc.view.alpha = 1;
        nvc.view.hidden = NO;
        nvc.view.userInteractionEnabled = YES;
        UIWindow *w = [self hostWindow];
        if (w && nvc.view.superview == w)
            nvc.view.frame = w.bounds;
    }
    [self hideRestoreOverlay];
    [self clearRotationSnapshot];
    [self resetPlayerViewForReuse];
    self.bar.transform = CGAffineTransformIdentity;
    self.bar.alpha = 1;
    self.landscapePageIsPlayer = NO;
    self.landscapeSuspendedPlayer = NO;
    self.landscapeNativeWasShown = NO;
    [self tick];
}

- (void)willTransitionToSize:(CGSize)size
                 coordinator:(id)coordinator {
    UIWindow *window = [self hostWindow];
    if (!window || size.width < 1 || size.height < 1) return;
    BOOL toLandscape = size.width > size.height;
    NSTimeInterval nowT = [NSDate timeIntervalSinceReferenceDate];
    if (CGSizeEqualToSize(size, self.lastTransitionSize) &&
        nowT - self.lastTransitionAt < 0.5) return;
    self.lastTransitionSize = size;
    self.lastTransitionAt = nowT;
    if (toLandscape == [self isLandscapeWindow:window] &&
        !self.pendingLandscapeHandoff &&
        !self.pendingPortraitHandoff) return;
    // During the staged return the shared state already
    // holds the target (or a deferred flip); the rotation
    // size must not overwrite it.
    if (!self.nativeReturnActive)
        [self setPlayerLandscape:toLandscape
            reason:@"transition"];
    self.orientationTransitionUntil =
        [NSDate timeIntervalSinceReferenceDate] + 0.6;
    if (toLandscape) {
        YZLog(@"transition: portrait->landscape host rotation");
        if (self.pendingLandscapeHandoff && [self isPlayerOpen]) {
            // The custom portrait page must NOT follow the
            // rotation (user, recording c4): no refreshPlayer
            // re-layout to landscape bounds. It sits frozen
            // under the cover; the cover counter-rotates by
            // the inverse targetTransform so the portrait
            // page stays visually still while the phone
            // turns, then crossfades to native landscape.
            if (coordinator) {
                [coordinator animateAlongsideTransition:
                    ^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
                    if (self.rotationSnapshot) {
                        self.rotationSnapshot.transform =
                            CGAffineTransformInvert(ctx.targetTransform);
                        [self keepRotationCoverFront];
                    }
                } completion:^(id ctx) {
                    [self finishLandscapeHandoff];
                }];
            } else {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                    (int64_t)(0.45 * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), ^{
                    [self finishLandscapeHandoff];
                });
            }
        }
    } else if (self.pendingPortraitHandoff) {
        YZLog(@"transition: landscape->portrait, native rides");
        if (coordinator) {
            [coordinator animateAlongsideTransition:
                ^(id<UIViewControllerTransitionCoordinatorContext> ctx) {
                if (self.rotationSnapshot) {
                    self.rotationSnapshot.transform =
                        CGAffineTransformInvert(ctx.targetTransform);
                    [self keepRotationCoverFront];
                }
            } completion:^(id ctx) {
                [self finishPortraitHandoff];
            }];
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.45 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                [self finishPortraitHandoff];
            });
        }
    } else {
        YZLog(@"transition: landscape->portrait direct, no cover");
    }
}
- (void)tick {
    YZEnsureOrientationPinInstalled();
    UIWindow *window = [self hostWindow];
    if (!window) return;
    if (!self.tabs) {
        self.tabs = [self findTabsIn:window.rootViewController];
        if (!self.tabs) return;
    }
    if ([self isLandscapeWindow:window]) {
        if (!self.playerLandscape && !self.nativeReturnActive) {
            // Host rotated without a shake flipping the shared
            // state (autorotate leak): player state wins, pull
            // the host back to portrait instead of suspending
            // the player and opening the native page.
            [self syncHostOrientationToPlayerWithReason:
                @"landscape leak"];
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
        if (self.pendingPortraitHandoff &&
            [NSDate timeIntervalSinceReferenceDate] -
                self.portraitHandoffAt > 0.7) {
            // Accepted portrait request never rotated the
            // host (log 06:00:03->05): re-ask instead of
            // waiting for the host's second detection. The
            // portrait watchdog below is unreachable while
            // the window is still landscape.
            [self forceSyncHostOrientationWithReason:
                @"portrait handoff stalled"];
        }
        if (self.pendingLandscapeHandoff) {
            // Rotation in flight, custom page + snapshot
            // riding it: do not suspend/open native mid-turn
            // (that presented native portrait first). The
            // coordinator completion finishes the handoff;
            // this is only the watchdog if it never fires.
            self.wasLandscape = YES;
            self.landscapePageIsPlayer = YES;
            NSTimeInterval pendingFor =
                [NSDate timeIntervalSinceReferenceDate] -
                self.orientationAcceptedAt;
            if (pendingFor > 0.7 && pendingFor <= 2.2)
                [self forceSyncHostOrientationWithReason:
                    @"landscape handoff stalled"];
            else if (pendingFor > 2.2)
                [self finishLandscapeHandoff];
            [self keepRotationCoverFront];
            return;
        }
        if (self.rotationSnapshot &&
            self.nativeFadeDeadline > 0) {
            // Snapshot held over the handoff: keep it front
            // until the native page is really presented,
            // then fade. Deadline bounds the hold.
            [window bringSubviewToFront:self.rotationBackdrop];
            [window bringSubviewToFront:self.rotationSnapshot];
            id svcF = YZPlayerService();
            UIViewController *presF =
                self.tabs.presentedViewController ?:
                window.rootViewController.presentedViewController;
            // No minimum hold (v1.5.73): the v1.5.51
            // crossfade starts as soon as the incoming page
            // exists; holding the cover 0.45s first was the
            // blank flash. displayTick polls at frame rate
            // while the deadline is armed.
            // Fully settled only: fading while the native
            // sheet is still sliding up exposed the tab page
            // around it -- the intermediate page. Frame must
            // cover the window and no presentation may be in
            // flight.
            BOOL nativeUp = presF && presF != self.playerVC &&
                presF.view.window == window && !presF.view.hidden &&
                presF.view.alpha > 0.95 &&
                !presF.isBeingPresented &&
                presF.transitionCoordinator == nil &&
                presF.view.frame.size.width >=
                    window.bounds.size.width - 1 &&
                presF.view.frame.size.height >=
                    window.bounds.size.height - 1;
            if (nativeUp || [NSDate timeIntervalSinceReferenceDate] >
                    self.nativeFadeDeadline) {
                self.nativeFadeDeadline = 0;
                UIView *snapF = self.rotationSnapshot;
                UIView *backF = self.rotationBackdrop;
                YZLog(@"orientation: native visible=%d, "
                      @"crossfading snapshot (v1.5.51 style)",
                      nativeUp);
                [UIView animateWithDuration:0.30 delay:0
                    options:UIViewAnimationOptionCurveEaseInOut
                    animations:^{
                        snapF.alpha = 0;
                        backF.alpha = 0;
                    } completion:^(BOOL done) {
                        if (self.rotationSnapshot == snapF)
                            [self clearRotationSnapshot];
                    }];
            }
        }
        if (!self.wasLandscape) {
            // Landscape entry: seed the landscape page from the
            // portrait page being left (player stays player,
            // home/library/explore stays that tab).
            id svc0 = YZPlayerService();
            self.landscapePageIsPlayer = [self isPlayerOpen] ||
                self.landscapePageIsPlayer ||
                (svc0 && [YZBridge nativePlayerShown:svc0]);
            self.landscapeTabIndex = self.tabs.selectedIndex;
            self.landscapeNativeWasShown = svc0 &&
                [YZBridge nativePlayerShown:svc0];
            YZLog(@"landscape: entry pageIsPlayer=%d tab=%ld "
                  @"nativeShown=%d", self.landscapePageIsPlayer,
                  (long)self.landscapeTabIndex,
                  self.landscapeNativeWasShown);
            if (self.landscapePageIsPlayer &&
                !self.landscapeNativeWasShown &&
                ![self isPlayerOpen]) {
                self.landscapeNativeOpenUntil =
                    [NSDate timeIntervalSinceReferenceDate] + 3.0;
                self.nativeOpenRequested = YES;
                self.lastNativeOpenAssertAt =
                    [NSDate timeIntervalSinceReferenceDate];
                YZLog(@"landscape: entry opening native setter=%d",
                      YZOpenNativePlayer());
            }
        }
        self.wasLandscape = YES;
        // Host landscape (Cover Flow + its own chrome bar) lives
        // in the main window; our full-screen modal player and
        // window-level bar covered it. Suspend both, remember
        // the player was open, leave native chrome as-is.
        if (!self.bar.hidden) self.bar.hidden = YES;
        if ([self isPlayerOpen]) {
            self.landscapeSuspendedPlayer = YES;
            [self stageRotationSnapshot];
            self.nativeFadeDeadline =
                [NSDate timeIntervalSinceReferenceDate] + 2.5;
            YZLog(@"landscape: suspending custom player + bar under cover");
            [self dismissPlayerAnimated:NO completion:nil];
            // Same page in landscape = native player page.
            // v1.5.22 only remembered the page and left the
            // user on the landscape tab; actually open it.
            self.landscapePageIsPlayer = YES;
            [self setPlayerLandscape:YES
                reason:@"landscape player"];
            self.landscapeNativeOpenUntil =
                [NSDate timeIntervalSinceReferenceDate] + 3.0;
            if (!self.nativeOpenRequested) {
                self.nativeOpenRequested = YES;
                self.lastNativeOpenAssertAt =
                    [NSDate timeIntervalSinceReferenceDate];
                YZLog(@"landscape: opening native player setter=%d",
                      YZOpenNativePlayer());
            }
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
            if (!self.landscapeNativeWasShown) {
                YZLog(@"landscape: native player opened");
            }
            self.landscapePageIsPlayer = YES;
        } else if (self.landscapeNativeOpenUntil > 0 &&
                   [NSDate timeIntervalSinceReferenceDate] <
                       self.landscapeNativeOpenUntil) {
            // Re-assert at most every 0.9s and only when no
            // presented page exists: asserting on every tick
            // during the presentation stacked a second native
            // lyric layer over the first (recording 2.25s).
            NSTimeInterval nowA =
                [NSDate timeIntervalSinceReferenceDate];
            if (!foreignPresented &&
                nowA - self.lastNativeOpenAssertAt > 0.9) {
                self.lastNativeOpenAssertAt = nowA;
                YZLog(@"landscape: re-assert native open");
                YZOpenNativePlayer();
            }
        } else if (self.landscapeNativeWasShown) {
            // Native player closed inside landscape: page is
            // the underlying tab again, in real time.
            YZLog(@"landscape: native player closed");
            self.landscapePageIsPlayer = NO;
            // Closing the landscape player lands on the
            // landscape tab: shared state stays landscape.
            [self setPlayerLandscape:YES
                reason:@"landscape player closed"];
            self.landscapeSuspendedPlayer = NO;
            self.landscapeNativeOpenUntil = 0;
            self.nativeOpenRequested = NO;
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
    if (self.pendingPortraitHandoff) {
        // Rotation to portrait in flight; native page is
        // re-layouting. Do not close/open anything until the
        // coordinator completion (watchdog 1.0s).
        [self keepRotationCoverFront];
        if ([NSDate timeIntervalSinceReferenceDate] -
                self.portraitHandoffAt > 1.0)
            [self finishPortraitHandoff];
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
    // Shared state still landscape (momentary portrait
    // bounds mid-rotation): bar must not pop over the
    // landscape page (recording 4.0s).
    self.bar.hidden = foreignModal ||
        (self.playerLandscape && !self.nativeReturnActive);
    if (self.bar.alpha < 1) self.bar.alpha = 1;
    [self startDisplayLink];
    BOOL rotating = [NSDate timeIntervalSinceReferenceDate] <
        self.orientationTransitionUntil;
    // Freeze heavy work while the system rotation animates:
    // the 3000-view chrome scan + full player refresh on
    // every tick competed with the rotation for the main
    // thread and dropped its frames.
    if (!foreignModal && !rotating) {
        [self hideNativeChrome];
    }
    if (!rotating || self.nativeReturnActive) {
        [self layoutBarInWindow:window];
        [self refreshBar];
    }
    if (self.wasLandscape) {
        self.wasLandscape = NO;
        if (!self.playerLandscape)
            [self setPlayerLandscape:NO
                reason:@"landed portrait"];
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
            [self.rotationBackdrop removeFromSuperview];
            self.rotationBackdrop = nil;
            // Guard window: the host's
            // late shake/orientation re-request arrives after
            // landing on this route (it rotated the interface
            // once with black corners, v1.5.52 feedback).
            self.orientationAcceptedAt =
                [NSDate timeIntervalSinceReferenceDate];
            self.bypassNextGeometry = NO;
            // Pin supported orientations to portrait for the
            // same 2s guard window: the host's late second
            // shake detection / device-orientation release
            // unpins its mask ~0.5-0.75s after landing and the
            // SYSTEM then autorotates the whole interface once
            // with black corners -- no geometry request ever
            // reaches our swizzle for that rotation, which is
            // why v1.5.53 still showed it.
            [self pinPortraitOrientationsForSeconds:1.8];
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
        }
        // 1.6s, not 3s: the long restore window swallowed
        // intentional shakes long after the formal page had
        // settled (and outlived the landing pin, the leak
        // above). Native close + formal present settle well
        // inside this; displayTick re-ticks every 0.1s here.
        self.portraitRestoreUntil =
            [NSDate timeIntervalSinceReferenceDate] + 1.6;
        YZLog(@"portrait: nativeShown=%d suspended=%d "
              @"pageIsPlayer=%d tab=%ld, restoring %@",
              nativeShown, self.landscapeSuspendedPlayer,
              self.landscapePageIsPlayer,
              (long)self.landscapeTabIndex,
              self.portraitRestoreToPlayer
                  ? @"custom player" : @"same tab");
        self.landscapeSuspendedPlayer = NO;
        self.nativeOpenRequested = NO;
        // Portrait cover (staged after landing) must survive
        // until the custom page is presented under it.
        if (self.portraitFadeDeadline == 0)
            [self clearRotationSnapshot];
    }
    if (self.rotationSnapshot && self.portraitFadeDeadline > 0) {
        [window bringSubviewToFront:self.rotationBackdrop];
        [window bringSubviewToFront:self.rotationSnapshot];
        if (self.bar.superview == window)
            [window bringSubviewToFront:self.bar];
        // No minimum hold either direction (v1.5.73).
        BOOL customUp = [self isPlayerOpen] &&
            !self.playerVC.isBeingPresented &&
            self.playerVC.transitionCoordinator == nil;
        if (customUp ||
            [NSDate timeIntervalSinceReferenceDate] >
                self.portraitFadeDeadline) {
            self.portraitFadeDeadline = 0;
            UIView *snapP = self.rotationSnapshot;
            UIView *backP = self.rotationBackdrop;
            YZLog(@"native return: custom visible=%d, "
                  @"crossfading cover (v1.5.51 style)",
                  customUp);
            [UIView animateWithDuration:0.30 delay:0
                options:UIViewAnimationOptionCurveEaseInOut
                animations:^{
                    snapP.alpha = 0;
                    backP.alpha = 0;
                } completion:^(BOOL done) {
                    if (self.rotationSnapshot == snapP)
                        [self clearRotationSnapshot];
                }];
        }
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
            if ([NSDate timeIntervalSinceReferenceDate] >=
                    self.orientationTransitionUntil)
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
    if (self.playerLandscape && !self.nativeReturnActive &&
        self.portraitRestoreUntil == 0) {
        // Shared state says landscape but the host is still
        // portrait (accepted shake rotation failed to land):
        // notify the host again instead of drifting apart.
        [self syncHostOrientationToPlayerWithReason:
            @"portrait host, landscape player"];
    }
    // Orphan restore overlay: a full-screen player view stuck
    // in the window without being presented intercepts every
    // tap on the tab UI. Outside an active restore it has no
    // business existing.
    if ([self restoreOverlayPresent] &&
        !self.nativeReturnActive &&
        self.portraitRestoreUntil == 0) {
        YZLog(@"portrait: orphan restore overlay removed");
        [self hideRestoreOverlay];
        [self resetPlayerViewForReuse];
    }
    if ([self isPlayerOpen] &&
        [NSDate timeIntervalSinceReferenceDate] >=
            self.orientationTransitionUntil)
        [self refreshPlayer];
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
    [self setPlayerLandscape:NO reason:@"launch"];
    [self syncHostOrientationToPlayerWithReason:@"launch"];
    // Neighbor precache (Mirror over the restoring queue) waits
    // until startup has settled.
    self.precacheNotBefore =
        [NSDate date].timeIntervalSince1970 + 5.0;
    YZLog(@"launch: main UI ready, opening player; autoplay in 2.5s");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([self isLandscapeWindow:[self hostWindow]]) {
            [self syncHostOrientationToPlayerWithReason:
                @"launch"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(1.2 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                if (![self isPlayerOpen] &&
                    ![self isLandscapeWindow:
                        [self hostWindow]] &&
                    !self.tabs.presentedViewController) {
                    [self openPlayer];
                }
            });
        } else if (![self isPlayerOpen] &&
            !self.tabs.presentedViewController) {
            [self openPlayer];
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self autoplayOnce];
    });
}

/// Single autoplay attempt only. v1.4 retried togglePlayPause
/// every 2s while the host was still asynchronously re-resolving
/// the restored session; repeated toggles racing that state
/// machine corrupted a Swift concurrency continuation (SIGBUS,
/// pc=0xb6e8e26d). One toggle after restore, then user control;
/// any failure just gives up and logs.
- (void)autoplayOnce {
    YZResolveBridge();
    id svc = YZPlayerService();
    NSInteger trackID = svc ? [YZBridge currentTrackID:svc] : 0;
    BOOL hostPlaying = svc && [YZBridge isPlaying:svc];
    BOOL ratePlaying = [self isPlaying];
    BOOL fnOK = gToggle && YZInTextSegment(gToggle);
    YZLog(@"autoplay once svc=%p fn=0x%lx fnOK=%d track=%ld "
          @"hostPlaying=%d ratePlaying=%d",
          svc, (unsigned long)gToggle, fnOK, (long)trackID,
          hostPlaying, ratePlaying);
    if (hostPlaying || ratePlaying) {
        YZLog(@"autoplay: already playing, no toggle");
        return;
    }
    if (!svc || !fnOK || trackID == 0) {
        YZLog(@"autoplay: gave up (svc/fn/track not ready), no retry");
        return;
    }
    YZLog(@"autoplay: toggling once");
    YZTogglePlayPause();
    YZLog(@"autoplay: toggle returned");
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
    self.lastBarPlayState = -2;
    self.lastCapsuleInfoAlpha = -1;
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
    [self layoutBarInWindow:window coordinator:nil];
}

/// Capsule morph sync (v1.5.55): the width morph used to be
/// triggered only from the 0.5s tick's layoutBar, so on tap it
/// started 0-0.5s after the player page began sliding up/down
/// -- sometimes in sync, sometimes visibly late and stuttery.
/// Callers that present/dismiss the player now invoke this in
/// the same runloop turn and pass the transition coordinator,
/// so the morph runs alongside the page transition with the
/// exact same timing.
- (void)layoutBarInWindow:(UIWindow *)window
              coordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    // The bar is owned by the transition while the interface
    // is landscape or a native return is in flight (rotated
    // bounds/center/transform). Laying it out with landscape
    // width here poisoned capsuleTargetWidth, and the next
    // portrait layout then animated the capsule from
    // landscape coordinates -- flying in from the right.
    if ([self isLandscapeWindow:window] ||
        self.nativeReturnActive) return;
    if (!self.bar) [self buildBar];
    if (self.bar.superview != window) [window addSubview:self.bar];
    if (window.subviews.lastObject != self.bar)
        [window bringSubviewToFront:self.bar];

    CGFloat width = window.bounds.size.width;
    BOOL widthBasisChanged = self.lastBarWindowWidth > 0 &&
        fabs(self.lastBarWindowWidth - width) > 1;
    self.lastBarWindowWidth = width;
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
    self.bar.frame = CGRectMake(0, barY, width, diameter);
    self.barDiameter = diameter;

    self.leftButton.frame = CGRectMake(margin, 0, diameter, diameter);
    self.rightButton.frame =
        CGRectMake(width - margin - diameter, 0, diameter, diameter);
    for (UIButton *button in @[self.leftButton, self.rightButton]) {
        UIView *disc = [button viewWithTag:7001];
        disc.frame = button.bounds;
        [button viewWithTag:7002].frame = button.bounds;
        [self layoutGlassDisc:disc radius:diameter / 2];
        [button viewWithTag:7002].layer.cornerRadius = diameter / 2;
        [button sendSubviewToBack:disc];
        if (button.imageView) [button bringSubviewToFront:button.imageView];
    }
    CGFloat capsuleX = (width - capsuleWidth) / 2;
    CGRect capsuleFrame =
        CGRectMake(capsuleX, 0, capsuleWidth, diameter);
    BOOL widthChanged =
        fabs(self.capsuleTargetWidth - capsuleWidth) > 1;
    BOOL capsuleWidening = capsuleWidth > self.capsuleTargetWidth;
    // Width-basis change (rotation landing): snap, never
    // morph from the other orientation's geometry.
    BOOL firstLayout = self.capsuleTargetWidth == 0 ||
        widthBasisChanged;
    if (widthBasisChanged) {
        self.capsuleMorphGeneration++;
        self.capsuleAnimating = NO;
        [self.capsule.layer removeAllAnimations];
    }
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
        // Fade info/ring WITH the morph (long recording:
        // sliding down to library left a wide BLANK capsule
        // for the whole morph, info only fading in after).
        self.lastCapsuleInfoAlpha = capsuleWidening ? 1 : 0;
        // Generation guard (v1.5.56): rapid open/close taps
        // start a second morph before the first completes;
        // the first completion then cleared capsuleAnimating
        // and refreshBar faded info/ring back mid-morph --
        // the occasional stutter. Only the latest morph may
        // finish. Own interruptible animation (modal slide
        // duration) instead of animateAlongsideTransition:
        // alongside animations queue on the in-flight page
        // transition and cannot reverse cleanly mid-flight,
        // BeginFromCurrentState reverses from the exact
        // presentation frame.
        NSInteger morphGeneration = ++self.capsuleMorphGeneration;
        (void)coordinator;
        [UIView animateWithDuration:0.35 delay:0
            options:UIViewAnimationOptionCurveEaseInOut |
                UIViewAnimationOptionBeginFromCurrentState |
                UIViewAnimationOptionAllowUserInteraction
            animations:^{
                applyCapsule();
                self.capsuleInfo.alpha = capsuleWidening ? 1 : 0;
                self.capsuleRing.opacity = capsuleWidening ? 1 : 0;
            } completion:^(BOOL done) {
                if (self.capsuleMorphGeneration != morphGeneration)
                    return;
                self.capsuleAnimating = NO;
                [self refreshBar];
            }];
    } else if (!self.capsuleAnimating &&
               !CGRectEqualToRect(self.capsule.frame, capsuleFrame)) {
        applyCapsule();
    }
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
        // Only touch the image when play state flips:
        // rebuilding the symbol every tick/refresh redrew
        // the capsule as a flash under rapid shaking.
        NSInteger playState = [self isPlaying] ? 1 : 0;
        if (playState != self.lastBarPlayState) {
            self.lastBarPlayState = playState;
            UIImageSymbolConfiguration *config =
                [UIImageSymbolConfiguration
                    configurationWithPointSize:22
                    weight:UIImageSymbolWeightSemibold];
            [self.capsulePlay setImage:
                [[UIImage systemImageNamed:
                    playState ? @"pause.fill" : @"play.fill"]
                    imageByApplyingSymbolConfiguration:config]
                forState:UIControlStateNormal];
        }
    } else {
        // Wide capsule: cover + title/artist, tap still opens
        // the player; no play icon competing with the text.
        if (self.lastBarPlayState != -1) {
            self.lastBarPlayState = -1;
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
        self.leftButton.alpha = 1;
        self.rightButton.alpha = 1;
        [self.leftButton viewWithTag:7002].alpha =
            (!playerOpen && selected == 0) ? 0.35 : 0;
        [self.rightButton viewWithTag:7002].alpha =
            (!playerOpen && selected == 2) ? 0.35 : 0;
        return;
    }
    CGFloat infoAlpha = playerOpen ? 0 : 1;
    if (fabs(self.lastCapsuleInfoAlpha - infoAlpha) > 0.01) {
        self.lastCapsuleInfoAlpha = infoAlpha;
        [UIView animateWithDuration:0.2 animations:^{
            self.capsuleInfo.alpha = infoAlpha;
        }];
    }
    CGFloat ringOpacity = playerOpen ? 0 : 1;
    if (fabs(self.capsuleRing.opacity - ringOpacity) > 0.01)
        self.capsuleRing.opacity = ringOpacity;
    if (!playerOpen) [self updateCapsuleRing];

    NSInteger selected = self.tabs.selectedIndex;
    BOOL leftSelected = !playerOpen && selected == 0;
    BOOL rightSelected = !playerOpen && selected == 2;
    // Disc opacity never changes with selection (whole-button
    // alpha made the unselected side wash out); selection shows
    // only via the ring stroke below.
    self.leftButton.alpha = 1;
    self.rightButton.alpha = 1;
    [self.leftButton viewWithTag:7002].alpha = leftSelected ? 0.35 : 0;
    [self.rightButton viewWithTag:7002].alpha = rightSelected ? 0.35 : 0;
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
    // Leaving the portrait player for home/library/explore:
    // shared state is portrait and the host is told to match.
    [self setPlayerLandscape:NO reason:@"select tab"];
    [self syncHostOrientationToPlayerWithReason:@"select tab"];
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
        // Morph the capsule wide in the same turn, alongside
        // the player sliding down -- not on the next 0.5s tick.
        UIWindow *window = [self hostWindow];
        if (window) {
            [self layoutBarInWindow:window
                        coordinator:self.playerVC.transitionCoordinator];
        }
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

- (void)handleCapsulePan:(UIPanGestureRecognizer *)pan {
    if (pan.state != UIGestureRecognizerStateEnded) return;
    CGPoint t = [pan translationInView:self.capsule];
    if (fabs(t.x) > 48 && fabs(t.x) > fabs(t.y) * 1.5) {
        if (t.x < 0) YZNextTrack(); else YZPreviousTrack();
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
    if ([self isLandscapeWindow:[self hostWindow]]) {
        // Player page in landscape is the native page; host
        // already landscape, shared state says so too.
        [self setPlayerLandscape:YES reason:@"open player"];
        self.landscapePageIsPlayer = YES;
        YZOpenNativePlayer();
        return;
    }
    [self setPlayerLandscape:NO reason:@"open player"];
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
    __weak typeof(self) weakSelf = self;
    [self.tabs presentViewController:self.playerVC animated:animated
        completion:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [strongSelf refreshPlayer];
            UIWindow *window = [strongSelf hostWindow];
            if (window && strongSelf.bar.superview == window) {
                [window bringSubviewToFront:strongSelf.bar];
            }
        }];
    if (animated) {
        // Morph the capsule narrow in the same turn, alongside
        // the player sliding up -- not on the next 0.5s tick.
        UIWindow *window = [self hostWindow];
        if (window) {
            [self layoutBarInWindow:window
                        coordinator:self.playerVC.transitionCoordinator];
        }
        [self refreshBar];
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
        @[@"star", @"text.bubble", @"list.bullet"];
    SEL actionSelectors[3] = {@selector(handleFavoriteTap),
        @selector(handleCommentsTap), @selector(handleQueueTap)};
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
        @[@"star", @"text.bubble", @"list.bullet"];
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
    if (self.fullLyrics) return;   // lyrics scroll wins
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
    cover.hidden = fullLyrics;
    UIImageView *topExt = [root viewWithTag:8003];
    YZLayoutTopExtension(topExt, width, safeTop, coverImage);
    if (fullLyrics) topExt.hidden = YES;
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
    coverNote.hidden = fullLyrics || cover.image != nil;
    YZSetSkeletonPulse(cover, !fullLyrics && cover.image == nil);
    YZSetSkeletonPulse(coverNote, !coverNote.hidden);

    UIView *lyricArea = [root viewWithTag:8020];
    CGFloat lyricTop = coverHeight - 70;
    lyricArea.frame = CGRectMake(0, lyricTop, width,
                                 MAX(0, titleRowY - lyricTop - 8));
    lyricArea.hidden = fullLyrics;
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
        liked = account && [YZBridge isLiked:account trackID:trackID];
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

- (void)handleFavoriteTap {
    // Native behavior: star opens the add-to-playlist panel
    // (「我喜欢」 included), it does not toggle like directly.
    YZResolveNative();
    id account = YZAccountStore();
    NSInteger trackID = [self currentTrackID];
    UIViewController *sheet = [self sheetWithTitle:@"收藏"];
    UIScrollView *scroll = [self scrollInSheet:sheet];
    CGFloat width = scroll.bounds.size.width;
    CGFloat y = 8;
    BOOL liked = account && [YZBridge isLiked:account trackID:trackID];
    UIButton *likedRow = [UIButton buttonWithType:UIButtonTypeSystem];
    likedRow.frame = CGRectMake(0, y, width, 52);
    likedRow.contentHorizontalAlignment =
        UIControlContentHorizontalAlignmentLeft;
    [likedRow setTitle:liked ? @"   ♥ 我喜欢的音乐（已收藏）"
                             : @"   ♥ 我喜欢的音乐"
        forState:UIControlStateNormal];
    [likedRow setTitleColor:[UIColor labelColor]
        forState:UIControlStateNormal];
    [likedRow addTarget:self action:@selector(handleLikedRowTap)
        forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:likedRow];
    y += 52;
    NSArray<NSDictionary *> *playlists =
        account ? [YZBridge playlistRows:account] : @[];
    YZLog(@"favorite tap track=%ld account=%@ liked=%d playlists=%lu "
          @"toggleLikeSym=%p playlistTracksSym=%p",
          (long)trackID, account ? @"ok" : @"NIL", liked,
          (unsigned long)playlists.count,
          (void *)gToggleLikeSym, (void *)gPlaylistTracksSym);
    for (NSDictionary *playlist in playlists) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
        row.frame = CGRectMake(0, y, width, 52);
        row.contentHorizontalAlignment =
            UIControlContentHorizontalAlignmentLeft;
        row.titleLabel.numberOfLines = 1;
        row.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [row setTitle:[NSString stringWithFormat:@"   %@（%@ 首）",
            playlist[@"name"] ?: @"", playlist[@"count"] ?: @0]
            forState:UIControlStateNormal];
        [row setTitleColor:[UIColor labelColor]
            forState:UIControlStateNormal];
        objc_setAssociatedObject(row, "yzPlaylistID", playlist[@"id"],
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addTarget:self action:@selector(handlePlaylistRowTap:)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:row];
        y += 52;
    }
    scroll.contentSize = CGSizeMake(width, y + 20);
    [self.playerVC presentViewController:sheet animated:YES completion:nil];
}

- (void)handleLikedRowTap {
    YZResolveNative();
    id account = YZAccountStore();
    NSInteger trackID = [self currentTrackID];
    YZLog(@"liked row tap track=%ld account=%@ sym=%p",
          (long)trackID, account ? @"ok" : @"NIL",
          (void *)gToggleLikeSym);
    [self.playerVC dismissViewControllerAnimated:YES completion:^{
        if (account && trackID != 0 && gToggleLikeSym) {
            self.likedTrackID = trackID;
            self.likedOptimistic = !self.likedOptimistic;
            [YZBridge toggleLike:account trackID:trackID
                       fnPointer:(NSUInteger)gToggleLikeSym];
            [self refreshFavoriteButton];
            // Re-read host state after the async toggle lands; if
            // the host did not change, the log shows the chain broke
            // inside toggleLike, not in our presentation.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(1.5 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                BOOL nowLiked = [YZBridge isLiked:account
                    trackID:trackID];
                YZLog(@"toggleLike recheck track=%ld liked=%d",
                      (long)trackID, nowLiked);
                self.likedOptimistic = nowLiked;
                [self refreshFavoriteButton];
            });
        }
    }];
}

- (void)handlePlaylistRowTap:(UIButton *)row {
    YZResolveNative();
    NSInteger trackID = [self currentTrackID];
    NSInteger playlistID =
        [objc_getAssociatedObject(row, "yzPlaylistID") integerValue];
    YZLog(@"playlist row tap track=%ld playlist=%ld sym=%p ctx=%lx",
          (long)trackID, (long)playlistID,
          (void *)gPlaylistTracksSym,
          (unsigned long)YZMusicLibraryContext());
    [self.playerVC dismissViewControllerAnimated:YES completion:^{
        if (gPlaylistTracksSym) {
            [YZBridge addToPlaylistWithTrackID:trackID
                playlistID:playlistID
                fnPointer:(NSUInteger)gPlaylistTracksSym
                context:YZMusicLibraryContext()
                completion:^(BOOL ok, NSString *error) {
                    YZLog(@"addToPlaylist ok=%d error=%@", ok, error);
                }];
        }
    }];
}

- (UIViewController *)sheetWithTitle:(NSString *)title {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor systemBackgroundColor];
    vc.title = title;
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        nav.sheetPresentationController.detents = @[
            [UISheetPresentationControllerDetent mediumDetent],
            [UISheetPresentationControllerDetent largeDetent]];
        nav.sheetPresentationController.prefersGrabberVisible = YES;
    }
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(dismissSheet:)];
    return nav;
}

- (void)dismissSheet:(id)sender {
    [self.playerVC dismissViewControllerAnimated:YES completion:nil];
}

- (UIScrollView *)scrollInSheet:(UIViewController *)nav {
    UIViewController *vc =
        ((UINavigationController *)nav).topViewController;
    UIScrollView *scroll = [[UIScrollView alloc]
        initWithFrame:vc.view.bounds];
    scroll.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:scroll];
    return scroll;
}

- (void)handleCommentsTap {
    YZResolveNative();
    NSInteger trackID = [self currentTrackID];
    UIViewController *sheet = [self sheetWithTitle:@"评论"];
    UIScrollView *scroll = [self scrollInSheet:sheet];
    UILabel *loading = [[UILabel alloc] initWithFrame:
        CGRectMake(20, 20, 300, 24)];
    loading.text = @"加载中…";
    loading.textColor = [UIColor secondaryLabelColor];
    [scroll addSubview:loading];
    [self.playerVC presentViewController:sheet animated:YES completion:nil];
    YZLog(@"comments tap track=%ld sym=%p ctx=%lx",
          (long)trackID, (void *)gSongCommentsSym,
          (unsigned long)YZMusicLibraryContext());
    if (trackID == 0 || !gSongCommentsSym) {
        loading.text = [NSString stringWithFormat:
            @"评论不可用（track=%ld 符号%@）", (long)trackID,
            gSongCommentsSym ? @"已解析" : @"未解析"];
        return;
    }
    __weak UIScrollView *weakScroll = scroll;
    [YZBridge loadCommentsWithTrackID:trackID
        fnPointer:(NSUInteger)gSongCommentsSym
        context:YZMusicLibraryContext()
        completion:^(NSArray<NSDictionary *> *rows, NSString *error) {
        YZLog(@"comments loaded rows=%lu error=%@",
              (unsigned long)rows.count, error);
        UIScrollView *scroll = weakScroll;
        if (!scroll) return;
        for (UIView *sub in [scroll.subviews copy]) {
            [sub removeFromSuperview];
        }
        CGFloat width = scroll.bounds.size.width;
        CGFloat y = 16;
        if (rows.count == 0) {
            UILabel *empty = [[UILabel alloc] initWithFrame:
                CGRectMake(20, y, width - 40, 48)];
            empty.numberOfLines = 0;
            empty.text = error
                ? [NSString stringWithFormat:@"评论加载失败：%@", error]
                : @"暂无评论";
            empty.textColor = [UIColor secondaryLabelColor];
            [scroll addSubview:empty];
            y += 40;
        }
        for (NSDictionary *row in rows) {
            UILabel *name = [[UILabel alloc] initWithFrame:
                CGRectMake(20, y, width - 40, 20)];
            name.text = [NSString stringWithFormat:@"%@  ♥ %@",
                row[@"name"] ?: @"", row[@"likes"] ?: @0];
            name.font = [UIFont systemFontOfSize:13
                weight:UIFontWeightSemibold];
            name.textColor = [UIColor secondaryLabelColor];
            [scroll addSubview:name];
            y += 22;
            UILabel *content = [[UILabel alloc] init];
            content.text = row[@"content"] ?: @"";
            content.font = [UIFont systemFontOfSize:15];
            content.numberOfLines = 0;
            CGSize size = [content sizeThatFits:
                CGSizeMake(width - 40, CGFLOAT_MAX)];
            content.frame = CGRectMake(20, y, width - 40, size.height);
            [scroll addSubview:content];
            y += size.height + 18;
        }
        scroll.contentSize = CGSizeMake(width, y + 20);
    }];
}

- (void)handleQueueTap {
    YZResolveNative();
    id svc = YZPlayerService();
    NSArray<NSDictionary *> *rows =
        svc ? [YZBridge upcomingRows:svc] : @[];
    YZLog(@"queue tap svc=%@ rows=%lu jumpSym=%p currentTrack=%ld",
          svc ? @"ok" : @"NIL", (unsigned long)rows.count,
          (void *)gJumpUpcoming, (long)[self currentTrackID]);
    UIViewController *sheet = [self sheetWithTitle:@"播放列表"];
    UIScrollView *scroll = [self scrollInSheet:sheet];
    CGFloat width = scroll.bounds.size.width;
    CGFloat y = 8;
    if (rows.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:
            CGRectMake(20, 20, width - 40, 24)];
        empty.text = @"队列为空";
        empty.textColor = [UIColor secondaryLabelColor];
        [scroll addSubview:empty];
        y += 48;
    }
    for (NSUInteger i = 0; i < rows.count; i++) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
        row.frame = CGRectMake(0, y, width, 52);
        row.tag = 9000 + (NSInteger)i;
        row.contentHorizontalAlignment =
            UIControlContentHorizontalAlignmentLeft;
        row.titleLabel.numberOfLines = 1;
        row.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [row setTitle:[NSString stringWithFormat:@"   %@ — %@",
            rows[i][@"name"] ?: @"", rows[i][@"artist"] ?: @""]
            forState:UIControlStateNormal];
        [row setTitleColor:[UIColor labelColor]
            forState:UIControlStateNormal];
        objc_setAssociatedObject(row, "yzTrackID", rows[i][@"id"],
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addTarget:self action:@selector(handleQueueRowTap:)
            forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:row];
        y += 52;
    }
    scroll.contentSize = CGSizeMake(width, y + 20);
    [self.playerVC presentViewController:sheet animated:YES completion:nil];
}

- (void)handleQueueRowTap:(UIButton *)row {
    YZResolveNative();
    id svc = YZPlayerService();
    NSInteger index = row.tag - 9000;
    NSInteger trackID =
        [objc_getAssociatedObject(row, "yzTrackID") integerValue];
    YZLog(@"queue row tap index=%ld track=%ld sym=%p inText=%d",
          (long)index, (long)trackID, (void *)gJumpUpcoming,
          gJumpUpcoming ? YZInTextSegment(gJumpUpcoming) : NO);
    [self.playerVC dismissViewControllerAnimated:YES completion:^{
        if (svc && gJumpUpcoming && YZInTextSegment(gJumpUpcoming)) {
            YZSwiftTwoInts(gJumpUpcoming, svc, index, trackID);
            YZLog(@"jumpToUpcoming called index=%ld track=%ld",
                  (long)index, (long)trackID);
        }
    }];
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


/// Observe the host shake-to-rotate at its geometry
/// request: flip the ONE shared player+host orientation and
/// let the host request pass, on every page alike.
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

/// Portrait pin (v1.5.54): force the app delegate's supported
/// orientations to portrait during the guard window after a
/// native-landscape return lands. Installed lazily on the
/// delegate's own class (SwiftUI adaptor delegate; the class
/// may not exist yet at constructor time).
static UIInterfaceOrientationMask (*gOrigSupportedOrientations)(
    id, SEL, UIApplication *, UIWindow *);
static UIInterfaceOrientationMask YZSupportedOrientations(
    id self_, SEL _cmd, UIApplication *app, UIWindow *window) {
    if ([NSDate timeIntervalSinceReferenceDate] <
            gPortraitPinUntil) {
        return UIInterfaceOrientationMaskPortrait;
    }
    if (gOrigSupportedOrientations) {
        return gOrigSupportedOrientations(self_, _cmd, app, window);
    }
    // Installed on the SwiftUI adaptor (which had no such
    // method): forward to its wrapped delegate so the host
    // forced-mask behaviour is untouched while unpinned.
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
static void YZEnsureOrientationPinInstalled(void) {
    static BOOL installed;
    if (installed) return;
    SEL sel = @selector(application:
        supportedInterfaceOrientationsForWindow:);
    // SwiftUI's delegate adaptor forwards to the host's own
    // delegate class (DownloadAppDelegate), which is where
    // supportedInterfaceOrientationsForWindow: actually lives;
    // swizzling the adaptor would find no method (or worse,
    // bypass the forwarding). Find the host class by name,
    // falling back to the delegate's class if it defines it.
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
    // Install on BOTH the host delegate class and the actual
    // UIApplication.delegate class (SwiftUI adaptor). Pinning
    // only DownloadAppDelegate (v1.5.54/55) did not stop the
    // black-corner rotation: UIKit asks the adaptor, and if
    // the adaptor does not forward this optional method the
    // host implementation (and our swizzle on it) is never
    // consulted. Adding the method to the adaptor makes
    // UIKit ask us; unpinned we forward (above).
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
            orig = (IMP)1; // added; forwarding path above
        }
        if (orig) {
            anyInstalled = YES;
            YZLog(@"native return: orientation pin installed on %@",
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
