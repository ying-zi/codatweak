#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#include <string.h>
static NSString *const G=@"group.a4cb01159be1f588.1";


// iOS 26 / other-certificate fix: the App Group id above is the
// owner's signing group. Other users' signing tools rewrite the
// application-groups entitlement to THEIR group, so hardcoding this
// id left bridge and appex with no shared container (widget stuck
// on the white music.note placeholder, tap = paused Link open).
// SecTask entitlement APIs are macOS-only in the SDK, so discover
// the group from the embedded provisioning profile instead (host
// app bundle; appex reads the same host profile): prefer the
// hardcoded id when entitled (owner unchanged), else the first
// entitled group.* id, else the hardcoded fallback.
// SideStore/AltStore test: AltSign provisions the App Group declared
// in the IPA binaries' entitlements and writes the ACTUAL group id
// (declared id + ".TEAMID") into Info.plist ALTAppGroups (host app
// and appex both). That is authoritative when present, so it wins
// over the provisioning profile, which wins over the hardcoded id.
static NSString *cwbGroupSource=@"fallback";
static NSString *CWBResolvedGroupID(NSString *fallback){
 static NSString *resolved=nil; static dispatch_once_t once;
 dispatch_once(&once,^{ resolved=fallback; @try{
  id alt=[NSBundle mainBundle].infoDictionary[@"ALTAppGroups"];
  NSArray *altGroups=[alt isKindOfClass:[NSArray class]]?alt:([alt isKindOfClass:[NSString class]]?@[alt]:nil);
  for(id g in altGroups){ if([g isKindOfClass:[NSString class]] && [g hasPrefix:@"group."]){ resolved=g; cwbGroupSource=@"alt"; return; } }
  NSString *bundlePath=[NSBundle mainBundle].bundlePath;
  NSArray<NSString *> *candidates=@[
   [bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"],
   [[[bundlePath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"embedded.mobileprovision"]];
  for(NSString *path in candidates){
   NSData *raw=[NSData dataWithContentsOfFile:path]; if(!raw.length) continue;
   NSRange start=[raw rangeOfData:[@"<?xml" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0,raw.length)];
   NSRange end=[raw rangeOfData:[@"</plist>" dataUsingEncoding:NSUTF8StringEncoding] options:NSDataSearchBackwards range:NSMakeRange(0,raw.length)];
   if(start.location==NSNotFound || end.location==NSNotFound) continue;
   NSData *plist=[raw subdataWithRange:NSMakeRange(start.location,end.location+end.length-start.location)];
   id root=[NSPropertyListSerialization propertyListWithData:plist options:0 format:nil error:nil];
   NSArray *groups=nil;
   if([root isKindOfClass:[NSDictionary class]]) groups=root[@"Entitlements"][@"com.apple.security.application-groups"];
   if([groups isKindOfClass:[NSArray class]] && groups.count){
    if([groups containsObject:fallback]){ cwbGroupSource=@"profile"; }
    else {
     for(id g in groups){ if([g isKindOfClass:[NSString class]] && [g hasPrefix:@"group."]){ resolved=g; cwbGroupSource=@"profile"; break; } }
    }
    break;
   }
  }
 } @catch(id e){} });
 return resolved;
}
static NSString *WG(void){ return CWBResolvedGroupID(G); }
static NSString *WGSource(void){ (void)WG(); return cwbGroupSource; }
static double launchTime=0; static double lastCommand=0; static double handledStamp=0; static BOOL desiredPlaying=NO; static NSString *lastKey=nil;
static void blog(NSString *msg);
static void scheduleQueueRefresh(NSString *reason);
static void scheduleLyricRefresh(NSString *reason);
static BOOL lyricScheduleReady=NO; static NSString *lyricScheduleTitle=nil;
static void clearNextFields(NSUserDefaults *d);
static void clearPrevFields(NSUserDefaults *d);
static NSString *skipPreTitle=nil; static double skipOptimisticUntil=0; // v2.3 optimistic skip guard
// handledStamp must survive relaunch: command.txt stays in the App Group
// container, and an in-memory stamp resets to 0 on every launch, so an
// already-executed pause command was replayed after relaunch (log: age
// 25.28 / 50.57 desired=0 toggled autoplay back to paused).
static NSURL *groupURL(NSString *name){ NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()]; return dir?[dir URLByAppendingPathComponent:name]:nil; }
static void loadHandledStamp(void){ NSURL *u=groupURL(@"handled-stamp.txt"); NSString *t=u?[NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil]:nil; double v=[t doubleValue]; if(v>handledStamp) handledStamp=v; }
static void persistHandledStamp(void){ NSURL *u=groupURL(@"handled-stamp.txt"); if(u) [[NSString stringWithFormat:@"%.3f",handledStamp] writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
static void deleteCommandIfUnchanged(NSString *txt){ NSURL *u=groupURL(@"command.txt"); if(!u) return; NSString *cur=[NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil]; if([cur isEqualToString:txt]) [[NSFileManager defaultManager] removeItemAtURL:u error:nil]; }
static NSString *appStateStr(void){ UIApplicationState st=[UIApplication sharedApplication].applicationState; return st==UIApplicationStateActive?@"active":(st==UIApplicationStateInactive?@"inactive":@"background"); }
static NSString *sharedStateStr(void){ NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()]; return [NSString stringWithFormat:@"sharedPlaying=%d sharedDesired=%d sharedStamp=%.3f sharedElapsed=%.2f",[d boolForKey:@"playing"],[d boolForKey:@"desiredPlaying"],[d doubleForKey:@"stamp"],[d doubleForKey:@"elapsed"]]; }
static double lastLoggedRate=-999; static NSString *lastLoggedKey=nil;
static NSString *lastReloadSongKey=nil;
static NSString *trueTitle=nil; static NSString *trueArtist=nil; static NSString *trueAlbum=nil; static double trueDur=0;
static NSString *lastRawTitle=nil; static NSString *lastRawArtist=nil;
static BOOL prevHasArtwork=NO; // v2.2:
static double coverRecheck1=0, coverRecheck2=0; // post-track-change cover rechecks
static CGSize lastArtworkBounds={0,0};
static double lastCoverEncodeAt=0; static int coverGen=0; // v2.2:
static int publishGen=0; static BOOL lastPubPlaying=NO; static BOOL havePubPlaying=NO; // v2.2:
static dispatch_queue_t coverQ(void){ static dispatch_queue_t q=nil; static dispatch_once_t o; dispatch_once(&o,^{ q=dispatch_queue_create("coda.widget.cover",DISPATCH_QUEUE_SERIAL); }); return q; }
static NSString *lastLyricLogged=nil; static double prevElapsed=-1; static double prevDur=0;
// v2.2 test: current lock-screen lyric line (Now Playing title while
// Coda rewrites it), published separately so true-song identity and
// title never depend on it. Empty when no lyric is being shown.
static NSString *currentLyric=nil; static double lastLyricReload=0;
static NSString *fnvHash(NSData *data){ unsigned long long h=1469598103934665603ULL; const unsigned char *b=data.bytes; for(NSUInteger i=0;i<data.length;i++){h^=b[i]; h*=1099511628211ULL;} return [NSString stringWithFormat:@"%llx",h]; }
extern void CWBReloadWidgetTimelines(void);
extern void CWBLogWidgetConfigs(void);
static int reloadGen=0; static NSString *pendingReloadReason=nil; static double lastReloadFire=0;
// v2.2 test (tap animation delay): a widget tap already reloads the
// timeline from the intent with the desired state. The bridge then
// added a 0.6s-coalesced state-flip reload plus 0.9s queue/lyric
// refresh reloads, so the morph started late / was re-rendered
// mid-flight. lastTapAt + the next-track snapshot at tap time let
// reloadW drop only the redundant post-tap reloads (data unchanged);
// anything that actually changed still reloads as before.
static double lastTapAt=0; static NSString *tapNextSnapshot=nil;
// Cover name churns (cleared then restored) on every queue
// refresh, so next-track identity here is title|id only.
static NSString *nextSnapshotStr(void){ NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()]; return [NSString stringWithFormat:@"%@|%@",[d stringForKey:@"nextTitle"]?:@"",[d objectForKey:@"nextId"]?:@0]; }
static BOOL inTapWindow(void){ return lastTapAt>0 && CFAbsoluteTimeGetCurrent()-lastTapAt<3.0; }
static void reloadWNow(NSString *reason, BOOL prevPlaying, BOOL newPlaying){
 // Public WidgetCenter first (bridge already links WidgetKit); private
 // WGWidgetCenter fallback. Verify selectors before calling: bridge5
 // crashed at launch calling reloadTimelinesOfKind: on WGWidgetCenter.
 // Log every request so the next log proves whether a reload was even
 // requested on an in-app pause/play, and through which class/selector.
 @try{
  // WidgetCenter is Swift-only: NSClassFromString(@"WidgetCenter") and
  // WGWidgetCenter/sharedCenter do not exist from ObjC (bridge9 log:
  // center=0x0 responds=0, every reload SKIPPED, provider never loaded
  // on in-app pause/play). Call the Swift shim linked into this dylib.
  blog([NSString stringWithFormat:@"reload req reason=%@ via=swift-shim prevPlaying=%d newPlaying=%d app=%@ %@",reason,prevPlaying,newPlaying,appStateStr(),sharedStateStr()]);
  // stamp fire time so provider log can show wake delay after this reload
  NSUserDefaults *sd=[[NSUserDefaults alloc] initWithSuiteName:WG()];
  [sd setDouble:[[NSDate date] timeIntervalSince1970] forKey:@"reloadFireStamp"];
  lastReloadFire=[NSDate date].timeIntervalSince1970;
  CWBReloadWidgetTimelines();
  blog([NSString stringWithFormat:@"reload sent reason=%@ via=swift-shim",reason]);
 } @catch(id e){ blog([NSString stringWithFormat:@"reload EXCEPTION reason=%@ %@",reason,e]); }
}
static void reloadW(NSString *reason, BOOL prevPlaying, BOOL newPlaying){
 // v2.2 test: queue refresh fires 0.9s after a state flip and its
 // next-ready/next-cover reload landed another 0.6s later, right
 // after the tap morph. If the next-track fields are exactly what
 // they were at tap time there is nothing new to show: skip this
 // reload (fields are already written; heartbeat/provider wake
 // picks them up). Changed next fields reload exactly as before.
 if(([reason isEqualToString:@"next-ready"]||[reason isEqualToString:@"next-cover"]) && inTapWindow() && tapNextSnapshot && [nextSnapshotStr() isEqualToString:tapNextSnapshot]){
  blog([NSString stringWithFormat:@"reload suppressed tap-window reason=%@ tapAge=%.2f app=%@ %@",reason,CFAbsoluteTimeGetCurrent()-lastTapAt,appStateStr(),sharedStateStr()]);
  return;
 }
 // Coalesce: track change emits rate 1->0->1 and lyric->true title within
 // ~1.3s; bridge10 sent 6 reloads in that window and system never loaded
 // provider afterwards (throttled/ignored). Wait for stability, send ONE.
 // bridge13: manual lock-screen skip relies on this ONE background reload,
 // so fire sooner: song-change 1.0s (cover lands ~0.9s after track detect
 // in bridge11 log; earlier risks stale cover + a second reload),
 // state-flip 0.6s (no cover involved).
 double delay=[reason isEqualToString:@"song-change"]?1.0:0.6;
 int gen=++reloadGen; pendingReloadReason=[reason copy];
 blog([NSString stringWithFormat:@"reload coalesced scheduled gen=%d reason=%@ prevPlaying=%d newPlaying=%d app=%@ fireIn=%.1fs %@",gen,reason,prevPlaying,newPlaying,appStateStr(),delay,sharedStateStr()]);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
   if(gen!=reloadGen){ blog([NSString stringWithFormat:@"reload coalesced superseded gen=%d latest=%d",gen,reloadGen]); return; }
   NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
   blog([NSString stringWithFormat:@"reload coalesced FIRE gen=%d reason=%@ app=%@ %@",gen,pendingReloadReason,appStateStr(),sharedStateStr()]);
   reloadWNow(pendingReloadReason,prevPlaying,[d boolForKey:@"playing"]);
 });
}
static void writeInfoInner(NSDictionary *info, BOOL forceDesired){
 if(!info) return;
 NSString *rawTitle=info[MPMediaItemPropertyTitle]?:@""; NSString *artist=info[MPMediaItemPropertyArtist]?:@"";
 NSString *album=info[MPMediaItemPropertyAlbumTitle]?:@"";
 double dur=[info[MPMediaItemPropertyPlaybackDuration] doubleValue];
 double el=[info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
 double rate=[info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
 BOOL playing=forceDesired?desiredPlaying:(rate>0.01);
 // True-song identity must NOT use title OR artist: Coda 0.1.8
 // lock-screen lyrics rewrite title=lyric line and
 // artist="song \u00b7 artist" on every line, while duration, album and
 // artwork stay the song's (proven in v1.36 lyrics cache logic).
 // bridge11 keyed identity on artist|album|dur, so the first lyric
 // write changed artist, looked like a new track, and cached the
 // lyric line as the true title -- widget kept showing lyrics.
 // Use the v1.36 cache rules instead: new song on first write,
 // duration change >1.5s (tolerance: 229.328->230.110 refinement is
 // the same song), album change, or track-start write (elapsed ~0,
 // no artwork yet, title/artist moved). Same duration+album with
 // moved title/artist = lyric line, suppressed.
 // v2.2:
 // bridgeSync~0 and no bridgeCoverBg -- so neither synchronize nor
 // cover encode is the main-thread cost. Remaining per-write work:
 // fetching the artwork object / reading its bounds, and the ~8
 // suite setObject calls (each may flush synchronously, which is
 // why synchronize itself measures ~0). Fix both: fetch artwork
 // only when it can matter (track start / none seen yet / cover
 // recheck due), bounds only inside the encode branch, and move
 // routine defaults publishing to the background queue (below).
 // Sub-timings bridgeArt/bridgeDefaults/bridgeDefaultsBg/
  
 double nowT=CFAbsoluteTimeGetCurrent();
 BOOL recheckWindow=(coverRecheck1>0 && nowT>=coverRecheck1) || (coverRecheck2>0 && nowT>=coverRecheck2);
 BOOL fetchArtwork=(el<=2.0 || !prevHasArtwork || recheckWindow);
 MPMediaItemArtwork *art0=fetchArtwork?info[MPMediaItemPropertyArtwork]:nil;
 // v2.2:
 // cover on every Now Playing write (lyric lines / elapsed polls,
 // ~2/s on the main thread). Encode is gated below to track
 // change / artwork appearing / no cover stored yet -- once per
 // song, not per write. Identity never used the hash, so lyric
 // suppression and true-song caching are unchanged.
 BOOL hasArtwork = fetchArtwork ? (art0 != nil) : prevHasArtwork;
 BOOL titleMoved = ![rawTitle isEqualToString:lastRawTitle?:@""];
 BOOL artistMoved = ![artist isEqualToString:lastRawArtist?:@""];
 NSString *reason=nil;
 if(!trueTitle.length) reason=@"first";
 else if(dur>0 && trueDur>0 && fabs(dur-trueDur)>1.5) reason=@"duration";
 else if(album.length && trueAlbum.length && ![album isEqualToString:trueAlbum]) reason=@"album";
 else if(el>=0 && el<=1.0 && !hasArtwork && (titleMoved||artistMoved)) reason=@"track-start";
 else if(prevElapsed>5 && prevDur>0 && prevElapsed>prevDur-8 && el<5 &&
         ![rawTitle isEqualToString:trueTitle] &&
         [artist isEqualToString:trueArtist?:@""]) reason=@"elapsed-reset";
 BOOL trackChanged = reason != nil;
 BOOL identityChanged = trackChanged;
 BOOL elapsedReset = [reason isEqualToString:@"elapsed-reset"] || [reason isEqualToString:@"track-start"];
 NSString *key=[NSString stringWithFormat:@"%@|%@|%@|%.0f",trueTitle?:rawTitle,trueArtist?:artist,trueAlbum?:album,trueDur>0?trueDur:dur];
 if(trackChanged){
   blog([NSString stringWithFormat:@"track-detect reason=%@ identityChanged=%d elapsedReset=%d app=%@ rawTitle=%@ artist=%@ album=%@ dur=%.3f el=%.2f prevEl=%.2f prevDur=%.3f hasArt=%d rate=%.2f",reason,identityChanged,elapsedReset,appStateStr(),rawTitle,artist,album,dur,el,prevElapsed,prevDur,(int)hasArtwork,rate]);
   trueTitle=[rawTitle copy]; trueArtist=[artist copy]; trueAlbum=[album copy];
   if(dur>0) trueDur=dur;
   key=[NSString stringWithFormat:@"%@|%@|%@|%.0f",trueTitle,trueArtist,trueAlbum,trueDur];
 } else {
   if(dur>0 && trueDur<=0) trueDur=dur;
   if((titleMoved||artistMoved) &&
      (![rawTitle isEqualToString:trueTitle] || ![artist isEqualToString:trueArtist?:@""]) &&
      ![rawTitle isEqualToString:lastLyricLogged]){
     lastLyricLogged=[rawTitle copy];
     blog([NSString stringWithFormat:@"lyric-suppressed trueTitle=%@ lyricLine=%@ rawArtist=%@ trueArtist=%@ trueAlbum=%@ dur=%.3f el=%.2f app=%@",trueTitle,rawTitle,artist,trueArtist,trueAlbum,dur,el,appStateStr()]);
   }
 }
 // v2.2 test: lyric line = raw title only when it differs from the
 // true song title (lock-screen lyric rewrite). Raw title back to
 // the true title (track start, instrumental, pause revert) clears
 // it, so the widget falls back to the true song name.
 NSString *newLyric=(!trackChanged && rawTitle.length && ![rawTitle isEqualToString:trueTitle]) ? rawTitle : @"";
 BOOL lyricChanged=![newLyric isEqualToString:currentLyric?:@""];
 if(lyricChanged) currentLyric=[newLyric copy];
 lastRawTitle=[rawTitle copy]; lastRawArtist=[artist copy];
 NSString *title=trueTitle;
 prevElapsed=el; prevDur=dur;
 if(!forceDesired && !trackChanged && CFAbsoluteTimeGetCurrent()-lastCommand<1.5){ blog([NSString stringWithFormat:@"writeInfo SUPPRESSED stale force=%d rate=%.2f playing=%d desired=%d handled=%.3f lastCmdAge=%.2f app=%@ title=%@ elapsed=%.2f %@",forceDesired,rate,playing,desiredPlaying,handledStamp,CFAbsoluteTimeGetCurrent()-lastCommand,appStateStr(),title,el,sharedStateStr()]); return; } // stale pre-toggle write
 if(!forceDesired && !trackChanged && skipPreTitle && CFAbsoluteTimeGetCurrent()<skipOptimisticUntil && [title isEqualToString:skipPreTitle]){ blog([NSString stringWithFormat:@"writeInfo SUPPRESSED optimistic-skip title=%@ elapsed=%.2f %@",title,el,sharedStateStr()]); return; } // host has not switched yet; do not overwrite the optimistic track
 lastKey=[key copy];
 NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
 BOOL prevPlaying=havePubPlaying?lastPubPlaying:[d boolForKey:@"playing"];
 BOOL widgetLyricsOn=[d boolForKey:@"widgetLyricsEnabled"];
 // v2.2:
 // writes to background (bridgeWrite ~0), but lyric-line writes were
 // still "important" and published synchronously on main --
 // bridgeDefaults ~50ms every ~3s, hitch50 each time. Only track
 // change / state flip / forced desired stay synchronous (reload
 // ordering vs cover and pause morph). A lyric-only write now goes
 // to the same background serial queue, generation-guarded like
 // routine writes (a later track change bumps the generation, so a
 // queued lyric write can never land on the new song), and the
 // fallback per-line reload below fires only after that publish
 // lands, so the provider never reads the previous line.
 BOOL syncImportant=forceDesired || trackChanged || playing!=prevPlaying;
 BOOL lyricOnlyWrite=!syncImportant && lyricChanged && playing && widgetLyricsOn;
 if(trackChanged){ clearNextFields(d); clearPrevFields(d); skipPreTitle=nil; skipOptimisticUntil=0; } // stale prediction must not pre-schedule the wrong song
 // Fallback reload decision, captured now; executed immediately for
 // synchronous writes, after the background publish for lyric-only.
 BOOL lyricReloadDue=lyricChanged && playing && widgetLyricsOn && !(lyricScheduleReady && [lyricScheduleTitle isEqualToString:trueTitle?:@""]);
 NSString *lyricLineCap=[currentLyric copy]?:@""; double lyricElCap=el;
 void (^doLyricReload)(void)=^{
   double nowT=[NSDate date].timeIntervalSince1970;
   if(nowT-lastLyricReload>=1.2){
     lastLyricReload=nowT;
     blog([NSString stringWithFormat:@"lyric-reload line=%@ elapsed=%.2f app=%@",lyricLineCap,lyricElCap,appStateStr()]);
     reloadWNow(@"lyric-line",YES,YES);
   } else {
     blog([NSString stringWithFormat:@"lyric-reload coalesced line=%@ sinceLast=%.2f",lyricLineCap,nowT-lastLyricReload]);
     dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
       NSUserDefaults *dd=[[NSUserDefaults alloc] initWithSuiteName:WG()];
       if([dd boolForKey:@"playing"] && [dd boolForKey:@"widgetLyricsEnabled"] &&
          [NSDate date].timeIntervalSince1970-lastLyricReload>=1.2){
         lastLyricReload=[NSDate date].timeIntervalSince1970;
         blog([NSString stringWithFormat:@"lyric-reload deferred line=%@",[dd stringForKey:@"lyricLine"]?:@""]);
         reloadWNow(@"lyric-line-deferred",YES,YES);
       }
     });
   }
 };
 { // publish: sync-important writes stay synchronous on main (reload
   // ordering); lyric-only and routine writes go to the background
   // serial queue in arrival order, generation-guarded so a stale
   // queued write can never land after a track change / state flip.
   
   NSString *pTitle=[title copy]?:@"", *pArtist=[trueArtist copy]?:@"", *pAlbum=[trueAlbum copy]?:@"", *pLyric=[currentLyric copy]?:@"";
   double pStamp=[NSDate date].timeIntervalSince1970;
   void (^publish)(NSUserDefaults*)=^(NSUserDefaults *dd){
     [dd setObject:pTitle forKey:@"title"]; [dd setObject:pArtist forKey:@"artist"]; [dd setObject:pAlbum forKey:@"album"];
     [dd setDouble:el forKey:@"elapsed"]; [dd setDouble:dur forKey:@"duration"];
     [dd setBool:playing forKey:@"playing"]; if(playing) [dd setBool:NO forKey:@"tapLink"]; [dd setDouble:pStamp forKey:@"stamp"];
     [dd setObject:pLyric forKey:@"lyricLine"]; if(lyricChanged) [dd setDouble:pStamp forKey:@"lyricStamp"];
   };
   if(syncImportant){ publishGen++; publish(d); }
   else { int gen=lyricOnlyWrite?++publishGen:publishGen; BOOL fireReload=lyricOnlyWrite && lyricReloadDue;
     dispatch_async(coverQ(),^{ if(gen!=publishGen) return; NSUserDefaults *dd=[[NSUserDefaults alloc] initWithSuiteName:WG()]; publish(dd); [dd synchronize];
       if(fireReload) dispatch_async(dispatch_get_main_queue(),^{ if(gen==publishGen) doLyricReload(); }); }); }
   lastPubPlaying=playing; havePubPlaying=YES;
 }
 // A track-change write can still carry the OLD artwork (the new
 // cover lands ~0.9s later, bridge11 log), so re-encode once at
 // +1.0s and once at +2.5s after a track change to catch the swap
 // -- at most 3 encodes per song instead of ~2 per second. A
 // bounds change also re-encodes immediately.
 double _nowCover=CFAbsoluteTimeGetCurrent();
 if(trackChanged){ coverRecheck1=_nowCover+1.0; coverRecheck2=_nowCover+2.5; }
 BOOL recheckDue=(coverRecheck1>0 && _nowCover>=coverRecheck1) || (coverRecheck2>0 && _nowCover>=coverRecheck2);
 BOOL boundsMoved=fetchArtwork && hasArtwork && (fabs(art0.bounds.size.width-lastArtworkBounds.width)>0.5 || fabs(art0.bounds.size.height-lastArtworkBounds.height)>0.5);
 NSString *coverNameNow=fetchArtwork?[d stringForKey:@"coverName"]:nil;
 // v2.2:
 // ~50ms x2/s after gating encode to track-change -- so a gate
 // condition (boundsMoved / coverName-empty / artwork toggling)
 // re-fires on routine writes, and/or synchronize is the cost.
 // Fix both without changing behaviour: (1) cover render+JPEG+
 // file write move to a serial background queue, completion on
 // main sets coverName and reloads if the cover actually changed;
 // (2) non-track-change encodes throttled to once per 3s (recheck
 // timers at +1.0/+2.5s still pass via recheckDue); (3) routine
 // writes synchronize on the background queue, state-flip/song
 // writes still synchronize synchronously before reload. Sub-
  BOOL coverDue=fetchArtwork && hasArtwork && (trackChanged || !prevHasArtwork || recheckDue || boundsMoved || !coverNameNow.length);
 BOOL throttled=!trackChanged && !recheckDue && lastCoverEncodeAt>0 && (_nowCover-lastCoverEncodeAt)<3.0;
 BOOL needCover=coverDue && !throttled;
 if(needCover){
   if(coverRecheck1>0 && _nowCover>=coverRecheck1) coverRecheck1=0;
   if(coverRecheck2>0 && _nowCover>=coverRecheck2) coverRecheck2=0;
   lastArtworkBounds=art0.bounds.size;
   lastCoverEncodeAt=_nowCover;
   int gen=++coverGen; NSString *forTitle=[title copy];
   MPMediaItemArtwork *artCap=art0;
   dispatch_async(coverQ(),^{
     
     UIImage *img0=[artCap imageWithSize:CGSizeMake(600,600)];
     NSData *jpeg0=img0?UIImageJPEGRepresentation(img0,0.85):nil;
     NSString *name=nil; BOOL wrote=NO;
     if(jpeg0){
       name=[NSString stringWithFormat:@"cover-%@.jpg",fnvHash(jpeg0)];
       NSURL *url=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()];
       NSUserDefaults *dd=[[NSUserDefaults alloc] initWithSuiteName:WG()];
       if(url && ![name isEqualToString:[dd stringForKey:@"coverName"]]) wrote=[jpeg0 writeToURL:[url URLByAppendingPathComponent:name] atomically:YES];
     }
     dispatch_async(dispatch_get_main_queue(),^{
       if(gen!=coverGen) return; // newer encode superseded this one
       if(!jpeg0){ prevHasArtwork=NO; return; } // retry on a later write
       NSUserDefaults *dd=[[NSUserDefaults alloc] initWithSuiteName:WG()];
       BOOL changed=name && ![name isEqualToString:[dd stringForKey:@"coverName"]];
       if(changed && wrote){ [dd setObject:name forKey:@"coverName"]; [dd synchronize];
         blog([NSString stringWithFormat:@"cover-updated name=%@ title=%@",name,forTitle?:@""]);
         reloadW(@"song-change",[dd boolForKey:@"playing"],[dd boolForKey:@"playing"]); }
     });
   });
 }
 BOOL coverChanged=NO; // async now; completion above reloads on change
 BOOL importantWrite=syncImportant; // lyric-only already synchronized on bg queue
 
 if(importantWrite){ [d synchronize]; }
 if(forceDesired || trackChanged || fabs(rate-lastLoggedRate)>0.01 || ![key isEqualToString:lastLoggedKey]){ blog([NSString stringWithFormat:@"writeInfo force=%d trackChanged=%d rate=%.2f playing=%d desired=%d handled=%.3f lastCmdAge=%.2f app=%@ title=%@ elapsed=%.2f dur=%.0f %@",forceDesired,trackChanged,rate,playing,desiredPlaying,handledStamp,lastCommand?CFAbsoluteTimeGetCurrent()-lastCommand:-1,appStateStr(),title,el,dur,sharedStateStr()]); lastLoggedRate=rate; lastLoggedKey=[key copy]; }
 // Reload ONLY on a real playing-state flip or a real song change
 // (artist|duration|cover; lyric title lines change every few seconds).
 // Reloading on every writeInfo (every lyric line / poll) burns the
 // WidgetKit reload budget, after which the system ignores reloads and
 // in-app pause/play never reaches the provider (log: sharedPlaying
 // flipped, no provider load followed).
 NSString *songKey=key;
 BOOL songChanged=trackChanged || coverChanged;
 if(playing!=prevPlaying || songChanged){
   blog([NSString stringWithFormat:@"state-change prevPlaying=%d newPlaying=%d songChanged=%d coverChanged=%d force=%d rate=%.2f app=%@ title=%@",prevPlaying,playing,songChanged,coverChanged,forceDesired,rate,appStateStr(),title]);
   lastReloadSongKey=[songKey copy];
   // v2.2 test: a pure play/pause flip (widget tap, in-app, lock
   // screen) has no cover to wait for, so the old 0.6s coalesce
   // only delayed the widget morph. Reload immediately. A flip
   // that is also a song change keeps the 1.0s song-change
   // coalesce exactly as before (cover lands ~0.9s later, and
   // track change emits rate 1->0->1 flips that must not each
   // spend a reload).
   if(playing!=prevPlaying && !songChanged){
     blog([NSString stringWithFormat:@"reload immediate state-flip prevPlaying=%d newPlaying=%d force=%d app=%@ %@",prevPlaying,playing,forceDesired,appStateStr(),sharedStateStr()]);
     reloadWNow(@"state-flip",prevPlaying,playing);
   } else {
     reloadW(@"song-change",prevPlaying,playing);
   }
 } else if(lyricReloadDue && !lyricOnlyWrite){
   // v2.2 test: one reload per lyric line, ONLY while the lyrics
   // switch is on (off = zero extra reloads, formal behaviour).
   // Lyric-only writes fire this after their background publish
   // lands (above); synchronous writes reach here already published.
   doLyricReload();
 }
 if(trackChanged){ lyricScheduleReady=NO; scheduleQueueRefresh(@"track-change"); scheduleLyricRefresh(@"track-change"); }
 else if(playing!=prevPlaying){ scheduleQueueRefresh(@"state-flip"); if(playing) scheduleLyricRefresh(@"state-flip"); }
 else if(lyricChanged && playing && !lyricScheduleReady) scheduleLyricRefresh(@"lyric-first");
 // Consume the artwork-appeared transition only when the cover was
 // actually encoded (or there is none); a failed encode retries on
 // the next write, as the old every-write encode did. The stale-
 // suppressed early return above deliberately does not consume it.
 if(fetchArtwork && (!hasArtwork || needCover || coverNameNow.length)) prevHasArtwork=hasArtwork;
}
// (previously unmeasured; only noteNowPlayingInfoWrite was timed).
static void writeInfo(NSDictionary *info, BOOL forceDesired){
 
 writeInfoInner(info,forceDesired);
}
static BOOL realPlaying(void);
static int tapToggleCount=0;
static double lastForceRefreshFg=0; static double lastForceRefreshBg=0;
static void forceRefresh(NSString *reason){
 // bridge16: track change in background fires reload while backgrounded
 // and system defers it; returning to foreground sent nothing, so going
 // back to home screen still showed old song (bridge15 log 6064/6068:
 // foreground returns, no reload/provider). Foreground reload executes
 // immediately (log-proven), so force one on foreground return and on
 // resign-active (still foreground-exempt then). Debounce per direction
 // so WillEnterForeground+DidBecomeActive (and Resign+DidEnterBackground)
 // send once, and cancel any pending coalesced reload to avoid doubles.
 double now=CFAbsoluteTimeGetCurrent();
 BOOL fg=[reason isEqualToString:@"foreground-return"];
 double *last=fg?&lastForceRefreshFg:&lastForceRefreshBg;
 if(now-*last<3){ blog([NSString stringWithFormat:@"force-refresh SKIPPED debounce reason=%@ app=%@ %@",reason,appStateStr(),sharedStateStr()]); return; }
 *last=now;
 NSDictionary *info=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
 if(info) writeInfo(info,NO);
 reloadGen++; // supersede pending coalesced reload
 BOOL playing=realPlaying();
 blog([NSString stringWithFormat:@"force-refresh reason=%@ app=%@ real=%d title=%@ %@",reason,appStateStr(),playing,trueTitle?:@"",sharedStateStr()]);
 reloadWNow(reason,playing,playing);
 scheduleQueueRefresh(reason);
 if(playing) scheduleLyricRefresh(reason);
}
@interface MPNowPlayingInfoCenter(CWB) @end
@implementation MPNowPlayingInfoCenter(CWB)
- (void)cwb_setNowPlayingInfo:(NSDictionary *)info{ if(!info) blog([NSString stringWithFormat:@"nowPlayingWrite nil app=%@ desired=%d handled=%.3f %@",appStateStr(),desiredPlaying,handledStamp,sharedStateStr()]); [self cwb_setNowPlayingInfo:info]; writeInfo(info,NO); }
@end

static void blog(NSString *msg){ if(![[[NSUserDefaults alloc] initWithSuiteName:WG()] boolForKey:@"widgetLogEnabled"]) return; @try{ NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()]; if(!dir)return; NSString *line=[NSString stringWithFormat:@"%.3f %@\n",[NSDate date].timeIntervalSince1970,msg]; NSURL *u=[dir URLByAppendingPathComponent:@"bridge-log.txt"]; if(![[NSFileManager defaultManager] fileExistsAtPath:u.path]){ [line writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; } NSFileHandle *h=[NSFileHandle fileHandleForWritingAtPath:u.path]; if(!h)return; [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile]; } @catch(id e){} }
static uint32_t codaImageIndex(void){ uint32_t n=_dyld_image_count(); for(uint32_t i=0;i<n;i++){const char *name=_dyld_get_image_name(i); if(!name)continue; const char *b=strrchr(name,'/'); b=b?b+1:name; if(strcmp(b,"CodaIOS")==0||strstr(name,"CodaIOS.app"))return i;} return 0; }
static const void *fileOffPtr(const struct mach_header_64 *h,uint32_t off,uintptr_t slide){ uintptr_t cur=(uintptr_t)(h+1); for(uint32_t i=0;i<h->ncmds;i++){struct load_command *lc=(struct load_command*)cur; if(lc->cmd==LC_SEGMENT_64){struct segment_command_64 *seg=(struct segment_command_64*)lc; if(off>=seg->fileoff&&off<seg->fileoff+seg->filesize)return (const void*)(seg->vmaddr+(off-seg->fileoff)+slide);} cur+=lc->cmdsize;} return NULL; }
static uintptr_t lookupSym(const char *name){ uint32_t idx=codaImageIndex(); const struct mach_header_64 *h=(const struct mach_header_64*)_dyld_get_image_header(idx); if(!h||h->magic!=MH_MAGIC_64)return 0; uintptr_t slide=(uintptr_t)_dyld_get_image_vmaddr_slide(idx); uintptr_t cur=(uintptr_t)(h+1); struct symtab_command *st=NULL; for(uint32_t i=0;i<h->ncmds;i++){struct load_command *lc=(struct load_command*)cur; if(lc->cmd==LC_SYMTAB){st=(struct symtab_command*)lc;break;} cur+=lc->cmdsize;} if(!st)return 0; const struct nlist_64 *syms=fileOffPtr(h,st->symoff,slide); const char *strs=fileOffPtr(h,st->stroff,slide); if(!syms||!strs)return 0; size_t len=strlen(name); for(uint32_t i=0;i<st->nsyms;i++){const struct nlist_64 *nl=&syms[i]; if(!nl->n_un.n_strx||nl->n_un.n_strx>=st->strsize||!nl->n_value||!nl->n_sect)continue; const char *sn=strs+nl->n_un.n_strx; if(strncmp(sn,name,len)==0&&sn[len]=='\0')return (uintptr_t)nl->n_value+slide;} return 0; }
static BOOL inSeg(uintptr_t a,const char *segName){ uint32_t idx=codaImageIndex(); const struct mach_header_64 *h=(const struct mach_header_64*)_dyld_get_image_header(idx); if(!h)return NO; uintptr_t slide=(uintptr_t)_dyld_get_image_vmaddr_slide(idx); uintptr_t cur=(uintptr_t)(h+1); for(uint32_t i=0;i<h->ncmds;i++){struct load_command *lc=(struct load_command*)cur; if(lc->cmd==LC_SEGMENT_64){struct segment_command_64 *seg=(struct segment_command_64*)lc; if(strncmp(seg->segname,segName,sizeof(seg->segname))==0){uintptr_t s=seg->vmaddr+slide; return a>=s&&a<s+seg->vmsize;}} cur+=lc->cmdsize;} return NO; }
__asm__(".text\n.globl _CWBSwiftCallVoid\n.private_extern _CWBSwiftCallVoid\n_CWBSwiftCallVoid:\n stp x20,x30,[sp,#-16]!\n mov x16,x0\n mov x20,x1\n mov x0,#0\n blr x16\n ldp x20,x30,[sp],#16\n ret\n");
extern void CWBSwiftCallVoid(uintptr_t fn,id self);
// Same self-in-x20 convention, returns x0/x1 (Array buffer in x0,
// Bool/enum tag in x0, String words in x0/x1 for artistNames).
__asm__(".text\n.globl _CWBSwiftCallRet2\n.private_extern _CWBSwiftCallRet2\n_CWBSwiftCallRet2:\n stp x20,x30,[sp,#-16]!\n mov x16,x0\n mov x20,x1\n mov x0,#0\n blr x16\n ldp x20,x30,[sp],#16\n ret\n");
static BOOL realPlaying(void){ NSDictionary *info=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo; double rate=[info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue]; return rate>0.01; }
static BOOL doPlayerVoid(const char *sym,NSString *why,BOOL countToggle){
 uintptr_t storage=lookupSym("_$s8CodaCore13PlayerServiceC6sharedACvpZ");
 uintptr_t toggle=lookupSym(sym);
 uintptr_t meta=lookupSym("_$s8CodaCore13PlayerServiceCMa");
 blog([NSString stringWithFormat:@"toggle why=%@ storage=%p toggle=%p meta=%p real=%d desired=%d",why,(void*)storage,(void*)toggle,(void*)meta,realPlaying(),desiredPlaying]);
 if(!storage||!toggle||!meta||!(inSeg(storage,"__DATA")||inSeg(storage,"__DATA_CONST"))||!inSeg(toggle,"__TEXT")||!inSeg(meta,"__TEXT")){blog(@"toggle resolve-failed");return NO;}
 void *raw=*(void**)storage; if(!raw){blog(@"toggle svc-nil");return NO;}
 typedef void *(*MetaFn)(long); void *expected=((MetaFn)meta)(0); uintptr_t p=(uintptr_t)raw;
 if((p&0xF)||p<0x100000000ULL||!expected||(*(void**)p!=expected&&*(void**)(p+8)!=expected)){blog(@"toggle svc-invalid");return NO;}
 if(countToggle) tapToggleCount++;
 blog([NSString stringWithFormat:@"toggle BEFORE why=%@ real=%d desired=%d app=%@ %@",why,realPlaying(),desiredPlaying,appStateStr(),sharedStateStr()]); CWBSwiftCallVoid(toggle,(__bridge id)raw); blog([NSString stringWithFormat:@"toggle called why=%@ realAfter=%d desired=%d app=%@ %@",why,realPlaying(),desiredPlaying,appStateStr(),sharedStateStr()]); return YES;
}
static BOOL doToggle(NSString *why){ return doPlayerVoid("_$s8CodaCore13PlayerServiceC15togglePlayPauseyyF",why,YES); }
// v2.3 test: widget ＜ ＞ skip via PlayerService.previous()/next()
static BOOL doSkip(BOOL next){ return doPlayerVoid(next?"_$s8CodaCore13PlayerServiceC4nextyyF":"_$s8CodaCore13PlayerServiceC8previousyyF",next?@"skip-next":@"skip-prev",NO); }
static void onToggle(CFNotificationCenterRef c,void*o,CFStringRef n,const void*obj,CFDictionaryRef u){
 // Command comes via a file in the App Group container: cross-process
 // NSUserDefaults reads in the app can be stale (cfprefsd cache), which made
 // bridge2 see an old commandStamp and drop every tap in both directions.
 if(launchTime>0 && CFAbsoluteTimeGetCurrent()-launchTime<2.5){ static double lastDeferLog=0; if(CFAbsoluteTimeGetCurrent()-lastDeferLog>1){lastDeferLog=CFAbsoluteTimeGetCurrent(); blog([NSString stringWithFormat:@"cmd DEFERRED launchAge=%.2f app=%@ desired=%d handled=%.3f %@",CFAbsoluteTimeGetCurrent()-launchTime,appStateStr(),desiredPlaying,handledStamp,sharedStateStr()]);} return; } // let launch settle; 1s timer retries pending command
 NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()];
 NSString *txt=dir?[NSString stringWithContentsOfURL:[dir URLByAppendingPathComponent:@"command.txt"] encoding:NSUTF8StringEncoding error:nil]:nil;
 NSArray *parts=[txt componentsSeparatedByString:@" "];
 if(parts.count<2) return;
 double stamp=[parts[0] doubleValue]; if(stamp<=0) return; loadHandledStamp();
 if(stamp<=handledStamp){ blog([NSString stringWithFormat:@"cmd REPLAY-DROPPED stamp=%.3f handled=%.3f age=%.1f desiredInFile=%d real=%d app=%@ %@",stamp,handledStamp,[NSDate date].timeIntervalSince1970-stamp,[parts[1] boolValue],realPlaying(),appStateStr(),sharedStateStr()]); deleteCommandIfUnchanged(txt); return; } // already executed before relaunch
 handledStamp=stamp; persistHandledStamp(); deleteCommandIfUnchanged(txt); // consume once: never replay
 double launchEpoch=launchTime+978307200.0; if(stamp<launchEpoch-1 && ![parts[1] boolValue]){ blog([NSString stringWithFormat:@"cmd PRELAUNCH-DROPPED stamp=%.3f launchEpoch=%.3f age=%.1f desiredInFile=%d real=%d app=%@ %@",stamp,launchEpoch,[NSDate date].timeIntervalSince1970-stamp,[parts[1] boolValue],realPlaying(),appStateStr(),sharedStateStr()]); return; } // tap queued while app was dead must not pause autoplay on open
 if([NSDate date].timeIntervalSince1970-stamp>10){ blog([NSString stringWithFormat:@"cmd STALE-DROPPED stamp=%.3f age=%.1f desiredInFile=%d real=%d app=%@ %@",stamp,[NSDate date].timeIntervalSince1970-stamp,[parts[1] boolValue],realPlaying(),appStateStr(),sharedStateStr()]); return; } // stale command must not fight autoplay
 // v2.3 test: "stamp prev|next" skip command; play state preserved,
 // no desired-state verify/toggle machinery.
 if([parts[1] isEqualToString:@"prev"]||[parts[1] isEqualToString:@"next"]){
  BOOL next=[parts[1] isEqualToString:@"next"];
  desiredPlaying=realPlaying(); lastCommand=CFAbsoluteTimeGetCurrent();
  double skipStamp=stamp;
  NSString *preTitle=[trueTitle copy];
  // Optimistic marker comes via file: shared-defaults reads in this
  // process can be stale (cfprefsd cache) and still show the old
  // title after the intent already published the predicted track.
  NSString *sharedTitle=@"";
  { NSURL *su=groupURL(@"skip-state.txt");
    NSString *st=su?[NSString stringWithContentsOfURL:su encoding:NSUTF8StringEncoding error:nil]:nil;
    NSRange nl=[st rangeOfString:@"\n"];
    if(st && nl.location!=NSNotFound && fabs([[st substringToIndex:nl.location] doubleValue]-stamp)<0.001)
     sharedTitle=[st substringFromIndex:nl.location+1]; }
  BOOL optimistic=preTitle.length && sharedTitle.length && ![sharedTitle isEqualToString:preTitle];
  if(optimistic){ skipPreTitle=[preTitle copy]; skipOptimisticUntil=CFAbsoluteTimeGetCurrent()+4.2; }
  else { skipPreTitle=nil; skipOptimisticUntil=0; }
  dispatch_async(dispatch_get_main_queue(),^{
   blog([NSString stringWithFormat:@"cmd skip dir=%@ stamp=%.3f age=%.2f real=%d optimistic=%d pre=%@ shared=%@ app=%@ %@",next?@"next":@"prev",skipStamp,[NSDate date].timeIntervalSince1970-skipStamp,realPlaying(),optimistic,preTitle?:@"",sharedTitle,appStateStr(),sharedStateStr()]);
   { NSURL *au=groupURL(@"ack.txt"); if(au) [[NSString stringWithFormat:@"%.3f",skipStamp] writeToURL:au atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
   doSkip(next);
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
    desiredPlaying=realPlaying();
    if(optimistic && [trueTitle isEqualToString:preTitle]){
     // Host has not switched yet: a force write would publish the
     // old song over the optimistic track. Keep the optimistic
     // frame; the real track-change write lands when it switches.
     blog([NSString stringWithFormat:@"cmd skip optimistic-preserved dir=%@ pre=%@ shared=%@ app=%@",next?@"next":@"prev",preTitle,[[[NSUserDefaults alloc] initWithSuiteName:WG()] stringForKey:@"title"]?:@"",appStateStr()]);
    }else{
     writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,YES);
    }
    scheduleQueueRefresh(@"skip"); if(realPlaying()) scheduleLyricRefresh(@"skip");
    lastCommand=0;
   });
   if(optimistic) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.0*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
    if(skipStamp!=handledStamp) return; // newer command owns the frame
    if([trueTitle isEqualToString:preTitle]){
     // Skip never landed (resolve failed / end of queue): revert
     // the optimistic frame to the real song instead of leaving
     // the wrong track up.
     skipPreTitle=nil; skipOptimisticUntil=0; desiredPlaying=realPlaying();
     blog([NSString stringWithFormat:@"cmd skip optimistic-revert dir=%@ pre=%@ app=%@ %@",next?@"next":@"prev",preTitle,appStateStr(),sharedStateStr()]);
     writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,YES);
     reloadWNow(@"skip-revert",realPlaying(),realPlaying());
     scheduleQueueRefresh(@"skip-revert");
    }
   });
  });
  return;
 }
 desiredPlaying=[parts[1] boolValue]; lastCommand=CFAbsoluteTimeGetCurrent(); tapToggleCount=0;
 lastTapAt=lastCommand; tapNextSnapshot=[nextSnapshotStr() copy]; // v2.2 test: post-tap redundant-reload window
 double cmdStamp=stamp;
 dispatch_async(dispatch_get_main_queue(),^{
   // State machine: command carries DESIRED state. Only toggle if real
   // state differs; never blind-toggle (repeated/optimistic taps flipped
   // form without matching song). Verify after, retry once if needed.
   blog([NSString stringWithFormat:@"cmd stamp=%.3f age=%.2f desired=%d real=%d app=%@ %@",cmdStamp,[NSDate date].timeIntervalSince1970-cmdStamp,desiredPlaying,realPlaying(),appStateStr(),sharedStateStr()]);
   { NSURL *au=groupURL(@"ack.txt"); if(au) [[NSString stringWithFormat:@"%.3f",cmdStamp] writeToURL:au atomically:YES encoding:NSUTF8StringEncoding error:nil]; blog([NSString stringWithFormat:@"cmd ack stamp=%.3f ackAge=%.3f",cmdStamp,[NSDate date].timeIntervalSince1970-cmdStamp]); }
   if(realPlaying()!=desiredPlaying) doToggle(@"cmd");
   else blog(@"cmd already-desired no-toggle");
   // Owner direction: optimistic state/morph first (intent reload +
   // tap-state), then rebuild the full 44s lyric timeline in the
   // background once the morph is done. One delayed reload, only
   // for a play tap with lyrics on and no newer tap since; the
   // provider's tapLyricSkip window (1.5s) has passed by then, so
   // this timeline carries the complete 44s of lyric entries.
   if(desiredPlaying && [[[NSUserDefaults alloc] initWithSuiteName:WG()] boolForKey:@"widgetLyricsEnabled"]){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(3.0*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
     if(cmdStamp!=handledStamp){ blog([NSString stringWithFormat:@"tap-lyric-rebuild skipped newer-tap stamp=%.3f handled=%.3f",cmdStamp,handledStamp]); return; }
     if(!realPlaying()){ blog([NSString stringWithFormat:@"tap-lyric-rebuild skipped not-playing stamp=%.3f app=%@",cmdStamp,appStateStr()]); return; }
     blog([NSString stringWithFormat:@"tap-lyric-rebuild stamp=%.3f age=%.2f app=%@ %@",cmdStamp,[NSDate date].timeIntervalSince1970-cmdStamp,appStateStr(),sharedStateStr()]);
     reloadWNow(@"tap-lyric-rebuild",YES,YES);
    });
   }
   writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,YES);
   // bridge22: ack only means command received. The intent waits for
   // result.txt with the FINAL verdict: desired vs real rate AND, for
   // play, elapsed actually advancing (rate=1 with frozen elapsed is
   // the empty-animation failure: form changed, song not playing).
   double cmdElapsed0=[[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.45*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
     if(cmdStamp!=handledStamp) return;
     blog([NSString stringWithFormat:@"verify stamp=%.3f desired=%d real=%d app=%@ %@",cmdStamp,desiredPlaying,realPlaying(),appStateStr(),sharedStateStr()]);
     if(realPlaying()!=desiredPlaying){ doToggle(@"verify-retry"); }
     dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.45*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
       if(cmdStamp!=handledStamp) return;
       NSDictionary *vi=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
       double vrate=[vi[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
       double vel=[vi[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
       BOOL progressOK=!desiredPlaying || vel-cmdElapsed0>0.15 || vel<cmdElapsed0-1.0;
       BOOL match=(realPlaying()==desiredPlaying) && progressOK;
       NSString *reason=match?@"ok":(realPlaying()!=desiredPlaying?@"state-mismatch":@"no-progress");
       blog([NSString stringWithFormat:@"verify-final stamp=%.3f desired=%d real=%d verdict=%@ reason=%@ toggles=%d rate=%.2f elapsed=%.2f elapsed0=%.2f app=%@ %@",cmdStamp,desiredPlaying,realPlaying(),match?@"MATCH":@"MISMATCH",reason,tapToggleCount,vrate,vel,cmdElapsed0,appStateStr(),sharedStateStr()]);
       { NSURL *ru=groupURL(@"result.txt"); if(ru) [[NSString stringWithFormat:@"%.3f %d %d %@",cmdStamp,desiredPlaying,realPlaying(),match?@"MATCH":@"MISMATCH"] writeToURL:ru atomically:YES encoding:NSUTF8StringEncoding error:nil]; blog([NSString stringWithFormat:@"cmd result stamp=%.3f verdict=%@ reason=%@ resultAge=%.3f",cmdStamp,match?@"MATCH":@"MISMATCH",reason,[NSDate date].timeIntervalSince1970-cmdStamp]); }
       lastCommand=0; writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,NO);
       if(!match){
         // Play/pause call failed: do not leave widget empty-animating.
         // Force real state into shared + reload so form reverts, and
         // try opening Coda from here too (intent also opens on
         // MISMATCH; background self-open may be refused, log proves).
         writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,YES);
         NSURL *ou=[NSURL URLWithString:@"coda-widget://open"];
         blog([NSString stringWithFormat:@"verify-fail openApp begin stamp=%.3f app=%@ url=%@",cmdStamp,appStateStr(),ou]); [[UIApplication sharedApplication] openURL:ou options:@{UIApplicationOpenURLOptionUniversalLinksOnly:@NO} completionHandler:^(BOOL ok){ blog([NSString stringWithFormat:@"verify-fail openApp attempt opened=%d stamp=%.3f openAge=%.3f app=%@",ok,cmdStamp,[NSDate date].timeIntervalSince1970-cmdStamp,appStateStr()]); }];
       }
     });
   });
 });
}


// ---- bridge18: predict next track from PlayerService queue ----
// Reads upcomingTracks / fmUpcoming / activeQueue / repeatMode / isFMMode
// through Swift getters (self in x20), validates Track/AlbumRef metadata
// (descriptor name, field-name sequence, field-offset vector, VWT size)
// before touching any element, and writes next* fields + a pre-downloaded
// cover into the App Group so the widget can pre-schedule the next frame
// at the current song's end. Any validation failure clears next* and logs
// queue-next fail/none; offsets are never guessed.
typedef struct { uintptr_t w0; uintptr_t w1; } CWBRet2;
extern CWBRet2 CWBSwiftCallRet2(uintptr_t fn, id self);
static uintptr_t qSymUpcoming=0,qSymFM=0,qSymActive=0,qSymRepeat=0,qSymIsFM=0,qSymCurrentIndex=0;
static uintptr_t qSymShared=0,qSymSvcMeta=0,qSymTrackMeta=0,qSymAlbumMeta=0,qSymArtistNames=0;
static void *qBridgeFn=NULL; static void *qBridgeReleaseFn=NULL;
static BOOL qResolved=NO;
static uint32_t qTrackOff[15]; static uint64_t qTrackSize=0,qTrackStride=0; static BOOL qTrackOK=NO;
static uint32_t qAlbumOff[3]; static uint64_t qAlbumSize=0; static BOOL qAlbumOK=NO;
static int qGen=0; static int qSchedGen=0;
static NSString *qLastNearEndKey=nil;
static void clearPredictedFields(NSUserDefaults *d,NSString *prefix){
 [d setObject:@"" forKey:[prefix stringByAppendingString:@"Title"]];
 [d setObject:@"" forKey:[prefix stringByAppendingString:@"Artist"]];
 [d setObject:@"" forKey:[prefix stringByAppendingString:@"Album"]];
 [d setDouble:0 forKey:[prefix stringByAppendingString:@"Duration"]];
 [d setObject:@0 forKey:[prefix stringByAppendingString:@"Id"]];
 [d setObject:@"" forKey:[prefix stringByAppendingString:@"CoverName"]];
 [d setObject:@"" forKey:[prefix stringByAppendingString:@"ForTitle"]];
 [d setDouble:0 forKey:[prefix stringByAppendingString:@"ForDuration"]];
 [d setDouble:[NSDate date].timeIntervalSince1970 forKey:[prefix stringByAppendingString:@"Stamp"]];
}
static void clearNextFields(NSUserDefaults *d){ clearPredictedFields(d,@"next"); }
static void clearPrevFields(NSUserDefaults *d){ clearPredictedFields(d,@"prev"); }
static BOOL qPtrLike(uintptr_t w){ return w>=0x100000000ULL && (w>>60)==0; }
static void qReleaseWord(uintptr_t w){
 // swift_bridgeObjectRelease on a heap/bridged object word. Small-string
 // (top nibble 0xE/0xA) and immortal (0x8) words are not pointers: skip.
 if(!w || !qBridgeReleaseFn || !qPtrLike(w)) return;
 ((void(*)(void*))qBridgeReleaseFn)((void*)w);
}
static NSString *qBridgeString(uintptr_t w0,uintptr_t w1,BOOL owned){
 // String words: w0=_countAndFlagsBits, w1=_object (bridge object).
 // w1==0 is the nil extra inhabitant of Optional<String>.
 if(!w1 || !qBridgeFn){ if(owned) qReleaseWord(w1); return nil; }
 void *raw=((void*(*)(uintptr_t,uintptr_t))qBridgeFn)(w0,w1);
 if(!raw){ if(owned) qReleaseWord(w1); return nil; }
 // _bridgeToObjectiveC returns +1 (inferred); take ownership, copy out,
 // then release the owned Swift string word if this was an owned value.
 NSString *bridged=(__bridge_transfer NSString*)raw;
 NSString *copy=[bridged copy];
 if(owned) qReleaseWord(w1);
 return copy;
}
static BOOL qResolve(void){
 if(qResolved) return qSymUpcoming&&qSymShared&&qBridgeFn&&qBridgeReleaseFn;
 qResolved=YES;
 qSymUpcoming=lookupSym("_$s8CodaCore13PlayerServiceC14upcomingTracksSayAA5TrackVGvg");
 qSymFM=lookupSym("_$s8CodaCore13PlayerServiceC10fmUpcomingSayAA5TrackVGvg");
 qSymActive=lookupSym("_$s8CodaCore13PlayerServiceC11activeQueueSayAA5TrackVGvg");
 qSymRepeat=lookupSym("_$s8CodaCore13PlayerServiceC10repeatModeAA06RepeatF0Ovg");
 qSymIsFM=lookupSym("_$s8CodaCore13PlayerServiceC8isFMModeSbvg");
 qSymCurrentIndex=lookupSym("_$s8CodaCore13PlayerServiceC12currentIndexSivg");
 qSymShared=lookupSym("_$s8CodaCore13PlayerServiceC6sharedACvpZ");
 qSymSvcMeta=lookupSym("_$s8CodaCore13PlayerServiceCMa");
 qSymTrackMeta=lookupSym("_$s8CodaCore5TrackVMa");
 qSymAlbumMeta=lookupSym("_$s8CodaCore8AlbumRefVMa");
 qSymArtistNames=lookupSym("_$s8CodaCore5TrackV11artistNamesSSvg");
 qBridgeFn=dlsym(RTLD_DEFAULT,"$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF");
 if(!qBridgeFn) qBridgeFn=dlsym(RTLD_DEFAULT,"_$sSS10FoundationE19_bridgeToObjectiveCSo8NSStringCyF");
 qBridgeReleaseFn=dlsym(RTLD_DEFAULT,"swift_bridgeObjectRelease");
 blog([NSString stringWithFormat:@"queue-resolve upcoming=%p fm=%p active=%p repeat=%p isFM=%p curIdx=%p shared=%p svcMeta=%p trackMeta=%p albumMeta=%p artistNames=%p bridge=%p bridgeRelease=%p",
  (void*)qSymUpcoming,(void*)qSymFM,(void*)qSymActive,(void*)qSymRepeat,(void*)qSymIsFM,(void*)qSymCurrentIndex,(void*)qSymShared,
  (void*)qSymSvcMeta,(void*)qSymTrackMeta,(void*)qSymAlbumMeta,(void*)qSymArtistNames,qBridgeFn,qBridgeReleaseFn]);
 BOOL ok=qSymUpcoming&&qSymFM&&qSymActive&&qSymRepeat&&qSymIsFM&&qSymShared&&qSymSvcMeta&&qSymTrackMeta&&qSymAlbumMeta&&qSymArtistNames&&qBridgeFn&&qBridgeReleaseFn;
 if(ok){
  ok=inSeg(qSymUpcoming,"__TEXT")&&inSeg(qSymFM,"__TEXT")&&inSeg(qSymActive,"__TEXT")&&inSeg(qSymRepeat,"__TEXT")&&inSeg(qSymIsFM,"__TEXT")&&(!qSymCurrentIndex||inSeg(qSymCurrentIndex,"__TEXT"))
     &&inSeg(qSymSvcMeta,"__TEXT")&&inSeg(qSymTrackMeta,"__TEXT")&&inSeg(qSymAlbumMeta,"__TEXT")&&inSeg(qSymArtistNames,"__TEXT")
     &&(inSeg(qSymShared,"__DATA")||inSeg(qSymShared,"__DATA_CONST"));
  if(!ok) blog(@"queue-resolve segment-check FAIL");
 }
 return ok;
}
static void *qPlayerService(void){
 if(!qSymShared||!qSymSvcMeta) return NULL;
 void *raw=*(void**)qSymShared; if(!raw) return NULL;
 void *expected=((void*(*)(long))qSymSvcMeta)(0);
 uintptr_t p=(uintptr_t)raw;
 if((p&0xF)||p<0x100000000ULL||!expected||(*(void**)p!=expected&&*(void**)(p+8)!=expected)) return NULL;
 return raw;
}
static BOOL qValidateMeta(uintptr_t accessor,const char *expectName,const char *const *expectFields,uint32_t expectCount,
                          uint32_t *offsetsOut,uint64_t *sizeOut,uint64_t *strideOut){
 // Struct metadata: [kind=0x200][descriptor][field offsets uint32...].
 // Descriptor: flags,parent,name,access,fields (relptrs), numFields,
 // fieldOffsetVectorOffset (in words). Field descriptor records carry
 // the field names; all must match before any offset is trusted.
 void *meta=((void*(*)(long))accessor)(0);
 if(!meta||((uintptr_t)meta&7)){ blog([NSString stringWithFormat:@"queue-meta %s fail meta=%p",expectName,meta]); return NO; }
 uintptr_t kind=*(uintptr_t*)meta;
 const unsigned char *desc=*(const unsigned char**)((const unsigned char*)meta+8);
 if(kind!=0x200||!desc||((uintptr_t)desc&3)||(uintptr_t)desc<0x100000000ULL){
  blog([NSString stringWithFormat:@"queue-meta %s fail kind=0x%lx desc=%p",expectName,(unsigned long)kind,desc]); return NO; }
 int32_t nameRel=*(const int32_t*)(desc+8);
 const char *name=(const char*)(desc+8+nameRel);
 uint32_t numFields=*(const uint32_t*)(desc+20);
 uint32_t fovOff=*(const uint32_t*)(desc+24);
 if(strcmp(name,expectName)!=0||numFields!=expectCount||fovOff<1||fovOff>16){
  blog([NSString stringWithFormat:@"queue-meta %s fail name=%s numFields=%u fovOff=%u",expectName,name,numFields,fovOff]); return NO; }
 int32_t fieldsRel=*(const int32_t*)(desc+16);
 const unsigned char *fd=desc+16+fieldsRel;
 uint16_t fdKind=*(const uint16_t*)(fd+8);
 uint16_t recSize=*(const uint16_t*)(fd+10);
 uint32_t fdNum=*(const uint32_t*)(fd+12);
 if(fdKind!=0||recSize<12||recSize>64||fdNum!=expectCount){
  blog([NSString stringWithFormat:@"queue-meta %s fail fdKind=%u recSize=%u fdNum=%u",expectName,fdKind,recSize,fdNum]); return NO; }
 for(uint32_t i=0;i<expectCount;i++){
  const unsigned char *rec=fd+16+i*recSize;
  int32_t fnRel=*(const int32_t*)(rec+8);
  const char *fn=(const char*)(rec+8+fnRel);
  if(strcmp(fn,expectFields[i])!=0){
   blog([NSString stringWithFormat:@"queue-meta %s fail field[%u]=%s expect=%s",expectName,i,fn,expectFields[i]]); return NO; }
 }
 const void *vwt=*(const void**)((const unsigned char*)meta-8);
 if(!vwt||((uintptr_t)vwt&7)){ blog([NSString stringWithFormat:@"queue-meta %s fail vwt=%p",expectName,vwt]); return NO; }
 uint64_t size=*(const uint64_t*)((const unsigned char*)vwt+64);
 uint64_t stride=*(const uint64_t*)((const unsigned char*)vwt+72);
 if(size==0||size>4096||stride<size||stride>8192){
  blog([NSString stringWithFormat:@"queue-meta %s fail size=%llu stride=%llu",expectName,size,stride]); return NO; }
 const uint32_t *offs=(const uint32_t*)((const unsigned char*)meta+fovOff*8);
 for(uint32_t i=0;i<expectCount;i++){
  if(offs[i]>=size||(i>0&&offs[i]<offs[i-1])){
   blog([NSString stringWithFormat:@"queue-meta %s fail offset[%u]=%u size=%llu",expectName,i,offs[i],size]); return NO; }
  offsetsOut[i]=offs[i];
 }
 *sizeOut=size; if(strideOut) *strideOut=stride;
 NSMutableString *os=[NSMutableString string];
 for(uint32_t i=0;i<expectCount;i++) [os appendFormat:@"%s%u",i?",":"",offs[i]];
 blog([NSString stringWithFormat:@"queue-meta %s ok size=%llu stride=%llu offsets=%@",expectName,size,stride,os]);
 return YES;
}
static BOOL qValidateAll(void){
 if(qTrackOK&&qAlbumOK) return YES;
 static const char *trackFields[15]={"id","name","platformSong","artists","album","durationMS","alias","transNames","fee","mvID","trackNo","disc","noCopyright","isCloud","embeddedPrivilege"};
 static const char *albumFields[3]={"id","name","picUrl"};
 if(!qTrackOK) qTrackOK=qValidateMeta(qSymTrackMeta,"Track",trackFields,15,qTrackOff,&qTrackSize,&qTrackStride);
 if(!qAlbumOK){ uint64_t st=0; qAlbumOK=qValidateMeta(qSymAlbumMeta,"AlbumRef",albumFields,3,qAlbumOff,&qAlbumSize,&st); }
 return qTrackOK&&qAlbumOK;
}
// Read one element of an Array<Track> getter result. Returns dict or nil
// (empty / index out of range). Buffer is +1: released exactly once
// after copying strings out. Element stride is the validated Track VWT
// stride, never guessed.
static long long qQueueCount(uintptr_t getter,void *svc){
 CWBRet2 r=CWBSwiftCallRet2(getter,(__bridge id)svc);
 uintptr_t buf=r.w0;
 if(!buf||!qPtrLike(buf)) return -1;
 int64_t count=*(const int64_t*)(buf+16);
 qReleaseWord(buf);
 return (count<0||count>200000)?-1:count;
}
static NSDictionary *qTrackAt(uintptr_t getter,void *svc,NSString *src,long long index,long long *countOut){
 CWBRet2 r=CWBSwiftCallRet2(getter,(__bridge id)svc);
 uintptr_t buf=r.w0;
 if(countOut) *countOut=-1;
 if(!buf){ blog([NSString stringWithFormat:@"queue-read src=%@ buffer=nil",src]); return nil; }
 if(!qPtrLike(buf)){ blog([NSString stringWithFormat:@"queue-read src=%@ buffer=0x%lx not-pointerlike",src,(unsigned long)buf]); return nil; }
 int64_t count=*(const int64_t*)(buf+16);
 if(countOut) *countOut=count;
 if(count<0||count>200000){
  blog([NSString stringWithFormat:@"queue-read src=%@ count=%lld unreasonable",src,count]);
  qReleaseWord(buf); return nil; }
 if(count==0||index<0||index>=count){ qReleaseWord(buf); return nil; }
 const unsigned char *elem=(const unsigned char*)(buf+32+index*(long long)qTrackStride);
 int64_t tid=*(const int64_t*)(elem+qTrackOff[0]);
 uintptr_t nameW0=*(const uintptr_t*)(elem+qTrackOff[1]);
 uintptr_t nameW1=*(const uintptr_t*)(elem+qTrackOff[1]+8);
 const unsigned char *album=elem+qTrackOff[4];
 uintptr_t albW0=*(const uintptr_t*)(album+qAlbumOff[1]);
 uintptr_t albW1=*(const uintptr_t*)(album+qAlbumOff[1]+8);
 uintptr_t picW0=*(const uintptr_t*)(album+qAlbumOff[2]);
 uintptr_t picW1=*(const uintptr_t*)(album+qAlbumOff[2]+8);
 int64_t durMS=*(const int64_t*)(elem+qTrackOff[5]);
 NSString *title=qBridgeString(nameW0,nameW1,NO);
 NSString *albumName=qBridgeString(albW0,albW1,NO);
 NSString *pic=(picW1==0)?nil:qBridgeString(picW0,picW1,NO);
 CWBRet2 ar=CWBSwiftCallRet2(qSymArtistNames,(__bridge id)(void*)elem);
 NSString *artist=qBridgeString(ar.w0,ar.w1,YES);
 qReleaseWord(buf);
 if(!title.length){ blog([NSString stringWithFormat:@"queue-read src=%@ count=%lld title-empty id=%lld",src,count,tid]); return nil; }
 return @{@"id":@(tid),@"title":title,@"artist":artist?:@"",@"album":albumName?:@"",
          @"duration":@(durMS>0?durMS/1000.0:0),@"pic":pic?:@"",@"src":src};
}
static NSDictionary *qFirstTrack(uintptr_t getter,void *svc,NSString *src,long long *countOut){
 return qTrackAt(getter,svc,src,0,countOut);
}
static NSString *qNormalizeCoverURL(NSString *pic){
 NSString *u=[pic stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!u.length) return nil;
 if([u hasPrefix:@"http://"]) u=[@"https://" stringByAppendingString:[u substringFromIndex:7]];
 u=[u stringByReplacingOccurrencesOfString:@"{size}" withString:@"500"];
 NSURL *url=[NSURL URLWithString:u];
 if(!url||![url.scheme isEqualToString:@"https"]||!url.host.length) return nil;
 // NetEase CDN accepts a size param; signed URLs (Qishui etc.) must not
 // have their query touched, so only add it for the NetEase host.
 if([url.host containsString:@"music.126.net"]&&![u containsString:@"param="]){
  u=[u stringByAppendingString:([u containsString:@"?"]?@"&param=500y500":@"?param=500y500")];
 }
 return u;
}
static void qDownloadCover(NSString *pic,long long tid,int gen,NSString *prefix,BOOL reloadOnReady){
 NSString *norm=qNormalizeCoverURL(pic);
 NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()];
 if(!norm||!dir){ blog([NSString stringWithFormat:@"queue-cover skip id=%lld pic=%@",tid,pic?:@""]); return; }
 NSString *coverKey=[prefix stringByAppendingString:@"CoverName"];
 NSString *name=[NSString stringWithFormat:@"%@-cover-%lld-%@.jpg",prefix,tid,fnvHash([norm dataUsingEncoding:NSUTF8StringEncoding])];
 NSURL *dest=[dir URLByAppendingPathComponent:name];
 NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:dest.path error:nil];
 if([attrs[NSFileSize] unsignedLongLongValue]>100){
  dispatch_async(dispatch_get_main_queue(),^{
   if(gen!=qGen) return;
   NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
   BOOL coverUnchanged=[name isEqualToString:[d stringForKey:coverKey]?:@""];
   [d setObject:name forKey:coverKey]; [d synchronize];
   blog([NSString stringWithFormat:@"queue-cover cached prefix=%@ id=%lld name=%@ unchanged=%d",prefix,tid,name,coverUnchanged]);
   if(!reloadOnReady) return; // prev cover: nothing on screen changes
   if(coverUnchanged) blog([NSString stringWithFormat:@"reload suppressed unchanged reason=next-cover id=%lld app=%@",tid,appStateStr()]);
   else if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)
    reloadW(@"next-cover",realPlaying(),realPlaying());
  });
  return;
 }
 NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:norm]];
 req.timeoutInterval=15;
 blog([NSString stringWithFormat:@"queue-cover download id=%lld host=%@",tid,[NSURL URLWithString:norm].host?:@""]);
 NSURLSessionDataTask *task=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
  long status=[resp isKindOfClass:NSHTTPURLResponse.class]?[(NSHTTPURLResponse*)resp statusCode]:-1;
  UIImage *img=(!err&&status==200&&data.length)?[UIImage imageWithData:data]:nil;
  if(!img){
   blog([NSString stringWithFormat:@"queue-cover fail id=%lld status=%ld bytes=%lu err=%@",tid,status,(unsigned long)data.length,err.localizedDescription?:@""]);
   return;
  }
  CGFloat px=MAX(img.size.width,img.size.height)*img.scale;
  UIImage *out=img;
  if(px>360){ CGFloat s=360/px; CGSize sz=CGSizeMake(img.size.width*s,img.size.height*s);
   out=[[[UIGraphicsImageRenderer alloc] initWithSize:sz] imageWithActions:^(UIGraphicsImageRendererContext *ctx){ [img drawInRect:CGRectMake(0,0,sz.width,sz.height)]; }];
  }
  NSData *jpeg=UIImageJPEGRepresentation(out,0.85);
  if(!jpeg.length||![jpeg writeToURL:dest atomically:YES]){
   blog([NSString stringWithFormat:@"queue-cover fail id=%lld write-failed",tid]); return; }
  dispatch_async(dispatch_get_main_queue(),^{
   if(gen!=qGen){ blog([NSString stringWithFormat:@"queue-cover stale gen=%d latest=%d id=%lld",gen,qGen,tid]); return; }
   NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
   BOOL coverUnchanged=[name isEqualToString:[d stringForKey:coverKey]?:@""];
   [d setObject:name forKey:coverKey]; [d synchronize];
   blog([NSString stringWithFormat:@"queue-cover ok prefix=%@ id=%lld name=%@ bytes=%lu unchanged=%d app=%@",prefix,tid,name,(unsigned long)jpeg.length,coverUnchanged,appStateStr()]);
   if(!reloadOnReady) return; // prev cover: nothing on screen changes
   if(coverUnchanged){ blog([NSString stringWithFormat:@"reload suppressed unchanged reason=next-cover id=%lld app=%@",tid,appStateStr()]); return; }
   // Background/inactive reload may be deferred by the system, but the
   // pre-scheduled frame takes effect at the next provider wake (home
   // return force-refresh is device-confirmed). While active in Coda the
   // resign-active force-refresh covers it, so save the reload budget.
   if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)
    reloadW(@"next-cover",realPlaying(),realPlaying());
  });
 }];
 [task resume];
}
static void qWritePredicted(NSDictionary *track,NSString *prefix,NSString *reason,NSString *detail){
 NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
 if(!track){
  clearPredictedFields(d,prefix); [d synchronize];
  blog([NSString stringWithFormat:@"queue-%@ none reason=%@ %@",prefix,reason,detail?:@""]);
  return;
 }
 BOOL sameCover=[[d stringForKey:[prefix stringByAppendingString:@"Title"]]?:@"" isEqualToString:track[@"title"]?:@""]
   && [[d objectForKey:[prefix stringByAppendingString:@"Id"]]?:@0 isEqual:track[@"id"]?:@0]
   && [[d stringForKey:[prefix stringByAppendingString:@"ForTitle"]]?:@"" isEqualToString:trueTitle?:@""]
   && [d stringForKey:[prefix stringByAppendingString:@"CoverName"]].length;
 [d setObject:track[@"title"] forKey:[prefix stringByAppendingString:@"Title"]];
 [d setObject:track[@"artist"]?:@"" forKey:[prefix stringByAppendingString:@"Artist"]];
 [d setObject:track[@"album"]?:@"" forKey:[prefix stringByAppendingString:@"Album"]];
 [d setDouble:[track[@"duration"] doubleValue] forKey:[prefix stringByAppendingString:@"Duration"]];
 [d setObject:track[@"id"]?:@0 forKey:[prefix stringByAppendingString:@"Id"]];
 // v2.2 test: same predicted track as already published -> keep its
 // cover name instead of clear-then-restore churn, which forced a
 // next-cover reload after every resign-active queue refresh even
 // though nothing changed (device log: redundant reloads queued ahead
 // of the tap reload). A different track still clears it.
 if(!sameCover) [d setObject:@"" forKey:[prefix stringByAppendingString:@"CoverName"]];
 [d setObject:trueTitle?:@"" forKey:[prefix stringByAppendingString:@"ForTitle"]];
 [d setDouble:trueDur forKey:[prefix stringByAppendingString:@"ForDuration"]];
 [d setDouble:[NSDate date].timeIntervalSince1970 forKey:[prefix stringByAppendingString:@"Stamp"]];
 [d synchronize];
 blog([NSString stringWithFormat:@"queue-%@ title=%@ artist=%@ album=%@ id=%@ dur=%.1f src=%@ reason=%@ %@ app=%@",
  prefix,track[@"title"],track[@"artist"]?:@"",track[@"album"]?:@"",track[@"id"],[track[@"duration"] doubleValue],
  track[@"src"]?:@"",reason,detail?:@"",appStateStr()]);
}
static void qWriteNext(NSDictionary *next,NSString *reason,NSString *detail){ qWritePredicted(next,@"next",reason,detail); }
static void qRefresh(NSString *reason){
 int gen=++qGen;
 NSString *prevNextSnapshot=[nextSnapshotStr() copy];
 @try{
  if(!qResolve()){ qWriteNext(nil,reason,@"resolve-fail"); qWritePredicted(nil,@"prev",reason,@"resolve-fail"); return; }
  void *svc=qPlayerService();
  if(!svc){ qWriteNext(nil,reason,@"svc-nil-or-invalid"); qWritePredicted(nil,@"prev",reason,@"svc-nil-or-invalid"); return; }
  if(!qValidateAll()){ qWriteNext(nil,reason,@"meta-validation-fail"); qWritePredicted(nil,@"prev",reason,@"meta-validation-fail"); return; }
  BOOL isFM=(CWBSwiftCallRet2(qSymIsFM,(__bridge id)svc).w0&1)!=0;
  long long repeat=(long long)(CWBSwiftCallRet2(qSymRepeat,(__bridge id)svc).w0&0xFF);
  NSString *detail=[NSString stringWithFormat:@"fm=%d repeat=%lld cur=%@",isFM,repeat,trueTitle?:@""];
  { NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
    [d setInteger:(NSInteger)repeat forKey:@"repeatMode"]; [d synchronize]; }
  // v2.3 optimistic skip: prev* = what PlayerService.previous()
  // will play -- activeQueue[currentIndex-1], wrapping to the last
  // track only under repeat-all with >1 track, none in FM (host
  // previousIndex semantics). Written on every queue refresh so
  // the widget ＜ button can show it immediately; cover is
  // pre-downloaded like next-cover but never reloads the widget.
  {
   NSDictionary *prev=nil; NSString *pdetail=detail;
   if(isFM){ pdetail=[pdetail stringByAppendingString:@" prev=fm-none"]; }
   else if(!qSymCurrentIndex){ pdetail=[pdetail stringByAppendingString:@" prev=no-currentIndex-sym"]; }
   else{
    long long curIdx=(long long)CWBSwiftCallRet2(qSymCurrentIndex,(__bridge id)svc).w0;
    long long qcount=qQueueCount(qSymActive,svc);
    long long prevIdx=curIdx-1;
    if(prevIdx<0 && repeat==1 && qcount>1) prevIdx=qcount-1;
    pdetail=[pdetail stringByAppendingFormat:@" curIdx=%lld qcount=%lld prevIdx=%lld",curIdx,qcount,prevIdx];
    if(prevIdx>=0 && prevIdx<qcount){
     long long ac=-1;
     prev=qTrackAt(qSymActive,svc,@"activeQueue-prev",prevIdx,&ac);
    }
   }
   qWritePredicted(prev,@"prev",reason,pdetail);
   NSString *ppic=prev[@"pic"];
   if(ppic.length) qDownloadCover(ppic,[prev[@"id"] longLongValue],gen,@"prev",NO);
  }
  NSDictionary *next=nil; long long count=-1;
  if(isFM){
   next=qFirstTrack(qSymFM,svc,@"fmUpcoming",&count);
   detail=[detail stringByAppendingFormat:@" fmCount=%lld",count];
  }else if(repeat==2){
   if(trueTitle.length){
    NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
    next=@{@"id":@(-1),@"title":trueTitle,@"artist":trueArtist?:@"",@"album":trueAlbum?:@"",
           @"duration":@(trueDur),@"pic":@"",@"src":@"repeat-one"};
    qWriteNext(next,reason,detail);
    NSString *curCover=[d stringForKey:@"coverName"]?:@"";
    if(curCover.length){ [d setObject:curCover forKey:@"nextCoverName"]; [d synchronize]; }
    if([nextSnapshotStr() isEqualToString:prevNextSnapshot] && curCover.length)
     blog([NSString stringWithFormat:@"reload suppressed unchanged reason=next-ready repeat-one app=%@",appStateStr()]);
    else if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)
     reloadW(@"next-ready",realPlaying(),realPlaying());
   }else qWriteNext(nil,reason,[detail stringByAppendingString:@" repeat-one-no-current"]);
   return;
  }else{
   next=qFirstTrack(qSymUpcoming,svc,@"upcoming",&count);
   detail=[detail stringByAppendingFormat:@" upcomingCount=%lld",count];
   if(!next&&repeat==1){
    long long ac=-1;
    next=qFirstTrack(qSymActive,svc,@"activeQueue-first",&ac);
    detail=[detail stringByAppendingFormat:@" activeCount=%lld",ac];
   }
  }
  if(!next){ qWriteNext(nil,reason,detail); return; }
  qWriteNext(next,reason,detail);
  NSString *pic=next[@"pic"];
  if(pic.length) qDownloadCover(pic,[next[@"id"] longLongValue],gen,@"next",YES);
  else{
   blog([NSString stringWithFormat:@"queue-cover none id=%@ title=%@",next[@"id"],next[@"title"]]);
   if([nextSnapshotStr() isEqualToString:prevNextSnapshot])
    blog([NSString stringWithFormat:@"reload suppressed unchanged reason=next-ready no-cover app=%@",appStateStr()]);
   else if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)
    reloadW(@"next-ready",realPlaying(),realPlaying());
  }
 } @catch(id e){
  blog([NSString stringWithFormat:@"queue-next fail reason=%@ exception=%@",reason,e]);
  NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
  clearNextFields(d); clearPrevFields(d); [d synchronize];
 }
}
static void scheduleQueueRefresh(NSString *reason){
 // Debounced: track change emits several writes; queue state settles
 // within ~1s. Never call upcomingTracks per second (copies up to 200).
 int gen=++qSchedGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.9*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(gen!=qSchedGen) return;
  qRefresh(reason);
 });
}


// ---- v2.2 test: whole-song lyric schedule pre-read ----
// Owner: without changed bundle ID, per-line background reloads do
// not reach the widget, so lyrics never move. Fix like bridge18
// queue pre-scheduling: read PlayerService.lyrics (ParsedLyrics?)
// once per song, write the timed lines into the App Group, reload
// ONCE; the provider pre-schedules future lyric entries in the
// timeline and they advance with no background wake. Metadata is
// validated (descriptor name + field sequence) before any offset
// is trusted; any failure logs lyric-schedule fail and the old
// per-line reload stays as fallback.
__asm__(".text\n.globl _CWBSwiftCallSret\n.private_extern _CWBSwiftCallSret\n_CWBSwiftCallSret:\n stp x20,x30,[sp,#-16]!\n mov x16,x0\n mov x20,x1\n mov x8,x2\n mov x0,#0\n blr x16\n ldp x20,x30,[sp],#16\n ret\n");
extern void CWBSwiftCallSret(uintptr_t fn,id self,void *sret);
static uintptr_t lSymLyrics=0,lSymParsedMeta=0,lSymLineMeta=0; static BOOL lResolved=NO;
static uint32_t lParsedOff[5]; static uint64_t lParsedSize=0; static BOOL lParsedOK=NO;
static uint32_t lLineOff[8]; static uint64_t lLineSize=0,lLineStride=0; static BOOL lLineOK=NO;
static int lSchedGen=0;
static BOOL lResolve(void){
 if(lResolved) return lSymLyrics&&lSymParsedMeta&&lSymLineMeta;
 lResolved=YES;
 lSymLyrics=lookupSym("_$s8CodaCore13PlayerServiceC6lyricsAA12ParsedLyricsVSgvg");
 lSymParsedMeta=lookupSym("_$s8CodaCore12ParsedLyricsVMa");
 lSymLineMeta=lookupSym("_$s8CodaCore9LyricLineVMa");
 blog([NSString stringWithFormat:@"lyric-resolve lyrics=%p parsedMeta=%p lineMeta=%p", (void*)lSymLyrics,(void*)lSymParsedMeta,(void*)lSymLineMeta]);
 BOOL ok=lSymLyrics&&lSymParsedMeta&&lSymLineMeta&&inSeg(lSymLyrics,"__TEXT")&&inSeg(lSymParsedMeta,"__TEXT")&&inSeg(lSymLineMeta,"__TEXT");
 if(!ok) blog(@"lyric-resolve FAIL");
 return ok;
}
static BOOL lValidate(void){
 if(lParsedOK&&lLineOK) return YES;
 static const char *parsedFields[5]={"lines","isInstrumental","contributor","translationContributor","timeline"};
 static const char *lineFields[8]={"id","time","text","translation","romaji","furigana","words","background"};
 uint64_t st=0;
 if(!lParsedOK) lParsedOK=qValidateMeta(lSymParsedMeta,"ParsedLyrics",parsedFields,5,lParsedOff,&lParsedSize,&st);
 if(!lLineOK) lLineOK=qValidateMeta(lSymLineMeta,"LyricLine",lineFields,8,lLineOff,&lLineSize,&lLineStride);
 return lParsedOK&&lLineOK&&lParsedSize>0&&lParsedSize<=4096&&lLineStride>=lLineSize;
}
static void lRefresh(NSString *reason,int attempt){
 @try{
  NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
  if(![d boolForKey:@"widgetLyricsEnabled"]){ blog([NSString stringWithFormat:@"lyric-schedule skip switch-off reason=%@",reason]); return; }
  // v2.2 test: resign-active/foreground re-read the whole schedule
  // and reloaded even when it was already ready for this song;
  // Device log showed that reload (plus next-cover) queueing ahead of
  // a tap reload. The force-refresh reload itself already rebuilds
  // the timeline from the stored schedule, so skip the re-read.
  // Track change clears ready first, so a new song still fetches.
  if(lyricScheduleReady && [lyricScheduleTitle isEqualToString:trueTitle?:@""]
     && ([reason isEqualToString:@"resign-active"]||[reason isEqualToString:@"foreground-return"])){
   blog([NSString stringWithFormat:@"lyric-schedule skip already-ready reason=%@ title=%@",reason,trueTitle?:@""]); return; }
  if(!qResolve()||!lResolve()||!lValidate()){ blog([NSString stringWithFormat:@"lyric-schedule fail resolve/meta reason=%@",reason]); return; }
  void *svc=qPlayerService();
  if(!svc){ blog(@"lyric-schedule fail svc-nil"); return; }
  NSString *forTitle=[trueTitle copy]; double forDur=trueDur;
  void *buf=calloc(1,lParsedSize+16);
  if(!buf){ blog(@"lyric-schedule fail buf-nil"); return; }
  blog([NSString stringWithFormat:@"lyric-schedule read begin reason=%@ attempt=%d title=%@ parsedSize=%llu lineStride=%llu",reason,attempt,forTitle,lParsedSize,lLineStride]);
  CWBSwiftCallSret(lSymLyrics,(__bridge id)svc,buf);
  uintptr_t linesBuf=*(uintptr_t*)((unsigned char*)buf+lParsedOff[0]);
  NSMutableArray *out=[NSMutableArray array];
  if(linesBuf&&qPtrLike(linesBuf)){
   int64_t count=*(const int64_t*)(linesBuf+16);
   if(count>=0&&count<=2000){
    for(int64_t i=0;i<count;i++){
     const unsigned char *elem=(const unsigned char*)(linesBuf+32+i*lLineStride);
     double t=*(const double*)(elem+lLineOff[1]);
     uintptr_t tw0=*(const uintptr_t*)(elem+lLineOff[2]);
     uintptr_t tw1=*(const uintptr_t*)(elem+lLineOff[2]+8);
     BOOL twOK=tw1&&(qPtrLike(tw1)||(tw1>>60)>=8);
     NSString *text=twOK?qBridgeString(tw0,tw1,NO):nil;
     text=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
     if(text.length&&t>=0&&t<36000){
      if(text.length>200) text=[text substringToIndex:200];
      [out addObject:@[@(t),text]];
     }
    }
   } else blog([NSString stringWithFormat:@"lyric-schedule lines count=%lld unreasonable",count]);
  }
  // destroy the +1 optional copy. VWT (at meta-8) layout:
  // [0]=initializeBufferWithCopyOfBuffer(dest,src,meta),
  // [1]=destroy(value,meta), [2]=initializeWithCopy, ... size at +64.
  // nil optional = lines buffer nil (extra inhabitant), nothing owned.
  if(linesBuf){
   // Two crashes proved the slot: build 1 called slot [0] with
   // (buf) only and build 2 with (buf,meta) -- both ran
   // initializeBufferWithCopyOfBuffer treating meta as the source
   // struct, retaining its first word (metadata kind 0x200) as the
   // lines buffer: swift_retain(0x200) EXC_BAD_ACCESS in lRefresh
   // (2026-12-20 10:01 .ips, x0=512 x1=ParsedLyrics metadata).
   // Destroy is slot [1]; call it with (buf,meta), and only through
   // pointers that look like real code/data.
   void *meta=((void*(*)(long))lSymParsedMeta)(0);
   const void *vwt=(meta&&qPtrLike((uintptr_t)meta))?*(const void**)((const unsigned char*)meta-8):NULL;
   void *destroyFn=(vwt&&qPtrLike((uintptr_t)vwt))?*(void**)((const unsigned char*)vwt+8):NULL;
   blog([NSString stringWithFormat:@"lyric-schedule destroy meta=%p vwt=%p fn=%p linesBuf=%p",meta,vwt,destroyFn,(void*)linesBuf]);
   if(destroyFn&&qPtrLike((uintptr_t)destroyFn)) ((void(*)(void*,void*))destroyFn)(buf,meta);
   else blog(@"lyric-schedule destroy SKIPPED bad-pointer (leak one copy, no crash)");
  }
  free(buf);
  if(![forTitle isEqualToString:trueTitle?:@""]){ blog([NSString stringWithFormat:@"lyric-schedule stale for=%@ cur=%@",forTitle,trueTitle]); return; }
  if(!out.count){
   blog([NSString stringWithFormat:@"lyric-schedule lines=0 reason=%@ attempt=%d title=%@",reason,attempt,forTitle]);
   if(attempt<3){
    int gen=lSchedGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if(gen==lSchedGen) lRefresh(reason,attempt+1); });
   }
   return;
  }
  [out sortUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){ return [a[0] compare:b[0]]; }];
  if(out.count>400) [out removeObjectsInRange:NSMakeRange(400,out.count-400)];
  NSData *json=[NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
  NSString *jsonStr=json?[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]:nil;
  if(!jsonStr.length){ blog(@"lyric-schedule fail json"); return; }
  BOOL scheduleUnchanged=[jsonStr isEqualToString:[d stringForKey:@"lyricSchedule"]?:@""]
    && [[d stringForKey:@"lyricScheduleForTitle"]?:@"" isEqualToString:forTitle?:@""];
  [d setObject:jsonStr forKey:@"lyricSchedule"];
  [d setObject:forTitle?:@"" forKey:@"lyricScheduleForTitle"];
  [d setDouble:forDur forKey:@"lyricScheduleForDuration"];
  [d setDouble:[NSDate date].timeIntervalSince1970 forKey:@"lyricScheduleStamp"];
  [d synchronize];
  BOOL wasReady=lyricScheduleReady && [lyricScheduleTitle isEqualToString:forTitle?:@""];
  lyricScheduleReady=YES; lyricScheduleTitle=[forTitle copy];
  blog([NSString stringWithFormat:@"lyric-schedule lines=%lu src=lines reason=%@ title=%@ first=%.2f last=%.2f app=%@",(unsigned long)out.count,reason,forTitle,[out.firstObject[0] doubleValue],[out.lastObject[0] doubleValue],appStateStr()]);
  // v2.2 test: lyric refresh fires 0.9s after a resume flip. If
  // the schedule was already ready for this song, the intent's
  // tap reload already generated lyric entries from it, so this
  // reload only re-rendered the widget right after the morph.
  // Skip it in the tap window; a newly-ready schedule (lyrics
  // just fetched) still reloads immediately as before.
  if(scheduleUnchanged && wasReady){
   blog([NSString stringWithFormat:@"reload suppressed unchanged reason=lyric-schedule title=%@ app=%@",forTitle?:@"",appStateStr()]);
  } else if(wasReady && inTapWindow()){
   blog([NSString stringWithFormat:@"reload suppressed tap-window reason=lyric-schedule tapAge=%.2f title=%@",CFAbsoluteTimeGetCurrent()-lastTapAt,forTitle?:@""]);
  } else {
   reloadWNow(@"lyric-schedule",realPlaying(),realPlaying());
  }
 } @catch(id e){ blog([NSString stringWithFormat:@"lyric-schedule fail exception=%@ reason=%@",e,reason]); }
}
static void scheduleLyricRefresh(NSString *reason){
 int gen=++lSchedGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.9*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(gen!=lSchedGen) return;
  lRefresh(reason,0);
 });
}

// Copy-log entry inside plugin settings, added by the bridge only.
// v1.36 file is untouched; this just overlays a button when its settings
// view controller is on screen. Tap copies App Group bridge-log.txt.
@interface CWBLogCopyTarget : NSObject @end
@implementation CWBLogCopyTarget
+ (instancetype)shared{ static CWBLogCopyTarget *o; static dispatch_once_t t; dispatch_once(&t,^{o=[CWBLogCopyTarget new];}); return o; }
- (void)cwbCopyBridgeLog:(UIButton *)btn{
 NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()];
 NSString *log=dir?[NSString stringWithContentsOfURL:[dir URLByAppendingPathComponent:@"bridge-log.txt"] encoding:NSUTF8StringEncoding error:nil]:nil;
 [UIPasteboard generalPasteboard].string=log.length?log:@"(bridge-log.txt 为空)";
 blog([NSString stringWithFormat:@"copy-log tapped bytes=%lu",(unsigned long)[log dataUsingEncoding:NSUTF8StringEncoding].length]);
 [btn setTitle:@"已复制小组件日志" forState:UIControlStateNormal];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [btn setTitle:@"复制小组件日志" forState:UIControlStateNormal]; });
}
- (void)cwbClearBridgeLog:(UIButton *)btn{
 NSURL *dir=[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()];
 NSURL *u=dir?[dir URLByAppendingPathComponent:@"bridge-log.txt"]:nil;
 if(u) [[NSFileManager defaultManager] removeItemAtURL:u error:nil];
 blog(@"bridge log cleared");
 [btn setTitle:@"已清空小组件日志" forState:UIControlStateNormal];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [btn setTitle:@"清空小组件日志" forState:UIControlStateNormal]; });
}
@end
static UIViewController *cwbFindSettingsVC(UIViewController *vc,int depth){
 if(!vc||depth>12) return nil;
 if([NSStringFromClass(vc.class) isEqualToString:@"CodaPluginSettingsViewController"]) return vc;
 UIViewController *r=cwbFindSettingsVC(vc.presentedViewController,depth+1); if(r) return r;
 for(UIViewController *c in vc.childViewControllers){ r=cwbFindSettingsVC(c,depth+1); if(r) return r; }
 if([vc isKindOfClass:UINavigationController.class]) for(UIViewController *c in [(UINavigationController*)vc viewControllers]){ r=cwbFindSettingsVC(c,depth+1); if(r) return r; }
 if([vc isKindOfClass:UITabBarController.class]) for(UIViewController *c in [(UITabBarController*)vc viewControllers]){ r=cwbFindSettingsVC(c,depth+1); if(r) return r; }
 return nil;
}
static void cwbEnsureCopyLogButton(void){
 @try{
  UIViewController *found=nil;
  for(UIWindow *w in UIApplication.sharedApplication.windows){ found=cwbFindSettingsVC(w.rootViewController,0); if(found) break; }
  if(!found||!found.isViewLoaded||!found.view.window) return;
  UIButton *btn=[found.view viewWithTag:0xC0DA10];
  UIButton *clr=[found.view viewWithTag:0xC0DA11];
  if(!btn){
   btn=[UIButton buttonWithType:UIButtonTypeSystem]; btn.tag=0xC0DA10;
   [btn setTitle:@"复制小组件日志" forState:UIControlStateNormal];
   [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
   btn.titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
   btn.backgroundColor=[UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
   btn.layer.cornerRadius=12; btn.translatesAutoresizingMaskIntoConstraints=NO;
   [btn addTarget:[CWBLogCopyTarget shared] action:@selector(cwbCopyBridgeLog:) forControlEvents:UIControlEventTouchUpInside];
   [found.view addSubview:btn];
   clr=[UIButton buttonWithType:UIButtonTypeSystem]; clr.tag=0xC0DA11;
   [clr setTitle:@"清空小组件日志" forState:UIControlStateNormal];
   [clr setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
   clr.titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
   clr.backgroundColor=[UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
   clr.layer.cornerRadius=12; clr.translatesAutoresizingMaskIntoConstraints=NO;
   [clr addTarget:[CWBLogCopyTarget shared] action:@selector(cwbClearBridgeLog:) forControlEvents:UIControlEventTouchUpInside];
   [found.view addSubview:clr];
   [NSLayoutConstraint activateConstraints:@[
     [btn.leadingAnchor constraintEqualToAnchor:found.view.safeAreaLayoutGuide.leadingAnchor constant:20],
     [btn.trailingAnchor constraintEqualToAnchor:found.view.safeAreaLayoutGuide.centerXAnchor constant:-6],
     [clr.leadingAnchor constraintEqualToAnchor:found.view.safeAreaLayoutGuide.centerXAnchor constant:6],
     [clr.trailingAnchor constraintEqualToAnchor:found.view.safeAreaLayoutGuide.trailingAnchor constant:-20],
     [btn.bottomAnchor constraintEqualToAnchor:found.view.safeAreaLayoutGuide.bottomAnchor constant:-12],
     [clr.bottomAnchor constraintEqualToAnchor:btn.bottomAnchor],
     [btn.heightAnchor constraintEqualToConstant:44],
     [clr.heightAnchor constraintEqualToConstant:44]]];
   blog(@"copy/clear-log buttons added to plugin settings");
  }
  [found.view bringSubviewToFront:btn];
  if(clr) [found.view bringSubviewToFront:clr];
 } @catch(id e){}
}


// bridge26: widget paused tap is a system Link to
// coda-widget://open?play=1 (openAppWhenRun intent never ran on
// device, bridge25 log: no intent line at all). System foregrounds
// the scheme registrant; bridge must see the URL to auto-play, and
// must NOT play on manual open (no URL). Hook host delegate/scene
// openURL callbacks by swizzling whatever classes exist at runtime,
// retrying until installed (delegate may not exist in constructor).
static void cwbHandleWidgetURL(NSURL *url, NSString *via){
 if(!url) return;
 blog([NSString stringWithFormat:@"url-open via=%@ url=%@ app=%@ real=%d %@",via,url.absoluteString?:@"?",appStateStr(),realPlaying(),sharedStateStr()]);
 if(![url.scheme isEqualToString:@"coda-widget"]) return;
 BOOL play=[url.query containsString:@"play=1"];
 blog([NSString stringWithFormat:@"url-open widget play=%d via=%@",play,via]);
 if(!play) return;
 double stamp=[NSDate date].timeIntervalSince1970;
 NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
 [d setBool:YES forKey:@"desiredPlaying"]; [d setDouble:stamp forKey:@"commandStamp"]; [d setDouble:stamp forKey:@"stamp"]; [d synchronize];
 NSURL *cu=groupURL(@"command.txt");
 if(cu) [[NSString stringWithFormat:@"%.3f 1",stamp] writeToURL:cu atomically:YES encoding:NSUTF8StringEncoding error:nil];
 blog([NSString stringWithFormat:@"url-open pendingPlay cmd-written stamp=%.3f",stamp]);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.3*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ onToggle(NULL,NULL,NULL,NULL,NULL); });
}
typedef BOOL (*CWBOpenURLIMP)(id,SEL,UIApplication*,NSURL*,NSDictionary*);
static CWBOpenURLIMP cwbOrigOpenURL=NULL;
static BOOL cwb_app_openURL(id self,SEL _cmd,UIApplication *app,NSURL *url,NSDictionary *opts){
 cwbHandleWidgetURL(url,@"appDelegate-openURL");
 return cwbOrigOpenURL?cwbOrigOpenURL(self,_cmd,app,url,opts):YES;
}
typedef void (*CWBSceneURLIMP)(id,SEL,UIScene*,NSSet*);
static CWBSceneURLIMP cwbOrigSceneURL=NULL;
static void cwb_scene_openURL(id self,SEL _cmd,UIScene *scene,NSSet *ctxs){
 for(id ctx in ctxs){ NSURL *u=nil; @try{ u=[ctx valueForKey:@"URL"]; } @catch(id e){} cwbHandleWidgetURL(u,@"scene-openURLContexts"); }
 if(cwbOrigSceneURL) cwbOrigSceneURL(self,_cmd,scene,ctxs);
}
typedef void (*CWBSceneConnectIMP)(id,SEL,UIScene*,UISceneSession*,UISceneConnectionOptions*);
static CWBSceneConnectIMP cwbOrigSceneConnect=NULL;
static void cwb_scene_connect(id self,SEL _cmd,UIScene *scene,UISceneSession *session,UISceneConnectionOptions *opts){
 for(id ctx in opts.URLContexts){ NSURL *u=nil; @try{ u=[ctx valueForKey:@"URL"]; } @catch(id e){} cwbHandleWidgetURL(u,@"scene-connect-URLContexts"); }
 if(cwbOrigSceneConnect) cwbOrigSceneConnect(self,_cmd,scene,session,opts);
}
static BOOL cwbURLHookInstalled=NO;
static void cwbInstallURLHook(void){
 if(cwbURLHookInstalled) return;
 @try{
  id del=[UIApplication sharedApplication].delegate;
  NSMutableArray *classes=[NSMutableArray array];
  if(del) [classes addObject:[del class]];
  for(UIScene *sc in [UIApplication sharedApplication].connectedScenes){ if(sc.delegate) [classes addObject:[sc.delegate class]]; }
  BOOL any=NO;
  for(Class cls in classes){
   Method m=class_getInstanceMethod(cls,@selector(application:openURL:options:));
   if(m && !cwbOrigOpenURL){ cwbOrigOpenURL=(CWBOpenURLIMP)method_getImplementation(m); method_setImplementation(m,(IMP)cwb_app_openURL); any=YES; blog([NSString stringWithFormat:@"url-hook installed appDelegate=%@ openURL=1",NSStringFromClass(cls)]); }
   else if(!m && del && cls==[del class]){ class_addMethod(cls,@selector(application:openURL:options:),(IMP)cwb_app_openURL,"c@:@@@"); any=YES; blog([NSString stringWithFormat:@"url-hook added appDelegate=%@ openURL=1 (host had none)",NSStringFromClass(cls)]); }
   Method sm=class_getInstanceMethod(cls,@selector(scene:openURLContexts:));
   if(sm && !cwbOrigSceneURL){ cwbOrigSceneURL=(CWBSceneURLIMP)method_getImplementation(sm); method_setImplementation(sm,(IMP)cwb_scene_openURL); any=YES; blog([NSString stringWithFormat:@"url-hook installed sceneDelegate=%@ openURLContexts=1",NSStringFromClass(cls)]); }
   Method cm=class_getInstanceMethod(cls,@selector(scene:willConnectToSession:options:));
   if(cm && !cwbOrigSceneConnect){ cwbOrigSceneConnect=(CWBSceneConnectIMP)method_getImplementation(cm); method_setImplementation(cm,(IMP)cwb_scene_connect); any=YES; blog([NSString stringWithFormat:@"url-hook installed sceneDelegate=%@ connect=1",NSStringFromClass(cls)]); }
  }
  if(any) cwbURLHookInstalled=YES;
  else blog([NSString stringWithFormat:@"url-hook NOT installed yet delegate=%@ scenes=%lu",del?NSStringFromClass([del class]):@"none",(unsigned long)[UIApplication sharedApplication].connectedScenes.count]);
 } @catch(id e){ blog([NSString stringWithFormat:@"url-hook EXCEPTION %@",e]); }
}

__attribute__((constructor)) static void initBridge(void){
 NSString *exe=[NSBundle mainBundle].executablePath.lastPathComponent;
 if(![exe isEqualToString:@"CodaIOS"]) return;
 launchTime=CFAbsoluteTimeGetCurrent();
 Method a=class_getInstanceMethod([MPNowPlayingInfoCenter class],@selector(setNowPlayingInfo:));
 Method b=class_getInstanceMethod([MPNowPlayingInfoCenter class],@selector(cwb_setNowPlayingInfo:));
 if(a&&b) method_exchangeImplementations(a,b);
 loadHandledStamp(); blog([NSString stringWithFormat:@"v2.0 merged init app=%@ handled=%.3f group=%@ groupSrc=%@ container=%@ bundle=%@ ios=%@ %@",appStateStr(),handledStamp,WG(),WGSource(),[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:WG()].path?:@"nil",[NSBundle mainBundle].bundleIdentifier?:@"?",[UIDevice currentDevice].systemVersion,sharedStateStr()]);
 for(NSString *nm in @[UIApplicationWillEnterForegroundNotification,UIApplicationDidBecomeActiveNotification,UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification]){ [[NSNotificationCenter defaultCenter] addObserverForName:nm object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n){ NSDictionary *info=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo; blog([NSString stringWithFormat:@"lifecycle %@ app=%@ real=%d rate=%.2f desired=%d handled=%.3f lastCmdAge=%.2f title=%@ elapsed=%.2f %@",n.name,appStateStr(),realPlaying(),[info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue],desiredPlaying,handledStamp,lastCommand?CFAbsoluteTimeGetCurrent()-lastCommand:-1,info[MPMediaItemPropertyTitle]?:@"",[info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue],sharedStateStr()]); if([n.name isEqualToString:UIApplicationWillEnterForegroundNotification]||[n.name isEqualToString:UIApplicationDidBecomeActiveNotification]) forceRefresh(@"foreground-return"); else forceRefresh(@"resign-active"); }]; }
 [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n){ onToggle(NULL,NULL,NULL,NULL,NULL); }];
 [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n){ cwbInstallURLHook(); }];
 dispatch_async(dispatch_get_main_queue(),^{ cwbInstallURLHook(); });
 for(double t=0.5;t<=4.01;t+=0.5) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(t*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ cwbInstallURLHook(); });
 CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,onToggle,CFSTR("coda.widget.toggle"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ blog([NSString stringWithFormat:@"bridge18 bundle=%@ app=%@",[NSBundle mainBundle].bundleIdentifier?:@"?",appStateStr()]); CWBLogWidgetConfigs(); writeInfo([MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo,NO); scheduleQueueRefresh(@"launch"); });
 // Background next-track: hook may not fire / reload may be coalesced; poll real NowPlaying state.
 [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t){
   { NSURL *hu=groupURL(@"heartbeat.txt"); if(hu){ NSString *hb=[NSString stringWithFormat:@"%.3f %@ %d",[NSDate date].timeIntervalSince1970,appStateStr(),realPlaying()]; static dispatch_queue_t hbQ=nil; static dispatch_once_t hbOnce; dispatch_once(&hbOnce,^{ hbQ=dispatch_queue_create("coda.widget.heartbeat",DISPATCH_QUEUE_SERIAL); }); dispatch_async(hbQ,^{ [hb writeToURL:hu atomically:YES encoding:NSUTF8StringEncoding error:nil]; }); } } // perf: atomic file write off main thread
   // v2.1 kill fix: the widget pre-schedules a paused expiry entry
   // 45s out while playing (so a killed host flips it back to the
   // paused full-cover). While this process lives and plays in the
   // background, reload the timeline every 15s to push that expiry
   // forward; two missed reloads still cannot reach it. Foreground
   // needs none (resign-active force-refresh covers leaving), and
   // paused needs none (no expiry entry is scheduled then).
   double renewInterval=15; // formal; 10s lyrics-on reloads burned refresh budget and unchanged-ID follow stalled
   if(realPlaying() && [UIApplication sharedApplication].applicationState!=UIApplicationStateActive
      && [NSDate date].timeIntervalSince1970-lastReloadFire>=renewInterval){
     blog([NSString stringWithFormat:@"heartbeat-expiry-renew app=%@ sinceLastReload=%.1f %@",appStateStr(),[NSDate date].timeIntervalSince1970-lastReloadFire,sharedStateStr()]);
     reloadWNow(@"heartbeat-expiry-renew",YES,YES);
   }
   onToggle(NULL,NULL,NULL,NULL,NULL); // picks up pending command file
   // v2.0: log copy/clear moved into plugin settings rows; no overlay buttons.
   NSDictionary *info=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo; if(!info){ return; }
   NSString *key=lastKey?:@""; // identity (no lyric title) judged in writeInfo
   BOOL playing=[info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue]>0.01;
   NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:WG()];
   double el=[info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
   double stored=[d doubleForKey:@"elapsed"]+(playing?MAX(0,[NSDate date].timeIntervalSince1970-[d doubleForKey:@"stamp"]):0);
   BOOL mismatch=playing!=[d boolForKey:@"playing"] || (el<5 && prevElapsed>5); // elapsed snapshot is stale between writes; identity judged in writeInfo hook
   if(mismatch) blog([NSString stringWithFormat:@"poll mismatch keyChanged=%d real=%d sharedPlaying=%d el=%.2f stored=%.2f desired=%d handled=%.3f lastCmdAge=%.2f app=%@ title=%@ %@",![key isEqualToString:lastKey],playing,[d boolForKey:@"playing"],el,stored,desiredPlaying,handledStamp,lastCommand?CFAbsoluteTimeGetCurrent()-lastCommand:-1,appStateStr(),info[MPMediaItemPropertyTitle]?:@"",sharedStateStr()]);
   // Near song end, re-read the queue once per song so a queue edited
   // mid-song (or a prediction that failed at track start) is refreshed
   // before the widget needs the pre-scheduled next frame.
   double durS=[d doubleForKey:@"duration"];
   if(playing&&durS>0&&stored>0&&durS-stored<25&&durS-stored>0){
     NSString *nk=[NSString stringWithFormat:@"%@|%.0f",trueTitle?:@"",durS];
     if(![nk isEqualToString:qLastNearEndKey]){ qLastNearEndKey=[nk copy];
       blog([NSString stringWithFormat:@"queue near-end remaining=%.1f title=%@",durS-stored,trueTitle?:@""]);
       scheduleQueueRefresh(@"near-end"); }
   }
   if(mismatch) writeInfo(info,NO);
 }];
}
