//
//  CodaTweak.m
//  Safari-style bottom bar dylib for official Coda — v4.
//
//  Pure Objective-C + C. No Swift. No hook of SwiftUI structs.
//  Design copied from the fork (yinfu) 0.1.6-beta2 (build 23) Safari bar:
//  three separate floating glass elements — a round 推荐 button on the
//  left, the mini-player capsule in the middle, a round 音乐库 button on
//  the right — 13pt gaps, 27pt side margins, bottom edge 28pt above the
//  physical screen bottom (safe-area bottom − 6pt on Face ID iPhones).
//  Title + artist/album subtitle scroll (marquee) when too long.
//  Swipe up on the capsule: haptic at the commit threshold, enter 探索
//  on release, cancel if the finger slides back. Swipe left/right:
//  next/previous track with an Apple Music-style slide transition.
//  Tap the capsule: open Now Playing (best-effort, see below).
//  Long-press the capsule: switch the bar style (original /
//  scrollCollapse / Safari) in an action sheet — the in-app switcher,
//  because a dylib cannot add a control to the app's own SwiftUI
//  Settings page. The same picker is also reachable from a "底栏样式"
//  button added to the Settings page's navigation bar (v3, see
//  refreshSettingsEntryButton): it is a nav-bar button, not a row in
//  the settings list, because a dylib cannot insert a native row into
//  a SwiftUI List. v4 adds a floating "底栏样式" pill at the bottom of
//  the Settings page as a guaranteed fallback, and a long-press on the
//  native tab bar as a second way back (see "STYLE SWITCHING" below).
//
//  v1.27 (2026-12-11): Safari 点按进不去 + 左右滑动切歌失效，
//  别人设备上也一样（iOS 27.0.1 / 27.2.1 / 27.3beta1，Coda 版本
//  可能也和主人的 beta1 build 15 / beta3 build 18 不一样）。
//  排查结论（2026-12-11 三段日志，主人的 09:42 + 别人两台）：
//   1. ACC 搜索找到的 "CodaPassthroughView 386x49 / 360x49 /
//      366x49" 不是原生小播放器，是插件自己的 barRow——宽 =
//      屏宽 − 54（27pt × 2 边距）、高 49pt、底边离屏底正好 28pt，
//      三台设备全吻合；fork 源码里根本没有 CodaPassthroughView
//      这个类。定位器从不排除插件自己的 view，所以全窗口搜索
//      返回了自家胶囊行；点按那条路只在 tabs.view 里找，又跳过
//      整个 UITabBar 子树，冷启动/待播未播时原生 accessory 是
//      空条（无封面无标题）→ 内容层和几何层都失败 → 全部路
//      失败。滑动同理：accessoryView 一直是 nil，无障碍路没
//      按钮可点；直接调 PlayerService 的路只在符号解析成功时
//      才走，别的 Coda 版本上解析失败就什么都不做，而且全程
//      没有日志，看不见走到了哪一步。
//  修法：定位器排除插件自己的 view（barHost 子树 + 两个类名）；
//  tab 栏子树不再整棵跳过，只跳过 platter（platter 本身也匹配
//  几何+内容，必须按类名排除）；reveal 和 ensure 改成 tabs.view
//  → 主窗口搜索；滑动前先确保 accessory 已定位，并记下走了
//  哪条路、直接播放可用与否、App 的 CFBundleVersion。触发点
//  始终按 accessory 自己的 frame 算（25% 宽处），不写死坐标。
//  v1.27 闪退修复（2026-12-11，主人报“点播放器和左右滑动直接
//  闪退”，v1.26 没有）：上面那个主窗口搜索会把列表底部的歌曲
//  行当成 accessory 返回（同时满足几何+内容+可点），点按/滑动
//  就对着 cell 乱按。修法：两个生产定位器跳过 UIScrollView 子树
//  （诊断定位器和 v17 横扫本来就跳过），主窗口搜索只搜主窗口，
//  不再扫全部窗口。版本号保持 v1.27（没发过 Release）。
//  v1.27 闪退修复 #2（2026-12-11，主人发来系统崩溃日志
//  CodaIOS-2026-12-11-124128.ips，左滑切歌崩在
//  PlayerService.advanceToNext 里读 @Published 属性时
//  retain(0x2)）：上面那个定位器修法没修对，真正的原因是
//  调用约定错了——Swift 方法的 self 在 x20，不在 x0，插件
//  用 C 函数指针 fn(svc, YES) 是 x0=self、x1=Bool，x20 留
//  的是垃圾，方法拿垃圾当 self 读属性就崩（函数地址
//  0x100588438 和单例存储 0x1010295b0 都是对的，.ips 也
//  证实了）。修法：直接调的三条路（播放/暂停、上一首、
//  下一首）改走汇编跳板（self 进 x20、参数进 x0），调用前
//  用类型元数据校验单例是真的 PlayerService，否则不调；
//  并加 NSUserDefaults 面包屑（上次直接调用 / 上次找到的
//  accessory），下次启动先记到日志里。
//  v1.27 点按修法 #3（2026-12-11，主人报“不闪退了，但是点
//  胶囊进一次播放页后就进不去了，必须重新按播放或切歌才
//  能再进一次”，胶囊截图：封面、Complicated、副标题、
//  暂停按钮都在，正在播）：胶囊本身正常，是 reveal 找不
//  到藏起来的原生 accessory——进播放页再退出来，SwiftUI
//  重建 tab 栏，旧缓存 detach，心跳重搜失败；新实例要么
//  还没加回层级、要么还没填内容（内容层要封面/标题，几
//  何层要 UIControl/手势，全 miss）；而且 reveal 的同步
//  locate 和 tab 栏取消隐藏在同一个 run-loop 里，
//  layoutIfNeeded 只做 UIKit 布局，不跑 SwiftUI 渲染，
//  所以 locate 太早了。按播放/切歌能把它带回来，是因为
//  播放状态变化强制 SwiftUI 重新渲染。修法两部分：
//  （a）结构定位层——从 iOS 26 的 _UIFloatingBarContainerView
//  / FloatingBarHostingView 里找贴底的条，只看 frame（贴
//  底、1–160pt 高、≥50% 宽），不要内容/控件；子树里有
//  UITabBar 的不要（第五版按到探索键的教训）；作为主窗
//  口搜索的最后一层（内容 → 几何 → 结构）。
//  （b）延迟重试一次——同步 locate 全失败时 tab 栏保持可
//  见，0.15s 后再找一次（等 SwiftUI 渲染完），找到就触
//  发，找不到才恢复并记日志；重试期间第二次点按不重复
//  调度。这不是 v1.26 第四版的异步重试：那版用诊断宽松
//  定位器，找到了含 tab 栏的高 wrapper 按到了探索；这版
//  只用严格层 + 结构层，结构层拒含 tab 栏的子树，所以按
//  不到 tab 键。触发和恢复抽成 helper，同步和重试共用。
//  v1.27 点按修法 #4（2026-12-11，主人报“点按会闪一下，
//  还是没进播放页”，14:09 日志：三次点按全是 ACC 四层全
//  `-`、重试 FAILED，acc=0x110c46400 不是空——缓存指着已
//  detach 的旧 accessory）：定位器这条路走到头了，上一
//  轮自己写的判断条件成立，不再加第五层搜索。先把符号表
//  全量解析了 beta1 和 beta3 两个二进制确认两条路：
//  （a）showNowPlaying 只有 getter（beta1 0x1004b66b4、
//  beta3 0x100579190），没有 setter，也没有别的
//  open/present 方法（PlayerService、NowPlayingManager、
//  IOSNowPlayingPresentation 都没有；小播放器的点按是
//  Button 的 action 闭包，没法直接调）；（b）只有
//  refreshPlaybackPresentation 可直接调（beta1
//  0x1004dddd4、beta3 0x1005ac1bc，两个版本同名）——手
//  工反汇编过，它只采样播放时钟、读当前时间、更新歌词
//  游标、不碰播放/暂停/切歌，而且 App 自己每次场景切换
//  都调它。修法两部分：（1）直接点按路——不再搜
//  accessory，对着窗口直接在点按点和 tab 栏上方几
//  个探测点做忽略 alpha 的 frame 点按，压到哪个 UIControl
//  就按哪个；但先整条祖先链检查，凡是 tab 栏铬（tab 栏
//  本身/platter/tab 键）、滚动视图（列表行）、插件自己
//  的 view 就跳过这个探测点，绝不按 tab 键、不按歌曲行；
//  没有 UIControl 时再试祖先自己的点按手势（只试命中点
//  往上三层，不扫子树）。每次命中都记日志（类名+frame），
//  失败也能证明手指下面到底是什么。（2）刷新触发——
//  locate 和直接点按都失败后，调一次
//  refreshPlaybackPresentation（走同一条汇编跳板+单例
//  校验+面包屑），逼 SwiftUI 重新渲染播放展示，再让
//  0.15s 重试重新定位。点按仍然不开始播放、不切歌。
//
//  v1.27 点按修法 #16（2026-12-11，主人说“目前看除了
//  27.3beta1 别的都不行”，同意试新思路；底子是已发布的
//  v1.27 / 942bf102，8–15 版全是死路，从这里重开）：
//  不再“假装点”原生小播放器。胶囊是插件自己画的样子，
//  真的迷你播放器（SwiftUI._UIGraphicsView，在
//  _UITabAccessoryContainer 里）被藏在下面——胶囊接住
//  点按、再想办法假装去点真的那个，全失败了（无障碍
//  elements=0、合成触摸 SwiftUI 不认、HID 没发送者编号
//  被丢了、找编号的监听会闪退、没有能触发的手势、强制
//  调出没有能调的方法）。这次反过来：胶囊不再接点按，
//  CodaBarHostView.hitTest 把落在胶囊区域的触摸直接还
//  给真的 _UIGraphicsView——真手指、真触摸、真的那个，
//  SwiftUI 自己的点按处理接手，这就是点原生小播放器能
//  进的原因。真的那个现在是 alpha 0 藏着，但 frame 还
//  在原位（v7 起就不移出屏幕），所以触摸点在它的 frame
//  里；alpha 只影响 hitTest，不影响已经递到的触摸。
//  播放/暂停按钮除外（照常走它自己的 UIControl）。
//  滑动（上滑进探索、左右滑切歌）从胶囊移到窗口上一对
//  识别器（只收落在胶囊区域的触摸）：认出滑动就取消递
//  给真的那个的触摸（cancelsTouchesInView 默认 YES）；
//  窗口上的点按识别器（cancelsTouchesInView=NO）只用
//  来发现点按，0.4s 后验 nowPlaying，没进就走回这版已
//  有的兜底链（reveal → 直接点 → 无障碍激活 → 刷新重
//  试）。主人那台靠无障碍标题匹配能进，兜底保证它不退
//  步。竖屏限定。点按不开始播放、不切歌。
//
//  v1.27 点按修法 #17（2026-12-11，底子是 #16 / fede49b8）：
//  #16 在他那台（15 Pro，26.4）上失败：点按三次都报
//  "TAP passthrough no target"。两个原因：
//  （1）几何：真的那个在 y=711–763，胶囊（和点按）在
//  y≈775–824，差约 37pt，根本不重叠——就算转发过去，
//  触摸也落在 _UIGraphicsView 的 bounds 外面，SwiftUI
//  不认。所以把真的那个移到胶囊的 frame（只移中心，
//  transform，不动 layout；tab 栏本身不动），让点按落
//  进它的 bounds 里。
//  （2）查找：点穿的目标查找只在已定位的配件容器“里面”
//  找 _UIGraphicsView，但它可能根本不在容器里面（是
//  平级的兄弟），所以查不到。加一层全窗口搜索。
//  移动哪个：_UIGraphicsView 在容器里面就移容器（它跟
//  着走），是平级兄弟就移 _UIGraphicsView 自己（容器留
//  在原位 alpha 0）。alpha 用 1——alpha 0 的触摸 SwiftUI
//  认不认没证明过（主人那台 #16 点按变慢就是点穿没生效、
//  走了 0.4s 验 + 兜底），alpha 1 去掉这个未知变量；
//  移过去后超出胶囊左右的部分用 layer mask 裁到胶囊
//  矩形（mask 只影响渲染，不影响触摸），所以旁边不会
//  露出原生小播放器的边。移动是幂等的，1s 心跳每 tick
//  都会重新对齐（SwiftUI 重建或顶回原位时自动纠正）。
//  配套：isNativeMiniPlayerGraphicsView 认“移过去的”
//  位置（中心落在胶囊里也算）；v17 扫荡和 v16 重叠检测
//  跳过被移过去的那个（它是故意 alpha 1 的，不是重叠）；
//  离开 Safari 时清掉 mask、复位 transform。
//  另修 #16 的两个退步（主人那台）：（a）点按变慢——点
//  穿生效后立即进播放页，不再走 0.4s 兜底；（b）点进播
//  放页回来后、马上上划没反应、等一会才好——原因是
//  isNowPlayingOpen 在播放页关掉的动画期间还是 YES，
//  识别器的 delegate 把那段时间的触摸全拒了；关掉中
//  的弹窗现在算“没打开”，上划马上就能进探索（验的那
//  条路还用严格判断，关掉中的弹窗不会被兜底重新打开）。
//  点按不开始播放、不切歌。
//
//  OVERLAP 试版（v1.27，2026-12-11，底子是 TRACE 版 d334d00c）：
//  #17 的移动死了——主人那台的 TRACE 日志证明，点穿把触摸
//  送到了移过去的 _UIGraphicsView 上，SwiftUI 还是不认
//  （nowPlaying=0）。它的手势区域跟的是 SwiftUI 的布局
//  坐标，不是 UIKit 的 transform。所以反过来：真的那个
//  不动（不 transform、不移位，alpha 1，只用 layer mask
//  裁到胶囊矩形），整行（胶囊 + 左右按钮）挪上去盖住它
//  真实的位置——胶囊中心 = 真的那个中心，运行时按
//  frame-tier 定位到的 accessory frame 算（主人那台
//  378x48 @y=773，15 Pro 那台 351x48 @y=713）。点按落在
//  真的那个的真实坐标上，SwiftUI 应该认。下面会空出一块
//  （原来 tab 栏的位置）——接受的外观代价。TRACE 日志和
//  点按的无障碍保险继续关着（kTraceDisableTapAccessibility
//  = YES），所以这次点进去就是重叠/点穿本身通了，不是保险。
//  要是通了，再另外决定发版前要不要把无障碍加回来当兜底。
//  点按不开始播放、不切歌。
//
//  v4 fixes (2026-12-09, user report on v3):
//   1. Settings entry never appeared: v3's Settings detection only
//      followed presented/nav/tab view controllers, so it never reached
//      the Settings page — the Settings sheet's root is a
//      UIHostingController wrapping a NavigationStack, and the real
//      Settings view lives in an INNER UIHostingController inside that
//      NavigationStack's own UINavigationController (a CHILD of the
//      sheet root). v4 searches recursively (presented + children) and
//      accepts several signals (title contains "设置"). If the nav-bar
//      button still cannot be added or rendered, a floating "底栏样式"
//      pill is shown at the bottom of the Settings page instead.
//   2. Long-press style switch was a one-way trip: switching to
//      "original" removed the capsules (nothing left to long-press),
//      the Settings entry was missing (fix 1), and Settings.bundle was
//      never added. v4 fixes the Settings entry (the main way back)
//      and adds a long-press on the NATIVE tab bar as a backup — the
//      tab bar is always visible in original/scrollCollapse, so the
//      user can always long-press it to switch back.
//   3. scrollCollapse now implemented (v4): a 0.1s poll watches the
//      main content scroller's contentOffset; ~24pt of sustained
//      downward scrolling hides the native tab bar, ~8pt of upward
//      scrolling or returning to the top shows it again — mirroring
//      the fork's BottomChromeScrollObserver thresholds. Only the tab
//      bar collapses; the mini-player accessory stays visible.
//   4. Liquid glass (v4): the capsules used UIBlurEffect
//      SystemMaterial, which renders as flat grey on iOS 26, not
//      liquid glass. v4 uses UIGlassEffect (iOS 26, looked up at
//      runtime — this dylib is built against an older SDK with no
//      UIGlassEffect symbol), falling back to the system material on
//      older iOS. Same as the fork's .glassEffect(.regular).
//   5. Side icons (v4): the plugin guessed SF Symbols ("house" and a
//      "coda.library.stack" that is not a real SF Symbol, so it fell
//      back to "square.stack"). The 音乐库 glyph is a custom-drawn
//      icon in Coda, so guessing can never match it. v4 reads the
//      real images from the running app's own UITabBar items
//      (tabBar.items[0].image = 推荐, items[2].image = 音乐库) and
//      uses those, so the icons are Coda's originals by construction.
//
//  v5 fixes (2026-12-09, user report: tap capsule / swipe crashes):
//   1. CRASH — tap capsule / swipe left-right crashed. Three causes,
//      all fixed: (a) the accessibility collectors walked the WHOLE
//      tabBarController.view when the accessory was not located, and
//      recursed into BOTH accessibilityElements and subviews with no
//      visited-set and no cap — exponential blow-up on a SwiftUI
//      hierarchy (stack overflow). Now every collection is restricted
//      to the accessory subtree, has a visited set and a 2000-visit
//      budget. (b) openNowPlaying fell back to candidates.firstObject
//      — a RANDOM button anywhere in the app. Now it only activates a
//      positively identified track element (hint "打开正在播放" or
//      label == track title); otherwise it does nothing. (c) the
//      advanceToNext shape match never verified the address was real
//      code. Now every resolved PlayerService address is validated:
//      the three method addresses must lie in the main image's __TEXT
//      segment, the storage address in __DATA/__DATA_CONST; anything
//      else is rejected and direct playback is disabled.
//   2. Playback priority flipped (v5): accessibility FIRST (activate
//      the real accessory buttons — pure public API, cannot crash on
//      a wrong address); direct-address calls only when the addresses
//      passed __TEXT validation; if neither works, do nothing.
//   3. Settings entry is now "x插件" (v5): a nav-bar button on the
//      LEFT of Coda's Settings page that opens a second-level menu —
//      a real UIKit settings page (grouped table) mirroring the
//      fork's Settings > 杂项 > 底栏样式: title "底栏样式", segmented
//      picker 原始版本 / 滚动收缩 / Safari 风格, caption "Safari
//      风格：竖屏底栏收成小胶囊，左推荐、右音乐库，中间上划进探索".
//      Tapping Safari shows the fork's confirmation dialog
//      ("Safari 风格底栏" / "向上滑动播放胶囊进入探索页" / 确认开启 /
//      取消; cancel keeps the previous style). Long-press (capsule
//      and tab bar) and Settings.bundle still open the same page /
//      switch styles as backup entries.
//   4. Self-checks (v5, against the fork's build 24/26/27 fixes):
//      scroll-collapse shows the official app's own native mini
//      player (restored untouched, subtitle as the app renders it);
//      the plugin's own capsule (Safari) shows title + artist/album
//      subtitle from MPNowPlayingInfoCenter with marquee. The right
//      (play/pause) button cannot be pushed out: it is 36pt fixed
//      with required hugging priority, the text area is flexible and
//      the marquee width is read from the current layout (no stale
//      @State to be zeroed) — the fork's build 26/27 lesson, already
//      satisfied by the UIKit Auto Layout here.
//   5. Universal build (v5, unchanged design): NO version gate (only
//      the bundle ID), playback addresses resolved at runtime from
//      the running binary's own symbol table, accessibility fallback
//      when they cannot be resolved, build-15 hard-coded addresses
//      only when the build really is 15. Should work directly on
//      Coda 0.1.6 / 0.1.7 as long as PlayerService symbol names, the
//      tab-bar structure and the symbol table are unchanged.
//
//  v6 fixes (2026-12-09, user report on v5 — three issues; the colour
//  request was withdrawn by the user, so the side-button selected
//  colour is UNCHANGED in v6):
//   1. Tap capsule does not open Now Playing. v5 only had the
//      accessibility hint/label match, and the official app's
//      hint/label did not match it, so the tap did nothing. v6 tries
//      four verified routes in order: (a) hit-test the accessory's
//      track-summary area and press the UIControl the app put there
//      (SwiftUI Button renders as a UIButton — the app's own
//      trackSummaryTapped path); (b) fire a UITapGestureRecognizer
//      on the accessory via its target-action under @try/@catch;
//      (c) accessibility-activate the widest button in the accessory
//      (the track summary, far wider than the ~36pt transport
//      buttons); (d) the v5 hint/label match. The showNowPlaying
//      setter cannot be called directly — the binary has no setter
//      symbol for it (it was inlined; only the getter exists).
//   2. scrollCollapse still dead. Root cause: the 0.1s timer was
//      scheduled in the DEFAULT run loop mode, so it never fired
//      while the user was dragging (the run loop is in tracking
//      mode then) — the 24pt downward accumulation only ever
//      happened during deceleration, and a slow drag never hid the
//      tab bar. v6 adds the timer to NSRunLoopCommonModes and adds
//      a target on the observed scroll view's panGestureRecognizer,
//      so drags are answered live (the same signal KVO would give,
//      without KVO's risk: an app-owned view deallocated while
//      observed crashes, while a gesture-recognizer target is
//      released with the recognizer and can never dangle).
//   3. beta3: no plugin entry. v5's Settings detection only matched
//      a title containing "设置"; beta3's Settings page is not
//      found by title. v6 widens detection to also accept the
//      page's own rows ("杂项" / "关于", bounded search), AND adds
//      a settings-independent fallback: a small persistent "x插件"
//      pill, always visible in the foreground, draggable, tap to
//      open the plugin settings, long-press to hide until the next
//      app launch — so the settings are reachable even if the
//      Settings page changes shape again.
//
//  v7 fixes (2026-12-09, user report on v6 — screenshots):
//   1. scrollCollapse is STILL wrong. The screenshots show the
//      plugin's own Safari row stuck at the bottom (with the
//      fallback house icon and a blue note) and a capsule
//      stretched full-width over the content — the polling +
//      manual hide/show simulation fights the native tab bar and
//      accessory and produces a bar that is neither the fork's
//      nor the stock one. v7 DELETES the whole simulation (0.1s
//      timer, pan-gesture target, scroll-view search, 24pt/8pt
//      accumulators) and uses the iOS 26 native mechanism instead:
//      in scrollCollapse the plugin restores the native tab bar
//      and accessory completely (its own overlays are gone) and
//      sets UITabBarController.tabBarMinimizeBehavior =
//      .onScrollDown (runtime selector, enum Automatic=0,
//      Never=1, OnScrollDown=2, OnScrollUp=3). That is the SAME
//      mechanism as the fork's
//      .tabBarMinimizeBehavior(.onScrollDown), so the style and
//      the animation are the system's own — identical to yinfu
//      0.1.5-beta2 by construction. Other styles set .never
//      (exactly like the fork).
//   2. Safari tap still does not open Now Playing. v6's hit-test
//      ran against an accessory that had been translated 2000pt
//      off-screen — UIKit's hitTest never lands on a view that is
//      not on screen. v7 keeps the accessory IN PLACE in Safari
//      mode and hides it with alpha 0 (invisible, but frame and
//      subviews untouched, so the track-name button is still on
//      screen). The tap is hit-tested in accessory coordinates
//      with the plugin's OWN frame walk (manualHitTestInView:),
//      because UIKit's hitTest returns nil for alpha < 0.01.
//      restoreStockBar resets alpha to 1 when leaving Safari.
//   3. The persistent "x插件" pill is GONE (v7): the user does
//      not want any floating entry — it sat on top of album
//      covers. The floating Settings-page pill is gone too. The
//      ONLY in-app entry is the "x插件" button on the LEFT of
//      Coda's Settings page nav bar. Long-press (capsule / native
//      tab bar) and system Settings remain as the two backup
//      entries (neither floats on content).
//   4. beta3 STILL has no entry. v7 makes Settings detection
//      check on EVERY page appearance (viewDidAppear swizzle,
//      plus the 1s poll as backup), searches ALL windows (not
//      just the key window), and widens the signals: title
//      contains "设置"; content contains a settings-only row
//      ("杂项" / "关于" / "账号" / "通用" / "退出登录" /
//      "清除缓存" / "隐私" / "版本号" / "检查更新", labels +
//      button titles + accessibility labels, budget 1000); or a
//      pushed list page (back button + UITableView/UICollectionView)
//      whose content is settings items. The back-button + list
//      requirement is what keeps the button off 推荐/探索/音乐库
//      (root tabs, no back button). beta3's exact Settings shape
//      is still unknown (no beta3 binary here), so these are
//      best-effort robustness measures, not a verified match.
//
//  v8 fixes (2026-12-09, user report on v7 — two issues):
//   1. scrollCollapse works only ONCE. Root cause: the plugin
//      sets tabBarMinimizeBehavior = .onScrollDown exactly once
//      (when the style is applied), and the app's own SwiftUI
//      re-render later resets it (the stock TabView's own
//      minimize behaviour), so after the first collapse it
//      never collapses again. v8 MAINTAINS the setting: a 1s
//      heartbeat (the Settings-entry poll) and every page
//      appearance re-check it and re-apply .onScrollDown while
//      the style is scrollCollapse (read-then-set: the runtime
//      getter is consulted first, so an already-correct value
//      is not re-set). Other styles keep .never.
//      Also new in v8: the scrollCollapse mini player gets the
//      "歌手 · 专辑" subtitle the fork has (build 24). The
//      official app's own accessory does not render a subtitle,
//      and the plugin cannot change what the SwiftUI accessory
//      shows — so the plugin overlays its own small marquee
//      label (11pt, secondary colour, "歌手 · 专辑" from
//      MPNowPlayingInfoCenter, marquee when too long) directly
//      under the accessory's title, anchored to the real title
//      label when it can be found. It is a subview of the
//      accessory (so it moves with it when the tab bar
//      minimizes), userInteractionEnabled = NO (never blocks a
//      tap), refreshed by the same 1s heartbeat, removed when
//      leaving scrollCollapse.
//   2. Safari tap STILL does not open Now Playing (third
//      attempt). v7's manual frame walk runs against an
//      accessory that ensureAccessoryView may never have
//      located at all — and even when located, the track area
//      may be Text + onTapGesture with no UIControl to press.
//      v8 adds a route that does not depend on the accessory
//      having been found earlier: REVEAL AND TRIGGER. On tap,
//      the plugin briefly restores the native UI in place —
//      unhides the tab bar, sets the accessory alpha back to 1,
//      hides its own capsule — forces layout, then locates the
//      accessory FRESH and hit-tests it with UIKit's real
//      hitTest (which works now that alpha is 1 and the capsule
//      is out of the way), presses the UIControl / fires the
//      tap gesture / activates the widest button, and restores
//      everything synchronously in the same run-loop turn (no
//      redraw in between, so the tab bar never visibly
//      flashes). The v7 routes remain as fallbacks. The
//      accessory locator is widened too (two passes: first
//      skipping hidden views, then including them; height
//      30–80pt), because the accessory — or an ancestor — can
//      be hidden while the tab bar is hidden.
//
//  v9 fixes (2026-12-09, user report on v8 — two issues, screenshot):
//   1. scrollCollapse subtitle in the WRONG place. The "歌手 ·
//      专辑" label ended up at the very bottom, over the tab
//      bar's 探索 item, instead of directly under the song title
//      in the mini player. Root cause: locateAccessoryInView
//      walks the whole tab-bar-controller view and returns the
//      FIRST geometry match — and it recursed INTO the UITabBar's
//      subtree, whose background view matches the accessory's
//      geometry (bottom-anchored, ~50pt tall, full width) and was
//      returned instead of the real accessory; titleLabelInView's
//      fallback then picked a tab-bar item label as the "title",
//      and the subtitle was anchored under it. v9: (a) the finder
//      never descends into a UITabBar subtree; (b) a geometry
//      match must also contain cover art or a text label in its
//      subtree (the mini player always has both, a tab-bar
//      background has neither); (c) the title label used as the
//      anchor must lie inside the accessory's bounds (and the
//      fallback only accepts labels with font >= 13pt, so a
//      ~10pt tab-bar item label can never be the anchor); (d) the
//      computed subtitle frame must lie fully inside the
//      accessory's bounds, otherwise the label is not shown at
//      all — a missing subtitle is better than one in the wrong
//      place. Content note: the screenshot's "ok · it's ok!
//      (Explicit)" is the tail of "corook · it's ok!
//      (Explicit)" — the label was added to the tab-bar
//      background, which sits BEHIND the tab-bar items, so its
//      left part ("cor") was covered by them.
//   2. Safari tap STILL does not open Now Playing (fourth
//      attempt) — SELF-CHECK, traced from the finger down:
//      (a) the touch DOES reach the capsule (passthrough host,
//      marquee label hit-tests to the capsule); (b) the capsule
//      has a UIPanGestureRecognizer and a UILongPressGesture-
//      Recognizer, but NO tap recognizer — the "tap" was inferred
//      in handleCapsulePan: at StateEnded ("moved < 10pt"); (c) a
//      UIPanGestureRecognizer NEVER BEGINS on a tap that barely
//      moves (it needs ~10pt of movement first), so for a real
//      tap the pan transitions to Failed, the switch hits
//      `default: break;`, and openNowPlaying is NEVER CALLED.
//      v5–v8 all "fixed" openNowPlaying — the code that runs
//      AFTER a tap is detected — while the tap itself was never
//      detected. That is why four versions failed. v9 adds a
//      dedicated UITapGestureRecognizer on the capsule (requires
//      the pan to fail, so drags still go to the pan and taps
//      fire on lift) and deletes the pan's tap inference. (d)
//      openNowPlaying itself is also strengthened: the reveal
//      route now hit-tests the WINDOW at the accessory's
//      track-summary point (converted to window coordinates)
//      with UIKit's real hitTest, instead of hit-testing the
//      accessory's own subtree — the real front-to-back order,
//      and it no longer depends on the accessory subtree walk.
//      (e) LONG-PRESS IS DELETED ENTIRELY at the user's request:
//      the capsule long-press and the native tab-bar long-press
//      are both gone (recognizers, handlers, installers, and the
//      suppressCapsuleTap flag). Entry points are now only the
//      Settings page "x插件" button and system Settings. The
//      long-press also shared the capsule's touch stream with
//      the pan, so removing it leaves the tap/pan pair clean.
//
//  v10 fixes (2026-12-09, user report on v9 — three issues, screenshots):
//   1. scrollCollapse still abnormal: the plugin's own Safari row
//      (round 推荐 button, middle capsule) was still on screen
//      overlapping the native tab bar, and the subtitle text was
//      wrong. Two causes, both fixed: (a) a bar row that survived
//      a style switch or a rotation was never torn down —
//      restoreStockBar removed it on the switch, but nothing
//      re-checked afterwards, so a leaked row stayed on screen
//      forever. v10 adds a heartbeat/viewDidAppear guard
//      (removeLeakedPluginBarIfNeeded) that tears down ANY bar
//      row whenever the style is not Safari, plus a Safari guard
//      (maintainSafariBar) that re-hides a tab bar the app's own
//      SwiftUI re-render un-hid behind the plugin's back (the
//      other half of the same overlap). (b) the v8 subtitle
//      overlay is DELETED ENTIRELY at the user's request
//      (2026-12-09 17:23: "小字不要了，老是错位") —
//      refreshScrollCollapseSubtitle, removeScrollCollapseSubtitle,
//      titleLabelInView and coverRightEdgeInView are all gone.
//      In scrollCollapse the screen is now 100% the native app:
//      the plugin overlays NOTHING on the accessory.
//   2. PORTRAIT ONLY (v10 — the fork's rule from day one:
//      "竖屏时这样改，横屏不变", which the plugin never enforced).
//      applyCurrentStyle now gates on interface orientation
//      (isPortraitInterface, host window aspect ratio):
//      landscape restores the native bar completely (tab bar
//      shown, accessory alpha 1, bar row removed, minimize
//      Never) and the plugin does nothing else there.
//      Rotation is handled by an orientation notification plus
//      a 1s heartbeat check (handleOrientationIfChanged): the
//      direction change resets first, then re-applies for the
//      new orientation — landscape leaves nothing behind to
//      overlap when the phone comes back to portrait, and
//      portrait re-builds the row fresh. maintainScrollCollapse
//      and maintainSafariBar are also portrait-gated.
//   3. Safari bar slow to come back after closing Now Playing.
//      It only came back on the 1s Now Playing timer tick
//      (refreshNowPlaying -> refreshBarVisibility), and a
//      dismissal gesture holds the run loop in tracking mode,
//      so the tick could be late. v10 calls refreshBarVisibility
//      from the viewDidAppear swizzle as well: the moment the
//      page under the dismissed sheet appears, the bar is back
//      immediately — no waiting for the timer.
//
///  v11 fixes (2026-12-09, user report on v10 — two issues, screenshot):
///   1. Safari bar DUPLICATED on cold start (first launch): the row
///      looked doubled — side buttons pressed onto the capsule and
///      the track title ghosted behind it — and one landscape
///      rotation fixed it. Two causes, both fixed: (a) the native
///      accessory was never hidden on cold start: hideAccessory
///      runs once at install, before SwiftUI has rendered the
///      accessory, so accessoryView stayed nil — and maintainSafariBar
///      only re-hid when accessoryView was non-nil, so the accessory
///      later appeared at alpha 1 right behind the frosted capsule
///      and its title bled through as the ghost. v11 retries the
///      locate-and-hide in maintainSafariBar (heartbeat + every page
///      appearance) until the accessory is found, and re-asserts the
///      tab-bar hidden state unconditionally (the isTabBarHidden
///      getter can lie after a SwiftUI re-render). (b) the row build
///      was not single-entry: showBarRow re-created and re-activated
///      a fresh set of host<->window constraints on every call, so a
///      cold-start window change could leave two sets live and break
///      the row's layout. v11 makes showBarRow idempotent (already
///      installed in this window → just refresh), stores the host's
///      window constraints and deactivates them before re-attaching,
///      and sweeps the window for any other CodaBarHostView before
///      adding ours — exactly one row, ever.
///   2. Now Playing exit: the bar still came back late, and there was
///      no shrink-back transition. v11 stops hiding the bar while a
///      modal is up entirely — the sheet's own view covers it, so it
///      is already there underneath when the sheet starts sliding
///      away (refreshBarVisibility now only manages z-order: host
///      below the topmost presented view, above the tab bar's view).
///      Plus a viewWillAppear swizzle: when a modal is being
///      dismissed, the presenting VC's viewWillAppear fires at the
///      START of the dismissal with a transitionCoordinator, and the
///      bar row animates from scale 0.92 + alpha 0.55 back to full
///      size alongside the dismissal — "the player shrinks back
///      into the bottom bar".
///
///  v15 fixes (2026-12-09, user report on v14 — Safari bar STILL
///  overlapping, and "v9 的 safari 底栏是对的"): code archaeology
///  confirmed v9's Safari bar was correct and the overlap started
///  in v10; v11's maintainSafariBar left one stale-reference blind
///  spot. v15 restores v9's hide method EXACTLY and adds one line:
///   1. Hide = alpha 0 IN PLACE (v9), never translate, never
///      removeFromSuperview, never collect-all. The accessory stays
///      in the hierarchy, invisible, so the tap-to-open reveal path
///      and the accessibility playback controls can still reach
///      it, and alpha 0 never fights SwiftUI state. The locator is
///      v9's: tabs.view only, NEVER descend into the UITabBar
///      subtree, content check (cover UIImageView or text UILabel)
///      required. No host-window search — it can only ever match
///      the plugin's own barHost (the v13 bug).
///   2. The one-line root fix: maintainSafariBar's guard changes
///      from `if (!self.accessoryView)` to
///      `if (!self.accessoryView || !self.accessoryView.window)`.
///      When SwiftUI rebuilds the accessory, the cached (weak)
///      reference can stay non-nil while detached from the
///      window; the old guard then set alpha 0 on the DETACHED
///      view forever and never re-searched, so the new accessory
///      sat at alpha 1 behind the capsules. hideAccessory was
///      already .window-aware; the heartbeat guard now uses the
///      same test. Nothing else in the Safari path changes:
///      showBarRow single-entry, tab-bar unconditional re-hide,
///      refreshBarVisibility z-order, portrait-only, scrollCollapse
///      maintain — all v10/v11, untouched.
///   3. beta3 Settings entry (v14's fix, kept — it was correct):
///      dead keywords dropped, budget 1000 → 5000, nav-bar
///      fallback adds a UIButton subview (tag 9001) instead of
///      leftBarButtonItems.
///
///  v16 fix (2026-12-09, user report on v15 — Safari bar STILL
///  overlapping on cold start, but one landscape rotation fixes
///  it, exactly the v10 symptom): v15's one-line patch did not
///  cover the real cold-start case. Diagnosis — why rotation
///  fixes it but the heartbeat does not:
///   * Rotation runs restoreStockBar (landscape), which clears
///     the accessoryView cache UNCONDITIONALLY (accessoryView =
///     nil), and the portrait re-apply then does a FRESH locate
///     and hides the accessory that is actually on screen.
///   * The heartbeat never clears the cache except when it is
///     nil or detached (.window == nil). accessoryView is a WEAK
///     reference; SwiftUI can rebuild the accessory and keep the
///     OLD view alive in a window (an off-screen hosting
///     container still attached to the window hierarchy), so the
///     weak ref stays non-nil AND .window stays non-nil — the
///     v15 guard skips the re-search forever. The heartbeat then
///     keeps setting alpha 0 on the stale twin while the new
///     accessory sits at alpha 1 behind the frosted capsule
///     (the ghost title). The cold-start locate can poison the
///     cache this way: it runs while SwiftUI is still settling
///     and can grab a transient / first-of-two hosting view.
///   * Rotation also rebuilds the plugin row from scratch
///     (removePluginBar → showBarRow); the heartbeat never does
///     (barHost non-nil → skip). Secondary — the ghost title is
///     the accessory, and refreshBarVisibility already puts the
///     capsules above tabs.view, so this is not a z-order bug.
///  Fix (only the cold-start / heartbeat path, nothing else):
///  maintainSafariBar, AFTER its normal steps, checks whether
///  overlap is STILL visible in Safari portrait — any
///  effectively-visible accessory-like view under tabs.view
///  (hasVisibleAccessoryInView: same subtree and match as the
///  locator, but it looks for a view with alpha > 0, not hidden,
///  in a window, no alpha-0/hidden ancestor — the cache can
///  miss a second visible twin), or a tab bar that still looks
///  visible (tabBarLooksVisible: getter OR the tab bar view
///  itself — the getter can lie, v11). If overlap is found, it
///  clears the possibly-poisoned cache (accessoryView = nil,
///  exactly what rotation gets from restoreStockBar) and runs
///  the FULL Safari apply (applySafariStyle: hide tab bar +
///  fresh hideAccessory + showBarRow), with a 3s cooldown so a
///  persistent locate failure cannot re-apply every second.
///  Nothing else changes: the hide method is still v9's alpha 0
///  in place, the locator is still v9's, no translate, no
///  removeFromSuperview, no collect-all, no host-window search,
///  no tab-bar-subtree descent. scrollCollapse, playback,
///  orientation split, dismissal transition and the beta3 entry
///  are untouched.
///
///  v17 fix (2026-12-09, user report on v16 — Safari bar STILL
///  overlapping on cold start; one landscape rotation clears it,
///  and OCCASIONALLY tapping play clears it too): v16's visible-
///  overlap detection did not fire, because it is CIRCULAR.
///  Diagnosis:
///   * hasVisibleAccessoryInView uses viewLooksLikeAccessory —
///     the EXACT same geometry (30–80pt tall, bottomGap ≤ 130,
///     width ≥ 50%) + content (cover UIImageView ≥ 20pt or a
///     UILabel with text, 300-node budget) matcher as the
///     locator. If the locator cannot recognise the accessory,
///     the detection cannot either — it returns NO, no re-apply
///     is triggered, and the overlap stays. Even when it does
///     fire, the re-apply hides via the same matcher
///     (hideAccessory → locateAccessoryInView), so it can fail
///     the same way. v9–v16 all depend on the matcher first
///     recognising the accessory; when it does not, everything
///     downstream is dead.
///   * Why the matcher misses it on cold start (most likely,
///     in order): the accessory can sit inside the UITabBar
///     subtree, which the locator AND the detection both skip
///     entirely (v9 rule); before the track loads it may have
///     no cover image and an empty title, so the content check
///     fails; its cold-start geometry may fall outside the
///     30–80pt / bottomGap ≤ 130 rules; and the stale-twin cache
///     makes hideAccessory re-use the wrong view. No device
///     access, so the exact sub-cause cannot be proven — and
///     v17 does not need it.
///   * Tapping play only SOMETIMES clears it: play changes the
///     playback state, SwiftUI re-renders the accessory, a new
///     view is created and the old cached view detaches
///     (window == nil), so the v15 guard fires on the next
///     heartbeat and a fresh locate SOMETIMES recognises the
///     new view (content is loaded by then). Race between the
///     re-render and the 1s heartbeat tick — hence "偶尔".
///   * Rotation ALWAYS clears it: restoreStockBar clears the
///     cache unconditionally and the portrait re-apply does a
///     fresh locate once the hierarchy is stable.
///   * The 1s heartbeat timer itself IS running (confirmed in
///     code: startSettingsEntryTimer calls maintainSafariBar
///     every tick) — this is not a timer problem.
///  Fix — stop asking the matcher to RECOGNISE the accessory.
///  maintainSafariBar now also runs a BOTTOM-REGION FRAME
///  SWEEP (hideBottomChromeViews): walk tabs.view and hide, by
///  frame alone, every bottom-anchored (bottom edge within
///  110pt of the container bottom), short (≤ 160pt tall),
///  wide (≥ 50% of container width) view — the tab bar, the
///  accessory, or a wrapper holding them — except the plugin's
///  own barHost and anything inside a UIScrollView (page
///  content lives there; list cells at the bottom of the screen
///  must never be hidden). No geometry+content matching, no
///  tab-bar-subtree skip (the tab bar itself IS bottom chrome
///  and is hidden, which also hides anything nested inside
///  it), no host-window search. Alpha 0 only — never translate
///  (v12: leaks into scrollCollapse), never removeFromSuperview
///  (v14: fights SwiftUI, always one step behind). Hidden views
///  are tracked in hiddenBottomViews (strong refs, only views
///  whose alpha actually changed); restoreHiddenBottomViews
///  sets them all back to alpha 1 when leaving Safari
///  (restoreStockBar AND removePluginBar — the funnel every
///  leave-Safari path goes through — setting alpha 1 twice is
///  idempotent). SwiftUI rebuilding the accessory is no longer
///  a problem: the next heartbeat sweep hides the new view
///  without needing to recognise it. The matcher-based
///  hideAccessory / locateAccessoryInView are left untouched
///  as the locate path for the tap-to-open reveal route and
///  the accessibility playback controls (function), while the
///  sweep owns the visuals (hiding).
///  v12 DISCARDED: collect-all + translate broke scrollCollapse
///  and did not fix beta3's entry; user said worse than v11.
///  v13 DISCARDED: host-window fallback hid the plugin's own
///  barRow (Safari bar vanished); beta3 entry still missing.
///  v14 DISCARDED: removeFromSuperview fought SwiftUI (the app
///  rebuilds the accessory; removal is always one step behind),
///  so the Safari bar still overlapped.
///
///  v18 fix (2026-12-09, user report on v17 — bottom overlap is
///  GONE, but two cold-start issues remain, both when the app is
///  first opened and nothing has played yet):
///   1. The capsule shows PLAYING (pause icon) on cold start,
///      but nothing is playing — it should show NOT PLAYING
///      (play triangle). Diagnosis: the play/pause icon in
///      refreshNowPlaying came only from the MPNowPlayingInfoCenter
///      playback rate, and that rate is STALE on cold start — the
///      last session's now-playing info survives in the system
///      info center with rate 1.0 even though nothing is playing
///      in this session. The capsule starts as play.fill, then
///      the first 1s timer tick flips it to pause.fill from the
///      stale rate.
///   2. Tapping the capsule on cold start (nothing played) does
///      NOT open Now Playing. Diagnosis: every tap route goes
///      through locateAccessoryInView, whose content check needs
///      cover art or a title label in the accessory's subtree —
///      on cold start the accessory is an EMPTY bar (no cover,
///      no title), so the locator returns nil and all routes
///      die. The accessory DOES exist on cold start (v17's
///      frame sweep hides it), it just has no content. Fix: the
///      reveal route (route 0) falls back to a GEOMETRY-ONLY
///      locate when the content-check locate fails — same
///      bottom-anchored 30–80pt tall, ≥ 50% wide rules, same
///      UITabBar-subtree skip (so the tab-bar background can
///      never be returned), plus one safety check that needs no
///      content: the view must contain a UIControl or a
///      UITapGestureRecognizer in its subtree (the accessory's
///      track area is tappable — that is what the tap has to
///      trigger; a bare chrome view has neither). The fallback
///      is used ONLY in the reveal route, never in playback
///      control (a wrong view there would press the wrong
///      button). Also: when the accessory was unknown before
///      the reveal (cold start, never located), the restore
///      used to leave it at alpha 1 (no saved alpha to put
///      back) — now it puts it back to alpha 0 in Safari mode
///      instead of flashing the long bar until the next
///      heartbeat sweep.
///  v18's fix (1) — reading PlayerService.isPlaying by calling
///  its Swift getter address — CRASHED the app on launch (see
///  v19 note below) and was removed. Fix (2) — the geometry
///  fallback — is kept: it only runs on capsule tap, never at
///  launch, and is not the crash cause.
///
///  v19 fix (2026-12-09, user report on v18 — the app crashes
///  immediately on open after injecting v18; v17 was fine):
///  DIAGNOSIS, verified by disassembling the beta1 and beta3
///  binaries: the isPlaying getter symbol
///  (_$s8CodaCore13PlayerServiceC9isPlayingSbvg, beta1
///  0x1004b1400, beta3 0x100572c48 — the address was right) is
///  NOT a plain (self in x0) -> Bool method like
///  togglePlayPause. It is a 20-byte thunk that overwrites x0/x1
///  with two metadata pointers and branches to a key-path read
///  helper that takes the base object from x20 — a register the
///  plugin never sets. Calling it as fn(svc) dereferences
///  whatever garbage is in x20 -> EXC_BAD_ACCESS. The call ran
///  in refreshNowPlaying, which executes during install and on
///  every 1s timer tick, so the app crashed immediately on open.
///  Both beta1 and beta3 getters have the identical thunk shape.
///  Fix: the isPlaying symbol, its hard-coded address, its
///  resolver and its call are ALL DELETED — no Swift getter is
///  ever called for the icon again, and valueForKey: is never
///  used either (a Swift class need not support KVO; an unknown
///  key throws and crashes). The icon instead uses a SAFE
///  stale-rate guard on public info-center data only: rate > 0
///  is trusted only after this process has seen REAL playback —
///  the track changed, or the elapsed time advanced between two
///  refreshes. Until then the capsule stays on "not playing"
///  (play triangle, which is also its creation default). A stale
///  rate 1.0 with a frozen elapsed time and an unchanged title
///  can never flip it to "playing". Once real playback is seen,
///  the flag stays set for the session, so pause/resume and
///  track changes follow the rate normally. The geometry
///  fallback from v18 (2) is kept unchanged.
///  v17's bottom-region sweep, beta3 entry, scrollCollapse,
///  playback control, orientation split and dismissal
///  transition are untouched.
///
///  v23 (2026-12-09, user request — beta3 Settings entry still
///  missing after v20/v21/v22, "你实在不行给我做成双指长按
///  跳出插件设置吧"):
///  BASE is v19 (confirmed working on beta1), NOT v22: the
///  v20 root-view button (tag 9002), v21 nav-bar subview
///  (tag 9003) and v22 window button (tag 9004) all failed on
///  beta3 and are NOT carried over — v23 is clean v19 plus
///  this one addition. NEW (additive — the v19 beta1 entry,
///  bottom sweep, stale-rate guard and geometry fallback are
///  all kept as-is): a TWO-finger long press (~0.6s,
///  UILongPressGestureRecognizer with numberOfTouchesRequired
///  = 2) on the key window opens the same "底栏样式" plugin
///  settings page as the "x插件" entry (title "底栏样式",
///  segmented picker 原始版本 / 滚动收缩 / Safari 风格,
///  Safari confirmation dialog). It works on the main pages
///  (推荐 / 探索 / 音乐库) on any Coda version — it depends
///  on no class name, no version number, no Settings page
///  structure at all. It does not conflict with existing
///  gestures: tap / swipe-up / swipe left-right on the capsule
///  are all single-touch, and the two-finger press needs two
///  fingers held still, so it can never fire by accident from
///  a normal tap or swipe. cancelsTouchesInView is NO so a
///  two-finger hold never steals a scroll/drag. It fires once
///  (state Began only) and does nothing if the plugin settings
///  page is already open. This is NOT the v9 single-finger
///  long press (capsule / native tab bar) that the user asked
///  to delete — that one stays deleted; two fingers is a
///  different gesture.
//
//  STYLE SWITCHING (v9) — two ways:
//   - "x插件" entry on the Settings page nav bar (left) → second-level
//     settings page (pushed). This is the main entry.
//   - System Settings → Coda → 底栏样式 (Settings.bundle, must be
//     added to the IPA at injection time).
//   - v23: TWO-finger long press (~0.6s) anywhere on the main
//     pages → the same plugin settings page (see v23 note above).
//
//  Strategy (see ../ANALYSIS.md):
//   - Safari style: hide the native UITabBarController tab bar
//     (iOS 26 public API) and hide the mini-player bottom
//     accessory IN PLACE with alpha 0 (v7 — never translate it
//     off-screen, so its track-name button stays hittable). There
//     is NO frosted mask any more (see "GREY BAND" below).
//   - scrollCollapse / original: restore the native tab bar and
//     accessory completely (alpha 1, identity transform, no
//     plugin overlays) and let the SYSTEM own the tab bar:
//     scrollCollapse sets tabBarMinimizeBehavior = .onScrollDown
//     (the fork's mechanism), the other styles set .never.
//   - Overlay our own UIKit glass elements on the app window
//     (Safari style only).
//   - Playback control: call PlayerService Swift methods by address,
//     main thread only. The addresses are resolved at runtime from the
//     main binary's own symbol table (see "RUNTIME ADAPTATION" below).
//     Fallback: accessibilityActivate() on the mini-player buttons.
//
//  GREY BAND BUG (v2, fixed in v3):
//  v2 showed a full-width light-grey strip (~120pt tall) at the bottom,
//  with the three capsules sitting on top of it. The strip was v2's
//  fallback "mask": a 120pt-tall UIVisualEffectView pinned to the window
//  bottom, meant to cover the mini-player accessory when it could not
//  be located. It appeared because hideAccessory ran MORE THAN ONCE:
//  installIfNeeded is re-invoked on every UIApplicationDidBecomeActive /
//  UIWindowDidBecomeVisible notification, and on the second run the
//  already-moved accessory could no longer be found — its transform
//  (translate 0, 2000) had pushed its frame off-screen, so the
//  bottom-anchored geometry check failed — and the code fell through
//  to the mask. v3 fixes this three ways: (1) hideAccessory first
//  re-uses the already-located accessoryView instead of re-searching;
//  (2) the locator is recursive, coordinate-correct and transform-aware,
//  so a moved accessory is still found; (3) the mask fallback is GONE:
//  the fork hides the tab bar and simply does not render the accessory,
//  and the plugin mirrors that (hide tab bar + move accessory
//  off-screen), so no cover strip is ever needed — the three capsules
//  float directly over the content, exactly like the fork.
//
//  WHY v1 HAD NO EFFECT (confirmed 2026-12-09):
//  v1 gated EVERYTHING on CFBundleVersion == "15" (official Coda
//  0.1.6-beta1 build 15). The user actually injected v1 into official
//  Coda 0.1.5, whose build number is not 15, so the constructor returned
//  before registering any observer: the dylib was completely inert —
//  no capsule, no tab-bar hiding, nothing. The PlayerService addresses
//  in v1 were also taken from the build-15 binary and would have been
//  wrong for 0.1.5 anyway.
//
//  RUNTIME ADAPTATION (v2) — NO VERSION GATE:
//  There is no CFBundleVersion gate any more.
//
//  BUNDLE-ID GATE REMOVED (v25) — WHY:
//  v2–v24 gated the UI on the bundle ID (wow.caicai.coda). That broke
//  on 2026-12-09: the user re-signed official 0.1.6-beta3 with her own
//  provisioning profile, which changed the bundle ID to
//  app.jasper5922.grapefruit6605, so the constructor returned before
//  registering anything — no Settings entry, no two-finger long press,
//  nothing. (v24's "key window + simultaneous recognition" diagnosis
//  of the same symptom was wrong; the real cause was this gate.)
//  The UI is now gated ONLY on the main executable name (CodaIOS):
//  re-signing changes the bundle ID but never renames the executable,
//  so a changed bundle ID no longer disables the plugin. The gate is
//  kept (rather than dropped entirely) so the dylib stays inert if it
//  is ever injected into a different app by mistake. It does not
//  distinguish official Coda from the yinfu fork (both executables
//  are CodaIOS) — injecting into a build that already has the Safari
//  bar (e.g. the yinfu fork) will show TWO sets of bars on top of
//  each other; the plugin is meant for official Coda, which has no
//  Safari bar of its own.
//
//  v1.25 — TEXT ONLY (from v25, nothing else changed):
//  The plugin settings page title is now "CodaTweak v1.25" (was
//  "底栏样式"); the section header above the picker stays "底栏样式".
//  The Safari caption gained "，左右滑动切歌". The plugin version
//  is now called v1.25.
//  Playback addresses are resolved at runtime, in this order:
//   1. Look up the four PlayerService symbols in the running binary's
//      own Mach-O symbol table (LC_SYMTAB; the binary is not stripped,
//      so the Swift symbol names are present). The found vmaddr + slide
//      is that build's own correct address — this is what makes the
//      plugin adapt to other builds instead of crashing on a wrong
//      hard-coded address.
//   2. If the lookup fails AND the running build really is build 15
//      (CFBundleVersion == "15"), fall back to the build-15 hard-coded
//      addresses below (verified from the build-15 symtab). This check
//      is only a condition on whether THIS set of addresses may be
//      used — it is NOT a gate on the plugin: the UI works regardless.
//   3. If neither works, playback uses the accessibility fallback
//      only. The build-15 addresses are NEVER called on any other
//      build — calling a wrong build's address would crash.
//  As long as a future build (e.g. beta2/beta3) keeps the same
//  PlayerService symbol names, the same tab-bar structure and its
//  symbol table, this dylib should work on it directly, no rebuild
//  needed.
//  TARGET: official Coda 0.1.6-beta1 (build 15). The target IPA's main
//  binary SHA-256 matches the binary the addresses were derived from,
//  so the build-15 fallback addresses are valid here.
//

#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

// NOTE: setTabBarHidden:animated: / isTabBarHidden are iOS 26 APIs, so they
// must NOT be referenced at compile time (this dylib is built against an
// older SDK on purpose). They are invoked at runtime via objc_msgSend
// after a respondsToSelector: check. On iOS < 26 the selectors do not
// exist and the calls are skipped.

#pragma mark - Constants

// v25: gate on the main executable name, not the bundle ID —
// re-signing changes the bundle ID (e.g. to app.jasper5922.grapefruit6605)
// but never renames the executable, which stays CodaIOS.
static NSString * const kCodaExecutableName = @"CodaIOS";

// TARGET BUILD: official Coda 0.1.6-beta1, CFBundleVersion 15.
// kCodaBundleVersion is NOT a gate any more — it is only the condition
// for using the build-15 hard-coded fallback addresses below. The UI
// runs in any Coda build; the fallback addresses may only be used when
// the running build really is build 15.
static NSString * const kCodaBundleVersion = @"15";

static NSString * const kStyleDefaultsKey = @"settings.bottomBarStyle";
// v1.26 (thirteenth pass): diagnostic-log on/off switch, persisted
// separately from the style so the switch survives restarts.
static NSString * const kDiagLogEnabledDefaultsKey = @"CodaTweakDiagLogEnabled";
/// Crash breadcrumbs (v1.27 crash fix #2, V127_CRASH_ANALYSIS.md §5):
/// the in-memory diagnostic log is lost when the app dies, so a
/// crash leaves no plugin log behind. Before acting on a resolved
/// singleton or a newly-found accessory, persist what is about to
/// be acted on; CodaTweakInit logs it first on the next launch.
/// That way the NEXT crash is diagnosable without waiting for an
/// .ips. The player-call breadcrumb deliberately does NOT message
/// the service object (only its pointer) — it is written before
/// validation, so the pointer may be anything.
static NSString * const kLastPlayerCallDefaultsKey = @"CodaTweakLastPlayerServiceCall";
static NSString * const kLastAccessoryDefaultsKey = @"CodaTweakLastAccessoryCandidate";
static NSString * const kStyleOriginal = @"original";
static NSString * const kStyleScrollCollapse = @"scrollCollapse";
static NSString * const kStyleSafari = @"safari";

// PlayerService symbol names, looked up at runtime in the running
// binary's own symbol table (LC_SYMTAB). These are stable Swift
// manglings, so the same names work across builds. advanceToNext is a
// file-private method, so its mangled name carries a per-file hash
// (33_7AEF89B230C34051CD2694A802FE7833LL); it is matched by pattern
// instead of by exact name, so a changed hash in another build still
// resolves. (The supposed `shared` accessor 0x100e1e558 must NEVER be
// called: it is a swift_once TOKEN in __DATA, not a function.)
static const char * const kPlayerServiceSharedSymbol = "_$s8CodaCore13PlayerServiceC6sharedACvpZ";
static const char * const kPlayerServiceToggleSymbol = "_$s8CodaCore13PlayerServiceC15togglePlayPauseyyF";
static const char * const kPlayerServicePreviousSymbol = "_$s8CodaCore13PlayerServiceC8previousyyF";
static const char * const kPlayerServiceNextPrefix = "_$s8CodaCore13PlayerServiceC";
static const char * const kPlayerServiceNextContains = "advanceToNext";
static const char * const kPlayerServiceNextSuffix = "13userInitiatedySb_tF";

/// v1.27 fix #4: PlayerService.refreshPlaybackPresentation() —
/// re-render trigger for the reveal when the accessory cannot be
/// located at all. Hand-decoded from beta3 (0x1005ac1bc): it only
/// samples the playback clock, reads the live playback time,
/// updates the lyrics cursor and restarts lyrics transitions —
/// NO play/pause/seek/track change, and the app itself calls it on
/// every scene-phase change (its only BL caller is a
/// PlaybackLifecycle.body ScenePhase closure). The mangled name
/// has NO file hash, so it is identical on beta1 (0x1004dddd4)
/// and beta3 (0x1005ac1bc) — runtime lookup by exact name works
/// on both. (showNowPlaying has a getter ONLY on both builds —
/// beta1 0x1004b66b4, beta3 0x100579190 — no setter, no other
/// open/present method; the mini-player tap is a Button action
/// closure, not callable. Verified by full LC_SYMTAB parse.)
static const char * const kPlayerServiceRefreshSymbol = "_$s8CodaCore13PlayerServiceC27refreshPlaybackPresentationyyF";

/// Type-metadata accessor for PlayerService (v1.27 crash fix #2):
/// used to verify that the pointer read from the shared storage
/// really is a PlayerService instance before any direct call.
/// Resolved by the same symbol-table lookup as the other addresses
/// (beta1 0x1004f8f50, beta3 0x1005d014c).
static const char * const kPlayerServiceMetadataSymbol = "_$s8CodaCore13PlayerServiceCMa";

/// TRACE BUILD (v1.27 trace): PlayerService.showNowPlaying getter.
/// READ-ONLY use — the sampler (traceShowNowPlayingTick) calls it
/// to log the moment the flag flips false->true when the native
/// mini player is tapped in original style. The name was verified
/// against the beta3 binary's symbol table
/// (_$s8CodaCore13PlayerServiceC14showNowPlayingSbvg); "showNowPlaying"
/// is 14 chars, hence the 14 prefix. There is no setter symbol
/// (verified by full LC_SYMTAB parse of beta1 and beta3) — this
/// build only ever READS it, never writes.
static const char * const kPlayerServiceShowNowPlayingSymbol = "_$s8CodaCore13PlayerServiceC14showNowPlayingSbvg";

/// TRACE BUILD: the Safari tap chain's accessibility-activation step
/// is DISABLED on purpose. It is the "tap insurance" that makes the
/// Safari tap work on the owner's phone (iOS 27.3 beta1, title-match,
/// fix #5). With it off, her phone goes through the same failing
/// tap path as the 26.4 / 27.0.1 phones, so a later replay/fix
/// success on her phone proves the NEW mechanism (not the
/// accessibility insurance). Only the tap chain's accessibility
/// activation is gated (openNowPlayingViaWidestAccessoryButton,
/// activateAccessoryViaAccessibility:, and route 4 in
/// openNowPlayingAtPoint:). Playback accessibility
/// (activateAccessoryButtonForAction:) and the direct PlayerService
/// calls are untouched. Set NO to restore fix-5 behaviour.
static const BOOL kTraceDisableTapAccessibility = YES;

// Build-15 fallback VM addresses (image base 0x100000000), verified
// from the Mach-O symtab and disassembly (see ANALYSIS.md). ONLY valid
// for official 0.1.6-beta1 build 15 — they are used ONLY when the
// runtime symbol lookup fails AND CFBundleVersion == "15". NEVER
// call them on any other build: the addresses differ per build and
// calling a wrong one crashes.
static const uintptr_t kPlayerServiceStorageVMAddr = 0x100ea6850ULL; // ACvpZ
static const uintptr_t kPlayerTogglePlayPauseVMAddr = 0x1004b156cULL;
static const uintptr_t kPlayerPreviousVMAddr       = 0x1004b1fa0ULL;
static const uintptr_t kPlayerAdvanceNextVMAddr    = 0x1004c271cULL; // advanceToNext(userInitiated:)
static const uintptr_t kPlayerServiceMetadataVMAddr = 0x1004f8f50ULL; // metadata accessor (Ma), build 15 only
static const uintptr_t kPlayerRefreshVMAddr          = 0x1004dddd4ULL; // refreshPlaybackPresentation, build 15 only (v1.27 fix #4)
static const uintptr_t kPlayerShowNowPlayingVMAddr   = 0x1004b66b4ULL; // showNowPlaying getter, build 15 only (TRACE BUILD, read-only)

// Build-18 fallback VM addresses (image base 0x100000000), verified
// from the official 0.1.6-beta3 Mach-O symtab (see BETA3_ANALYSIS.md;
// re-verified by direct LC_SYMTAB parse 2026-12-11: storage
// 0x1010295b0, toggle 0x100572db4, prev 0x100573eec, next
// 0x100588438, metadata accessor 0x1005d014c). ONLY valid for
// official 0.1.6-beta3 build 18 — used ONLY when the runtime symbol
// lookup fails AND CFBundleVersion == "18". Same rule as build 15:
// never call them on any other build. (v1.27 fix #6: some users'
// beta3 copies resolve no symbols at all — stripped symbol table
// or a different binary — so the direct path was dead there and
// every swipe fell through to route=none; the owner's beta3
// resolves fine, which is why her swipes worked.)
static const uintptr_t kPlayerServiceStorageVMAddr18 = 0x1010295b0ULL;
static const uintptr_t kPlayerTogglePlayPauseVMAddr18 = 0x100572db4ULL;
static const uintptr_t kPlayerPreviousVMAddr18 = 0x100573eecULL;
static const uintptr_t kPlayerAdvanceNextVMAddr18 = 0x100588438ULL;
static const uintptr_t kPlayerServiceMetadataVMAddr18 = 0x1005d014cULL;
static const uintptr_t kPlayerShowNowPlayingVMAddr18 = 0x100579190ULL; // showNowPlaying getter, build 18 only (TRACE BUILD, read-only)

// Geometry, measured from Apple Music's collapsed bar (beta2, build 23).
static const CGFloat kBarHeight = 49.0;          // middle capsule height
static const CGFloat kSideButtonDiameter = 49.0; // round side buttons
static const CGFloat kSideButtonIconSize = 20.0;
static const CGFloat kBarElementGap = 13.0;      // gap between the 3 elements
static const CGFloat kBarHorizontalMargin = 27.0; // side margins
static const CGFloat kBarBottomGap = -6.0;       // vs safe-area bottom edge
static const CGFloat kBarBottomMin = 8.0;        // never closer to the physical bottom
static const CGFloat kCoverSize = 30.0;
static const CGFloat kSwipeCommitDistance = 28.0; // swipe-up / horizontal commit threshold
static const CGFloat kSwipePredictedDistance = 72.0;
static const CGFloat kDragLiftFactor = 0.35;     // pill follows the finger
static const CGFloat kDragLiftMax = 20.0;
static const CGFloat kMarqueeSpeed = 30.0;       // pt per second

#pragma mark - Liquid glass (iOS 26 UIGlassEffect, runtime lookup)

/// The glass effect for the three capsules. On iOS 26 this is the real
/// liquid-glass UIGlassEffect — the same as the fork's
/// .glassEffect(.regular) — looked up at runtime, because this dylib
/// is built against an older SDK (macos-15 / Xcode 16) that has no
/// UIGlassEffect symbol at all. On older iOS it falls back to the
/// system material blur. (v4: the v2/v3 capsules used SystemMaterial,
/// which renders as flat grey on iOS 26, not liquid glass.)
static UIVisualEffect *CodaGlassEffect(void) {
    static UIVisualEffect *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class glassClass = NSClassFromString(@"UIGlassEffect");
        if (glassClass) {
            UIVisualEffect *effect = nil;
            SEL glassEffectSel = NSSelectorFromString(@"glassEffect");
            if ([glassClass respondsToSelector:glassEffectSel]) {
                effect = ((id (*)(id, SEL))objc_msgSend)(glassClass, glassEffectSel);
            }
            if (!effect) {
                effect = [[glassClass alloc] init];
            }
            if ([effect isKindOfClass:[UIVisualEffect class]]) cached = effect;
        }
        if (!cached) {
            cached = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
        }
    });
    return cached;
}

#pragma mark - PlayerService bridge (runtime-resolved addresses)

/// Resolved runtime addresses (vmaddr + slide). 0 = not resolved.
static uintptr_t gPlayerStorageAddr = 0;
static uintptr_t gPlayerToggleAddr = 0;
static uintptr_t gPlayerPreviousAddr = 0;
static uintptr_t gPlayerAdvanceNextAddr = 0;
static BOOL gPlayerAddressesResolved = NO;
static BOOL gDirectPlaybackAvailable = NO;
// v1.27 fix #6: why the direct path is unavailable (nil = ok).
// Set by CodaResolvePlayerAddresses; reported in the PLAY log line
// so a "direct=0" on someone else's build can be told apart from a
// broken path. Only constant strings are assigned here.
static NSString *gPlayerResolveFailReason = nil;
static uintptr_t gPlayerMetadataAccessorAddr = 0;
/// v1.27 fix #4: refreshPlaybackPresentation, resolved INDEPENDENTLY
/// of the three playback addresses above — it must never gate the
/// direct playback path, and the playback path must never gate it:
/// if refresh cannot be resolved, the refresh step is skipped and
/// the reveal proceeds to the 0.15s retry as before.
static uintptr_t gPlayerRefreshAddr = 0;
static BOOL gPlayerRefreshResolved = NO;

/// TRACE BUILD: showNowPlaying getter, resolved independently like
/// refresh — a failure here never gates the direct playback path.
static uintptr_t gPlayerShowNowPlayingAddr = 0;
static BOOL gPlayerShowNowPlayingResolved = NO;

/// v19: stale-rate guard state for the capsule play/pause icon.
/// MPNowPlayingInfoCenter can hold the PREVIOUS session's info
/// (title + rate 1.0) even though nothing is playing in this
/// session — trusting rate > 0 alone makes the capsule show
/// "playing" on cold start. Rate > 0 is trusted only after this
/// process has seen REAL playback: the track changed, or the
/// elapsed time advanced between two refreshes. Until then the
/// capsule stays on "not playing" (play triangle, which is also
/// its creation default). Pure public info-center data — no Swift
/// address, no valueForKey:, nothing that can crash. Once real
/// playback is seen, the flag stays set for the session, so
/// pause/resume and track changes follow the rate normally.
static BOOL gCodaSeenRealPlayback = NO;
static NSString *gCodaLastRawTitle = nil;
static double gCodaLastElapsed = -1.0;

/// Convert a Mach-O file offset to a pointer into the mapped image:
/// find the segment whose file range contains the offset and translate
/// through its vmaddr (+ slide). The symbol/string tables live in
/// __LINKEDIT, which is mapped read-only when the image is loaded.
static const void *CodaMachOFileOffsetToPointer(const struct mach_header_64 *header,
                                                uint32_t fileoff,
                                                uintptr_t slide) {
    uintptr_t cursor = (uintptr_t)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (fileoff >= seg->fileoff && fileoff < seg->fileoff + seg->filesize) {
                return (const void *)(seg->vmaddr + (fileoff - seg->fileoff) + slide);
            }
        }
        cursor += lc->cmdsize;
    }
    return NULL;
}

/// v1.27 fix #7: WHICH dyld image is the Coda executable?
/// Everything that reads the Coda binary — LC_SYMTAB, segment
/// ranges, slide — used to assume image 0 (the main executable).
/// That is true on a normal install (CodaIOS is image 0), but
/// under LiveContainer image 0 is LiveContainer itself: Coda is
/// loaded as a guest image, so the old code read LiveContainer's
/// binary (no CodaCore symbols, wrong segment ranges) and the
/// direct path died with resolve=fb18-segment — while tap and
/// accessibility still worked, because they never touch the
/// binary. Scan the dyld image list for the image whose path ends
/// in "CodaIOS" (or lives inside a CodaIOS.app bundle); fall back
/// to image 0 when no such image is loaded. Cached — the image
/// list is fixed by the time the plugin runs. gCodaImageDesc
/// names the image in the PLAY log so a failure on someone else's
/// install shows which image was actually read.
static char gCodaImageDesc[96];
static uint32_t gCodaImageIndexCached = 0;
static BOOL gCodaImageIndexResolved = NO;

static uint32_t CodaCodaImageIndex(void) {
    if (gCodaImageIndexResolved) return gCodaImageIndexCached;
    gCodaImageIndexResolved = YES;
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *base = strrchr(name, '/');
        base = base ? base + 1 : name;
        if (strcmp(base, "CodaIOS") == 0 || strstr(name, "CodaIOS.app") != NULL) {
            gCodaImageIndexCached = i;
            snprintf(gCodaImageDesc, sizeof(gCodaImageDesc), "%s#%u", base, i);
            return i;
        }
    }
    gCodaImageIndexCached = 0;
    const char *name0 = _dyld_get_image_name(0);
    const char *base0 = "?";
    if (name0) {
        const char *slash = strrchr(name0, '/');
        base0 = slash ? slash + 1 : name0;
    }
    snprintf(gCodaImageDesc, sizeof(gCodaImageDesc), "%s#0(fb)", base0);
    return 0;
}

/// Fetch the Coda executable's symbol table. Returns NO if the binary
/// is stripped (no LC_SYMTAB) or the tables cannot be mapped.
static BOOL CodaMainBinarySymtab(const struct nlist_64 **outSymbols,
                                 const char **outStrings,
                                 uint32_t *outCount,
                                 uint32_t *outStrsize,
                                 uintptr_t *outSlide) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(CodaCodaImageIndex());
    if (!header || header->magic != MH_MAGIC_64) return NO;
    uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
    uintptr_t cursor = (uintptr_t)(header + 1);
    struct symtab_command *symtab = NULL;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SYMTAB) { symtab = (struct symtab_command *)lc; break; }
        cursor += lc->cmdsize;
    }
    if (!symtab || symtab->nsyms == 0) return NO;
    const struct nlist_64 *symbols = CodaMachOFileOffsetToPointer(header, symtab->symoff, slide);
    const char *strings = CodaMachOFileOffsetToPointer(header, symtab->stroff, slide);
    if (!symbols || !strings) return NO;
    *outSymbols = symbols;
    *outStrings = strings;
    *outCount = symtab->nsyms;
    *outStrsize = symtab->strsize;
    *outSlide = slide;
    return YES;
}

/// Range of a named segment in the Coda executable image, in runtime
/// addresses (vmaddr + slide .. vmaddr + vmsize + slide). v5.
static BOOL CodaMainImageSegmentRange(const char *segName,
                                      uintptr_t *outStart,
                                      uintptr_t *outEnd) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(CodaCodaImageIndex());
    if (!header || header->magic != MH_MAGIC_64) return NO;
    uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
    uintptr_t cursor = (uintptr_t)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (strncmp(seg->segname, segName, sizeof(seg->segname)) == 0) {
                *outStart = (uintptr_t)seg->vmaddr + slide;
                *outEnd = (uintptr_t)(seg->vmaddr + seg->vmsize) + slide;
                return YES;
            }
        }
        cursor += lc->cmdsize;
    }
    return NO;
}

/// Is this runtime address inside the main executable's __TEXT
/// segment (real machine code)? A resolved PlayerService method
/// address MUST be here. If a symbol lookup returns an address in
/// __DATA (or anywhere else), it matched the wrong symbol — calling
/// it as a function would jump into data and crash. v5: this is the
/// guard that makes the direct-address path safe.
static BOOL CodaAddressIsInTextSegment(uintptr_t addr) {
    uintptr_t start = 0, end = 0;
    if (!CodaMainImageSegmentRange("__TEXT", &start, &end)) return NO;
    return addr >= start && addr < end;
}

/// Is this runtime address inside a data segment (__DATA or
/// __DATA_CONST)? A global-variable address (PlayerService.shared
/// storage) must be here. If it is in __TEXT, it is not a variable.
static BOOL CodaAddressIsInDataSegment(uintptr_t addr) {
    uintptr_t start = 0, end = 0;
    if (CodaMainImageSegmentRange("__DATA", &start, &end) && addr >= start && addr < end) return YES;
    if (CodaMainImageSegmentRange("__DATA_CONST", &start, &end) && addr >= start && addr < end) return YES;
    return NO;
}

static BOOL CodaStringEndsWith(const char *str, const char *suffix) {
    size_t strLen = strlen(str);
    size_t suffixLen = strlen(suffix);
    if (suffixLen > strLen) return NO;
    return strcmp(str + (strLen - suffixLen), suffix) == 0;
}

/// Look up one symbol by exact name in the main executable's symbol
/// table (LC_SYMTAB). Returns the runtime address (vmaddr + slide),
/// or 0 if the binary is stripped or the symbol is absent. Each symbol
/// appears twice in the table (a plain N_SECT entry and an external
/// entry with the same address); the first defined match wins.
static uintptr_t CodaLookupSymbolInMainBinary(const char *name) {
    const struct nlist_64 *symbols = NULL;
    const char *strings = NULL;
    uint32_t count = 0, strsize = 0;
    uintptr_t slide = 0;
    if (!CodaMainBinarySymtab(&symbols, &strings, &count, &strsize, &slide)) return 0;
    size_t nameLen = strlen(name);
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &symbols[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue; // undefined / absolute
        const char *symName = strings + nl->n_un.n_strx;
        if (strncmp(symName, name, nameLen) == 0 && symName[nameLen] == '\0') {
            return (uintptr_t)nl->n_value + slide;
        }
    }
    return 0;
}

/// advanceToNext is file-private, so its mangled name carries a
/// per-file hash that may change between builds. Match it by shape
/// instead: a PlayerService symbol containing advanceToNext, ending
/// with the userInitiated: signature, and not a closure (no "acfU").
static uintptr_t CodaLookupAdvanceToNextInMainBinary(void) {
    const struct nlist_64 *symbols = NULL;
    const char *strings = NULL;
    uint32_t count = 0, strsize = 0;
    uintptr_t slide = 0;
    if (!CodaMainBinarySymtab(&symbols, &strings, &count, &strsize, &slide)) return 0;
    size_t prefixLen = strlen(kPlayerServiceNextPrefix);
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &symbols[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        const char *symName = strings + nl->n_un.n_strx;
        if (strncmp(symName, kPlayerServiceNextPrefix, prefixLen) != 0) continue;
        if (strstr(symName, kPlayerServiceNextContains) == NULL) continue;
        if (!CodaStringEndsWith(symName, kPlayerServiceNextSuffix)) continue;
        if (strstr(symName, "acfU") != NULL) continue; // closure, not the method
        // v5: only a match in __TEXT is real code. A matching symbol
        // in __DATA (descriptor, pointer table, ...) is not callable —
        // skip it and keep searching instead of returning a crash.
        uintptr_t addr = (uintptr_t)nl->n_value + slide;
        if (!CodaAddressIsInTextSegment(addr)) continue;
        return addr;
    }
    return 0;
}

/// Resolve the four PlayerService addresses, once, in this order:
///  1. Runtime symbol-table lookup (adapts to any build).
///  2. Build-15 hard-coded addresses — ONLY when the running build
///     really is build 15 (CFBundleVersion == "15"). This is a
///     condition on this address set, not a gate on the plugin.
///  3. Otherwise direct playback is unavailable and the caller must
///     use the accessibility fallback. The build-15 addresses are
///     NEVER used on any other build (calling a wrong address crashes).
/// Safe to call on any thread; the result is cached. All actual calls
/// happen on the main thread (PlayerService is @MainActor).
static BOOL CodaResolvePlayerAddresses(void) {
    if (gPlayerAddressesResolved) return gDirectPlaybackAvailable;
    gPlayerAddressesResolved = YES;
    uintptr_t storage = CodaLookupSymbolInMainBinary(kPlayerServiceSharedSymbol);
    uintptr_t toggle = CodaLookupSymbolInMainBinary(kPlayerServiceToggleSymbol);
    uintptr_t prev = CodaLookupSymbolInMainBinary(kPlayerServicePreviousSymbol);
    uintptr_t next = CodaLookupAdvanceToNextInMainBinary();
    // v1.27 crash fix #2: the type-metadata accessor, needed to
    // verify the singleton before any direct call (see
    // CodaIsValidPlayerService). Resolved the same way as the rest.
    uintptr_t metaAcc = CodaLookupSymbolInMainBinary(kPlayerServiceMetadataSymbol);
    // v5: validate before trusting. The method addresses must be real
    // code (__TEXT) and the storage address a real global (__DATA /
    // __DATA_CONST). A lookup that returns an address outside those
    // segments matched the wrong symbol — using it would crash, so the
    // whole direct path is disabled and playback uses accessibility.
    if (storage && toggle && prev && next && metaAcc &&
        CodaAddressIsInDataSegment(storage) &&
        CodaAddressIsInTextSegment(toggle) &&
        CodaAddressIsInTextSegment(prev) &&
        CodaAddressIsInTextSegment(next) &&
        CodaAddressIsInTextSegment(metaAcc)) {
        gPlayerStorageAddr = storage;
        gPlayerToggleAddr = toggle;
        gPlayerPreviousAddr = prev;
        gPlayerAdvanceNextAddr = next;
        gPlayerMetadataAccessorAddr = metaAcc;
        gDirectPlaybackAvailable = YES;
        gPlayerResolveFailReason = nil;
        return YES;
    }
    // v1.27 fix #6: record which lookup failed, for the PLAY log
    // line — a bare "direct=0" does not say whether the symbol
    // table is stripped, one symbol is missing, or a resolved
    // address failed the segment check.
    if (!storage) gPlayerResolveFailReason = @"no-storage";
    else if (!toggle) gPlayerResolveFailReason = @"no-toggle";
    else if (!prev) gPlayerResolveFailReason = @"no-prev";
    else if (!next) gPlayerResolveFailReason = @"no-next";
    else if (!metaAcc) gPlayerResolveFailReason = @"no-meta";
    else gPlayerResolveFailReason = @"segment";
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
    if ([version isEqualToString:kCodaBundleVersion] &&
        kPlayerServiceStorageVMAddr != 0 &&
        kPlayerTogglePlayPauseVMAddr != 0 &&
        kPlayerPreviousVMAddr != 0 &&
        kPlayerAdvanceNextVMAddr != 0 &&
        kPlayerServiceMetadataVMAddr != 0) {
        uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
        uintptr_t fbStorage = kPlayerServiceStorageVMAddr + slide;
        uintptr_t fbToggle = kPlayerTogglePlayPauseVMAddr + slide;
        uintptr_t fbPrev = kPlayerPreviousVMAddr + slide;
        uintptr_t fbNext = kPlayerAdvanceNextVMAddr + slide;
        uintptr_t fbMeta = kPlayerServiceMetadataVMAddr + slide;
        // Same validation for the hard-coded fallback (defense in depth).
        if (CodaAddressIsInDataSegment(fbStorage) &&
            CodaAddressIsInTextSegment(fbToggle) &&
            CodaAddressIsInTextSegment(fbPrev) &&
            CodaAddressIsInTextSegment(fbNext) &&
            CodaAddressIsInTextSegment(fbMeta)) {
            gPlayerStorageAddr = fbStorage;
            gPlayerToggleAddr = fbToggle;
            gPlayerPreviousAddr = fbPrev;
            gPlayerAdvanceNextAddr = fbNext;
            gPlayerMetadataAccessorAddr = fbMeta;
            gDirectPlaybackAvailable = YES;
            gPlayerResolveFailReason = nil;
            return YES;
        }
    }
    // v1.27 fix #6: build-18 fallback — same pattern as build 15,
    // gated on CFBundleVersion == "18". If this user's beta3 copy
    // has no usable symbol table, the runtime lookup above fails
    // every time and the direct path is dead; the hard-coded
    // addresses (verified against the official beta3 binary) restore
    // it. Same segment validation: if this copy has a different
    // layout, validation fails and the direct path stays off rather
    // than calling a wrong address.
    if ([version isEqualToString:@"18"] &&
        kPlayerServiceStorageVMAddr18 != 0 &&
        kPlayerTogglePlayPauseVMAddr18 != 0 &&
        kPlayerPreviousVMAddr18 != 0 &&
        kPlayerAdvanceNextVMAddr18 != 0 &&
        kPlayerServiceMetadataVMAddr18 != 0) {
        uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
        uintptr_t fbStorage = kPlayerServiceStorageVMAddr18 + slide;
        uintptr_t fbToggle = kPlayerTogglePlayPauseVMAddr18 + slide;
        uintptr_t fbPrev = kPlayerPreviousVMAddr18 + slide;
        uintptr_t fbNext = kPlayerAdvanceNextVMAddr18 + slide;
        uintptr_t fbMeta = kPlayerServiceMetadataVMAddr18 + slide;
        if (CodaAddressIsInDataSegment(fbStorage) &&
            CodaAddressIsInTextSegment(fbToggle) &&
            CodaAddressIsInTextSegment(fbPrev) &&
            CodaAddressIsInTextSegment(fbNext) &&
            CodaAddressIsInTextSegment(fbMeta)) {
            gPlayerStorageAddr = fbStorage;
            gPlayerToggleAddr = fbToggle;
            gPlayerPreviousAddr = fbPrev;
            gPlayerAdvanceNextAddr = fbNext;
            gPlayerMetadataAccessorAddr = fbMeta;
            gDirectPlaybackAvailable = YES;
            gPlayerResolveFailReason = nil;
            return YES;
        }
        gPlayerResolveFailReason = @"fb18-segment";
    }
    return NO;
}

/// Read the PlayerService.shared instance from its global storage.
/// Returns nil if the singleton has not been initialised yet, or if the
/// storage address is not known for this build.
static id CodaPlayerServiceInstance(void) {
    if (gPlayerStorageAddr == 0) return nil;
    // Read the stored pointer as a plain void* and bridge it to id:
    // casting an integer straight to `id *` is disallowed under ARC
    // (it would imply a __strong reference the compiler cannot manage).
    void *raw = *(void **)gPlayerStorageAddr;
    if (!raw) return nil;
    return (__bridge id)raw;
}

/// Swift method calling convention (v1.27 crash fix #2 — the real
/// cause of the 2026-12-11 12:41 crash, CodaIOS-2026-12-11-124128.ips):
/// these PlayerService methods do NOT take self in x0 like an ObjC
/// method or a C function. Swift passes self in x20 (callee-saved)
/// and the explicit arguments in x0, x1, ... — proven by the app's
/// own call sites in the beta3 binary: all six direct callers of
/// advanceToNext set x0 = userInitiated (0/1) and x20 = the
/// PlayerService instance just before the call, and the
/// togglePlayPause caller loads the shared instance from the
/// 0x1010295b0 storage straight into x20. All three methods save
/// incoming x20 as self on entry (mov x19/x21, x20) and pass it on
/// as x20 to every further method call.
/// The old code called them through a plain C function pointer,
/// fn(svc, YES): x0 = the instance pointer (read by the method as
/// the Bool userInitiated — nonzero, so "true"), x1 = YES, and x20
/// = whatever garbage the ObjC caller happened to hold. The method
/// then used that garbage as self; reading a @Published property
/// off it returned 0x2, and swift_unknownObjectRetain(0x2) faulted
/// (EXC_BAD_ACCESS at 0x2, x0 = 2 — exactly the .ips). The function
/// address (0x100588438) and the singleton storage (0x1010295b0)
/// were both correct; only the calling convention was wrong. So the
/// direct path can NEVER be called through a C function pointer.
/// These two tiny trampolines do the register shuffle: save the
/// caller's x20/lr, move self into x20 and the argument into x0,
/// branch to the method, restore x20/lr and return. Plain assembly
/// (no Swift in this dylib); x20 is preserved, so the ObjC caller
/// never notices.
__asm__(
    ".text\n"
    ".globl _CodaSwiftCallVoid\n"
    ".private_extern _CodaSwiftCallVoid\n"
    "_CodaSwiftCallVoid:\n"          // x0 = fn, x1 = self
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n"
    "  mov x20, x1\n"
    "  mov x0, #0\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n"
    "  ret\n"
    ".globl _CodaSwiftCallBool\n"
    ".private_extern _CodaSwiftCallBool\n"
    "_CodaSwiftCallBool:\n"          // x0 = fn, x1 = self, x2 = arg
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n"
    "  mov x20, x1\n"
    "  mov x0, x2\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n"
    "  ret\n"
    ".globl _CodaSwiftCallBoolRet\n"
    ".private_extern _CodaSwiftCallBoolRet\n"
    "_CodaSwiftCallBoolRet:\n"       // x0 = fn, x1 = self; returns Bool in x0
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n"
    "  mov x20, x1\n"
    "  mov x0, #0\n"
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n"
    "  ret\n"
);
extern void CodaSwiftCallVoid(uintptr_t fn, id self);
extern void CodaSwiftCallBool(uintptr_t fn, id self, BOOL arg);
/// TRACE BUILD: same shuffle, but returns the callee's Bool (x0 is
/// left untouched by the restore). Used ONLY to READ the
/// showNowPlaying getter — a Swift property getter takes self in
/// x20 and no explicit argument, and returns its Bool in x0.
extern BOOL CodaSwiftCallBoolRet(uintptr_t fn, id self);

/// Is this pointer really a PlayerService instance? (v1.27 crash
/// fix #2, second layer.) The pointer comes from the shared
/// storage, which is verified to be the right global — but a
/// wrong/uninitialised value there used to be passed straight into
/// the method as self. Check, in order: non-nil, 16-byte aligned,
/// a plausible heap address, and — decisively — that the object's
/// type metadata (read from the instance: offset +8 for a pure
/// Swift class, offset +0 isa for an ObjC-rooted one) is exactly
/// the PlayerService metadata returned by the type-metadata
/// accessor (_$s...CMa, resolved like the other addresses).
/// Anything else is refused and the caller falls back to
/// accessibility / does nothing. Never call on an unverified
/// pointer: a wrong self crashes inside the method just like the
/// wrong x20 did. (NSClassFromString(@"CodaCore.PlayerService")
/// cannot be used here: that dotted name string is not in the
/// binary, so it returns nil.)
static BOOL CodaIsValidPlayerService(id svc) {
    if (!svc) return NO;
    uintptr_t p = (uintptr_t)svc;
    if ((p & 0xF) != 0) return NO;
    if (p < 0x100000000ULL) return NO;
    if (gPlayerMetadataAccessorAddr == 0) return NO;
    typedef void *(*CodaMetadataAccessorFn)(long);
    CodaMetadataAccessorFn ma = (CodaMetadataAccessorFn)gPlayerMetadataAccessorAddr;
    void *expected = ma(0);
    if (!expected) return NO;
    void *at0 = *(void **)p;
    void *at8 = *(void **)(p + 8);
    return (at0 == expected || at8 == expected);
}

static void CodaPlayerCallVoid(uintptr_t runtimeAddr, id svc) {
    if (!svc || runtimeAddr == 0) return;
    if (!CodaIsValidPlayerService(svc)) return;
    CodaSwiftCallVoid(runtimeAddr, svc);
}

static void CodaPlayerCallBool(uintptr_t runtimeAddr, id svc, BOOL arg) {
    if (!svc || runtimeAddr == 0) return;
    if (!CodaIsValidPlayerService(svc)) return;
    CodaSwiftCallBool(runtimeAddr, svc, arg);
}

/// TRACE BUILD: read PlayerService.showNowPlaying through the
/// Bool-returning trampoline, after the same singleton validation
/// as the other direct calls. Returns NO when the singleton is
/// unavailable or unverified — the sampler treats that as "no
/// sample", never as a flip. Read-only; a @Published getter has
/// no side effect.
static BOOL CodaPlayerShowNowPlaying(uintptr_t runtimeAddr, id svc) {
    if (!svc || runtimeAddr == 0) return NO;
    if (!CodaIsValidPlayerService(svc)) return NO;
    return CodaSwiftCallBoolRet(runtimeAddr, svc);
}

/// Resolve refreshPlaybackPresentation's runtime address, once.
/// (v1.27 fix #4.) Runtime symbol lookup first — the mangled name
/// has no file hash, so it is identical on beta1 and beta3.
/// Build-15 hard-coded address only when the running build really
/// is build 15, and only inside the __TEXT segment. 0 = could not
/// resolve (the refresh step is then skipped; the reveal proceeds
/// to the 0.15s retry exactly as before). Deliberately separate
/// from CodaResolvePlayerAddresses so a failure here never gates
/// the three direct playback calls, and vice versa.
static uintptr_t CodaResolveRefreshAddress(void) {
    if (gPlayerRefreshResolved) return gPlayerRefreshAddr;
    gPlayerRefreshResolved = YES;
    uintptr_t addr = CodaLookupSymbolInMainBinary(kPlayerServiceRefreshSymbol);
    if (!addr) {
        NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
        if ([version isEqualToString:kCodaBundleVersion] && kPlayerRefreshVMAddr != 0) {
            uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
            addr = kPlayerRefreshVMAddr + slide;
        }
    }
    if (addr && CodaAddressIsInTextSegment(addr)) gPlayerRefreshAddr = addr;
    return gPlayerRefreshAddr;
}

/// TRACE BUILD: resolve the showNowPlaying getter's runtime address,
/// once. Same pattern as CodaResolveRefreshAddress — symbol lookup
/// first (the mangled name has no file hash), build-15 / build-18
/// hard-coded addresses only when the running build really is that
/// build, and only inside the __TEXT segment. 0 = could not resolve
/// (the sampler then stays silent). Deliberately separate from
/// CodaResolvePlayerAddresses so a failure here never gates the
/// three direct playback calls, and vice versa. READ-ONLY: the
/// getter is only ever called to sample the flag, never to change it.
static uintptr_t CodaResolveShowNowPlayingAddress(void) {
    if (gPlayerShowNowPlayingResolved) return gPlayerShowNowPlayingAddr;
    gPlayerShowNowPlayingResolved = YES;
    uintptr_t addr = CodaLookupSymbolInMainBinary(kPlayerServiceShowNowPlayingSymbol);
    if (!addr) {
        NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
        uintptr_t slide = (uintptr_t)_dyld_get_image_vmaddr_slide(CodaCodaImageIndex());
        if ([version isEqualToString:kCodaBundleVersion] && kPlayerShowNowPlayingVMAddr != 0) {
            addr = kPlayerShowNowPlayingVMAddr + slide;
        } else if ([version isEqualToString:@"18"] && kPlayerShowNowPlayingVMAddr18 != 0) {
            addr = kPlayerShowNowPlayingVMAddr18 + slide;
        }
    }
    if (addr && CodaAddressIsInTextSegment(addr)) gPlayerShowNowPlayingAddr = addr;
    return gPlayerShowNowPlayingAddr;
}

#pragma mark - iOS 26 tab-bar hiding (runtime, no compile-time reference)

typedef void (*SetTabBarHiddenFn)(id, SEL, BOOL, BOOL);
typedef BOOL (*IsTabBarHiddenFn)(id, SEL);
typedef void (*SetTabBarMinimizeBehaviorFn)(id, SEL, NSInteger);
typedef NSInteger (*GetTabBarMinimizeBehaviorFn)(id, SEL);

/// Hide or show the native tab bar via the iOS 26 API, if present.
/// No-op on iOS < 26 (selector absent).
static void CodaSetTabBarHidden(UITabBarController *tabs, BOOL hidden) {
    SEL sel = NSSelectorFromString(@"setTabBarHidden:animated:");
    if (sel && [tabs respondsToSelector:sel]) {
        ((SetTabBarHiddenFn)objc_msgSend)(tabs, sel, hidden, NO);
    }
}

/// iOS 26 native tab-bar minimize behaviour (v7 — the scrollCollapse
/// mechanism). UITabBarMinimizeBehavior (NS_ENUM, Apple's headers):
/// Automatic = 0, Never = 1, OnScrollDown = 2, OnScrollUp = 3.
/// Same mechanism as the fork's .tabBarMinimizeBehavior(.onScrollDown):
/// the SYSTEM hides the tab bar on scroll down and restores it on
/// scroll up / at the top, with the accessory animating inline —
/// identical to yinfu 0.1.5-beta2 by construction. Invoked at runtime
/// via objc_msgSend after a respondsToSelector: check (the dylib is
/// built against an older SDK with no symbol); on iOS < 26 the
/// selector does not exist and the call is skipped.
static void CodaSetTabBarMinimizeBehavior(UITabBarController *tabs, NSInteger behavior) {
    SEL sel = NSSelectorFromString(@"setTabBarMinimizeBehavior:");
    if (sel && [tabs respondsToSelector:sel]) {
        ((SetTabBarMinimizeBehaviorFn)objc_msgSend)(tabs, sel, behavior);
    }
}

/// Read the current minimize behaviour (v8 — the maintain step
/// reads first so an already-correct value is never re-set).
/// Returns -1 when the getter does not exist (iOS < 26).
static NSInteger CodaGetTabBarMinimizeBehavior(UITabBarController *tabs) {
    SEL sel = NSSelectorFromString(@"tabBarMinimizeBehavior");
    if (sel && [tabs respondsToSelector:sel]) {
        return ((GetTabBarMinimizeBehaviorFn)objc_msgSend)(tabs, sel);
    }
    return -1;
}

static BOOL CodaIsTabBarHidden(UITabBarController *tabs) {
    SEL sel = NSSelectorFromString(@"isTabBarHidden");
    if (sel && [tabs respondsToSelector:sel]) {
        return ((IsTabBarHiddenFn)objc_msgSend)(tabs, sel);
    }
    return NO;
}

/// v1.26 (eighth pass, diagnostic only): shorten a class name for
/// log lines — Swift class names can be 100+ chars, which would
/// eat the whole 40-line viewer.
static NSString *CodaShortClassName(Class cls) {
    if (!cls) return @"-";
    NSString *name = NSStringFromClass(cls);
    if (name.length > 22) return [[name substringToIndex:19] stringByAppendingString:@"..."];
    return name;
}

#pragma mark - Passthrough container

/// A container that only claims touches landing on one of its subviews;
/// touches in the gaps pass through to the app underneath. Used for the
/// full-screen host and for the bar row, so the glass elements do not
/// swallow taps on the content behind them.
@interface CodaPassthroughView : UIView
@end

@implementation CodaPassthroughView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self) return nil;
    return hit;
}

@end

#pragma mark - Marquee label

/// A single-line label that scrolls horizontally (marquee) when its text
/// is too long for the available width, and stays still when it fits.
/// Mirrors the fork's MarqueeText: ~30pt/s, 1s pause at each end, restart
/// on text/width change. Never scrolls with Reduce Motion on.
@interface CodaMarqueeLabel : UIView

@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, assign) CGFloat availableWidth;

- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)color;

@end

@implementation CodaMarqueeLabel {
    UILabel *_label;
    NSInteger _scrollGeneration;
    BOOL _scrolling;
}

- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)color {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.font = font;
    self.textColor = color;
    _label = [[UILabel alloc] init];
    _label.font = font;
    _label.textColor = color;
    _label.numberOfLines = 1;
    [self addSubview:_label];
    return self;
}

- (void)setText:(NSString *)text {
    if ([_text isEqualToString:text]) return;
    _text = [text copy];
    _label.text = _text;
    [self setNeedsLayout];
    [self restartScroll];
}

- (void)setFont:(UIFont *)font {
    _font = font;
    _label.font = font;
    [self setNeedsLayout];
    [self restartScroll];
}

- (void)setTextColor:(UIColor *)textColor {
    _textColor = textColor;
    _label.textColor = textColor;
}

- (void)setAvailableWidth:(CGFloat)availableWidth {
    if (fabs(_availableWidth - availableWidth) < 0.5) return;
    _availableWidth = availableWidth;
    [self setNeedsLayout];
    [self restartScroll];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w > 0 && fabs(w - _availableWidth) > 0.5) {
        _availableWidth = w;
        [self restartScroll];
    }
    // Keep the label vertically centred; its x is driven by the scroll.
    CGSize size = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, self.bounds.size.height)];
    CGRect f = _label.frame;
    f.origin.y = (self.bounds.size.height - size.height) / 2.0;
    f.size = size;
    if (!_scrolling) f.origin.x = 0;
    _label.frame = f;
}

- (CGFloat)textWidth {
    return [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, self.bounds.size.height)].width;
}

- (BOOL)needsScroll {
    if (UIAccessibilityIsReduceMotionEnabled()) return NO;
    return _availableWidth > 0 && [self textWidth] > _availableWidth + 1.0;
}

- (void)restartScroll {
    _scrollGeneration++;
    _scrolling = NO;
    _label.frame = CGRectMake(0, _label.frame.origin.y,
                              _label.frame.size.width, _label.frame.size.height);
    if (![self needsScroll]) return;
    _scrolling = YES;
    NSInteger generation = _scrollGeneration;
    [self scheduleScrollStep:generation];
}

/// Pause 1s, scroll to the end, pause 1s, scroll back, repeat.
- (void)scheduleScrollStep:(NSInteger)generation {
    if (generation != _scrollGeneration) return;
    CGFloat overflow = [self textWidth] - _availableWidth;
    if (overflow <= 0) { _scrolling = NO; return; }
    NSTimeInterval duration = MAX(2.0, overflow / kMarqueeSpeed);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf->_scrollGeneration) return;
        [UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionCurveLinear animations:^{
            CGRect f = strongSelf->_label.frame;
            f.origin.x = -overflow;
            strongSelf->_label.frame = f;
        } completion:^(BOOL finished) {
            __strong typeof(weakSelf) s2 = weakSelf;
            if (!s2 || !finished || generation != s2->_scrollGeneration) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s3 = weakSelf;
                if (!s3 || generation != s3->_scrollGeneration) return;
                [UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionCurveLinear animations:^{
                    CGRect f = s3->_label.frame;
                    f.origin.x = 0;
                    s3->_label.frame = f;
                } completion:^(BOOL finished2) {
                    __strong typeof(weakSelf) s4 = weakSelf;
                    if (!s4 || !finished2 || generation != s4->_scrollGeneration) return;
                    [s4 scheduleScrollStep:generation];
                }];
            });
        }];
    });
}

- (void)removeFromSuperview {
    _scrollGeneration++;
    _scrolling = NO;
    [super removeFromSuperview];
}

@end

#pragma mark - Bar host view

/// Full-screen host. Its layoutSubviews keeps the row's bottom offset in
/// sync with the window safe area (rotation, etc.): the row's bottom edge
/// sits max(safeArea.bottom − 6, 8)pt above the physical screen bottom,
/// i.e. 28pt above the bottom on Face ID iPhones, like Apple Music's
/// collapsed bar. Touches outside the row pass through to the app.
@interface CodaBarHostView : CodaPassthroughView
@property (nonatomic, weak) UIView *barRow;
@property (nonatomic, strong) NSLayoutConstraint *barRowBottomConstraint;
/// OVERLAP variant (v1.27): the Safari row is positioned over the
/// native accessory instead of at the screen bottom. The manager
/// sets this to the row's bottom gap (window bottom minus row
/// bottom) computed from the accessory's real frame; 0 = use the
/// default bottom gap (no accessory found yet).
@property (nonatomic, assign) CGFloat overlapBottomGap;
/// v1.27 fix #16 (passthrough): the manager installs this block
/// (in showBarRow) so the host's hitTest can ask where a capsule
/// touch should really go, without the host knowing the manager's
/// class at all. Nil = no forwarding.
@property (nonatomic, copy) UIView *(^passthroughHandler)(UIView *hit, CGPoint point);
@end

@implementation CodaBarHostView

/// v1.27 fix #16 (passthrough): a touch that lands on the middle
/// capsule is handed to the native mini player instead of the
/// capsule — a real finger on the real mini player is what opens
/// Now Playing. The manager decides (style/portrait/capsule/
/// play-pause exclusion + the graphics-view locate); nil means
/// no forwarding and the normal hit stands.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;
    if (self.passthroughHandler) {
        UIView *forwarded = self.passthroughHandler(hit, point);
        if (forwarded) return forwarded;
    }
    return hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIWindow *window = self.window;
    if (!window || !self.barRowBottomConstraint) return;
    CGFloat safeBottom = window.safeAreaInsets.bottom;
    CGFloat gap = MAX(safeBottom + kBarBottomGap, kBarBottomMin);
    // OVERLAP variant (v1.27): when the manager has positioned
    // the row over the accessory, use its gap instead of the
    // default bottom gap.
    if (self.overlapBottomGap > 0) gap = self.overlapBottomGap;
    self.barRowBottomConstraint.constant = -gap;
}

@end

#pragma mark - CodaTweakManager

@interface CodaTweakManager : NSObject <UIGestureRecognizerDelegate>

@property (nonatomic, assign) BOOL enabled; // bundle ID matches (UI gate)
@property (nonatomic, assign) BOOL directPlaybackAvailable; // runtime-resolved PlayerService addresses available
@property (nonatomic, weak) UITabBarController *tabBarController;
@property (nonatomic, strong) CodaPassthroughView *barHost; // full-screen host
@property (nonatomic, strong) UIView *barRow;               // the 3-element row
@property (nonatomic, strong) NSLayoutConstraint *barRowBottomConstraint;
@property (nonatomic, weak) UIView *accessoryView;          // located mini-player accessory
// v1.27 (third pass): a delayed reveal retry is in flight — the
// sync locate found nothing, the tab bar is still visible, and the
// retry (0.15s later) owns the restore. Guards double-scheduling
// and tells openNowPlayingAtPoint not to log FAILED yet.
@property (nonatomic, assign) BOOL revealRetryPending;
// v16: last time the overlap-triggered full Safari re-apply ran
// (3s cooldown so a persistent locate failure cannot re-apply
// every heartbeat tick).
@property (nonatomic, strong) NSDate *lastSafariOverlapReapplyTime;
// OVERLAP variant (v1.27): last bottom gap applied to the Safari
// row by updateSafariRowOverlap (0 = default bottom position).
// Used to apply/log only on change; reset in removePluginBar so
// a rebuilt host re-applies instead of seeing "no change".
@property (nonatomic, assign) CGFloat lastOverlapGap;
// v17: every bottom-chrome view the frame sweep hid (strong refs
// so a SwiftUI rebuild cannot drop a hidden view from the list
// before it is restored). Only views the sweep actually changed
// (alpha was != 0) are tracked, so restore never resurrects a
// view that was already invisible.
@property (nonatomic, strong) NSMutableArray<UIView *> *hiddenBottomViews;
// v1.26 (eighth pass, DIAGNOSTIC ONLY): ring log for the settings
// page viewer. diagLogLines caps at 120 lines; diagStartTime is
// the install time (timestamps are seconds since install).
// lastForegroundReturnTime is when the app last came to the
// foreground (CFAbsoluteTime); the heartbeat logs every tick for
// 10s after it, so one scroll test after a background return is
// fully visible in the log. lastDiag* are the last logged values
// (the heartbeat logs on change outside the FG window, so a
// healthy run stays quiet). lastScrollDump* bounds the scroll-time
// bottom dumps (ghosting evidence) to at most one per 3s and only
// when the offset moved >100pt since the last dump or the tab
// changed, so the ring is not flooded.
@property (nonatomic, strong) NSMutableArray<NSString *> *diagLogLines;
// v1.26 (thirteenth pass): diagnostic-log switch (settings page).
// NO by default (v1.26 release: default OFF). When NO, diagLog:
// records nothing new; the existing lines stay until the user
// clears them.
@property (nonatomic, assign) BOOL diagLogEnabled;
@property (nonatomic, assign) CFAbsoluteTime diagStartTime;
@property (nonatomic, assign) CFAbsoluteTime lastForegroundReturnTime;
@property (nonatomic, assign) BOOL foregroundObserverInstalled;
@property (nonatomic, assign) NSInteger lastDiagSelectedIndex;
@property (nonatomic, assign) NSInteger lastDiagGetter;
@property (nonatomic, assign) NSUInteger lastDiagTabsAddress;
@property (nonatomic, assign) NSUInteger lastDiagScrollAddress;
@property (nonatomic, assign) CGFloat lastDiagOffY;
@property (nonatomic, assign) CFAbsoluteTime lastScrollDumpTime;
@property (nonatomic, assign) CGFloat lastScrollDumpOffY;
@property (nonatomic, assign) BOOL scrollDumpOffYKnown;
@property (nonatomic, assign) NSInteger lastScrollDumpSel;
@property (nonatomic, copy) NSString *currentStyle;
@property (nonatomic, strong) NSTimer *nowPlayingTimer;
@property (nonatomic, strong) NSTimer *installRetryTimer;
@property (nonatomic, assign) NSInteger installRetryCount;
@property (nonatomic, strong) NSTimer *settingsEntryTimer; // polls for the Settings page
// TRACE BUILD (v1.27 trace): the showNowPlaying sampler. 0.25s
// timer, started only while the diagnostic log is ON (see
// setDiagLogEnabled:), stopped when it is turned off. The tick
// reads the flag and logs only flips (plus one baseline line),
// so a quiet run logs nothing.
@property (nonatomic, strong) NSTimer *traceShowNowPlayingTimer;
@property (nonatomic, assign) BOOL traceShowNowPlayingKnown;
@property (nonatomic, assign) BOOL traceLastShowNowPlaying;
// v23: TWO-finger long-press entry (a UILongPressGestureRecognizer
// with numberOfTouchesRequired = 2, ~0.6s). This is NOT the v9
// single-finger long-press (capsule / native tab bar) that the user
// asked to delete — that one stays deleted. Two fingers + hold opens
// the same "底栏样式" plugin settings page as the "x插件" entry.
// v24: one recogniser PER WINDOW (beta3 may show its UI in a
// non-key window — v7 already found beta3 presenting in its own
// window — so a key-window-only recogniser can miss every touch),
// all sharing one handler; pluginSettingsOpening guards against
// two of them firing for a single press.
@property (nonatomic, strong) NSMutableSet<UILongPressGestureRecognizer *> *twoFingerLongPresses;
// v1.27 fix #16 (passthrough): the capsule's pan + tap now live on
// the window (one pair per live window, like the two-finger entry),
// so a swipe still works after the capsule stops owning
// recognizers. passthroughTargetView caches the native mini-player
// graphics view the capsule's touches are forwarded to (weak —
// SwiftUI may rebuild it; re-validated on every use).
// passthroughFallbackPending guards the 0.4s verify/fallback
// against double-scheduling.
@property (nonatomic, strong) NSMutableSet<UIPanGestureRecognizer *> *capsuleWindowPans;
@property (nonatomic, strong) NSMutableSet<UITapGestureRecognizer *> *capsuleWindowTaps;
@property (nonatomic, weak) UIView *passthroughTargetView;
@property (nonatomic, assign) BOOL passthroughFallbackPending;
@property (nonatomic, assign) BOOL pluginSettingsOpening;
// v9: the long-press style switchers are DELETED (capsule + native
// tab bar) at the user's request — entry is the Settings page
// "x插件" button and system Settings only. (v23 adds a TWO-finger
// long press on the key window as an additional entry — a different
// gesture from the deleted single-finger ones, see below.)

@property (nonatomic, weak) UIButton *homeButton;
@property (nonatomic, weak) UIButton *libraryButton;
// custom fix: last tab-bar source images actually applied to the side
// buttons, so refreshTabButtons can skip re-applying (and re-checking)
// the same image on every 1s tick.
@property (nonatomic, strong) UIImage *appliedHomeSourceImage;
@property (nonatomic, strong) UIImage *appliedLibrarySourceImage;
@property (nonatomic, weak) UIVisualEffectView *middleCapsule;
@property (nonatomic, weak) UIView *miniContent;
@property (nonatomic, weak) UIImageView *coverView;
@property (nonatomic, weak) CodaMarqueeLabel *titleMarquee;
@property (nonatomic, weak) CodaMarqueeLabel *subtitleMarquee;
@property (nonatomic, weak) UIButton *playPauseButton;
@property (nonatomic, copy) NSString *lastTrackTitle;
// v10: last known interface orientation (portrait-only rule).
@property (nonatomic, assign) BOOL lastKnownPortrait;
@property (nonatomic, assign) BOOL orientationKnown;
// v11: the barHost's constraints against its window, stored so a
// window change can deactivate the old set before activating a new
// one (stale host<->window constraints are what broke the row's
// layout on cold start); and a flag so the Now Playing dismissal
// transition only runs once per dismissal.
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *barHostWindowConstraints;
@property (nonatomic, assign) BOOL dismissalTransitionInFlight;
@property (nonatomic, assign) BOOL swipeUpHapticFired;
@property (nonatomic, assign) BOOL slideNext; // pending slide direction: YES = next
@property (nonatomic, assign) BOOL slidePending;

+ (instancetype)sharedManager;
- (void)installIfNeeded;
- (void)applyCurrentStyle;
- (NSString *)readStyle;
- (void)setStyle:(NSString *)style;
// v1.26 (eighth pass, diagnostic only) forward declarations
// (defined below their callers).
- (void)diagLog:(NSString *)format, ...;
- (NSString *)diagLogText;
// v1.26 (thirteenth pass): full log for the clipboard copy, the
// persisted log switch, and the foreground auto-tap (plus its
// button collector and the portrait check it uses).
- (NSString *)diagLogFullText;
// v1.27 fix #4: direct window hit-test route + refresh trigger
// (defined below their caller openNowPlayingViaRevealAtPoint:).
- (BOOL)isTabBarChromeView:(UIView *)view;
- (BOOL)openNowPlayingViaDirectHitTestAtPoint:(CGPoint)pointInWindow inWindow:(UIWindow *)window;
- (BOOL)refreshPlaybackPresentationForReveal;
// v1.27 fix #5: frame-only accessory locate (the SwiftUI-drawn
// mini player has no UIKit content/controls, so every tier misses
// it) + accessibility activation of a located graphics accessory
// (defined below their callers).
- (UIView *)locateAccessoryByFrameInWindow:(UIWindow *)window;
- (BOOL)isNativeMiniPlayerGraphicsView:(UIView *)view inWindow:(UIWindow *)window;
- (BOOL)activateAccessoryViaAccessibility:(UIView *)accessory inWindow:(UIWindow *)window;
- (CGRect)accessibilityFrameOf:(id)element;
// v1.27 fix #16 (passthrough): hitTest forwarding + window
// recognizers + the 0.4s verify/fallback (defined below their
// callers).
- (UIView *)passthroughTargetForHit:(UIView *)hit point:(CGPoint)point;
- (UIView *)passthroughTargetViewInWindow:(UIWindow *)window;
- (UIView *)findGraphicsViewInView:(UIView *)view inWindow:(UIWindow *)window;
// v1.27 fix #17: move the accessory to the capsule + window-wide
// graphics-view search + the positioned-accessory test.
// OVERLAP variant (v1.27): the move is dead (SwiftUI ignores a
// touch on a transformed view), so the accessory is no longer
// moved — it is clipped to the capsule rect at its real position
// and the ROW moves up to overlap it (updateSafariRowOverlap).
- (UIView *)findGraphicsViewInWindow:(UIWindow *)window;
- (BOOL)clipAccessoryToCapsule;
- (void)updateSafariRowOverlap;
- (BOOL)isPositionedAccessoryView:(UIView *)view;
- (void)ensureCapsuleWindowRecognizers;
- (void)handleCapsuleWindowTap:(UITapGestureRecognizer *)tap;
- (BOOL)isNowPlayingOpen;
// custom fix: is the topmost presented VC the full-screen Now Playing
// cover (vs a sheet/alert, which must still cover the bar)?
- (BOOL)isNowPlayingCoverPresentedInWindow:(UIWindow *)window;
- (UIViewController *)topmostPresentedViewControllerInWindow:(UIWindow *)window;
// v1.27 crash fix #2: breadcrumbs — one ring-log line that bypasses
// the log switch (so a previous run's last action survives even
// when the switch was off), and the two NSUserDefaults writers.
- (void)diagLogBreadcrumb:(NSString *)format, ...;
- (void)writePlayerCallBreadcrumbWithAction:(NSInteger)action service:(id)svc;
- (void)writeAccessoryBreadcrumb:(UIView *)view;
- (void)setDiagLogEnabled:(BOOL)enabled;
// TRACE BUILD (v1.27 trace): start/stop the showNowPlaying sampler
// and run the report-only symbol scan once. Additive only.
- (void)traceStart;
- (void)traceStop;
- (void)traceShowNowPlayingTick;
- (void)traceRunSymbolScanOnce;
- (void)foregroundAutoTapCurrentTab;
- (void)collectTabButtonsInView:(UIView *)view into:(NSMutableArray<UIControl *> *)out remaining:(NSInteger *)remaining;
- (BOOL)isPortraitInterface;
- (void)diagLogBottomZoneDump;
- (void)diagLogBottomZoneDumpInView:(UIView *)view topContainer:(UIView *)topContainer
    containerHeight:(CGFloat)containerHeight remaining:(NSInteger *)remaining
    logged:(NSInteger *)logged walked:(NSInteger *)walked;
- (void)diagLogAccessorySearchAcrossWindows;
- (void)diagLogScrollHeartbeat;
- (void)installForegroundObserver;
- (UIScrollView *)mainScrollViewForSelectedTab;
- (UIScrollView *)mainScrollViewInView:(UIView *)view remaining:(NSInteger *)remaining;
- (BOOL)refreshTabBarController;
- (void)scheduleNowPlayingVerify;
- (UIView *)diagLocateAccessoryByRelaxedGeometryInView:(UIView *)container;
- (UIView *)diagLocateAccessoryByRelaxedGeometryFromView:(UIView *)view topContainer:(UIView *)topContainer includeHidden:(BOOL)includeHidden;
- (BOOL)diagViewLooksLikeAccessoryRelaxedGeometry:(UIView *)view inContainer:(UIView *)container;
- (BOOL)diagSubtreeContainsTabBar:(UIView *)view;
- (CGRect)untransformedFrameOfView:(UIView *)view inContainer:(UIView *)container;
- (BOOL)subtreeContainsControlOrTapGesture:(UIView *)view;

@end

#pragma mark - Plugin settings page ("x插件" second-level menu, v5)

/// The plugin's own settings page, opened from the "x插件" entry in
/// Coda's Settings page (pushed onto the Settings navigation stack).
/// It mirrors the fork's Settings > 杂项 > 底栏样式
/// section exactly: title "CodaTweak v1.27" (v1.27: this build
/// renames it from v1.26 so the installed version is visible), a segmented picker
/// 原始版本 / 滚动收缩 / Safari 风格, and the caption
/// "Safari 风格：竖屏底栏收成小胶囊，左推荐、右音乐库，中间上划进探索，左右滑动切歌".
/// The section header above the picker stays "底栏样式" — only the
/// page title was renamed.
/// Switching to Safari shows the same confirmation dialog as the
/// fork: title "Safari 风格底栏", message "向上滑动播放胶囊进入探索页",
/// buttons "确认开启" / "取消" (cancel keeps the previous style).
/// Switching between 原始版本 and 滚动收缩 applies immediately.
/// A dylib cannot insert a row into the app's SwiftUI settings list,
/// so this is a separate UIKit page — the closest "inside Coda's
/// Settings" entry point.
@interface CodaPluginSettingsViewController : UITableViewController
@property (nonatomic, strong) UISegmentedControl *styleSegmentedControl;
// v1.26 (thirteenth pass): while YES, the "复制到剪贴板" row shows
// "已复制" (restored to "复制到剪贴板" ~1.5s later).
@property (nonatomic, assign) BOOL copyFeedbackShown;
@end

@implementation CodaPluginSettingsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (!self) return nil;
    self.title = @"CodaTweak v1.27";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaStyleCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaDiagCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaDiagClearCell"];
    // v1.26 (thirteenth pass): the diagnostic-log on/off switch row.
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaDiagSwitchCell"];
    // v1.26 (repo link): the plugin-repo link row at the very bottom.
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaRepoLinkCell"];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSegmentedControl];
    // v1.26 (eighth pass): the log is current when the page opens.
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)refreshSegmentedControl {
    CodaTweakManager *manager = [CodaTweakManager sharedManager];
    NSString *current = [manager readStyle];
    NSInteger index = 2; // Safari default
    if ([current isEqualToString:kStyleOriginal]) index = 0;
    else if ([current isEqualToString:kStyleScrollCollapse]) index = 1;
    else index = 2;
    if (self.styleSegmentedControl) {
        self.styleSegmentedControl.selectedSegmentIndex = index;
    }
}

/// Dismiss the page when it was presented modally.
- (void)dismissSettingsPage {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    // v1.26 (thirteenth pass): section 1 is now 4 rows — log text,
    // log switch, clear, copy to clipboard.
    // v1.26 (repo link): section 2 is the repo link row, the very
    // bottom of the panel.
    if (section == 0) return 1;
    if (section == 1) return 4;
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"底栏样式";
    if (section == 1) return @"诊断日志";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"Safari 风格：竖屏底栏收成小胶囊，左推荐、右音乐库，中间上划进探索，左右滑动切歌";
    }
    if (section == 1) {
        // v1.26 (thirteenth pass): footer mentions the switch and the
        // copy button, so the section explains itself.
        return @"切后台回来、点胶囊后，打开这里截图发给开发者。关掉“诊断日志”就不再记新日志；“复制到剪贴板”把全部日志复制到剪贴板。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UILabel *label = (UILabel *)[cell.contentView viewWithTag:9001];
            if (!label) {
                label = [[UILabel alloc] init];
                label.tag = 9001;
                label.numberOfLines = 0;
                label.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
                label.textColor = [UIColor secondaryLabelColor];
                label.translatesAutoresizingMaskIntoConstraints = NO;
                [cell.contentView addSubview:label];
                [NSLayoutConstraint activateConstraints:@[
                    [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
                    [label.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
                    [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
                    [label.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
                ]];
            }
            label.text = [[CodaTweakManager sharedManager] diagLogText];
            return cell;
        }
        if (indexPath.row == 1) {
            // v1.26 (thirteenth pass): diagnostic-log on/off switch.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagSwitchCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"诊断日志";
            UISwitch *sw = (UISwitch *)cell.accessoryView;
            if (!sw || ![sw isKindOfClass:[UISwitch class]]) {
                sw = [[UISwitch alloc] init];
                [sw addTarget:self action:@selector(diagLogSwitchChanged:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = sw;
            }
            sw.on = [[CodaTweakManager sharedManager] diagLogEnabled];
            return cell;
        }
        if (indexPath.row == 3) {
            // v1.26 (thirteenth pass): copy the whole log to the
            // clipboard. Title is exactly "复制到剪贴板"; it flips
            // to "已复制" for ~1.5s after a tap (copyFeedbackShown).
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagClearCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = self.copyFeedbackShown ? @"已复制" : @"复制到剪贴板";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            return cell;
        }
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagClearCell" forIndexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = @"清空诊断日志";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [UIColor systemRedColor];
        return cell;
    }
    if (indexPath.section == 2) {
        // v1.26 (repo link): the plugin-repo link row, at the very
        // bottom of the panel, below the diagnostic-log section.
        // Same look as the copy/clear rows (centered, blue text);
        // tapping opens the repo in Safari (see didSelectRow).
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaRepoLinkCell" forIndexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = @"插件仓库：github.com/meizijiu-18/CodaTweak";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [UIColor systemBlueColor];
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaStyleCell" forIndexPath:indexPath];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!self.styleSegmentedControl) {
        UISegmentedControl *seg = [[UISegmentedControl alloc]
            initWithItems:@[@"原始版本", @"滚动收缩", @"Safari 风格"]];
        seg.translatesAutoresizingMaskIntoConstraints = NO;
        [seg addTarget:self action:@selector(segmentedControlChanged:) forControlEvents:UIControlEventValueChanged];
        self.styleSegmentedControl = seg;
    }
    UISegmentedControl *seg = self.styleSegmentedControl;
    if (seg.superview != cell.contentView) {
        [cell.contentView addSubview:seg];
        [NSLayoutConstraint activateConstraints:@[
            [seg.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [seg.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [seg.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [seg.heightAnchor constraintEqualToConstant:32],
        ]];
    }
    [self refreshSegmentedControl];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) return 56;
    if (indexPath.row == 0) return UITableViewAutomaticDimension;
    return 44;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1 && indexPath.row == 0) return 300;
    return 56;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2 && indexPath.row == 0) {
        // v1.26 (repo link): open the plugin repo in Safari. No
        // in-app webview, no confirmation dialog, no long press.
        NSURL *url = [NSURL URLWithString:@"https://github.com/meizijiu-18/CodaTweak"];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 2) {
        CodaTweakManager *manager = [CodaTweakManager sharedManager];
        [manager.diagLogLines removeAllObjects];
        [manager diagLog:@"LOG cleared by user"];
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
    }
    if (indexPath.section == 1 && indexPath.row == 3) {
        // v1.26 (thirteenth pass): copy the WHOLE log (all lines,
        // not just the last 40 shown) to the system clipboard.
        // No file, no share sheet, no mail. The row flips to
        // "已复制" for ~1.5s; a "LOG copied to clipboard" line is
        // also recorded (unless the log switch is off).
        CodaTweakManager *manager = [CodaTweakManager sharedManager];
        NSString *text = [manager diagLogFullText];
        [[UIPasteboard generalPasteboard] setString:text];
        [manager diagLog:@"LOG copied to clipboard (%lu lines)", (unsigned long)manager.diagLogLines.count];
        self.copyFeedbackShown = YES;
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.copyFeedbackShown = NO;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
        });
    }
}

/// v1.26 (thirteenth pass): the diagnostic-log switch. Off stops
/// new lines (existing lines stay); on resumes recording.
- (void)diagLogSwitchChanged:(UISwitch *)sender {
    [[CodaTweakManager sharedManager] setDiagLogEnabled:sender.isOn];
}

#pragma mark - Style change

- (void)segmentedControlChanged:(UISegmentedControl *)sender {
    NSArray<NSString *> *styles = @[kStyleOriginal, kStyleScrollCollapse, kStyleSafari];
    NSInteger index = sender.selectedSegmentIndex;
    if (index < 0 || index >= (NSInteger)styles.count) return;
    NSString *selected = styles[(NSUInteger)index];
    CodaTweakManager *manager = [CodaTweakManager sharedManager];
    NSString *current = [manager readStyle];
    if ([selected isEqualToString:kStyleSafari] && ![current isEqualToString:kStyleSafari]) {
        // Same confirmation as the fork: title "Safari 风格底栏",
        // message "向上滑动播放胶囊进入探索页", 确认开启 / 取消.
        // Cancel keeps the previous style (the segment reverts).
        __weak typeof(self) weakSelf = self;
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"Safari 风格底栏"
                                                message:@"向上滑动播放胶囊进入探索页"
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确认开启"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [[CodaTweakManager sharedManager] setStyle:kStyleSafari];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                                  style:UIAlertActionStyleCancel
                                                handler:^(UIAlertAction *action) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [strongSelf refreshSegmentedControl];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        [manager setStyle:selected];
    }
}

@end

@implementation CodaTweakManager

+ (instancetype)sharedManager {
    static CodaTweakManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[CodaTweakManager alloc] init];
        manager.currentStyle = kStyleSafari;
        manager.diagLogLines = [NSMutableArray array];
        // v1.26 (release): log switch, OFF unless the user turned
        // it on (persisted separately from the style). A stored
        // preference is respected; only the fresh-install default
        // is OFF.
        id diagEnabled = [[NSUserDefaults standardUserDefaults] objectForKey:kDiagLogEnabledDefaultsKey];
        manager.diagLogEnabled = diagEnabled ? [diagEnabled boolValue] : NO;
        manager.diagStartTime = CFAbsoluteTimeGetCurrent();
        manager.lastDiagSelectedIndex = -1;
        manager.lastDiagGetter = -99;
        manager.lastScrollDumpSel = -1;
        [manager installForegroundObserver];
    });
    return manager;
}

#pragma mark - Gates

/// UI gate: only the main executable name (v25). The UI uses public
/// APIs only, so it is safe in any Coda build — this is the v1 fix:
/// v1 also required the build version here, which made it completely
/// inert in 0.1.5. v25 changed the gate itself: v2–v24 gated on the
/// bundle ID, which broke when the user re-signed beta3 with a
/// different bundle ID (app.jasper5922.grapefruit6605). CFBundleExecutable
/// is read from Info.plist (fallback: the executable path's last
/// component) and is untouched by re-signing.
- (BOOL)checkTargetApp {
    NSBundle *main = [NSBundle mainBundle];
    NSString *execName = [main objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if (!execName) execName = [[main executablePath] lastPathComponent];
    return [execName isEqualToString:kCodaExecutableName];
}

/// Direct-address playback: resolved at runtime from the running
/// binary's own symbol table, with the build-15 hard-coded addresses
/// as a fallback that is only usable when the build really is build 15.
/// There is no version gate here — if resolution fails, this is NO
/// and playback uses the accessibility fallback (the UI still works).
- (BOOL)checkDirectPlayback {
    return CodaResolvePlayerAddresses();
}

#pragma mark - Finding the tab bar controller

/// Recursive traversal copied from the fork's
/// NativeTabBarVisibility.tabBarController(in:).
+ (UITabBarController *)tabBarControllerIn:(UIViewController *)controller {
    if (!controller) return nil;
    if ([controller isKindOfClass:[UITabBarController class]]) {
        return (UITabBarController *)controller;
    }
    for (UIViewController *child in controller.childViewControllers) {
        UITabBarController *tabs = [self tabBarControllerIn:child];
        if (tabs) return tabs;
    }
    return nil;
}

- (UIWindow *)keyWindow {
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (window.isKeyWindow) return window;
    }
    return [UIApplication sharedApplication].windows.firstObject;
}

- (UIWindow *)hostWindow {
    UIWindow *w = self.tabBarController.view.window;
    if (w) return w;
    return [self keyWindow];
}

#pragma mark - Install

/// Retries until the tab bar controller shows up. v1 only tried on
/// notifications plus one delayed call; if the app set up its root view
/// controller late, v1 could miss it entirely and never install.
- (void)startInstallRetryTimer {
    if (self.installRetryTimer) return;
    self.installRetryCount = 0;
    __weak typeof(self) weakSelf = self;
    self.installRetryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                              repeats:YES
                                                                block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) { [timer invalidate]; return; }
        strongSelf.installRetryCount++;
        [strongSelf installIfNeeded];
        if (strongSelf.tabBarController || strongSelf.installRetryCount >= 15) {
            [timer invalidate];
            strongSelf.installRetryTimer = nil;
        }
    }];
}

- (void)installIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self installIfNeeded]; });
        return;
    }
    if (!self.enabled) return;

    // (Re-)find the tab bar controller; it may appear after launch.
    UITabBarController *tabs = nil;
    UIWindow *key = [self keyWindow];
    if (key.rootViewController) {
        tabs = [[self class] tabBarControllerIn:key.rootViewController];
    }
    if (!tabs) return; // not ready yet; the retry timer / next activation retries
    self.tabBarController = tabs;

    // v23/v24: attach the two-finger long-press entry (one
    // recogniser per window, re-attached by the 1s timer too, so a
    // window change is recovered).
    [self ensureTwoFingerLongPress];
    // v1.27 fix #16 (passthrough): the capsule's window pan/tap
    // (same one-per-window pattern; the delegate gates them to
    // touches beginning inside the capsule).
    [self ensureCapsuleWindowRecognizers];
    [self applyCurrentStyle];
}

- (NSString *)readStyle {
    NSString *style = [[NSUserDefaults standardUserDefaults] stringForKey:kStyleDefaultsKey];
    if ([style isEqualToString:kStyleOriginal] ||
        [style isEqualToString:kStyleScrollCollapse] ||
        [style isEqualToString:kStyleSafari]) {
        return style;
    }
    return kStyleSafari; // default
}

/// Write a new bar style and apply it immediately. Ignores unknown
/// values so a corrupt default can never break the bar.
- (void)setStyle:(NSString *)style {
    if (![style isEqualToString:kStyleOriginal] &&
        ![style isEqualToString:kStyleScrollCollapse] &&
        ![style isEqualToString:kStyleSafari]) return;
    [[NSUserDefaults standardUserDefaults] setObject:style forKey:kStyleDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self applyCurrentStyle];
}

- (void)applyCurrentStyle {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyCurrentStyle]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;

    NSString *style = [self readStyle];
    self.currentStyle = style;

    // v10: PORTRAIT ONLY (the fork's "竖屏时这样改，横屏不变").
    // In landscape the plugin must not touch anything: no capsules,
    // no hidden tab bar, no minimize behaviour, no overlays — the
    // native tab bar and accessory are restored completely, exactly
    // as if the plugin were not installed. Minimize is set to Never
    // here (the original style's value) so a portrait scrollCollapse
    // .onScrollDown cannot leak into landscape; rotating back to
    // portrait re-applies the current style.
    BOOL portrait = [self isPortraitInterface];
    self.lastKnownPortrait = portrait;
    self.orientationKnown = YES;
    if (!portrait) {
        [self restoreStockBar];
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1); // Never
        return;
    }

    if ([style isEqualToString:kStyleSafari]) {
        // Safari: the fork sets .never for every non-scrollCollapse
        // style; the tab bar is hidden here anyway, so minimizing
        // must be off.
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1); // Never
        [self applySafariStyle];
    } else if ([style isEqualToString:kStyleScrollCollapse]) {
        // Stock bar (tab bar + accessory visible), then the SYSTEM
        // minimizes the tab bar on scroll down — the same mechanism
        // as the fork's .tabBarMinimizeBehavior(.onScrollDown).
        // No polling, no manual hiding: the plugin's own overlays
        // are gone, so what the user sees is 100% the native app,
        // with the system's own minimize animation.
        // v10: the v8 "歌手 · 专辑" subtitle overlay is DELETED at
        // the user's request — nothing is overlaid on the accessory
        // any more in this style.
        [self restoreStockBar];
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 2); // OnScrollDown
    } else {
        // original: stock bar, tab bar always visible.
        [self restoreStockBar];
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1); // Never
    }
}

#pragma mark - Diagnostic log (v1.26, eighth pass — LOG ONLY, no behaviour change)

/// v1.26 (eighth pass): this whole section only RECORDS state, it
/// never changes it. The user asked for v1.25 + one diagnostic log
/// and nothing else, so there is no rewire, no appearance cycle, no
/// value-toggle ladder, no method enumeration, no tab replay, no
/// layout pass, no pending tap, no async retry and no Safari change
/// anywhere in this build. The log exists so the NEXT round can see,
/// after a background return, what the bottom of the screen actually
/// looks like while scrolling (the ghosting) and what the tab bar
/// controller / scroll view / getter are doing at the same moment.

/// Foreground-return timestamp for the heartbeat log. Only
/// WillEnterForeground is observed (one fire per return;
/// DidBecomeActive would double it). The handler records the
/// time, logs one line, and — v1.26 (thirteenth pass) — schedules
/// foregroundAutoTapCurrentTab 0.4s later, so the UI is back
/// before the tap. The timestamp also exists so the heartbeat can
/// log every tick for 10s after a return, making one scroll test
/// fully visible in the log.
- (void)installForegroundObserver {
    if (self.foregroundObserverInstalled) return;
    self.foregroundObserverInstalled = YES;
    __weak typeof(self) weakSelf = self;
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.enabled) return;
        // Dedupe: the foreground notification can fire twice
        // within ~0.3s per return. Ignore a repeat within 1s so
        // the 10s heartbeat window is not restarted and the log
        // is not filled with duplicate windows.
        if (CFAbsoluteTimeGetCurrent() - strongSelf.lastForegroundReturnTime < 1.0) return;
        strongSelf.lastForegroundReturnTime = CFAbsoluteTimeGetCurrent();
        [strongSelf diagLog:@"FG notification received"];
        // v1.26 (thirteenth pass): tap the currently selected tab
        // button once, 0.4s after the return, so the UI is back
        // before the tap. The 1s dedupe above guarantees one
        // schedule per return. The tap itself is guarded inside
        // foregroundAutoTapCurrentTab (scroll-collapse + portrait
        // only; other styles never fire).
        __weak typeof(strongSelf) weakTap = strongSelf;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakTap) strongTap = weakTap;
            if (strongTap) [strongTap foregroundAutoTapCurrentTab];
        });
    }];
}

/// v1.26 (thirteenth pass): after a background return, tap the
/// currently selected tab button ONCE — the SAME tab, never
/// another one. (The seventh pass switched to another tab and
/// back and made things worse; this is a different mechanism.)
/// The user found that tapping any bottom button by hand restores
/// scroll-collapse after a return; this replays exactly that tap
/// so she does not have to. Only in scroll-collapse style and
/// portrait; other styles are untouched, and nothing is tapped
/// while a sheet (Now Playing, Settings…) is presented.
/// Side effect, by design: it IS a manual tap, so if Coda scrolls
/// the current tab to the top / refreshes on re-tap, this does
/// the same — that "tap the bottom to refresh" effect is what
/// the user asked for.
- (void)foregroundAutoTapCurrentTab {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self foregroundAutoTapCurrentTab]; });
        return;
    }
    if (!self.enabled) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;
    if (![self isPortraitInterface]) {
        [self diagLog:@"FG auto-tap skipped landscape"];
        return;
    }
    if (![self refreshTabBarController]) {
        [self diagLog:@"FG auto-tap no live tabs"];
        return;
    }
    UITabBarController *tabs = self.tabBarController;
    if (!tabs || !tabs.tabBar) {
        [self diagLog:@"FG auto-tap no tab bar"];
        return;
    }
    // Do not tap under a presented sheet (Now Playing, Settings…).
    if (tabs.presentedViewController) {
        [self diagLog:@"FG auto-tap skipped sheet=%@", CodaShortClassName([tabs.presentedViewController class])];
        return;
    }
    NSInteger sel = tabs.selectedIndex;
    // Collect the full-size tab buttons left→right. _UITabButton
    // is a private class, matched by name string like the rest of
    // this file. The minimized capsule also holds a 48x48
    // _UITabButton, so only buttons wider than 100pt count — the
    // three real tab buttons are ~130pt wide. Order by x, so
    // index == tab index (0 推荐 / 1 探索 / 2 音乐库).
    NSMutableArray<UIControl *> *buttons = [NSMutableArray array];
    NSInteger remaining = 500;
    [self collectTabButtonsInView:tabs.tabBar into:buttons remaining:&remaining];
    [buttons sortUsingComparator:^NSComparisonResult(UIControl *a, UIControl *b) {
        CGFloat xa = a.frame.origin.x, xb = b.frame.origin.x;
        if (xa < xb) return NSOrderedAscending;
        if (xa > xb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    if (sel < 0 || sel >= (NSInteger)buttons.count) {
        [self diagLog:@"FG auto-tap no button sel=%ld found=%lu", (long)sel, (unsigned long)buttons.count];
        return;
    }
    UIControl *button = buttons[(NSUInteger)sel];
    NSArray<NSString *> *names = @[@"推荐", @"探索", @"音乐库"];
    NSString *name = (sel >= 0 && sel < (NSInteger)names.count) ? names[(NSUInteger)sel] : [NSString stringWithFormat:@"tab%ld", (long)sel];
    @try {
        if (button.allTargets.count > 0) {
            [button sendActionsForControlEvents:UIControlEventTouchUpInside];
            [self diagLog:@"FG auto-tap tab sel=%ld %@ targets=%lu", (long)sel, name, (unsigned long)button.allTargets.count];
        } else {
            // The button has no targets (SwiftUI-driven tab bar):
            // fall back to the tab bar delegate's selection
            // callback for the same item — still the same tab,
            // still one selection event, no tab switch.
            id<UITabBarDelegate> delegate = tabs.tabBar.delegate;
            NSArray<UITabBarItem *> *items = tabs.tabBar.items;
            if (delegate && [delegate respondsToSelector:@selector(tabBar:didSelectItem:)] &&
                items && sel < (NSInteger)items.count) {
                [delegate tabBar:tabs.tabBar didSelectItem:items[(NSUInteger)sel]];
                [self diagLog:@"FG auto-tap via delegate sel=%ld %@", (long)sel, name];
            } else {
                [self diagLog:@"FG auto-tap no targets sel=%ld %@", (long)sel, name];
            }
        }
    } @catch (NSException *e) {
        [self diagLog:@"FG auto-tap failed sel=%ld %@", (long)sel, e.reason ?: @"?"];
    }
}

/// Recursive _UITabButton collector for foregroundAutoTapCurrentTab.
/// Only UIControl instances wider than 100pt are kept (the
/// minimized capsule's 48x48 button is skipped); bounded to 500
/// nodes so a weird hierarchy cannot spin.
- (void)collectTabButtonsInView:(UIView *)view into:(NSMutableArray<UIControl *> *)out remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0) return;
        (*remaining)--;
        if ([CodaShortClassName([sub class]) isEqualToString:@"_UITabButton"] &&
            [sub isKindOfClass:[UIControl class]] &&
            sub.bounds.size.width > 100.0) {
            [out addObject:(UIControl *)sub];
            continue;
        }
        [self collectTabButtonsInView:sub into:out remaining:remaining];
    }
}

/// Ring log: one line per event, timestamped in seconds since
/// install, capped at 120 lines (the settings viewer shows the
/// last 40). Main thread only; off-thread calls are dropped, never
/// dispatched, so logging can never change scheduling.
- (void)diagLog:(NSString *)format, ... {
    if (![NSThread isMainThread]) return;
    // v1.26 (thirteenth pass): the settings-page switch. Off means
    // no new lines; existing lines stay until the user clears them.
    if (!self.diagLogEnabled) return;
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!self.diagLogLines) self.diagLogLines = [NSMutableArray array];
    if (self.diagStartTime == 0) self.diagStartTime = CFAbsoluteTimeGetCurrent();
    NSTimeInterval t = CFAbsoluteTimeGetCurrent() - self.diagStartTime;
    [self.diagLogLines addObject:[NSString stringWithFormat:@"[+%05.1fs] %@", t, msg]];
    while (self.diagLogLines.count > 120) [self.diagLogLines removeObjectAtIndex:0];
}

/// Last 40 log lines for the settings-page viewer.
- (NSString *)diagLogText {
    NSArray<NSString *> *lines = self.diagLogLines ?: @[];
    if (lines.count == 0) return @"（暂无日志）";
    NSUInteger from = lines.count > 40 ? lines.count - 40 : 0;
    return [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)] componentsJoinedByString:@"\n"];
}

/// v1.26 (thirteenth pass): ALL log lines for the clipboard copy
/// ("复制到剪贴板"), not just the last 40 the viewer shows.
- (NSString *)diagLogFullText {
    NSArray<NSString *> *lines = self.diagLogLines ?: @[];
    if (lines.count == 0) return @"（暂无日志）";
    return [lines componentsJoinedByString:@"\n"];
}

/// Ring-log line that bypasses the diagnostic-log switch (v1.27
/// crash fix #2): crash breadcrumbs are written here on launch so
/// the previous run's last direct call / last accessory survives
/// even when the switch was off — that is the whole point of the
/// breadcrumb. One line per launch, at most.
- (void)diagLogBreadcrumb:(NSString *)format, ... {
    if (![NSThread isMainThread]) return;
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!self.diagLogLines) self.diagLogLines = [NSMutableArray array];
    if (self.diagStartTime == 0) self.diagStartTime = CFAbsoluteTimeGetCurrent();
    NSTimeInterval t = CFAbsoluteTimeGetCurrent() - self.diagStartTime;
    [self.diagLogLines addObject:[NSString stringWithFormat:@"[+%05.1fs] %@", t, msg]];
    while (self.diagLogLines.count > 120) [self.diagLogLines removeObjectAtIndex:0];
}

/// Persist what the next direct PlayerService call is about to act
/// on (v1.27 crash fix #2). Called in performPlayerAction before
/// the call, and in refreshPlaybackPresentationForReveal (v1.27
/// fix #4, action 3) before the refresh call; CodaTweakInit logs
/// it on the next launch. Deliberately does NOT message the
/// service object — only its pointer — because this runs before
/// validation, so the pointer may be anything.
- (void)writePlayerCallBreadcrumbWithAction:(NSInteger)action service:(id)svc {
    uintptr_t fn = (action == 0) ? gPlayerToggleAddr : (action == 1) ? gPlayerPreviousAddr : (action == 3) ? gPlayerRefreshAddr : gPlayerAdvanceNextAddr;
    [[NSUserDefaults standardUserDefaults] setObject:@{
        @"act": @(action),
        @"fn": [NSString stringWithFormat:@"0x%llx", (unsigned long long)fn],
        @"svc": [NSString stringWithFormat:@"%p", svc],
        @"t": @([[NSDate date] timeIntervalSince1970]),
    } forKey:kLastPlayerCallDefaultsKey];
}

/// Persist what was just accepted as the accessory (v1.27 crash
/// fix #2). Called in ensureAccessoryView whenever a new accessory
/// is found and cached; CodaTweakInit logs it on the next launch.
- (void)writeAccessoryBreadcrumb:(UIView *)view {
    if (!view) return;
    [[NSUserDefaults standardUserDefaults] setObject:@{
        @"class": NSStringFromClass([view class]),
        @"frame": NSStringFromCGRect(view.frame),
        @"t": @([[NSDate date] timeIntervalSince1970]),
    } forKey:kLastAccessoryDefaultsKey];
}

/// v1.26 (thirteenth pass): persist the diagnostic-log switch
/// (settings page). Manual setter so the value survives restarts.
/// Assigns the ivar directly — self.diagLogEnabled here would
/// recurse into this very setter.
/// TRACE BUILD: the diagnostic switch also starts/stops the trace
/// (showNowPlaying sampler + one-time symbol scan) — the trace
/// only ever runs while the log is ON.
- (void)setDiagLogEnabled:(BOOL)enabled {
    _diagLogEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kDiagLogEnabledDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (enabled) [self traceStart];
    else [self traceStop];
}

/// The main VERTICAL scroll view of the currently selected tab —
/// the one UIKit's tabBarMinimizeBehavior tracks. Walks the
/// selected view controller's view subtree (bounded, 2000 nodes)
/// and returns the first UIScrollView that is actually scrollable
/// vertically (content taller than bounds by > 20pt), in a window,
/// with non-zero bounds. Horizontal shelves are excluded by the
/// same test. Returns nil when the tab has no vertical scroller
/// (or the hierarchy is not ready). Used ONLY to read the scroll
/// offset and track identity for the log — never to hide anything.
- (UIScrollView *)mainScrollViewForSelectedTab {
    UITabBarController *tabs = self.tabBarController;
    UIViewController *selected = tabs.selectedViewController;
    if (!selected || !selected.view) return nil;
    NSInteger remaining = 2000;
    return [self mainScrollViewInView:selected.view remaining:&remaining];
}

- (UIScrollView *)mainScrollViewInView:(UIView *)view remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return nil;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0) return nil;
        (*remaining)--;
        if ([sub isKindOfClass:[UIScrollView class]]) {
            UIScrollView *sv = (UIScrollView *)sub;
            if (sv.window && sv.bounds.size.width > 0 && sv.bounds.size.height > 0 &&
                sv.contentSize.height > sv.bounds.size.height + 20.0) {
                return sv;
            }
            // A horizontal shelf is still a scroll view, but it is
            // not the tracked one — do not descend into it either
            // (its cells are not the page's main scroller).
            continue;
        }
        UIScrollView *found = [self mainScrollViewInView:sub remaining:remaining];
        if (found) return found;
    }
    return nil;
}

/// Re-find the tab bar controller from the key window and accept
/// it ONLY when its view is actually in a window. After a
/// background return SwiftUI can re-host the TabView, so the cached
/// reference may point at a detached instance. When no live
/// controller is found the old cache is kept; returns YES only
/// when self.tabBarController is a live, windowed controller.
/// Called ONLY from the diagnostic heartbeat below — never from
/// the style/maintenance paths, so it cannot change behaviour.
- (BOOL)refreshTabBarController {
    UIWindow *key = [self keyWindow];
    UITabBarController *tabs = nil;
    if (key.rootViewController) {
        tabs = [[self class] tabBarControllerIn:key.rootViewController];
    }
    if (tabs && tabs.view.window) {
        self.tabBarController = tabs;
        return YES;
    }
    return self.tabBarController && self.tabBarController.view.window;
}

/// Bottom-zone hierarchy dump, for a failed capsule tap AND for
/// the scroll-collapse ghosting. Walks tabs.view (bounded, 3000
/// nodes) and logs up to 30 views whose frame sits in the bottom
/// 130pt (the tab bar + accessory zone): class, size, y, hidden,
/// alpha, and whether the subtree holds something tappable. This
/// is the ground truth for the ghosting: it shows whether two
/// bottom bars are stacked (a minimised capsule AND the full tab
/// bar, or two tab bars), and where the three tab buttons actually
/// are while scrolling. Only called from the log paths (tap
/// failure, scroll dump), so a healthy run stays quiet.
- (void)diagLogBottomZoneDump {
    UITabBarController *tabs = self.tabBarController;
    UIView *container = tabs ? tabs.view : nil;
    if (!container || container.bounds.size.height <= 0) {
        [self diagLog:@"DUMP no container"];
        return;
    }
    CGFloat containerHeight = container.bounds.size.height;
    NSInteger remaining = 3000;
    NSInteger logged = 0;
    NSInteger walked = 0;
    [self diagLogBottomZoneDumpInView:container topContainer:container
        containerHeight:containerHeight remaining:&remaining
        logged:&logged walked:&walked];
    [self diagLog:@"DUMP done walked=%ld shown=%ld tabBarHidden=%d",
        (long)walked, (long)logged, (int)CodaIsTabBarHidden(tabs)];
    // The bottom-zone walk only covers tabs.view and caps at 30
    // shown — run the three locator tiers against every window so
    // the next log proves whether the accessory is truly absent
    // or just outside tabs.view.
    [self diagLogAccessorySearchAcrossWindows];
}

- (void)diagLogBottomZoneDumpInView:(UIView *)view topContainer:(UIView *)topContainer
    containerHeight:(CGFloat)containerHeight remaining:(NSInteger *)remaining
    logged:(NSInteger *)logged walked:(NSInteger *)walked {
    if (!view || *remaining <= 0 || *logged >= 30) return;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0 || *logged >= 30) return;
        (*remaining)--;
        (*walked)++;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        CGRect frame = [self untransformedFrameOfView:sub inContainer:topContainer];
        CGFloat bottomGap = containerHeight - CGRectGetMaxY(frame);
        BOOL inZone = (bottomGap >= -1.0 && bottomGap <= 130.0 &&
                       frame.size.height >= 1.0);
        if (inZone) {
            BOOL tappable = [self subtreeContainsControlOrTapGesture:sub];
            [self diagLog:@"DUMP %@ (%.0fx%.0f @y=%.0f) hid=%d a=%.1f ctl=%d",
                NSStringFromClass([sub class]), frame.size.width, frame.size.height,
                CGRectGetMinY(frame), (int)sub.hidden, sub.alpha, (int)tappable];
            (*logged)++;
        }
        [self diagLogBottomZoneDumpInView:sub topContainer:topContainer
            containerHeight:containerHeight remaining:remaining
            logged:logged walked:walked];
    }
}

/// Whole-window accessory search, for a failed capsule tap. The
/// bottom-zone dump only walks tabs.view — the accessory could in
/// principle hide in another window. This runs all three locator
/// tiers (content → geometry → diagnostic relaxed) against EVERY
/// window and logs one compact line per window, so the next log
/// proves whether the accessory is truly absent or just sitting
/// outside tabs.view. Diagnostic only; never called from the tap
/// path itself.
- (void)diagLogAccessorySearchAcrossWindows {
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    if (!windows.count) {
        [self diagLog:@"ACC search: no windows"];
        return;
    }
    NSInteger idx = 0;
    for (UIWindow *win in windows) {
        UIView *content = [self locateAccessoryInView:win];
        UIView *geom = content ? nil : [self locateAccessoryByGeometryInView:win];
        // v1.27 (third pass): structural tier (floating-bar
        // container, frame only) — runs when content + geometry
        // both miss, so the log shows whether the accessory is
        // present-but-unpopulated rather than truly absent.
        UIView *structural = (content || geom) ? nil : [self locateAccessoryInFloatingBar:win];
        UIView *relaxed = (content || geom || structural) ? nil : [self diagLocateAccessoryByRelaxedGeometryInView:win];
        [self diagLog:@"ACC search win%ld key=%d content=%@ geom=%@ struct=%@ relaxed=%@",
            (long)idx, (int)(win == [self keyWindow]),
            content ? [NSString stringWithFormat:@"%@ %.0fx%.0f @y=%.0f",
                       NSStringFromClass([content class]), content.bounds.size.width,
                       content.bounds.size.height, [content convertPoint:CGPointZero toView:win].y] : @"-",
            geom ? [NSString stringWithFormat:@"%@ %.0fx%.0f @y=%.0f",
                    NSStringFromClass([geom class]), geom.bounds.size.width,
                    geom.bounds.size.height, [geom convertPoint:CGPointZero toView:win].y] : @"-",
            structural ? [NSString stringWithFormat:@"%@ %.0fx%.0f @y=%.0f",
                    NSStringFromClass([structural class]), structural.bounds.size.width,
                    structural.bounds.size.height, [structural convertPoint:CGPointZero toView:win].y] : @"-",
            relaxed ? [NSString stringWithFormat:@"%@ %.0fx%.0f @y=%.0f",
                       NSStringFromClass([relaxed class]), relaxed.bounds.size.width,
                       relaxed.bounds.size.height, [relaxed convertPoint:CGPointZero toView:win].y] : @"-"];
        idx++;
    }
}

/// Diagnostic-only relaxed-geometry accessory locator. Same
/// bottom-anchored / wide rules as the strict geometry tier, but
/// height 1–160pt instead of 30–80pt, so an empty collapsed bar
/// is still in range. It also rejects any view whose subtree
/// contains a UITabBar (a tall wrapper around both the accessory
/// and the tab bar is not the accessory). Used ONLY by
/// diagLogAccessorySearchAcrossWindows above — never by the tap
/// path, so it cannot change what a tap presses.
- (UIView *)diagLocateAccessoryByRelaxedGeometryInView:(UIView *)container {
    if (!container || container.bounds.size.height <= 0) return nil;
    UIView *found = [self diagLocateAccessoryByRelaxedGeometryFromView:container topContainer:container includeHidden:NO];
    if (found) return found;
    return [self diagLocateAccessoryByRelaxedGeometryFromView:container topContainer:container includeHidden:YES];
}

- (UIView *)diagLocateAccessoryByRelaxedGeometryFromView:(UIView *)view topContainer:(UIView *)topContainer includeHidden:(BOOL)includeHidden {
    for (UIView *sub in view.subviews) {
        if (!includeHidden && sub.hidden) continue;
        // v1.27: skip the plugin's own bar and platter subtrees,
        // same as the other two locators (the old tab-bar skip is
        // replaced, not removed: the tab bar can never be a match
        // itself, and a tab-bar-containing subtree is still
        // rejected below).
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self diagViewLooksLikeAccessoryRelaxedGeometry:sub inContainer:topContainer] &&
            [self subtreeContainsControlOrTapGesture:sub] &&
            ![self diagSubtreeContainsTabBar:sub]) return sub;
        UIView *deeper = [self diagLocateAccessoryByRelaxedGeometryFromView:sub topContainer:topContainer includeHidden:includeHidden];
        if (deeper) return deeper;
    }
    return nil;
}

/// Relaxed geometry: bottom-anchored, ≥50% wide, height 1–160pt.
/// The 160pt ceiling matches the v17 bottom sweep; the 1pt floor
/// keeps a collapsed empty bar in range. A full-size content
/// container is excluded, and the tab bar itself is never a match.
- (BOOL)diagViewLooksLikeAccessoryRelaxedGeometry:(UIView *)view inContainer:(UIView *)container {
    if ([view isKindOfClass:[UITabBar class]]) return NO;
    if (fabs(view.bounds.size.width - container.bounds.size.width) < 1.0 &&
        fabs(view.bounds.size.height - container.bounds.size.height) < 1.0) return NO;
    CGRect frame = [self untransformedFrameOfView:view inContainer:container];
    CGFloat containerHeight = container.bounds.size.height;
    CGFloat bottomGap = containerHeight - CGRectGetMaxY(frame);
    if (bottomGap < -1.0 || bottomGap > 110.0) return NO;
    if (frame.size.height < 1.0 || frame.size.height > 160.0) return NO;
    if (frame.size.width < container.bounds.size.width * 0.5) return NO;
    return YES;
}

/// Read-only: does this subtree contain a UITabBar? Used only by
/// the diagnostic relaxed locator above, to reject tall wrappers
/// that contain both the accessory and the tab bar.
- (BOOL)diagSubtreeContainsTabBar:(UIView *)view {
    if (!view) return NO;
    if ([view isKindOfClass:[UITabBar class]]) return YES;
    for (UIView *sub in view.subviews) {
        if ([self diagSubtreeContainsTabBar:sub]) return YES;
    }
    return NO;
}

/// Heartbeat log for scroll-collapse (called from the 1s timer,
/// right after maintainScrollCollapse). It records the controller
/// pointer, getter, selected tab, main scroll view pointer,
/// scroll offset, and tab bar frame — the four fields that prove
/// whether scrolling collapses the bar. For 10s after a
/// foreground return it logs EVERY tick (a scroll test in that
/// window is then fully visible); afterwards it logs only on
/// change (controller / getter / tab / scroll view / offset moved
/// >20pt), so a healthy run stays quiet. It also logs the moment
/// the getter drops 2->1 (something rewrites it between rewires —
/// the plugin cannot hook UIKit's setter, so the evidence is
/// TIMING) and, while scrolling, a bottom-zone dump that catches
/// the ghosting (at most one dump per 3s, only when the offset
/// moved >100pt since the last dump or the tab changed). This
/// method only READS state — the collapse itself is still the
/// native minimise, exactly as in v1.25.
- (void)diagLogScrollHeartbeat {
    if (![NSThread isMainThread]) return;
    if (!self.enabled) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;
    if (![self isPortraitInterface]) return;
    if (![self refreshTabBarController]) {
        [self diagLog:@"HB NO live controller"];
        return;
    }
    UITabBarController *tabs = self.tabBarController;
    NSInteger getter = CodaGetTabBarMinimizeBehavior(tabs);
    NSInteger selected = tabs.selectedIndex;
    UIScrollView *scroll = [self mainScrollViewForSelectedTab];
    NSUInteger scrollAddr = (NSUInteger)scroll;
    NSUInteger tabsAddr = (NSUInteger)tabs;
    CGRect tabBarFrame = tabs.tabBar.frame;
    BOOL tabBarHidden = CodaIsTabBarHidden(tabs);
    CGFloat offY = scroll.contentOffset.y;
    if (self.lastDiagGetter == 2 && getter == 1) {
        [self diagLog:@"HB getter RESET 2->1 sel=%ld offY=%.0f hid=%d tabBarY=%.0f tabBarH=%.0f",
            (long)selected, offY, (int)tabBarHidden,
            tabBarFrame.origin.y, tabBarFrame.size.height];
    }
    BOOL inFgWindow = (self.lastForegroundReturnTime > 0 &&
        (CFAbsoluteTimeGetCurrent() - self.lastForegroundReturnTime) <= 10.0);
    BOOL offYChanged = fabs(offY - self.lastDiagOffY) > 20.0;
    if (inFgWindow || tabsAddr != self.lastDiagTabsAddress || getter != self.lastDiagGetter ||
        selected != self.lastDiagSelectedIndex || scrollAddr != self.lastDiagScrollAddress || offYChanged) {
        [self diagLog:@"HB tabs=%p getter=%ld sel=%ld scroll=%p offY=%.0f tabBarY=%.0f tabBarH=%.0f hid=%d",
            tabs, (long)getter, (long)selected, scroll, offY,
            tabBarFrame.origin.y, tabBarFrame.size.height, (int)tabBarHidden];
        self.lastDiagTabsAddress = tabsAddr;
        self.lastDiagGetter = getter;
        self.lastDiagSelectedIndex = selected;
        self.lastDiagScrollAddress = scrollAddr;
        self.lastDiagOffY = offY;
    }
    // Scroll-time bottom dump (ghosting evidence). While the user
    // is scrolling in scroll-collapse mode, dump the bottom zone
    // so the log shows whether two bottom bars are stacked and
    // where the three tab buttons are. Bounded: only when the
    // offset moved >100pt since the last dump or the tab changed,
    // and at most one dump per 3s, so the ring is not flooded.
    // A tab change also dumps once — the before/after comparison
    // against the scroll dump is what proves the tap restores it.
    BOOL tabChanged = (selected != self.lastScrollDumpSel);
    BOOL offsetMoved = (!self.scrollDumpOffYKnown || fabs(offY - self.lastScrollDumpOffY) > 100.0);
    BOOL cooldownOk = (CFAbsoluteTimeGetCurrent() - self.lastScrollDumpTime) > 3.0;
    if (scroll && (tabChanged || offsetMoved) && cooldownOk) {
        [self diagLog:@"SCROLL DUMP offY=%.0f sel=%ld (ghost check)", offY, (long)selected];
        [self diagLogBottomZoneDump];
        self.lastScrollDumpTime = CFAbsoluteTimeGetCurrent();
        self.lastScrollDumpOffY = offY;
        self.scrollDumpOffYKnown = YES;
        self.lastScrollDumpSel = selected;
    }
}

/// 0.35s later, log whether a capsule tap actually opened Now
/// Playing (and what is on top if it did not). The class names
/// tell a Now Playing sheet apart from any other modal. Runs
/// only after a trigger returned YES; a failed tap is already
/// logged with the bottom-zone dump.
- (void)scheduleNowPlayingVerify {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        UIViewController *top = [strongSelf topViewController];
        UITabBarController *tabs = strongSelf.tabBarController;
        UIViewController *presented = tabs.presentedViewController;
        [strongSelf diagLog:@"TAP verify nowPlaying=%d top=%@ presented=%@",
            (int)(presented != nil),
            top ? CodaShortClassName([top class]) : @"-",
            presented ? CodaShortClassName([presented class]) : @"-"];
    });
}

#pragma mark - scrollCollapse maintenance (v8)

/// Keep .onScrollDown in force while the style is scrollCollapse
/// (v8 — the "works only once" fix). The app's own SwiftUI
/// re-render can reset the tab bar controller's minimize behaviour
/// after the style was applied, so setting it once is not enough:
/// the 1s heartbeat and every page appearance re-run this check.
/// Read-then-set: the runtime getter is consulted first, so an
/// already-correct value is never re-set. Other styles are left
/// alone here — applyCurrentStyle sets .never when switching to
/// them, and nothing re-applies .onScrollDown behind its back.
- (void)maintainScrollCollapse {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self maintainScrollCollapse]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;
    // v10: portrait only — never re-assert .onScrollDown in landscape.
    if (![self isPortraitInterface]) return;
    NSInteger current = CodaGetTabBarMinimizeBehavior(self.tabBarController);
    if (current != 2) {
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 2); // OnScrollDown
    }
}

#pragma mark - Orientation (v10: portrait only)

/// YES when the app's interface is portrait. The plugin only
/// modifies the bottom bar in portrait (the fork's "竖屏时这样改，
/// 横屏不变"). The host window's aspect ratio is the primary
/// signal — it tracks the interface orientation on iPhone
/// reliably, including during rotation — with statusBarOrientation
/// as a cross-check.
- (BOOL)isPortraitInterface {
    UIWindow *window = [self hostWindow] ?: [self keyWindow];
    if (window) {
        CGSize size = window.bounds.size;
        if (size.width > 0 && size.height > 0) {
            return size.height >= size.width;
        }
    }
    UIInterfaceOrientation o = [UIApplication sharedApplication].statusBarOrientation;
    if (o == UIInterfaceOrientationLandscapeLeft ||
        o == UIInterfaceOrientationLandscapeRight) return NO;
    return YES;
}

/// Called on every orientation notification and every 1s heartbeat:
/// if the portrait/landscape state actually changed, reset first
/// (applyCurrentStyle tears the plugin UI down and restores the
/// native bar) and then re-apply for the new orientation. This is
/// what makes a rotation clean in both directions — landscape
/// leaves nothing behind to overlap when the phone comes back to
/// portrait, and portrait re-builds the row fresh.
- (void)handleOrientationIfChanged {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self handleOrientationIfChanged]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    BOOL portrait = [self isPortraitInterface];
    if (self.orientationKnown && portrait == self.lastKnownPortrait) return;
    self.lastKnownPortrait = portrait;
    self.orientationKnown = YES;
    [self applyCurrentStyle];
}

/// Orientation notifications land here; the actual work is in
/// handleOrientationIfChanged (which no-ops when nothing changed,
/// so face-up / face-down device rotations are free).
- (void)orientationDidChange:(NSNotification *)note {
    (void)note;
    [self handleOrientationIfChanged];
}

#pragma mark - Bar maintenance guards (v10)

/// Tear down the plugin's own bar row completely: remove the
/// full-screen host (and with it the three capsules), clear the
/// references and stop the Now Playing timer. Used by
/// restoreStockBar and by the heartbeat guard below.
- (void)removePluginBar {
    // v17: restore everything the bottom-region sweep hid (the
    // funnel every leave-Safari path goes through; restoreStockBar
    // calls this too, and setting alpha 1 twice is idempotent).
    [self restoreHiddenBottomViews];
    // v11: drop the stored host<->window constraints with the host,
    // so a later rebuild never re-activates a set bound to the old
    // window.
    if (self.barHostWindowConstraints) {
        [NSLayoutConstraint deactivateConstraints:self.barHostWindowConstraints];
        self.barHostWindowConstraints = nil;
    }
    [self.barHost removeFromSuperview];
    self.barHost = nil;
    self.barRow = nil;
    // OVERLAP variant: a later rebuild gets a fresh host (gap 0),
    // so forget the applied gap — otherwise the next
    // updateSafariRowOverlap would see "no change" and never set
    // the new host's gap.
    self.lastOverlapGap = 0;
    [self stopNowPlayingTimer];
}

/// Safari guard (1s heartbeat + every page appearance): while the
/// style is Safari in portrait, the native tab bar must stay hidden
/// and the accessory must stay alpha 0 — the app's own SwiftUI
/// re-render can un-hide the tab bar behind the plugin's back,
/// which is how the capsule and the native tab bar ended up
/// on screen together (v9 screenshots). If the row itself went
/// missing, rebuild it. refreshBarVisibility at the end keeps the
/// bar's z-order right (below any modal that is up, above the tab
/// bar otherwise); the bar itself is never hidden any more (v11),
/// so it is already there underneath when a modal dismisses.
- (void)maintainSafariBar {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self maintainSafariBar]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    if (![self isPortraitInterface]) return;
    UITabBarController *tabs = self.tabBarController;
    // v11: hide the tab bar UNCONDITIONALLY here. The old code only
    // set it when CodaIsTabBarHidden said NO, but that getter can
    // report YES while SwiftUI has re-rendered the bar back in, so
    // the bar stayed visible under the capsules. Setting hidden on
    // an already-hidden bar is a visual no-op.
    CodaSetTabBarHidden(tabs, YES);
    // OVERLAP variant (v1.27): the row must exist before the
    // accessory is clipped — the clip's mask is computed from the
    // capsule's frame, and the capsule must already be at the
    // overlap position for the mask to cover the accessory.
    if (!self.barHost) [self showBarRow];
    // OVERLAP variant: position the row over the accessory at
    // its real position (idempotent, logs only on change). The
    // fix-#17 move is dead, so the accessory is never moved —
    // the row moves to it instead.
    [self updateSafariRowOverlap];
    // v11/v15: retry the accessory hide when it was never located
    // or when the cached view is DETACHED from the window
    // (SwiftUI can rebuild the accessory and keep the old view
    // alive but off-window). OVERLAP variant: the "hide" is now
    // the CLIP to the capsule rect at the accessory's REAL
    // position (alpha 1, no transform) — re-applied every tick
    // (idempotent) so a SwiftUI rebuild is corrected within 1s;
    // hideAccessory re-locates when the cached view is gone.
    if (!self.accessoryView || !self.accessoryView.window) {
        [self hideAccessory];
    } else {
        [self clipAccessoryToCapsule];
    }
    // v1.27 fix #17 (swipe recovery): re-ensure the capsule's
    // window recognizers every tick (idempotent) — if a window
    // change ever dropped them, a swipe-up after returning from
    // Now Playing would be dead until the next install, and the
    // owner reported exactly that dead window.
    [self ensureCapsuleWindowRecognizers];
    [self refreshBarVisibility];
    // v16: cold-start overlap — the steps above are piecemeal and
    // cannot recover when the cached accessoryView points at a
    // stale twin (in a window, so the v15 guard skips the
    // re-search) while the accessory actually on screen sits at
    // alpha 1. Rotation fixes it because restoreStockBar clears
    // the cache unconditionally and the portrait re-apply does a
    // fresh locate. Do the same here — but ONLY when overlap is
    // actually still visible after the maintain steps above, so
    // a healthy bar is never touched: clear the possibly-poisoned
    // cache (exactly what rotation gets from restoreStockBar)
    // and run the FULL Safari apply (hide tab bar + fresh
    // hideAccessory + showBarRow). 3s cooldown so a persistent
    // locate failure cannot re-apply on every heartbeat tick;
    // once the re-apply fixes it, the next tick sees no overlap
    // and does nothing.
    BOOL overlapStillVisible = [self tabBarLooksVisible:tabs] ||
        [self hasVisibleAccessoryInView:tabs.view topContainer:tabs.view];
    if (overlapStillVisible) {
        NSDate *now = [NSDate date];
        if (!self.lastSafariOverlapReapplyTime ||
            [now timeIntervalSinceDate:self.lastSafariOverlapReapplyTime] >= 3.0) {
            self.lastSafariOverlapReapplyTime = now;
            self.accessoryView = nil;
            [self applySafariStyle];
        }
    }
    // v17: bottom-region frame sweep (see the v17 header note).
    // The matcher above can miss the accessory; the sweep does
    // not need to recognise it — it hides, by frame alone, every
    // bottom-anchored short wide view under tabs.view. Runs last,
    // so it catches whatever the matcher-based steps missed.
    [self hideBottomChromeViews];
}

/// Leak guard (1s heartbeat + every page appearance): in any style
/// other than Safari — or in landscape — no plugin bar row may
/// exist. If one is on screen anyway (a row that survived a style
/// switch or a rotation), tear it down now instead of leaving it
/// overlapping the native tab bar.
- (void)removeLeakedPluginBarIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self removeLeakedPluginBarIfNeeded]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (!self.barHost) return;
    if (![[self readStyle] isEqualToString:kStyleSafari] || ![self isPortraitInterface]) {
        [self removePluginBar];
    }
}

#pragma mark - Stock bar restore (original / scrollCollapse)

- (void)restoreStockBar {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;

    // Show the native tab bar again (no-op where the API is absent).
    CodaSetTabBarHidden(tabs, NO);
    // Move the accessory back on-screen AND visible again (Safari
    // sets alpha 0; the transform is identity since v7).
    // v1.27 fix #17: Safari now moves the accessory to the capsule
    // (transform + alpha 1 + layer mask), so the restore must also
    // clear the mask — otherwise the accessory stays clipped to
    // the capsule rect in original / scrollCollapse mode. The
    // passthrough graphics view gets the same reset (it may have
    // been moved on its own in the sibling case).
    if (self.accessoryView) {
        self.accessoryView.transform = CGAffineTransformIdentity;
        self.accessoryView.alpha = 1.0;
        self.accessoryView.layer.mask = nil;
        self.accessoryView = nil;
    }
    if (self.passthroughTargetView) {
        self.passthroughTargetView.transform = CGAffineTransformIdentity;
        self.passthroughTargetView.alpha = 1.0;
        self.passthroughTargetView.layer.mask = nil;
        self.passthroughTargetView = nil;
    }
    // v17: restore everything the bottom-region sweep hid.
    [self restoreHiddenBottomViews];
    // Remove our overlays (v10: the whole bar row, nothing left).
    // (The v8 scrollCollapse subtitle overlay is deleted entirely,
    // so there is no subtitle label to tear down here any more.)
    [self removePluginBar];
}

#pragma mark - Safari style

- (void)applySafariStyle {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;

    // 1. Hide the native tab bar (iOS 26 public API, runtime lookup).
    if (!CodaIsTabBarHidden(tabs)) CodaSetTabBarHidden(tabs, YES);

    // 2. Locate the mini-player bottom accessory (on cold start
    // the capsule does not exist yet, so hideAccessory above
    // could only alpha-0 it).
    [self hideAccessory];

    // 3. Show our three elements.
    [self showBarRow];

    // OVERLAP variant: now that the capsule exists, clip the
    // accessory to its rect at its real position (idempotent —
    // a no-op when the hide above already clipped it). The clip
    // positions the row over the accessory first.
    [self clipAccessoryToCapsule];

    // 4. Keep the Now Playing display fresh.
    [self startNowPlayingTimer];
    [self refreshNowPlaying];
}

/// Locate the mini-player bottom accessory inside tabBarController.view
/// and get it out of sight in Safari mode. v7–v16 hid it IN PLACE
/// with alpha 0 (never translate it off-screen). v1.27 fix #17
/// moved it to the capsule (transform) — dead: SwiftUI ignored a
/// touch on the transformed view. OVERLAP variant: the accessory
/// stays at its REAL position (alpha 1, masked to the capsule
/// rect) and the ROW moves up to overlap it (clipAccessoryToCapsule
/// positions the row first), so the passthrough hands SwiftUI a
/// real touch at the accessory's real coordinates. If the capsule
/// does not exist yet (cold start, bar row not built), fall back
/// to alpha 0 until the next tick clips it. There is deliberately
/// NO frosted mask (v3): the plugin hides the tab bar and the
/// accessory; if the accessory cannot be located we do nothing
/// and rely on the tab-bar hiding.
- (void)hideAccessory {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    UIView *container = tabs.view;
    if (!container) return;

    // Re-use the already-located accessory instead of re-searching
    // (hideAccessory re-runs on every DidBecomeActive /
    // window-visible notification).
    UIView *already = self.accessoryView;
    if (already && already.window) {
        if (![self clipAccessoryToCapsule]) {
            already.alpha = 0;
        }
        return;
    }
    self.accessoryView = nil;

    UIView *found = [self locateAccessoryInView:container];
    if (found) {
        self.accessoryView = found;
        if (![self clipAccessoryToCapsule]) {
            found.alpha = 0;
        }
    }
    // If it cannot be located, do nothing: no mask. The tab bar is
    // already hidden above, and the accessory's chrome goes with it.
}

/// v1.27: is this view part of the plugin's own bar? The bar row
/// is a CodaPassthroughView inside a CodaBarHostView (the barHost).
/// The row matches the accessory's geometry AND content (it shows
/// the track's cover + title), so every accessory locator must
/// skip it — otherwise a window-wide search returns the plugin's
/// own row as the "accessory" (the 2026-12-11 logs: 366x49 /
/// 360x49 / 386x49, all screenWidth-54, bottom gap exactly 28pt —
/// the barRow's fingerprint, not the native mini player). The app
/// has no class with these names (checked against the 0.1.5 fork
/// source), so a class-name check is safe; the superview walk
/// covers the capsule/buttons inside the row, whose classes are
/// plain UIButton/UIView.
- (BOOL)isPluginOwnedView:(UIView *)view {
    if (!view) return NO;
    if (view == self.barHost) return YES;
    for (UIView *v = view; v; v = v.superview) {
        if (v == self.barHost) return YES;
        NSString *name = NSStringFromClass([v class]);
        if ([name isEqualToString:@"CodaPassthroughView"] ||
            [name isEqualToString:@"CodaBarHostView"]) return YES;
    }
    return NO;
}

/// v1.27: is this a native tab-bar platter? Both platter classes
/// must be skipped as candidates AND as subtrees: the full platter
/// (398x62) matches accessory geometry and its buttons carry
/// images + labels, so it passes the content check too. The v9
/// "never descend into the tab bar" rule is replaced by this:
/// descend into the tab bar, but never return (or descend into)
/// a platter.
- (BOOL)isPlatterView:(UIView *)view {
    if (!view) return NO;
    NSString *name = NSStringFromClass([view class]);
    return [name hasSuffix:@"_UITabBarPlatterView"] ||
           [name hasSuffix:@"_UITabBarItemPlatterView"];
}

/// Recursive locate: walk the whole subtree of the tab bar
/// controller's view (the accessory may sit inside a wrapper, or
/// inside the tab bar itself). Geometry is checked against the
/// untransformed frame in container coordinates, so an accessory
/// that was already moved off-screen is still recognised.
/// v8: two passes — first skipping hidden views (the normal case),
/// then including them. The accessory — or an ancestor — can be
/// hidden while the tab bar is hidden, and a hidden accessory is
/// still the accessory: the reveal route unhides it before
/// hit-testing.
- (UIView *)locateAccessoryInView:(UIView *)container {
    if (!container || container.bounds.size.height <= 0) return nil;
    UIView *found = [self locateAccessoryFromView:container topContainer:container includeHidden:NO];
    if (found) return found;
    return [self locateAccessoryFromView:container topContainer:container includeHidden:YES];
}

- (UIView *)locateAccessoryFromView:(UIView *)view topContainer:(UIView *)topContainer includeHidden:(BOOL)includeHidden {
    for (UIView *sub in view.subviews) {
        if (!includeHidden && sub.hidden) continue;
        // v1.27: skip the plugin's own bar (its row matches the
        // accessory's geometry AND content) and skip platter
        // subtrees (the full platter matches both too). The old
        // v9 rule skipped the whole tab bar, which also hid an
        // accessory nested inside it — the v17 note admits the
        // locator could never reach one there. The tab bar itself
        // is never a candidate (viewLooksLikeAccessoryGeometry
        // rejects it), but its other children are now searched.
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        // v1.27 crash fix: never descend into a scroll view. A
        // song-row cell at the bottom of the list matches the
        // accessory's geometry AND content (cover + title) AND
        // tappability, so the window-wide search returned a list
        // cell as the "accessory" and the tap/swipe paths then
        // pressed / fired / activated controls on it — that is
        // what crashed (v1.26 never returned anything here, so
        // those paths never ran). The native accessory is never
        // inside a scroll view. The diagnostic relaxed locator
        // and the v17 sweep already skip scroll views for the
        // same reason; this locator was the only one that did not.
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self viewLooksLikeAccessory:sub inContainer:topContainer]) return sub;
        UIView *deeper = [self locateAccessoryFromView:sub topContainer:topContainer includeHidden:includeHidden];
        if (deeper) return deeper;
    }
    return nil;
}

/// A view's untransformed frame in container coordinates. `center`
/// is transform-independent, so this still matches a view that was
/// already moved off-screen by a transform (the v2 re-search bug).
- (CGRect)untransformedFrameOfView:(UIView *)view inContainer:(UIView *)container {
    UIView *superview = view.superview;
    if (!superview) return view.frame;
    CGPoint centerInContainer = [superview convertPoint:view.center toView:container];
    return CGRectMake(centerInContainer.x - view.bounds.size.width / 2.0,
                      centerInContainer.y - view.bounds.size.height / 2.0,
                      view.bounds.size.width,
                      view.bounds.size.height);
}

- (BOOL)viewLooksLikeAccessory:(UIView *)view inContainer:(UIView *)container {
    if (![self viewLooksLikeAccessoryGeometry:view inContainer:container]) return NO;
    // v9: a geometry match must also have mini-player CONTENT in
    // its subtree — cover art (UIImageView) or a text label. The
    // mini player always has both; a tab-bar background view,
    // a toolbar or a banner has neither. This is what keeps the
    // finder from returning a bare chrome view.
    NSInteger budget = 300;
    if (![self subtreeContainsImageOrLabel:view remaining:&budget]) return NO;
    // Prefer SwiftUI hosting views, but accept any view matching geometry.
    return YES;
}

/// Geometry half of viewLooksLikeAccessory, without the content
/// check. (v18: the tap-to-open geometry fallback uses this —
/// on cold start the accessory is an empty bar with no cover or
/// title, so the content check fails, but its geometry is still
/// the mini-player's geometry.)
- (BOOL)viewLooksLikeAccessoryGeometry:(UIView *)view inContainer:(UIView *)container {
    if ([view isKindOfClass:[UITabBar class]]) return NO;
    // Skip the full-size content container.
    if (fabs(view.bounds.size.width - container.bounds.size.width) < 1.0 &&
        fabs(view.bounds.size.height - container.bounds.size.height) < 1.0) return NO;
    CGRect frame = [self untransformedFrameOfView:view inContainer:container];
    CGFloat containerHeight = container.bounds.size.height;
    // Bottom-anchored: its bottom edge is near the container bottom
    // (within the tab bar + accessory zone, ~130pt).
    CGFloat bottomGap = containerHeight - CGRectGetMaxY(frame);
    if (bottomGap < -1.0 || bottomGap > 130.0) return NO;
    // Mini-player height is roughly 40–70pt (v8: widened to 30–80
    // so a minimized or differently-sized accessory is still found).
    if (frame.size.height < 30.0 || frame.size.height > 80.0) return NO;
    if (frame.size.width < container.bounds.size.width * 0.5) return NO;
    return YES;
}

/// Bounded subtree search for mini-player content: a cover-art
/// image view (>= 20pt wide) or a text label. Used by the
/// accessory finder so a bare background/toolbar view can never
/// be mistaken for the mini player.
- (BOOL)subtreeContainsImageOrLabel:(UIView *)view remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return NO;
    (*remaining)--;
    if ([view isKindOfClass:[UIImageView class]] && view.bounds.size.width >= 20.0) return YES;
    if ([view isKindOfClass:[UILabel class]] && ((UILabel *)view).text.length > 1) return YES;
    for (UIView *sub in view.subviews) {
        if ([self subtreeContainsImageOrLabel:sub remaining:remaining]) return YES;
    }
    return NO;
}

/// v18: geometry-only accessory locate, for the tap-to-open reveal
/// route on cold start with nothing playing. The content-check
/// locator (locateAccessoryInView) needs cover art or a title label
/// in the accessory's subtree; on cold start the accessory is an
/// empty bar — no cover, no title — so the content check fails and
/// every tap route dies (they all go through locateAccessoryInView
/// / ensureAccessoryView). This fallback matches geometry only
/// (same rules as viewLooksLikeAccessoryGeometry, same UITabBar-
/// subtree skip so the tab-bar background can never be returned),
/// plus one safety check that needs no content: the view must
/// contain a UIControl or a UITapGestureRecognizer somewhere in
/// its subtree — the accessory's track area is tappable in the
/// official app (that is what the tap has to trigger), while a
/// bare background/toolbar/chrome view has neither. Two passes
/// like the main locator (visible first, then including hidden —
/// the accessory is alpha 0 in Safari mode). Used ONLY in the
/// reveal route, never in playback control: a wrong view there
/// would press the wrong button.
- (UIView *)locateAccessoryByGeometryInView:(UIView *)container {
    if (!container || container.bounds.size.height <= 0) return nil;
    UIView *found = [self locateAccessoryByGeometryFromView:container topContainer:container includeHidden:NO];
    if (found) return found;
    return [self locateAccessoryByGeometryFromView:container topContainer:container includeHidden:YES];
}

- (UIView *)locateAccessoryByGeometryFromView:(UIView *)view topContainer:(UIView *)topContainer includeHidden:(BOOL)includeHidden {
    for (UIView *sub in view.subviews) {
        if (!includeHidden && sub.hidden) continue;
        // v1.27: same skips as the content locator — the plugin's
        // own bar, and platter subtrees. The tab bar itself is
        // searched now (an accessory nested inside it was
        // unreachable before); the tab bar can never be returned
        // as a candidate (its geometry fails), and the platter
        // inside it is skipped above.
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        // v1.27 crash fix: same scroll-view skip as the content
        // locator — a bottom list cell matches geometry +
        // tappability too, and must never be returned as the
        // accessory (see the note above).
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self viewLooksLikeAccessoryGeometry:sub inContainer:topContainer] &&
            [self subtreeContainsControlOrTapGesture:sub]) return sub;
        UIView *deeper = [self locateAccessoryByGeometryFromView:sub topContainer:topContainer includeHidden:includeHidden];
        if (deeper) return deeper;
    }
    return nil;
}

/// Bounded subtree search for something tappable: a UIControl or a
/// UITapGestureRecognizer. The accessory's track area is tappable
/// (that is what the reveal route has to trigger); a bare
/// background/toolbar view has neither, so this keeps the
/// geometry-only fallback from returning chrome. No content
/// (cover/title) is needed — an empty accessory on cold start is
/// still tappable.
- (BOOL)subtreeContainsControlOrTapGesture:(UIView *)view {
    if (!view) return NO;
    NSInteger budget = 300;
    return [self subtreeContainsControlOrTapGesture:view remaining:&budget];
}

- (BOOL)subtreeContainsControlOrTapGesture:(UIView *)view remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return NO;
    (*remaining)--;
    if ([view isKindOfClass:[UIControl class]]) return YES;
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        if ([gr isKindOfClass:[UITapGestureRecognizer class]] && gr.enabled) return YES;
    }
    for (UIView *sub in view.subviews) {
        if ([self subtreeContainsControlOrTapGesture:sub remaining:remaining]) return YES;
    }
    return NO;
}

/// v16: is there still a VISIBLE accessory-like view under
/// tabs.view? Detection for the cold-start overlap — the cached
/// accessoryView can point at a stale twin that is in a window
/// but is not the view on screen, so hideAccessory's cache check
/// never re-searches and the accessory actually on screen stays
/// at alpha 1. A scan for ANY visible accessory catches that
/// case. Same subtree and match as the locator (tabs.view only —
/// never the host window, the plugin's own barHost lives there;
/// never descend into the UITabBar subtree), but it only counts
/// a view that is effectively visible: alpha > 0, not hidden, in
/// a window, with no alpha-0 / hidden ancestor up to the
/// container. A hidden subtree is skipped entirely — nothing in
/// it can overlap.
- (BOOL)hasVisibleAccessoryInView:(UIView *)view topContainer:(UIView *)topContainer {
    for (UIView *sub in view.subviews) {
        if (sub.hidden) continue;
        if ([sub isKindOfClass:[UITabBar class]]) continue;
        // v1.27 fix #17: the accessory positioned at the capsule
        // is alpha 1 BY DESIGN (moved + masked, covered by the
        // capsule) — it is not overlap. Skip it (and do not
        // descend into it) so the re-apply does not loop; a stale
        // twin is a different view and is still detected.
        if ([self isPositionedAccessoryView:sub]) continue;
        if (sub.window && sub.alpha > 0 &&
            [self viewLooksLikeAccessory:sub inContainer:topContainer]) {
            BOOL effectivelyVisible = YES;
            for (UIView *ancestor = sub.superview;
                 ancestor && ancestor != topContainer;
                 ancestor = ancestor.superview) {
                if (ancestor.hidden || ancestor.alpha <= 0) {
                    effectivelyVisible = NO;
                    break;
                }
            }
            if (effectivelyVisible) return YES;
        }
        if ([self hasVisibleAccessoryInView:sub topContainer:topContainer]) return YES;
    }
    return NO;
}

/// v16: does the native tab bar still look visible? The
/// isTabBarHidden getter can lie after a SwiftUI re-render
/// (v11), so check the tab bar view itself too: in a window,
/// not hidden, alpha > 0, frame on screen.
- (BOOL)tabBarLooksVisible:(UITabBarController *)tabs {
    if (!CodaIsTabBarHidden(tabs)) return YES;
    UITabBar *bar = tabs.tabBar;
    if (!bar || !bar.window || bar.hidden || bar.alpha <= 0) return NO;
    UIWindow *window = bar.window;
    CGRect frameInWindow = [bar.superview convertRect:bar.frame toView:window];
    if (!CGRectIntersectsRect(frameInWindow, window.bounds)) return NO;
    return YES;
}

#pragma mark - Bottom-region frame sweep (v17)

/// v17: hide the native bottom chrome by FRAME, not by
/// recognition. The v9–v16 chain depends on the matcher
/// (viewLooksLikeAccessory) first recognising the accessory;
/// on cold start it can miss it (inside the skipped UITabBar
/// subtree, no cover/title loaded yet so the content check
/// fails, geometry outside the 30–80pt rules, or the stale
/// twin), and then the v16 detection — same matcher — misses
/// it too, so nothing ever re-hides it. This sweep does not
/// recognise anything: in Safari portrait it walks tabs.view
/// and hides, by frame alone, every bottom-anchored, short,
/// wide view — the tab bar, the accessory, or a wrapper
/// holding them. Only alpha 0 (never translate, never
/// removeFromSuperview). Called at the end of maintainSafariBar
/// (1s heartbeat + every page appearance), so a SwiftUI
/// rebuild is hidden again within one tick without needing to
/// be recognised. The matcher-based hideAccessory stays as
/// the locate path for the tap-to-open reveal route and the
/// accessibility playback controls; the sweep owns the visuals.
- (void)hideBottomChromeViews {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self hideBottomChromeViews]; });
        return;
    }
    UITabBarController *tabs = self.tabBarController;
    UIView *container = tabs ? tabs.view : nil;
    if (!container || container.bounds.size.height <= 0) return;
    if (!self.hiddenBottomViews) self.hiddenBottomViews = [NSMutableArray array];
    // 3000-node budget: a SwiftUI hierarchy is deep, and the
    // walk must never stall the main thread. The top level is
    // screened first (the worker hides matching children before
    // recursing), so the tab bar / accessory host are caught
    // even if the budget runs out inside the page content.
    NSInteger remaining = 3000;
    [self hideBottomChromeInView:container topContainer:container remaining:&remaining];
}

/// Recursive worker: at each level, first hide every matching
/// direct child, then recurse into the children that did not
/// match. Chrome is hidden with its whole subtree (no need to
/// descend into it); page content lives inside UIScrollViews,
/// which are never descended into and never hidden, so a list
/// cell sitting at the bottom of the screen is never touched.
- (void)hideBottomChromeInView:(UIView *)view topContainer:(UIView *)topContainer remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return;
    NSMutableArray<UIView *> *toDescend = nil;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0) break;
        (*remaining)--;
        // Never touch the plugin's own host (it lives in the
        // host window, not tabs.view — guard by pointer anyway).
        if (sub == self.barHost) continue;
        // v1.27 fix #17: never hide the accessory we deliberately
        // positioned at the capsule (alpha 1, masked) — it is not
        // chrome to hide, and hiding it would undo the move every
        // heartbeat. Do not descend into it either (its subtree
        // is the positioned accessory).
        if ([self isPositionedAccessoryView:sub]) continue;
        // Never descend into scroll views: page content.
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self isBottomChrome:sub inContainer:topContainer]) {
            // Only track views whose alpha actually changes, so
            // restore never resurrects a view that was already
            // invisible before the sweep saw it.
            if (sub.alpha != 0) {
                if (![self.hiddenBottomViews containsObject:sub]) {
                    [self.hiddenBottomViews addObject:sub];
                }
                sub.alpha = 0;
            }
            continue; // hidden with its subtree — do not descend
        }
        if (!toDescend) toDescend = [NSMutableArray array];
        [toDescend addObject:sub];
    }
    for (UIView *sub in toDescend) {
        if (*remaining <= 0) return;
        [self hideBottomChromeInView:sub topContainer:topContainer remaining:remaining];
    }
}

/// Frame-only chrome test, in container coordinates
/// (transform-independent, same helper as the locator): the
/// view's bottom edge sits near the container bottom (within
/// the tab bar + accessory zone, ~110pt), it is short enough
/// to be a bar rather than a content panel (≤ 160pt), and wide
/// enough to be chrome rather than a floating button (≥ 50% of
/// the container width). No content check, no class check, no
/// tab-bar-subtree skip — the tab bar itself IS bottom chrome
/// and is hidden here, which also hides anything nested inside
/// it (that is the point: the v9–v16 locator skipped the tab
/// bar subtree entirely and could never reach an accessory
/// nested there).
- (BOOL)isBottomChrome:(UIView *)view inContainer:(UIView *)container {
    if (!view || view == self.barHost) return NO;
    if ([view isKindOfClass:[UIScrollView class]]) return NO;
    CGRect frame = [self untransformedFrameOfView:view inContainer:container];
    CGFloat containerHeight = container.bounds.size.height;
    CGFloat bottomGap = containerHeight - CGRectGetMaxY(frame);
    if (bottomGap < -1.0 || bottomGap > 110.0) return NO;
    if (frame.size.height < 1.0 || frame.size.height > 160.0) return NO;
    if (frame.size.width < container.bounds.size.width * 0.5) return NO;
    return YES;
}

/// v17: restore every view the bottom-region sweep hid. Called
/// from restoreStockBar AND from removePluginBar (the funnel
/// every leave-Safari path goes through: style switch,
/// landscape, leaked-bar teardown) — setting alpha 1 twice is
/// idempotent, and the second call finds an empty list. Only
/// alpha is restored: the sweep only ever changed alpha, and
/// only views whose alpha actually changed are in the list.
- (void)restoreHiddenBottomViews {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self restoreHiddenBottomViews]; });
        return;
    }
    if (!self.hiddenBottomViews.count) return;
    for (UIView *v in self.hiddenBottomViews) {
        v.alpha = 1.0;
    }
    [self.hiddenBottomViews removeAllObjects];
}

#pragma mark - Bar row (three separate elements, beta2 design)

- (void)showBarRow {
    UIWindow *window = [self hostWindow];
    if (!window) return;
    if (!self.barHost) {
        CodaBarHostView *host = [[CodaBarHostView alloc] init];
        host.translatesAutoresizingMaskIntoConstraints = NO;
        self.barHost = host;
        // v1.27 fix #16 (passthrough): the host's hitTest asks this
        // block where a capsule touch should really go. weakSelf —
        // the host strongly holds the block, the manager strongly
        // holds the host, so a strong capture would be a cycle.
        __weak typeof(self) weakSelf = self;
        host.passthroughHandler = ^UIView *(UIView *hit, CGPoint point) {
            return [weakSelf passthroughTargetForHit:hit point:point];
        };

        UIView *row = [[CodaPassthroughView alloc] init];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:row];
        self.barRow = row;
        host.barRow = row;

        // Left: round 推荐 button. Middle: player capsule. Right: round 音乐库.
        // Icons come from the running app's own tab bar (v4: Coda's
        // original icons); the SF Symbol names are only a fallback.
        UIView *home = [self circleButtonWithImage:[self tabBarItemImageAtIndex:0 selected:(self.tabBarController.selectedIndex == 0)]
                                      fallbackName:@"house"
                                            action:@selector(homeButtonTapped:)];
        self.homeButton = (UIButton *)[home viewWithTag:1001];
        UIView *middle = [self buildMiddleCapsule];
        UIView *library = [self circleButtonWithImage:[self tabBarItemImageAtIndex:2 selected:(self.tabBarController.selectedIndex == 2)]
                                         fallbackName:@"square.stack"
                                               action:@selector(libraryButtonTapped:)];
        self.libraryButton = (UIButton *)[library viewWithTag:1001];

        [row addSubview:home];
        [row addSubview:middle];
        [row addSubview:library];

        self.barRowBottomConstraint = [row.bottomAnchor constraintEqualToAnchor:host.bottomAnchor constant:-8];
        host.barRowBottomConstraint = self.barRowBottomConstraint;
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:host.leadingAnchor constant:kBarHorizontalMargin],
            [row.trailingAnchor constraintEqualToAnchor:host.trailingAnchor constant:-kBarHorizontalMargin],
            self.barRowBottomConstraint,
            [row.heightAnchor constraintEqualToConstant:kBarHeight],

            [home.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [home.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [home.widthAnchor constraintEqualToConstant:kSideButtonDiameter],
            [home.heightAnchor constraintEqualToConstant:kSideButtonDiameter],

            [middle.leadingAnchor constraintEqualToAnchor:home.trailingAnchor constant:kBarElementGap],
            [middle.trailingAnchor constraintEqualToAnchor:library.leadingAnchor constant:-kBarElementGap],
            [middle.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [middle.heightAnchor constraintEqualToConstant:kBarHeight],

            [library.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [library.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [library.widthAnchor constraintEqualToConstant:kSideButtonDiameter],
            [library.heightAnchor constraintEqualToConstant:kSideButtonDiameter],
        ]];
    }
    // v11: single-entry build. If the host is already installed in
    // THIS window, there is nothing to build — just refresh. The old
    // code fell through to the re-attach branch on every call, and
    // every call created and activated a FRESH set of host<->window
    // constraints; a cold-start window change could leave two sets
    // live at once and break the row's layout (side buttons pressed
    // onto the capsule, v10 screenshot).
    if (self.barHost && self.barHost.superview == window) {
        [self refreshTabButtons];
        [self refreshBarVisibility];
        // v1.27 fix #16 (passthrough): window pan/tap for the
        // capsule (idempotent — one pair per window).
        [self ensureCapsuleWindowRecognizers];
        return;
    }
    if (self.barHost.superview != window) {
        // Drop the previous host<->window set before attaching to
        // (possibly) a new window — stale constraints bound to the
        // old window must never survive a move.
        if (self.barHostWindowConstraints) {
            [NSLayoutConstraint deactivateConstraints:self.barHostWindowConstraints];
            self.barHostWindowConstraints = nil;
        }
        // Defense: a stale CodaBarHostView from an earlier install
        // path must never share the window with the new one. There
        // is only one manager and one host by construction, so any
        // other host view here is a leak — remove it.
        for (UIView *v in [window.subviews copy]) {
            if ([v isKindOfClass:[CodaBarHostView class]] && v != self.barHost) {
                [v removeFromSuperview];
            }
        }
        [window addSubview:self.barHost];
        self.barHostWindowConstraints = @[
            [self.barHost.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
            [self.barHost.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
            [self.barHost.topAnchor constraintEqualToAnchor:window.topAnchor],
            [self.barHost.bottomAnchor constraintEqualToAnchor:window.bottomAnchor],
        ];
        [NSLayoutConstraint activateConstraints:self.barHostWindowConstraints];
        [self.barHost setNeedsLayout];
        [self.barHost layoutIfNeeded];
    }
    [self refreshTabButtons];
    [self refreshBarVisibility];
    // v1.27 fix #16 (passthrough): window pan/tap for the capsule.
    [self ensureCapsuleWindowRecognizers];
}

/// The real tab-bar item image for a tab (index 0 = 推荐, 2 = 音乐库),
/// read from the running app's own UITabBar — this is Coda's original
/// icon. The 音乐库 glyph is a custom-drawn icon (the fork's
/// NavigationSymbol.library = "coda.library.stack", drawn by
/// LibraryStackIcon), NOT an SF Symbol, so systemImageNamed: can never
/// return it; guessing "square.stack" is visibly wrong. Reading the
/// tab bar's own image makes the icons Coda's originals by construction.
- (UIImage *)tabBarItemImageAtIndex:(NSInteger)index {
    return [self tabBarItemImageAtIndex:index selected:NO];
}

/// custom fix (blank active button): on iOS 26/27 SwiftUI TabView the
/// SELECTED item's plain `image` is not safe to reuse outside the tab
/// bar — the system swaps in the selected variant (selectedImage) and
/// the unselected slot can come back as artwork baked for the glass
/// lens (white/original rendering), which reads as a blank circle on
/// the plugin's light glass button. Read selectedImage for the active
/// tab, and always force template rendering so the button tint
/// (accent when active) actually colours the glyph.
- (UIImage *)tabBarItemImageAtIndex:(NSInteger)index selected:(BOOL)selected {
    UITabBarController *tabs = self.tabBarController;
    NSArray<UITabBarItem *> *items = tabs.tabBar.items;
    if (!items || index < 0 || index >= (NSInteger)items.count) return nil;
    UITabBarItem *item = items[(NSUInteger)index];
    UIImage *image = selected ? (item.selectedImage ?: item.image) : item.image;
    if (!image) image = item.selectedImage;
    if (!image) return nil;
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

/// custom fix: does this image actually draw anything? A selected-state
/// slot can also come back fully transparent on some builds; applying
/// it would blank the button. Rasterise small and scan alpha. Only
/// called when the source image pointer changed, never per tick.
- (BOOL)imageHasVisiblePixels:(UIImage *)image {
    if (!image || image.size.width < 1 || image.size.height < 1) return NO;
    const size_t w = 32, h = 32;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return YES; // cannot check: trust the image
    UIGraphicsPushContext(ctx);
    [image drawInRect:CGRectMake(0, 0, w, h)];
    UIGraphicsPopContext();
    const unsigned char *data = (const unsigned char *)CGBitmapContextGetData(ctx);
    BOOL visible = NO;
    if (data) {
        for (size_t i = 3; i < w * h * 4; i += 4) {
            if (data[i] > 8) { visible = YES; break; }
        }
    }
    CGContextRelease(ctx);
    return visible;
}

/// A round glass button (49pt, icon only, no label), like Apple Music's
/// collapsed bar. `image` is the app's own tab-bar item image when
/// available (v4, see tabBarItemImageAtIndex:); the SF Symbol fallback
/// is only used when the tab bar has no image yet.
- (UIView *)circleButtonWithImage:(UIImage *)image
                     fallbackName:(NSString *)fallbackName
                           action:(SEL)action {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;

    UIVisualEffectView *glass =
        [[UIVisualEffectView alloc] initWithEffect:CodaGlassEffect()];
    glass.translatesAutoresizingMaskIntoConstraints = NO;
    glass.layer.cornerRadius = kSideButtonDiameter / 2.0;
    glass.layer.masksToBounds = YES;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor = [UIColor separatorColor].CGColor;
    glass.userInteractionEnabled = NO;
    [container addSubview:glass];
    [NSLayoutConstraint activateConstraints:@[
        [glass.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [glass.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [glass.topAnchor constraintEqualToAnchor:container.topAnchor],
        [glass.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = 1001;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    if (image) {
        // The tab-bar image is already the right artwork (and size);
        // do NOT apply an SF Symbol configuration to it. Template mode
        // is forced so tintColor always applies (custom fix).
        [button setImage:[image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                forState:UIControlStateNormal];
    } else {
        UIImage *fallback = fallbackName ? [UIImage systemImageNamed:fallbackName] : nil;
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:kSideButtonIconSize
                                                            weight:UIImageSymbolWeightSemibold];
        [button setImage:[fallback imageByApplyingSymbolConfiguration:config]
                forState:UIControlStateNormal];
    }
    button.tintColor = [UIColor secondaryLabelColor];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [button.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [button.topAnchor constraintEqualToAnchor:container.topAnchor],
        [button.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];
    return container;
}

/// Middle player capsule: cover + title marquee + artist/album marquee
/// + play/pause. Gestures: pan (swipe up / left / right / tap).
- (UIView *)buildMiddleCapsule {
    UIVisualEffectView *capsule =
        [[UIVisualEffectView alloc] initWithEffect:CodaGlassEffect()];
    capsule.translatesAutoresizingMaskIntoConstraints = NO;
    capsule.layer.cornerRadius = kBarHeight / 2.0;
    capsule.layer.masksToBounds = YES;
    capsule.layer.borderWidth = 0.5;
    capsule.layer.borderColor = [UIColor separatorColor].CGColor;
    self.middleCapsule = capsule;

    UIView *content = [[UIView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [capsule.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:capsule.contentView.leadingAnchor constant:8],
        [content.trailingAnchor constraintEqualToAnchor:capsule.contentView.trailingAnchor constant:-8],
        [content.topAnchor constraintEqualToAnchor:capsule.contentView.topAnchor constant:3],
        [content.bottomAnchor constraintEqualToAnchor:capsule.contentView.bottomAnchor constant:-3],
    ]];
    self.miniContent = content;

    UIImageView *cover = [[UIImageView alloc] init];
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 6;
    cover.backgroundColor = [UIColor tertiarySystemFillColor];
    self.coverView = cover;
    [content addSubview:cover];

    CodaMarqueeLabel *title = [[CodaMarqueeLabel alloc]
        initWithFont:[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
           textColor:[UIColor labelColor]];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"未在播放";
    self.titleMarquee = title;

    CodaMarqueeLabel *subtitle = [[CodaMarqueeLabel alloc]
        initWithFont:[UIFont systemFontOfSize:11 weight:UIFontWeightRegular]
           textColor:[UIColor secondaryLabelColor]];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"Coda";
    self.subtitleMarquee = subtitle;

    UIView *texts = [[UIView alloc] init];
    texts.translatesAutoresizingMaskIntoConstraints = NO;
    [texts addSubview:title];
    [texts addSubview:subtitle];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:texts.leadingAnchor],
        [title.trailingAnchor constraintEqualToAnchor:texts.trailingAnchor],
        [title.topAnchor constraintEqualToAnchor:texts.topAnchor],
        [subtitle.leadingAnchor constraintEqualToAnchor:texts.leadingAnchor],
        [subtitle.trailingAnchor constraintEqualToAnchor:texts.trailingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:1],
        [subtitle.bottomAnchor constraintEqualToAnchor:texts.bottomAnchor],
        [title.heightAnchor constraintEqualToConstant:19],
        [subtitle.heightAnchor constraintEqualToConstant:14],
    ]];
    [content addSubview:texts];

    UIButton *playPause = [UIButton buttonWithType:UIButtonTypeSystem];
    playPause.translatesAutoresizingMaskIntoConstraints = NO;
    [playPause setImage:[UIImage systemImageNamed:@"play.fill"] forState:UIControlStateNormal];
    playPause.tintColor = [UIColor labelColor];
    [playPause addTarget:self action:@selector(playPauseTapped:) forControlEvents:UIControlEventTouchUpInside];
    [playPause setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.playPauseButton = playPause;
    [content addSubview:playPause];

    [NSLayoutConstraint activateConstraints:@[
        [cover.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [cover.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [cover.widthAnchor constraintEqualToConstant:kCoverSize],
        [cover.heightAnchor constraintEqualToConstant:kCoverSize],

        [texts.leadingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:8],
        [texts.trailingAnchor constraintEqualToAnchor:playPause.leadingAnchor constant:-8],
        [texts.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],

        [playPause.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [playPause.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [playPause.widthAnchor constraintEqualToConstant:36],
        [playPause.heightAnchor constraintEqualToConstant:36],
    ]];

    // v1.27 fix #16 (passthrough): the capsule owns NO gesture
    // recognizers any more. Its touches are forwarded to the native
    // mini player by CodaBarHostView.hitTest — a real finger on the
    // real mini player is what opens Now Playing (every faked tap
    // failed on 26.4 / 27.0.1). Swipe recognition moved to the
    // window (ensureCapsuleWindowRecognizers): a window pan sees
    // the same touches and cancels the accessory's touch when it
    // recognises a swipe; a window tap (cancelsTouchesInView=NO)
    // only detects the tap so the 0.4s verify can fall back to the
    // existing chain when the passthrough did not open Now Playing.
    // The play/pause button keeps its own UIControl touches (the
    // forwarding excludes it).

    return capsule;
}

/// Open the plugin settings page (the "x插件" second-level menu) as
/// a modal sheet in its own navigation controller. Used as the
/// fallback when there is no Settings navigation stack to push onto
/// (pushPluginSettingsFromSettingsVC) and by the Settings entry
/// button when the Settings page cannot be found. The page has a
/// Done button (see CodaPluginSettingsViewController).
- (void)presentPluginSettingsModally {
    CodaPluginSettingsViewController *vc = [[CodaPluginSettingsViewController alloc] init];
    vc.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:vc
                                                      action:@selector(dismissSettingsPage)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    UIViewController *top = [self topViewController];
    if (top) [top presentViewController:nav animated:YES completion:nil];
}

/// Push the plugin settings page onto the Settings page's navigation
/// stack (the "x插件" nav-bar button). Falls back to the modal
/// presentation when no navigation controller is available.
- (void)pushPluginSettingsFromSettingsVC:(UIViewController *)settingsVC {
    CodaPluginSettingsViewController *vc = [[CodaPluginSettingsViewController alloc] init];
    if (settingsVC.navigationController) {
        [settingsVC.navigationController pushViewController:vc animated:YES];
    } else {
        [self presentPluginSettingsModally];
    }
}

/// Topmost view controller in the key window, for presenting the picker.
/// Topmost view controller, for presenting the picker.
/// v24: searches ALL windows, preferring the key window — beta3
/// may present its UI in a non-key window (v7 already found beta3
/// presenting in its own window), so a key-window-only walk can
/// return a controller that is not in the window hierarchy and the
/// modal presentation silently does nothing.
- (UIViewController *)topViewController {
    UIWindow *key = [self keyWindow];
    UIViewController *fallback = nil;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        UIViewController *vc = window.rootViewController;
        if (!vc) continue;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        if (window == key) return vc;
        if (!fallback) fallback = vc;
    }
    return fallback;
}

#pragma mark - Settings-page entry (v3 nav-bar button, v7 detection)

/// Find the app's Settings page by recursively searching the view
/// controller hierarchy (presented + children). v3 only followed
/// presented/nav/tab, so it never reached the Settings page: the
/// Settings sheet's root is a UIHostingController wrapping a
/// NavigationStack, and the real Settings view lives in an INNER
/// UIHostingController inside that NavigationStack's own
/// UINavigationController (a CHILD of the sheet root), which the old
/// walker never descended into — so the button was never added at all.
/// v4 descends into children too. v7 searches ALL windows, not just
/// the key window (beta3 may present Settings in its own window).
- (UIViewController *)findSettingsViewController {
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (!window.rootViewController) continue;
        UIViewController *found =
            [self findSettingsViewControllerIn:window.rootViewController depth:0];
        if (found) return found;
    }
    return nil;
}

- (UIViewController *)findSettingsViewControllerIn:(UIViewController *)vc depth:(NSInteger)depth {
    if (!vc || depth > 10) return nil;
    if ([self isSettingsPageViewController:vc]) return vc;
    if (vc.presentedViewController) {
        UIViewController *found = [self findSettingsViewControllerIn:vc.presentedViewController depth:depth + 1];
        if (found) return found;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *found = [self findSettingsViewControllerIn:child depth:depth + 1];
        if (found) return found;
    }
    return nil;
}

/// Is this the app's Settings page? Accept any of several signals —
/// v3 required an exact navigationItem.title == "设置" AND a
/// HostingController class, which was too strict (the sheet root's
/// navigationItem.title is nil, so it never matched). A title
/// containing "设置" is enough; the three tabs are 推荐/探索/音乐库,
/// so nothing else in the app matches.
/// v6: beta3's Settings page is not found by title at all, so the
/// page's own rows are also accepted — a visible view containing
/// "杂项" or "关于" (settings rows that only exist on the Settings
/// page). The content search is bounded and only runs when the
/// title checks fail, so the poll cannot stall.
/// v7: beta3 STILL not found. Signals widened again — the row
/// vocabulary is now 账号 / 通用 / 退出登录 / 清除缓存 / 隐私 /
/// 检查更新 / 音乐账号 / 自动混音 / 自定义源 / 存储空间 / 同步设置 /
/// 开源 (labels + button titles + accessibility labels, budget
/// 5000), and a pushed list page (back button +
/// UITableView/UICollectionView) whose content is settings items
/// is also accepted. The back-button + list requirement is the
/// guard against false positives: 推荐/探索/音乐库 are root tabs
/// with no back button, so they can never match, and a
/// playlist/album page has no settings rows.
/// v15: beta3's Settings shape is now KNOWN (binary analysed:
/// SettingsView type identical to beta1, same file hash; only
/// AutoMix/RunLog sections added, form longer). The miss was not a
/// type change — it was dead keywords ("杂项"/"关于"/"版本号" occur
/// 0 times in both binaries) plus the 1000-node budget running out
/// on beta3's longer form. Keywords corrected (see
/// viewTextMatchesSettingsRow) and budget raised to 5000.
- (BOOL)isSettingsPageViewController:(UIViewController *)vc {
    if (!vc) return NO;
    NSString *navTitle = vc.navigationItem.title;
    if (navTitle && [navTitle containsString:@"设置"]) return YES;
    NSString *title = vc.title;
    if (title && [title containsString:@"设置"]) return YES;
    NSString *barTitle = vc.navigationController.navigationBar.topItem.title;
    if (barTitle && [barTitle containsString:@"设置"]) return YES;
    UIView *view = vc.view;
    if (view && view.window) {
        NSUInteger remaining = 5000;
        if ([self viewHierarchyContainsSettingsRow:view remaining:&remaining]) return YES;
        if ([self isPushedSettingsListPage:vc]) return YES;
    }
    return NO;
}

/// A pushed list page (has a back button, shows a table/collection)
/// whose content is settings items. Catches a Settings page whose
/// title does not say "设置" (beta3). The back button is the guard:
/// the three tabs are root pages with no back button, so they can
/// never match this signal.
- (BOOL)isPushedSettingsListPage:(UIViewController *)vc {
    UINavigationController *nav = vc.navigationController;
    if (!nav || nav.viewControllers.count < 2) return NO;
    if (nav.topViewController != vc) return NO;
    UIView *view = vc.view;
    if (!view || !view.window) return NO;
    if (![self viewHierarchyContainsList:view]) return NO;
    NSUInteger remaining = 5000;
    return [self viewHierarchyContainsSettingsRow:view remaining:&remaining];
}

/// Bounded search for a UITableView / UICollectionView in a subtree.
- (BOOL)viewHierarchyContainsList:(UIView *)view {
    if (!view) return NO;
    if ([view isKindOfClass:[UITableView class]] ||
        [view isKindOfClass:[UICollectionView class]]) return YES;
    for (UIView *sub in view.subviews) {
        if ([self viewHierarchyContainsList:sub]) return YES;
    }
    return NO;
}

/// Bounded search for a settings-row label in a view subtree.
/// Only the Settings page has these rows. Checks UILabel text,
/// UIButton titles AND accessibility labels (SwiftUI rows often
/// expose their text only through accessibility).
- (BOOL)viewHierarchyContainsSettingsRow:(UIView *)view remaining:(NSUInteger *)remaining {
    if (!view || *remaining == 0) return NO;
    (*remaining)--;
    if ([self viewTextMatchesSettingsRow:view]) return YES;
    for (UIView *sub in view.subviews) {
        if ([self viewHierarchyContainsSettingsRow:sub remaining:remaining]) return YES;
        if (*remaining == 0) return NO;
    }
    return NO;
}

/// Does this single view carry a settings-only row label?
/// v15: keywords corrected against BOTH binaries' raw strings.
/// "杂项" / "关于" / "版本号" occur 0 times in beta1 AND beta3 —
/// they are dead keywords that can never match, and were the
/// reason the v12/v13/v14 entry never appeared on beta3. The live
/// vocabulary (present in both binaries): 账号 / 通用 / 退出登录 /
/// 清除缓存 / 隐私 / 检查更新 / 音乐账号 / 自动混音 / 自定义源 /
/// 存储空间 / 同步设置 / 开源.
- (BOOL)viewTextMatchesSettingsRow:(UIView *)view {
    static NSArray<NSString *> *keywords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keywords = @[@"账号", @"通用", @"退出登录", @"清除缓存", @"隐私",
                     @"检查更新", @"音乐账号", @"自动混音", @"自定义源",
                     @"存储空间", @"同步设置", @"开源"];
    });
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)view).text;
        if (t.length > 0) [texts addObject:t];
    }
    if ([view isKindOfClass:[UIButton class]]) {
        NSString *t = [((UIButton *)view) titleForState:UIControlStateNormal];
        if (t.length > 0) [texts addObject:t];
    }
    NSString *ax = view.accessibilityLabel;
    if (ax.length > 0) [texts addObject:ax];
    for (NSString *t in texts) {
        for (NSString *keyword in keywords) {
            if ([t containsString:keyword]) return YES;
        }
    }
    return NO;
}

/// Poll (1s) for the Settings page and make sure it carries an
/// "x插件" entry. A dylib cannot insert a row into the app's SwiftUI settings
/// list, so the nav-bar button is the closest "inside Coda's Settings"
/// entry point. The button is added to the LEFT side (the right side
/// already holds the sheet's "完成" button); existing items are never
/// clobbered, and if SwiftUI resets the nav item on a re-render the
/// next poll re-adds it. Runs in any bar style, so the user can switch
/// styles from Settings even when the bar is currently in the original
/// style — this is the main way back after switching to original.
/// v7: this poll is only the BACKUP. The main trigger is the
/// viewDidAppear swizzle (see CodaTweakInit): every page appearance
/// re-runs this check immediately, so the button appears the moment
/// the Settings page opens instead of up to 1s later. There is NO
/// floating pill any more (v7 — the user does not want one).
- (void)startSettingsEntryTimer {
    if (self.settingsEntryTimer) return;
    __weak typeof(self) weakSelf = self;
    self.settingsEntryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                              repeats:YES
                                                                block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) { [timer invalidate]; return; }
        [strongSelf refreshSettingsEntryButton];
        // v23: keep the two-finger long-press entry attached to
        // the current key window (recovers a window change).
        [strongSelf ensureTwoFingerLongPress];
        // v8 heartbeat: keep .onScrollDown in force while the style
        // is scrollCollapse (the app's re-render can reset it).
        [strongSelf maintainScrollCollapse];
        // v1.26 (eighth pass, diagnostic only): heartbeat log for
        // scroll-collapse (offset + getter + tab bar hidden +
        // frame, plus a bottom-zone dump while scrolling to catch
        // the ghosting). Read-only; the collapse itself is still
        // the native minimise, exactly as in v1.25.
        [strongSelf diagLogScrollHeartbeat];
        // v10 heartbeat guards: orientation change (rotation),
        // the Safari bar staying in force, and a leaked bar row
        // in a non-Safari style being torn down.
        [strongSelf handleOrientationIfChanged];
        [strongSelf maintainSafariBar];
        [strongSelf removeLeakedPluginBarIfNeeded];
    }];
}

#pragma mark - TRACE BUILD (v1.27 trace): native-tap mechanism trace

/// Start the trace: run the report-only symbol scan once and start
/// the showNowPlaying sampler. Called when the diagnostic log is
/// turned ON (and at install when it is already ON). Main thread
/// only — diagLog: drops off-thread calls, and the timer must live
/// on the main run loop; an off-thread call is re-dispatched.
- (void)traceStart {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self traceStart]; });
        return;
    }
    [self traceRunSymbolScanOnce];
    if (self.traceShowNowPlayingTimer) return;
    __weak typeof(self) weakSelf = self;
    self.traceShowNowPlayingTimer = [NSTimer scheduledTimerWithTimeInterval:0.25
                                                                    repeats:YES
                                                                      block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) { [timer invalidate]; return; }
        [strongSelf traceShowNowPlayingTick];
    }];
}

/// Stop the trace sampler. The symbol scan is once-per-launch, so
/// there is nothing to undo for it. Timer invalidation must happen
/// on the timer's (main) run loop.
- (void)traceStop {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self traceStop]; });
        return;
    }
    [self.traceShowNowPlayingTimer invalidate];
    self.traceShowNowPlayingTimer = nil;
}

/// One sampler tick: read PlayerService.showNowPlaying (getter only,
/// same singleton validation + trampoline as the direct calls) and
/// log only the baseline and flips. Silent when the singleton is
/// not ready or the direct path is unavailable — no spam, and no
/// fake baseline from an unread sample.
- (void)traceShowNowPlayingTick {
    if (!self.diagLogEnabled) return;
    if (!CodaResolvePlayerAddresses()) return;
    uintptr_t addr = CodaResolveShowNowPlayingAddress();
    if (!addr) return;
    id svc = CodaPlayerServiceInstance();
    if (!svc || !CodaIsValidPlayerService(svc)) return;
    BOOL v = CodaPlayerShowNowPlaying(addr, svc);
    if (!self.traceShowNowPlayingKnown) {
        self.traceShowNowPlayingKnown = YES;
        self.traceLastShowNowPlaying = v;
        [self diagLog:@"TRACE showNowPlaying init=%d", (int)v];
        return;
    }
    if (v != self.traceLastShowNowPlaying) {
        [self diagLog:@"TRACE showNowPlaying %d->%d", (int)self.traceLastShowNowPlaying, (int)v];
        self.traceLastShowNowPlaying = v;
    }
}

/// Report-only symbol scan (once per launch): walk the Coda binary's
/// symbol table and log what exists around Now Playing — the
/// showNowPlaying getter address, the methods on NowPlayingManager,
/// any standalone method on IOSNowPlayingPresentation, and any
/// present/show/open method mentioning NowPlaying. NOTHING is
/// called here; this only reports so the next step (a replay) knows
/// what exists. The giant SwiftUI ModifiedContent wrappers are
/// skipped — they are view-type metadata, not callable methods.
/// Output is bounded to four log lines.
- (void)traceRunSymbolScanOnce {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    const struct nlist_64 *symbols = NULL;
    const char *strings = NULL;
    uint32_t count = 0, strsize = 0;
    uintptr_t slide = 0;
    if (!CodaMainBinarySymtab(&symbols, &strings, &count, &strsize, &slide)) {
        [self diagLog:@"TRACE symbols symtab unavailable"];
        return;
    }
    uintptr_t getter = CodaResolveShowNowPlayingAddress();
    [self diagLog:@"TRACE symbols showNowPlaying getter=%@",
        getter ? [NSString stringWithFormat:@"0x%llx", (unsigned long long)getter] : @"MISSING"];
    NSMutableArray<NSString *> *managerMethods = [NSMutableArray array];
    NSMutableArray<NSString *> *presentationStandalone = [NSMutableArray array];
    NSMutableArray<NSString *> *presentShowOpen = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &symbols[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        const char *symName = strings + nl->n_un.n_strx;
        NSString *name = [NSString stringWithUTF8String:symName];
        if (!name) continue;
        BOOL isWrapper = [name containsString:@"ModifiedContent"];
        if ([name containsString:@"NowPlayingManager"] && !isWrapper) {
            if (managerMethods.count < 8) {
                NSRange r = [name rangeOfString:@"NowPlayingManagerC"];
                NSString *tail = (r.location != NSNotFound) ? [name substringFromIndex:r.location + r.length] : name;
                if (tail.length > 48) tail = [tail substringFromIndex:tail.length - 48];
                [managerMethods addObject:tail];
            }
        }
        if ([name containsString:@"IOSNowPlayingPresentation"] && !isWrapper) {
            if (presentationStandalone.count < 8) {
                NSString *tail = name;
                if (tail.length > 48) tail = [tail substringFromIndex:tail.length - 48];
                [presentationStandalone addObject:tail];
            }
        }
        if ([name containsString:@"NowPlaying"] && !isWrapper) {
            NSString *lower = [name lowercaseString];
            if ([lower containsString:@"present"] || [lower containsString:@"show"] || [lower containsString:@"open"]) {
                if (presentShowOpen.count < 6) {
                    NSString *tail = name;
                    if (tail.length > 48) tail = [tail substringFromIndex:tail.length - 48];
                    [presentShowOpen addObject:tail];
                }
            }
        }
    }
    [self diagLog:@"TRACE symbols NowPlayingManager methods=%lu [%@]",
        (unsigned long)managerMethods.count,
        managerMethods.count ? [managerMethods componentsJoinedByString:@", "] : @"-"];
    [self diagLog:@"TRACE symbols IOSNowPlayingPresentation standalone=%lu [%@]",
        (unsigned long)presentationStandalone.count,
        presentationStandalone.count ? [presentationStandalone componentsJoinedByString:@", "] : @"-"];
    [self diagLog:@"TRACE symbols present/show/open NowPlaying=%lu [%@]",
        (unsigned long)presentShowOpen.count,
        presentShowOpen.count ? [presentShowOpen componentsJoinedByString:@", "] : @"-"];
}

/// v15 nav-bar fallback (see refreshSettingsEntryButton): the
/// controller path is the main entry, but on beta3 the Settings
/// page's NavigationStack can be hosted in a way the controller
/// walk misses, so this works from the VISIBLE navigation bar.
/// v13 had the same idea but set topItem.leftBarButtonItems,
/// which SwiftUI rebuilds from the view's toolbar state and can
/// wipe. v15 instead adds a UIButton "x插件" as a DIRECT SUBVIEW
/// of the nav bar (tag 9001, top-left): a subview of the bar is
/// not touched by SwiftUI's nav-item rebuilds. The button is
/// only added when the bar has no back button (a pushed page's
/// back chevron must never be covered — the controller path
/// handles pushed pages) and its topItem does not already carry
/// an "x插件" nav item. It is removed when the Settings page
/// closes or when the user navigates to a sub-page (back button
/// appears), so it never lingers on other pages.
- (UINavigationBar *)findSettingsNavBar {
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (!window.rootViewController) continue;
        UINavigationBar *bar = [self findNavigationBarWithSettingsTitleInView:window];
        if (bar) return bar;
    }
    // Title match failed: content match. Find a window whose
    // hierarchy contains settings rows (searched frontmost-first,
    // so a presented Settings sheet is found within budget) and
    // use its frontmost visible nav bar.
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (!window.rootViewController) continue;
        NSUInteger remaining = 5000;
        if (![self windowHierarchyContainsSettingsRow:window remaining:&remaining]) continue;
        UINavigationBar *bar = [self frontmostVisibleNavBarInView:window];
        if (bar) return bar;
    }
    return nil;
}

/// Recursive: find a visible UINavigationBar whose title says
/// "设置" (topItem.title, or a UILabel inside the bar showing
/// "设置" — SwiftUI's large-title label lives in the bar).
/// Bounded (5000 nodes) so the 1s poll cannot stall.
- (UINavigationBar *)findNavigationBarWithSettingsTitleInView:(UIView *)view {
    NSUInteger remaining = 5000;
    return [self findNavigationBarWithSettingsTitleInView:view remaining:&remaining];
}

- (UINavigationBar *)findNavigationBarWithSettingsTitleInView:(UIView *)view remaining:(NSUInteger *)remaining {
    if (!view || *remaining == 0) return nil;
    (*remaining)--;
    if ([view isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *bar = (UINavigationBar *)view;
        if (bar.window && !bar.hidden && bar.alpha > 0.01 &&
            [self navigationBarShowsSettingsTitle:bar]) return bar;
    }
    for (UIView *sub in view.subviews) {
        UINavigationBar *found = [self findNavigationBarWithSettingsTitleInView:sub remaining:remaining];
        if (found) return found;
        if (*remaining == 0) return nil;
    }
    return nil;
}

/// Does this nav bar show "设置"? topItem.title, or a UILabel
/// inside the bar with text "设置" (SwiftUI renders the title
/// as a label in the bar).
- (BOOL)navigationBarShowsSettingsTitle:(UINavigationBar *)bar {
    NSString *title = bar.topItem.title;
    if (title && [title containsString:@"设置"]) return YES;
    NSUInteger remaining = 500;
    return [self viewSubtreeHasSettingsTitleLabel:bar remaining:&remaining];
}

- (BOOL)viewSubtreeHasSettingsTitleLabel:(UIView *)view remaining:(NSUInteger *)remaining {
    if (!view || *remaining == 0) return NO;
    (*remaining)--;
    if ([view isKindOfClass:[UILabel class]] &&
        [((UILabel *)view).text containsString:@"设置"]) return YES;
    for (UIView *sub in view.subviews) {
        if ([self viewSubtreeHasSettingsTitleLabel:sub remaining:remaining]) return YES;
        if (*remaining == 0) return NO;
    }
    return NO;
}

/// The frontmost visible UINavigationBar in a subtree (last one
/// found in depth-first order = topmost in z-order). Bounded.
- (UINavigationBar *)frontmostVisibleNavBarInView:(UIView *)view {
    NSUInteger remaining = 5000;
    return [self frontmostVisibleNavBarInView:view remaining:&remaining];
}

- (UINavigationBar *)frontmostVisibleNavBarInView:(UIView *)view remaining:(NSUInteger *)remaining {
    if (!view || *remaining == 0) return nil;
    (*remaining)--;
    UINavigationBar *found = nil;
    if ([view isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *bar = (UINavigationBar *)view;
        if (bar.window && !bar.hidden && bar.alpha > 0.01) found = bar;
    }
    for (UIView *sub in view.subviews) {
        UINavigationBar *deeper = [self frontmostVisibleNavBarInView:sub remaining:remaining];
        if (deeper) found = deeper;
        if (*remaining == 0) return found;
    }
    return found;
}

/// Bounded search for a settings-row label, walking subviews in
/// REVERSE order (frontmost first). Used for the window-level
/// content match: a presented Settings sheet sits on top, so its
/// rows are found within the budget instead of the walk running
/// out on the tabs' content underneath.
- (BOOL)windowHierarchyContainsSettingsRow:(UIView *)view remaining:(NSUInteger *)remaining {
    if (!view || *remaining == 0) return NO;
    (*remaining)--;
    if ([self viewTextMatchesSettingsRow:view]) return YES;
    NSArray<UIView *> *subs = view.subviews;
    for (NSInteger i = (NSInteger)subs.count - 1; i >= 0; i--) {
        if ([self windowHierarchyContainsSettingsRow:subs[(NSUInteger)i] remaining:remaining]) return YES;
        if (*remaining == 0) return NO;
    }
    return NO;
}

/// Add the "x插件" UIButton as a direct subview of the nav bar
/// (tag 9001, top-left). Returns YES if added or already there,
/// NO when the bar must not carry it (back button present, or
/// the controller path already added a nav-item entry).
- (BOOL)addSettingsEntrySubviewButtonToNavBar:(UINavigationBar *)bar {
    if (!bar) return NO;
    // Already there (added by an earlier poll)?
    for (UIView *sub in bar.subviews) {
        if (sub.tag == 9001) return YES;
    }
    // A back button would be covered by a top-left subview —
    // never add on a pushed page (the controller path handles
    // those).
    if (bar.backItem) return NO;
    // The controller path already added a nav-item button —
    // don't add a second entry.
    for (UIBarButtonItem *item in bar.topItem.leftBarButtonItems) {
        if ([item.title isEqualToString:@"x插件"]) return YES;
    }
    UIButton *entry = [UIButton buttonWithType:UIButtonTypeSystem];
    entry.tag = 9001;
    [entry setTitle:@"x插件" forState:UIControlStateNormal];
    entry.titleLabel.font = [UIFont systemFontOfSize:17];
    [entry addTarget:self action:@selector(settingsEntrySubviewButtonTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    [entry sizeToFit];
    CGRect f = entry.frame;
    CGFloat barH = MIN(bar.bounds.size.height, 44.0);
    f.origin.x = 12;
    f.origin.y = (barH - f.size.height) / 2.0;
    if (f.origin.y < 0) f.origin.y = 0;
    f.size.width += 12;
    entry.frame = f;
    entry.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
    [bar addSubview:entry];
    return YES;
}

/// Remove any "x插件" subview button (tag 9001) from every nav bar
/// in every window. Called when no Settings page is open, so the
/// button never lingers on another page.
- (void)removeStraySettingsEntryButtons {
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        [self removeSettingsEntrySubviewButtonsInView:window];
    }
}

- (void)removeSettingsEntrySubviewButtonsInView:(UIView *)view {
    if (!view) return;
    if ([view isKindOfClass:[UINavigationBar class]]) {
        for (UIView *sub in [view.subviews copy]) {
            if (sub.tag == 9001) [sub removeFromSuperview];
        }
    }
    for (UIView *sub in view.subviews) {
        [self removeSettingsEntrySubviewButtonsInView:sub];
    }
}

- (void)settingsEntrySubviewButtonTapped:(UIButton *)sender {
    UIViewController *settingsVC = [self findSettingsViewController];
    if (settingsVC) {
        [self pushPluginSettingsFromSettingsVC:settingsVC];
    } else {
        [self presentPluginSettingsModally];
    }
}

#pragma mark - Two-finger long-press entry (v23)

/// Attach the two-finger long-press entry to EVERY window (one
/// recogniser per window — a recogniser can only be attached to one
/// view). v23 attached it to the key window only; on beta3 that
/// misses every touch when the UI lives in a non-key window (v7
/// already found beta3 presenting in its own window), which is why
/// the entry worked on beta1 and did nothing on beta3. All
/// instances share one handler; the in-flight guard in the handler
/// stops two of them firing for a single press. Re-synced by
/// installIfNeeded and by the 1s timer tick, so a window change is
/// recovered within a second. Cheap: windows that already have one
/// of our recognisers are skipped by pointer comparison.
/// v24: each recogniser gets delegate = self so the scroll view's
/// pan recognizer cannot kill it (see
/// shouldRecognizeSimultaneouslyWithGestureRecognizer: below) —
/// on beta3's rebuilt main pages the pan begins on unavoidable
/// finger drift during the 0.6s hold, and with no delegate UIKit's
/// default (no simultaneous recognition) forces the long-press to
/// fail before it ever fires.
- (void)ensureTwoFingerLongPress {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self ensureTwoFingerLongPress]; });
        return;
    }
    if (!self.enabled) return;
    if (!self.twoFingerLongPresses) self.twoFingerLongPresses = [NSMutableSet set];
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    // Prune recognisers whose window is gone.
    NSMutableSet *dead = [NSMutableSet set];
    for (UILongPressGestureRecognizer *gr in self.twoFingerLongPresses) {
        if (!gr.view || ![windows containsObject:gr.view]) [dead addObject:gr];
    }
    [self.twoFingerLongPresses minusSet:dead];
    // One recogniser per live window that doesn't have one yet.
    for (UIWindow *window in windows) {
        if (!window) continue;
        BOOL has = NO;
        for (UILongPressGestureRecognizer *gr in self.twoFingerLongPresses) {
            if (gr.view == window) { has = YES; break; }
        }
        if (has) continue;
        UILongPressGestureRecognizer *gr = [[UILongPressGestureRecognizer alloc]
              initWithTarget:self action:@selector(handleTwoFingerLongPress:)];
        // TWO fingers (this is what makes it different from the
        // deleted v9 single-finger long-press on the capsule /
        // native tab bar), held ~0.6s. Single-touch gestures
        // (capsule tap / swipe-up / swipe left-right) can never
        // trigger it, and it can never fire from a normal tap.
        gr.numberOfTouchesRequired = 2;
        gr.minimumPressDuration = 0.6;
        // Do not steal touches: a two-finger hold must never
        // cancel a scroll or drag in the app underneath.
        gr.cancelsTouchesInView = NO;
        gr.delegate = self;
        [window addGestureRecognizer:gr];
        [self.twoFingerLongPresses addObject:gr];
    }
}

/// Two-finger long press fired — open the plugin settings page,
/// exactly as the "x插件" entry button does (same page, same
/// push-or-modal logic). Fires once, on Began only; a long
/// press that is still held does not re-open. Does nothing when
/// the plugin settings page is already open, so holding two
/// fingers down on top of it cannot stack a second copy.
- (void)handleTwoFingerLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    if (!self.enabled) return;
    // v24: one press can fire two recognisers (one per window) in
    // the same run-loop turn — the second must not open a second
    // copy. The flag is cleared 1s later; by then the presented
    // page itself makes the guards below return.
    if (self.pluginSettingsOpening) return;
    UIViewController *top = [self topViewController];
    if ([top isKindOfClass:[CodaPluginSettingsViewController class]]) return;
    UIViewController *navTop = top.navigationController.topViewController;
    if ([navTop isKindOfClass:[CodaPluginSettingsViewController class]]) return;
    // v24: the modal presentation wraps the page in a
    // UINavigationController, so topViewController returns that nav
    // controller (not the page itself) — check inside it too.
    if ([top isKindOfClass:[UINavigationController class]] &&
        [[(UINavigationController *)top topViewController] isKindOfClass:[CodaPluginSettingsViewController class]]) return;
    self.pluginSettingsOpening = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        weakSelf.pluginSettingsOpening = NO;
    });
    UIViewController *settingsVC = [self findSettingsViewController];
    if (settingsVC) {
        [self pushPluginSettingsFromSettingsVC:settingsVC];
    } else {
        [self presentPluginSettingsModally];
    }
}

/// Add the "x插件" button to the LEFT of the Settings page's nav
/// bar (v7: the ONLY in-app entry — no floating pill, no persistent
/// pill). Adds it once per page; re-adds it if SwiftUI resets the
/// nav item on a re-render. Does nothing when the Settings page is
/// not open.
/// v15: the controller path below is unchanged (beta1's working
/// entry). NEW: if it finds no Settings controller, the nav-bar
/// fallback runs UNCONDITIONALLY — find the visible Settings nav
/// bar (title match, then content match) and add the entry as a
/// direct subview button (tag 9001), because v13's
/// leftBarButtonItems fallback was wiped by SwiftUI's nav-item
/// rebuilds. If no Settings bar is found at all, any stray
/// subview buttons are removed, so the entry never lingers on
/// another page. Runs in any bar style, so the user can switch
/// styles from Settings even when the bar is currently in the
/// original style — this is the main way back after switching
/// to original.
- (void)refreshSettingsEntryButton {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshSettingsEntryButton]; });
        return;
    }
    if (!self.enabled) return;

    UIViewController *settingsVC = [self findSettingsViewController];
    if (settingsVC) {
        UINavigationItem *navItem = settingsVC.navigationItem;
        BOOL hasButton = NO;
        for (UIBarButtonItem *item in navItem.leftBarButtonItems) {
            if ([item.title isEqualToString:@"x插件"]) { hasButton = YES; break; }
        }
        if (!hasButton) {
            UIBarButtonItem *entry =
                [[UIBarButtonItem alloc] initWithTitle:@"x插件"
                                                 style:UIBarButtonItemStylePlain
                                                target:self
                                                action:@selector(settingsEntryButtonTapped:)];
            NSMutableArray<UIBarButtonItem *> *left =
                [navItem.leftBarButtonItems mutableCopy] ?: [NSMutableArray array];
            [left addObject:entry];
            navItem.leftBarButtonItems = left;
        }
        // The controller-path entry is in place; a subview button
        // on the same bar would duplicate it.
        UINavigationBar *bar = settingsVC.navigationController.navigationBar;
        if (bar) {
            for (UIView *sub in [bar.subviews copy]) {
                if (sub.tag == 9001) [sub removeFromSuperview];
            }
        }
        return;
    }

    // No Settings controller found — nav-bar fallback (v15).
    UINavigationBar *bar = [self findSettingsNavBar];
    if (!bar) {
        [self removeStraySettingsEntryButtons];
        return;
    }
    // A back button means a pushed sub-page (the button would
    // cover the back chevron) — remove any entry and don't add.
    if (bar.backItem) {
        for (UIView *sub in [bar.subviews copy]) {
            if (sub.tag == 9001) [sub removeFromSuperview];
        }
        return;
    }
    [self addSettingsEntrySubviewButtonToNavBar:bar];
}



- (void)settingsEntryButtonTapped:(UIBarButtonItem *)sender {
    UIViewController *settingsVC = [self findSettingsViewController];
    if (settingsVC) {
        [self pushPluginSettingsFromSettingsVC:settingsVC];
    } else {
        [self presentPluginSettingsModally];
    }
}

#pragma mark - Gesture delegate

/// The pan must not steal touches that start on the play/pause button.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    // v24: the play/pause exclusion is only for the capsule's own
    // pan/tap — never starve the two-finger entry of a touch (a
    // finger landing on the play/pause button must still count
    // towards the two fingers).
    if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]] &&
        [(UILongPressGestureRecognizer *)gestureRecognizer numberOfTouchesRequired] == 2) return YES;
    if ([touch.view isDescendantOfView:self.playPauseButton]) return NO;
    // v1.27 fix #16 (passthrough): the capsule's pan + tap now live
    // on the window, so they see EVERY touch in the window. Only
    // accept touches that begin inside the capsule's frame (by
    // location, not by touch.view — the touch was already forwarded
    // to the native mini player by then, so touch.view is the
    // accessory, not the capsule). Safari portrait only, and never
    // while a modal is up (the capsule is covered then; a drag on
    // the Now Playing sheet must never become a track change).
    if ([self.capsuleWindowPans containsObject:gestureRecognizer] ||
        [self.capsuleWindowTaps containsObject:gestureRecognizer]) {
        if (![[self readStyle] isEqualToString:kStyleSafari]) return NO;
        if (![self isPortraitInterface]) return NO;
        // v1.27 fix #17 (swipe recovery): a sheet that is already
        // dismissing no longer covers the capsule — but
        // presentedViewController stays non-nil for the whole
        // dismissal animation (~0.4s), and that window is exactly
        // when the owner's first swipe-up after coming back from
        // Now Playing was eaten. Treat "dismissing" as "not open"
        // for gestures only (a downward dismiss drag does nothing
        // in handleCapsulePan, so no swipe can leak from it). The
        // passthrough verify keeps the strict isNowPlayingOpen
        // test — a dismissing sheet must never be re-opened by
        // the fallback.
        UIViewController *presented = self.tabBarController.presentedViewController;
        // custom fix: the bar now stays resident above the full-screen
        // Now Playing cover, so capsule gestures (swipe track / swipe
        // up to explore) must keep working there. Other modals still
        // block them.
        if (presented && !presented.isBeingDismissed &&
            ![self isNowPlayingCoverPresentedInWindow:[self hostWindow]]) return NO;
        UIView *capsule = self.middleCapsule;
        UIWindow *window = touch.window ?: [self hostWindow];
        if (!capsule || !window) return NO;
        CGPoint p = [touch locationInView:window];
        CGRect f = [capsule convertRect:capsule.bounds toView:window];
        if (!CGRectContainsPoint(f, p)) return NO;
    }
    return YES;
}

/// v24: the two-finger long-press must survive other recognisers
/// beginning first. On beta3's rebuilt main pages the scroll view's
/// pan recognizer begins on unavoidable finger drift during the
/// 0.6s hold; with no delegate UIKit's default (no simultaneous
/// recognition) forces the long-press to fail before it ever fires
/// — which is why the entry worked on beta1 and did nothing on
/// beta3. Returning YES here lets it fire anyway. This only ever
/// applies to the two-finger entry (its numberOfTouchesRequired
/// identifies it); the capsule pan/tap keep the default NO.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]] &&
        [(UILongPressGestureRecognizer *)gestureRecognizer numberOfTouchesRequired] == 2) return YES;
    return NO;
}

#pragma mark - Capsule gestures and actions

/// Continuous drag on the middle capsule, mirroring the fork's
/// expandGesture: haptic the moment an upward drag crosses 28pt (once
/// per drag, re-armed if the finger slides back), lift follows the
/// finger (0.35x, max 20pt), commit on release only if still past the
/// threshold. Horizontal flick: next/previous with a slide transition.
/// v9: taps are NOT handled here any more — the dedicated
/// UITapGestureRecognizer (handleCapsuleTap:) owns them, because a
/// pan never begins on a tap that barely moves. v1.27 fix #16: the
/// tap recognizer is gone — the capsule's touches are forwarded to
/// the native mini player (passthrough), and the window tap only
/// detects the tap so the 0.4s verify can fall back. The pan now
/// lives on the window (same action, same thresholds).
- (void)handleCapsulePan:(UIPanGestureRecognizer *)pan {
    UIView *capsule = self.middleCapsule;
    if (!capsule) return;
    CGPoint translation = [pan translationInView:capsule];
    CGPoint velocity = [pan velocityInView:capsule];

    switch (pan.state) {
        case UIGestureRecognizerStateChanged: {
            CGFloat horizontal = translation.x;
            CGFloat vertical = translation.y;
            BOOL isHorizontal = fabs(horizontal) > fabs(vertical);
            if (!isHorizontal && vertical < 0) {
                // Upward drag: haptic at the commit threshold.
                if (vertical < -kSwipeCommitDistance && !self.swipeUpHapticFired) {
                    UIImpactFeedbackGenerator *gen =
                        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                    [gen prepare];
                    [gen impactOccurred];
                    self.swipeUpHapticFired = YES;
                } else if (vertical > -kSwipeCommitDistance) {
                    self.swipeUpHapticFired = NO;
                }
                // Damped lift, capped.
                CGFloat lift = MAX(vertical * kDragLiftFactor, -kDragLiftMax);
                self.barRow.transform = CGAffineTransformMakeTranslation(0, lift);
            } else if (isHorizontal) {
                // A drag that turns horizontal is not a swipe-up: drop lift.
                self.barRow.transform = CGAffineTransformIdentity;
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            CGFloat horizontal = translation.x;
            CGFloat vertical = translation.y;
            // Spring the row back to rest (also on commit; the tab change
            // makes the offset invisible there).
            [UIView animateWithDuration:0.35 delay:0
                 usingSpringWithDamping:0.82 initialSpringVelocity:0
                                options:0 animations:^{
                self.barRow.transform = CGAffineTransformIdentity;
            } completion:nil];
            self.swipeUpHapticFired = NO;

            if (pan.state == UIGestureRecognizerStateCancelled) return;

            // Predicted end, like the fork's predictedEndTranslation.
            CGFloat predictedX = horizontal + velocity.x * 0.2;
            CGFloat predictedY = vertical + velocity.y * 0.2;

            // Mostly-horizontal swipe: change track.
            if (fabs(horizontal) > fabs(vertical)) {
                if (horizontal < -kSwipeCommitDistance || predictedX < -kSwipePredictedDistance) {
                    [self swipeTrackLeft:YES];
                    return;
                }
                if (horizontal > kSwipeCommitDistance || predictedX > kSwipePredictedDistance) {
                    [self swipeTrackLeft:NO];
                    return;
                }
                // Small horizontal move: not a swipe — the dedicated
                // tap recognizer owns it (v9: the pan no longer
                // infers a tap from "moved < 10pt", because a pan
                // never begins on a tap that barely moves).
            } else {
                // Swipe up: commit only if still past the threshold when
                // the finger lifts; sliding back cancels the entry.
                if (vertical < -kSwipeCommitDistance || predictedY < -kSwipePredictedDistance) {
                    [self swipeUpToExplore];
                    return;
                }
            }
            break;
        }
        default:
            break;
    }
}

#pragma mark - Passthrough tap (v1.27 fix #16)

/// Is Now Playing open (a modal sheet presented from the tab bar
/// controller)? Same test as the verify line. Used by the window
/// recognizers' delegate (a covered capsule must never fire) and
/// by the passthrough fallback verify.
- (BOOL)isNowPlayingOpen {
    UITabBarController *tabs = self.tabBarController;
    return tabs && tabs.presentedViewController != nil;
}

/// CodaBarHostView.hitTest calls this for every touch that lands on
/// the host. Return the native mini-player graphics view when the
/// touch landed on the middle capsule (so the REAL touch goes to
/// the REAL mini player and SwiftUI's own tap handling opens Now
/// Playing), or nil to keep the normal hit. The play/pause button
/// keeps its own UIControl touches — never forwarded. The side
/// buttons are siblings of the capsule, never inside it, so they
/// are unaffected. Gated to Safari portrait: the capsule only
/// exists there, and in other styles the native mini player must
/// be tapped directly.
- (UIView *)passthroughTargetForHit:(UIView *)hit point:(CGPoint)point {
    if (!self.enabled || !self.tabBarController) return nil;
    // custom fix: Now Playing already open and the bar resident above
    // it — a capsule tap must not forward to the covered mini player.
    if ([self isNowPlayingCoverPresentedInWindow:[self hostWindow]]) return nil;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return nil;
    if (![self isPortraitInterface]) return nil;
    UIView *capsule = self.middleCapsule;
    if (!capsule || !capsule.window) return nil;
    if (self.playPauseButton && [hit isDescendantOfView:self.playPauseButton]) return nil;
    BOOL insideCapsule = (hit == capsule) || [hit isDescendantOfView:capsule];
    if (!insideCapsule) return nil;
    UIWindow *window = capsule.window;
    UIView *target = [self passthroughTargetViewInWindow:window];
    if (target) {
        [self diagLog:@"TAP passthrough %@ (%.0fx%.0f @y=%.0f) for capsule tap at (%.0f,%.0f)",
            NSStringFromClass([target class]), target.bounds.size.width, target.bounds.size.height,
            [target convertPoint:CGPointZero toView:window].y, point.x, point.y];
    } else {
        [self diagLog:@"TAP passthrough no target for capsule tap at (%.0f,%.0f)",
            point.x, point.y];
    }
    return target;
}

/// The native mini-player graphics view to forward capsule touches
/// to. Cached (weak) while it stays in the same window and still
/// passes the frame check — SwiftUI may rebuild the accessory, so
/// a detached or reshaped view is re-located. The check
/// (isNativeMiniPlayerGraphicsView) is frame-only, so it can never
/// return a tab button, a song row, or the plugin's own bar.
- (UIView *)passthroughTargetViewInWindow:(UIWindow *)window {
    if (!window) return nil;
    UIView *cached = self.passthroughTargetView;
    if (cached && cached.window == window &&
        [self isNativeMiniPlayerGraphicsView:cached inWindow:window]) return cached;
    self.passthroughTargetView = nil;
    UIView *acc = self.accessoryView;
    if (acc && acc.window == window) {
        if ([self isNativeMiniPlayerGraphicsView:acc inWindow:window]) {
            self.passthroughTargetView = acc;
            return acc;
        }
        UIView *g = [self findGraphicsViewInView:acc inWindow:window];
        if (g) { self.passthroughTargetView = g; return g; }
    }
    UIView *found = [self locateAccessoryInMainWindow];
    if (found && found.window == window) {
        if ([self isNativeMiniPlayerGraphicsView:found inWindow:window]) {
            self.passthroughTargetView = found;
            return found;
        }
        UIView *g = [self findGraphicsViewInView:found inWindow:window];
        if (g) { self.passthroughTargetView = g; return g; }
    }
    // v1.27 fix #17: the graphics view may be a sibling of the
    // located container, not a child — search the whole window.
    UIView *wide = [self findGraphicsViewInWindow:window];
    if (wide) { self.passthroughTargetView = wide; return wide; }
    return nil;
}

/// Depth-first search for a native mini-player graphics view inside
/// a subtree (the cached accessory is usually the container, not
/// the graphics view itself). Scroll-view subtrees are skipped
/// like every other locator — the accessory is never inside one.
- (UIView *)findGraphicsViewInView:(UIView *)view inWindow:(UIWindow *)window {
    if (!view || !window) return nil;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self isNativeMiniPlayerGraphicsView:sub inWindow:window]) return sub;
        UIView *deeper = [self findGraphicsViewInView:sub inWindow:window];
        if (deeper) return deeper;
    }
    return nil;
}

/// Window-wide search for the native mini-player graphics view
/// (fix #17). The container-based tiers assume the graphics view
/// lives INSIDE the located accessory container — on the 15 Pro
/// it does not (fix #16: the container is found at 351x48 @y=713
/// but the target lookup still reports "no target"), so the
/// graphics view is a sibling under the floating-bar container,
/// not a child. This tier searches the whole window with the
/// same frame-only check, so it is found either way. Same skips
/// as every other locator: scroll-view subtrees (song rows),
/// platters, plugin-owned views.
- (UIView *)findGraphicsViewInWindow:(UIWindow *)window {
    if (!window) return nil;
    for (UIView *sub in window.subviews) {
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isNativeMiniPlayerGraphicsView:sub inWindow:window]) return sub;
        UIView *deeper = [self findGraphicsViewInView:sub inWindow:window];
        if (deeper) return deeper;
    }
    return nil;
}

/// Is this view the accessory the OVERLAP variant leaves at its
/// real position, covered by the row that moved up to it — the
/// located container, the passthrough graphics view, or anything
/// inside either? The v17 bottom sweep and the v16 overlap
/// detector must skip it: it is alpha 1 BY DESIGN (clipped to
/// the capsule rect, covered by the capsule), so treating it as
/// "visible chrome to hide" or "overlap to re-apply" would undo
/// the clip every heartbeat. A stale twin (a different accessory
/// view) is NOT skipped — it is still detected and re-hidden.
/// The last clause covers a graphics view that is a sibling of
/// the container (fix #16 "no target"): it counts as positioned
/// when it passes the mini-player frame check and its centre is
/// inside the capsule's frame (the row moved up to overlap it).
- (BOOL)isPositionedAccessoryView:(UIView *)view {
    if (!view) return NO;
    if (view == self.accessoryView || view == self.passthroughTargetView) return YES;
    if (self.accessoryView && [view isDescendantOfView:self.accessoryView]) return YES;
    if (self.passthroughTargetView && [view isDescendantOfView:self.passthroughTargetView]) return YES;
    UIWindow *window = view.window;
    UIView *capsule = self.middleCapsule;
    if (window && capsule && capsule.window == window &&
        [self isNativeMiniPlayerGraphicsView:view inWindow:window]) {
        CGRect frame = [view convertRect:view.bounds toView:window];
        CGRect capsuleFrame = [capsule convertRect:capsule.bounds toView:window];
        CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        if (CGRectContainsPoint(capsuleFrame, center)) return YES;
    }
    return NO;
}

/// OVERLAP variant (v1.27): clip the native mini-player
/// accessory to the capsule rect WITHOUT moving it. Fix #17
/// moved the accessory DOWN to the capsule with a transform —
/// dead: the touch was delivered to the moved view but SwiftUI
/// ignored it (its gesture area follows SwiftUI layout
/// coordinates, not the UIKit transform; the owner's trace
/// build proved the same on her own phone — passthrough found
/// the graphics view at the tap point and the touch was
/// delivered, verify still nowPlaying=0). So the accessory
/// stays at its REAL layout position (identity transform,
/// alpha 1) and the ROW moves up to overlap it
/// (updateSafariRowOverlap, called first below so the mask is
/// computed from the capsule at its overlap position); the
/// passthrough then hands SwiftUI a real touch at the
/// accessory's real coordinates. Which view is clipped depends
/// on the structure, decided at runtime: if the graphics view
/// lives INSIDE the container, the container is clipped (the
/// graphics view follows, and its effective alpha follows the
/// container's); if it is a SIBLING, the graphics view is
/// clipped on its own (the container stays put at alpha 0,
/// invisible). Alpha is 1 — an alpha-0 touch is unproven, and
/// alpha 1 removes that unknown. The parts sticking out
/// sideways past the narrower capsule are clipped by a layer
/// mask to the capsule rect (a mask affects rendering only,
/// never touch delivery), so nothing of the native bar shows
/// beside the capsule. Idempotent: if the transform / alpha /
/// mask already match, it is a no-op (the 1s heartbeat calls
/// it every tick). SwiftUI may rebuild the accessory; the
/// heartbeat re-applies the clip within one tick. Never
/// touches the tab bar itself — the accessory and the tab bar
/// are siblings. Returns YES when the accessory is clipped.
/// When the capsule does not exist yet (cold start, bar row not
/// built), returns NO and the caller falls back to alpha 0.
- (BOOL)clipAccessoryToCapsule {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self clipAccessoryToCapsule]; });
        return NO;
    }
    if (!self.enabled || !self.tabBarController) return NO;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return NO;
    if (![self isPortraitInterface]) return NO;
    UIView *capsule = self.middleCapsule;
    UIWindow *window = capsule ? capsule.window : nil;
    if (!capsule || !window) return NO;
    [window layoutIfNeeded];
    UIView *acc = self.accessoryView;
    if (!acc || !acc.window) {
        acc = [self ensureAccessoryView];
        if (!acc || !acc.window) return NO;
    }
    // The capsule and the accessory must be in the same window —
    // convertRect: across windows is meaningless, and the barHost
    // lives in the host window while the accessory lives in
    // tabs.view (both are the key window in practice, but a
    // multi-window beta must never get a garbage transform).
    if (acc.window != window) return NO;
    // The touch target: the graphics view (found window-wide —
    // it may be a sibling of the container, fix #16 "no target").
    UIView *graphics = [self passthroughTargetViewInWindow:window];
    if (!graphics || !graphics.window) {
        // Throttled: the heartbeat calls this every second, and a
        // missing graphics view must not flood the ring log.
        static NSTimeInterval lastNoGraphicsLog = 0;
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (now - lastNoGraphicsLog > 5.0) {
            lastNoGraphicsLog = now;
            [self diagLog:@"TAP clip no graphics view (acc=%@)", NSStringFromClass([acc class])];
        }
        return NO;
    }
    // OVERLAP variant: position the row over the accessory FIRST,
    // so the mask below is computed from the capsule at its
    // overlap position (not the default bottom position, which
    // would give an empty mask rect and leave the accessory
    // unclipped). Idempotent — a no-op once the row is placed.
    [self updateSafariRowOverlap];
    BOOL insideContainer = [graphics isDescendantOfView:acc];
    UIView *mover = insideContainer ? acc : graphics;
    // OVERLAP variant: NO transform. The accessory stays at its
    // REAL layout position — fix #17 proved SwiftUI ignores a
    // touch on a transformed view (its gesture area follows
    // SwiftUI layout coordinates, not the UIKit transform). The
    // row moved up to overlap it instead (updateSafariRowOverlap
    // above), so the passthrough hands SwiftUI a real touch at
    // the accessory's real coordinates. Clear any stale
    // transform (e.g. from the fix-#17 build, if the dylib was
    // swapped without a relaunch — never expected, but a stale
    // transform would silently break the tap).
    CGRect capsuleFrame = [capsule convertRect:capsule.bounds toView:window];
    if (capsuleFrame.size.width <= 0 || capsuleFrame.size.height <= 0) return NO;
    BOOL changed = NO;
    if (!CGAffineTransformIsIdentity(mover.transform)) {
        mover.transform = CGAffineTransformIdentity;
        changed = YES;
    }
    if (mover.alpha != 1.0) { mover.alpha = 1.0; changed = YES; }
    // Mask rect: the capsule's frame in the mover's local
    // coordinates (no transform, so the conversion is direct),
    // clamped to the mover's bounds.
    CGRect maskRect = [capsule convertRect:capsule.bounds toView:mover];
    maskRect = CGRectIntersection(maskRect, mover.bounds);
    BOOL maskOK = NO;
    if (!CGRectIsEmpty(maskRect) && [mover.layer.mask isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *oldMask = (CAShapeLayer *)mover.layer.mask;
        if (oldMask.path) {
            CGRect oldRect = CGPathGetBoundingBox(oldMask.path);
            maskOK = (fabs(oldRect.origin.x - maskRect.origin.x) < 0.5 &&
                      fabs(oldRect.origin.y - maskRect.origin.y) < 0.5 &&
                      fabs(oldRect.size.width - maskRect.size.width) < 0.5 &&
                      fabs(oldRect.size.height - maskRect.size.height) < 0.5);
        }
    }
    if (!CGRectIsEmpty(maskRect) && !maskOK) {
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.path = [UIBezierPath bezierPathWithRect:maskRect].CGPath;
        mover.layer.mask = mask;
        changed = YES;
    }
    if (insideContainer) {
        // The graphics view follows the container — make sure it
        // carries no stale transform of its own (a previous
        // sibling-case clip) and no mask of its own.
        if (!CGAffineTransformIsIdentity(graphics.transform)) {
            graphics.transform = CGAffineTransformIdentity;
            changed = YES;
        }
        if (graphics.alpha != 1.0) { graphics.alpha = 1.0; changed = YES; }
        if (graphics.layer.mask) { graphics.layer.mask = nil; changed = YES; }
    } else {
        // Sibling case: the container is not the touch target —
        // leave it invisible in place (alpha 0, identity
        // transform, no mask) so it never shows at its original
        // position.
        if (!CGAffineTransformIsIdentity(acc.transform)) {
            acc.transform = CGAffineTransformIdentity;
            changed = YES;
        }
        if (acc.alpha != 0.0) { acc.alpha = 0.0; changed = YES; }
        if (acc.layer.mask) { acc.layer.mask = nil; changed = YES; }
    }
    if (!changed) return YES;
    [self diagLog:@"TAP accessory clipped %@ %@ alpha=1 mask=(%.0f,%.0f,%.0fx%.0f) (no move)",
        NSStringFromClass([mover class]),
        insideContainer ? @"(container, graphics inside)" : @"(graphics sibling)",
        maskRect.origin.x, maskRect.origin.y, maskRect.size.width, maskRect.size.height];
    return YES;
}

/// OVERLAP variant (v1.27): position the Safari row over the
/// native accessory at its REAL position, so a capsule tap is
/// forwarded to the accessory at its real coordinates and
/// SwiftUI accepts it. Fix #17 moved the ACCESSORY down to the
/// capsule with a transform — dead: the touch was delivered
/// but SwiftUI ignored it (its gesture area follows SwiftUI
/// layout coordinates, not the UIKit transform). This does the
/// opposite: the accessory is never moved (clipAccessoryToCapsule
/// only clips it), and the ROW moves up to it. Capsule centre =
/// accessory centre, from the accessory's frame found at
/// runtime (the cached accessoryView; the frame rules are the
/// same as the locator's, so it works on all phones — the
/// owner's is 378x48 @y=773, the 15 Pro's 351x48 @y=713). The
/// bottom area (where the tab bar was) stays empty — the
/// accepted look tradeoff. Called from the 1s heartbeat and
/// from clipAccessoryToCapsule (before its mask); idempotent,
/// logs only on change. Falls back to the default bottom
/// position (gap 0) when the accessory cannot be found, so the
/// row is still usable on cold start.
- (void)updateSafariRowOverlap {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateSafariRowOverlap]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    if (![self isPortraitInterface]) return;
    CodaBarHostView *host = self.barHost;
    UIView *capsule = self.middleCapsule;
    if (!host || !capsule || !capsule.window) return;
    UIWindow *window = capsule.window;
    CGFloat gap = 0;
    CGRect accFrame = CGRectZero;
    UIView *acc = self.accessoryView;
    if (acc && acc.window == window) {
        accFrame = [self untransformedFrameOfView:acc inContainer:window];
        if (accFrame.size.height >= 30.0 && accFrame.size.height <= 80.0 &&
            accFrame.size.width >= window.bounds.size.width * 0.5) {
            CGFloat rowBottom = CGRectGetMidY(accFrame) + kBarHeight / 2.0;
            gap = window.bounds.size.height - rowBottom;
            gap = MAX(gap, kBarBottomMin);
            gap = MIN(gap, window.bounds.size.height - kBarHeight - 1.0);
        } else {
            accFrame = CGRectZero;
        }
    }
    if (fabs(gap - self.lastOverlapGap) < 0.5) return;
    self.lastOverlapGap = gap;
    host.overlapBottomGap = gap;
    [host setNeedsLayout];
    [host layoutIfNeeded];
    if (gap > 0) {
        [self diagLog:@"ROW overlap acc %.0fx%.0f @y=%.0f gap=%.0f",
            accFrame.size.width, accFrame.size.height,
            accFrame.origin.y, gap];
    } else {
        [self diagLog:@"ROW overlap off (no accessory), default bottom"];
    }
}

/// Install the capsule's pan + tap on the window (one pair per live
/// window, like the two-finger entry — a window change is
/// recovered by the next call). The capsule itself owns no
/// recognizers any more (fix #16), so without these the swipes
/// would be dead. The delegate gates both to touches beginning
/// inside the capsule's frame (shouldReceiveTouch), so touches
/// anywhere else in the window never reach them. The pan keeps
/// the default cancelsTouchesInView=YES: a recognised swipe
/// cancels the touch already delivered to the accessory, so the
/// native mini player cannot also react to the drag. The tap has
/// cancelsTouchesInView=NO — it only DETECTS the tap for the
/// 0.4s verify/fallback and must never steal the accessory's
/// touch. The tap requires the pan to fail, so a drag never also
/// fires the tap fallback.
- (void)ensureCapsuleWindowRecognizers {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self ensureCapsuleWindowRecognizers]; });
        return;
    }
    if (!self.enabled) return;
    if (!self.capsuleWindowPans) self.capsuleWindowPans = [NSMutableSet set];
    if (!self.capsuleWindowTaps) self.capsuleWindowTaps = [NSMutableSet set];
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    NSMutableSet *deadPans = [NSMutableSet set];
    for (UIPanGestureRecognizer *gr in self.capsuleWindowPans) {
        if (!gr.view || ![windows containsObject:gr.view]) [deadPans addObject:gr];
    }
    [self.capsuleWindowPans minusSet:deadPans];
    NSMutableSet *deadTaps = [NSMutableSet set];
    for (UITapGestureRecognizer *gr in self.capsuleWindowTaps) {
        if (!gr.view || ![windows containsObject:gr.view]) [deadTaps addObject:gr];
    }
    [self.capsuleWindowTaps minusSet:deadTaps];
    for (UIWindow *window in windows) {
        if (!window) continue;
        UIPanGestureRecognizer *pan = nil;
        for (UIPanGestureRecognizer *gr in self.capsuleWindowPans) {
            if (gr.view == window) { pan = gr; break; }
        }
        UITapGestureRecognizer *tap = nil;
        for (UITapGestureRecognizer *gr in self.capsuleWindowTaps) {
            if (gr.view == window) { tap = gr; break; }
        }
        if (!pan) {
            pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsulePan:)];
            pan.delegate = self;
            [window addGestureRecognizer:pan];
            [self.capsuleWindowPans addObject:pan];
        }
        if (!tap) {
            tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCapsuleWindowTap:)];
            tap.delegate = self;
            tap.cancelsTouchesInView = NO;
            [tap requireGestureRecognizerToFail:pan];
            [window addGestureRecognizer:tap];
            [self.capsuleWindowTaps addObject:tap];
        }
    }
}

/// Window tap detector (fix #16): the capsule's tap was already
/// forwarded to the native mini player by hitTest, so this only
/// finds out whether it worked. On fire, wait 0.4s (long enough
/// for the sheet to present — presentedViewController is set
/// synchronously at presentation start) and verify: if Now
/// Playing is open, do nothing; if not, run the existing fallback
/// chain (openNowPlayingAtPoint: reveal → direct hit → tap
/// gesture → widest button → accessibility). That keeps the
/// owner's phone working through the accessibility route even if
/// the passthrough ever misses on it. A tap must never start
/// playback or change a track — the fallback only ever opens Now
/// Playing.
- (void)handleCapsuleWindowTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    if (![self isPortraitInterface]) return;
    if (self.passthroughFallbackPending) return;
    if (self.revealRetryPending) return;
    UIWindow *window = (UIWindow *)tap.view;
    if (![window isKindOfClass:[UIWindow class]]) window = [self hostWindow];
    if (!window) return;
    CGPoint pointInWindow = [tap locationInView:window];
    [self diagLog:@"TAP passthrough tap at (%.0f,%.0f) style=safari acc=%p",
        pointInWindow.x, pointInWindow.y, self.accessoryView];
    self.passthroughFallbackPending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.passthroughFallbackPending = NO;
        UITabBarController *tabs = strongSelf.tabBarController;
        if (!tabs) return;
        BOOL open = [strongSelf isNowPlayingOpen];
        UIViewController *top = [strongSelf topViewController];
        [strongSelf diagLog:@"TAP verify nowPlaying=%d top=%@ presented=%@",
            (int)open,
            top ? CodaShortClassName([top class]) : @"-",
            tabs.presentedViewController ? CodaShortClassName([tabs.presentedViewController class]) : @"-"];
        if (open) return;
        if (![[strongSelf readStyle] isEqualToString:kStyleSafari]) return;
        if (![strongSelf isPortraitInterface]) return;
        [strongSelf diagLog:@"TAP passthrough no open, fallback"];
        [strongSelf openNowPlayingAtPoint:pointInWindow];
    });
}

- (void)swipeUpToExplore {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    // custom fix: from the resident bar over Now Playing, swipe-up
    // leaves the player and lands on explore.
    [self dismissNowPlayingCoverIfNeeded];
    if (tabs.selectedIndex == 1) return;
    tabs.selectedIndex = 1;
    [self refreshTabButtons];
}

/// custom fix: dismiss the full-screen Now Playing cover if it is up,
/// so a side-button tap from the resident bar actually leaves the
/// player instead of switching tabs underneath it.
- (void)dismissNowPlayingCoverIfNeeded {
    UIWindow *window = [self hostWindow];
    if (![self isNowPlayingCoverPresentedInWindow:window]) return;
    UIViewController *top = [self topmostPresentedViewControllerInWindow:window];
    UIViewController *presenter = top.presentingViewController;
    if (presenter) [presenter dismissViewControllerAnimated:YES completion:nil];
    else [top dismissViewControllerAnimated:YES completion:nil];
}

/// Left swipe = next track, right swipe = previous (same as the fork).
- (void)swipeTrackLeft:(BOOL)left {
    UIImpactFeedbackGenerator *gen =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [gen prepare];
    [gen impactOccurred];
    // Remember the direction so the next track change slides that way.
    self.slideNext = left;
    self.slidePending = YES;
    [self performPlayerAction:left ? 2 : 1];
}

- (void)homeButtonTapped:(id)sender {
    [self selectTab:0];
}

- (void)libraryButtonTapped:(id)sender {
    [self selectTab:2];
}

- (void)selectTab:(NSInteger)index {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    // custom fix: side buttons stay resident over Now Playing; tapping
    // one exits the player to that tab.
    [self dismissNowPlayingCoverIfNeeded];
    if (tabs.selectedIndex == index) {
        // Reselect: pop to root, like the fork's popToRoot.
        UIViewController *vc = tabs.selectedViewController;
        if ([vc isKindOfClass:[UINavigationController class]]) {
            [(UINavigationController *)vc popToRootViewControllerAnimated:YES];
        }
    } else {
        tabs.selectedIndex = index;
    }
    [self refreshTabButtons];
}

- (void)playPauseTapped:(id)sender {
    [self performPlayerAction:0]; // toggle play/pause
}

/// action: 0 = toggle play/pause, 1 = previous, 2 = next.
/// Main thread only (PlayerService is @MainActor).
/// Playback control (v5 order): accessibility FIRST, direct-address
/// SECOND, nothing THIRD. The v4 order tried the direct address
/// first; if that address was wrong (a shape-matched symbol that
/// turned out to be data), the call crashed before the safe fallback
/// ever ran. Accessibility activates the real mini-player buttons —
/// pure public API, no address — so it can never crash on a wrong
/// address. The direct path only runs when its addresses have been
/// validated (see CodaResolvePlayerAddresses) and the singleton is
/// non-nil; if either fails, nothing is called.
- (void)performPlayerAction:(NSInteger)action {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self performPlayerAction:action]; });
        return;
    }
    // v1.27 fix #7: warm the Coda image lookup so the PLAY log can
    // name the image that was actually read (LiveContainer loads
    // Coda as a guest image, not image 0).
    (void)CodaCodaImageIndex();
    // v1.27: locate the accessory first (window-wide if needed) so
    // the accessibility-first path works even when the cached
    // accessoryView is nil — on other users' builds it was nil and
    // both the swipe and the tap died there.
    [self ensureAccessoryView];
    BOOL done = [self activateAccessoryButtonForAction:action];
    NSString *route = nil;
    if (done) {
        route = @"acc";
    } else if (CodaResolvePlayerAddresses()) {
        id svc = CodaPlayerServiceInstance();
        // v1.27 crash fix #2 — breadcrumb first (see
        // writePlayerCallBreadcrumbWithAction:): if this call
        // crashes, the in-memory log is lost, but the next launch
        // logs what was attempted.
        [self writePlayerCallBreadcrumbWithAction:action service:svc];
        if (svc) {
            if (action == 0) {
                CodaPlayerCallVoid(gPlayerToggleAddr, svc);
            } else if (action == 1) {
                CodaPlayerCallVoid(gPlayerPreviousAddr, svc);
            } else {
                CodaPlayerCallBool(gPlayerAdvanceNextAddr, svc, YES);
            }
            done = YES;
            route = @"direct";
        }
    }
    // v1.27: log which route ran (act 0 = play/pause, 1 = right
    // swipe / previous, 2 = left swipe / next), whether the
    // accessory was located, whether the direct path is available,
    // and the app build — so a "none" on someone else's Coda
    // version can be told apart from a broken path on the owner's
    // build. The direct path itself is unchanged: build-15
    // hard-coded addresses are never used on any other build.
    NSString *dir = (action == 2) ? @"L(next)" : (action == 1) ? @"R(prev)" : @"toggle";
    [self diagLog:@"PLAY act=%ld dir=%@ route=%@ acc=%@ direct=%d ver=%@ resolve=%@ img=%s",
        (long)action, dir, route ?: @"none",
        self.accessoryView ? @"Y" : @"N", (int)gDirectPlaybackAvailable,
        [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"?",
        gPlayerResolveFailReason ?: @"ok", gCodaImageDesc];
    // If neither route worked, do nothing — never call an unverified
    // address. Let Now Playing info catch up, then refresh the display.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refreshNowPlaying]; });
}

/// Open Now Playing (tap on the middle capsule). The fork flips
/// PlayerService.showNowPlaying, a Swift property with no ObjC-visible
/// setter — and the binary has no setter symbol for it (it was
/// inlined; only the getter $s...showNowPlayingSbvg exists), so the
/// dylib cannot call it directly. Instead, v7 triggers the app's OWN
/// track-summary control, four routes in order, each verified before
/// it acts — so a tap opens Now Playing whenever the accessory is
/// there, and never crashes:
///  0. reveal and trigger (main route, v8): briefly restore the
///     native UI in place (unhide the tab bar, accessory alpha 1,
///     capsule hidden), locate the accessory FRESH, hit-test it
///     with UIKit's real hitTest, press the UIControl / fire the
///     tap gesture / activate the widest button, and restore
///     everything synchronously in the same run-loop turn (no
///     redraw in between, so the tab bar never visibly flashes).
///     This route does not depend on the accessory having been
///     found earlier.
///  1. hit-test (v7): the accessory is kept IN PLACE in Safari
///     mode (alpha 0, never translated off-screen), so its
///     track-name button is still on screen; the tap point is
///     hit-tested in accessory coordinates with the plugin's own
///     frame walk (manualHitTestInView: — UIKit's hitTest returns
///     nil for alpha < 0.01). The UIControl found there is pressed
///     — the app's own trackSummaryTapped path. No string matching,
///     no address call.
///  2. tap gesture: fire a UITapGestureRecognizer on the accessory
///     (if the track area is an onTapGesture, not a Button), through
///     its target-action under @try/@catch — a private-layout
///     mismatch is swallowed, never a crash.
///  3. accessibility, positional: the widest button in the accessory
///     is the track summary (cover + title span most of the width;
///     transport buttons are ~36pt) — activate it.
///  4. accessibility, hint/label: the v5 match (hint "打开正在播放"
///     or label == track title).
/// v5 only had route 4, and the official app's hint/label did not
/// match it, so the tap did nothing. v6's route 1 hit-tested an
/// accessory that had been translated 2000pt off-screen, so UIKit's
/// hitTest never landed on it. v7's route 1 keeps the accessory in
/// place and walks frames itself, so it can actually reach the
/// button — but it still depends on ensureAccessoryView having
/// located the accessory, and on the track area containing a
/// UIControl. v8's route 0 removes both dependencies by revealing
/// the native UI first.
///  v9 (self-check — see the v9 header note): the tap was never
///  DETECTED, so all of the above was moot. The capsule now has a
///  dedicated UITapGestureRecognizer (handleCapsuleTap:) that calls
///  openNowPlayingAtPoint: with the tap's window point. v1.27 fix
///  #16: that recognizer is gone — the capsule's touches are
///  forwarded to the native mini player (passthrough), and this
///  method is now only the FALLBACK, called by the window tap's
///  0.4s verify when the passthrough did not open Now Playing.
///  Route 0 below is reworked to hit-test the WINDOW at the accessory's
///  track-summary point (converted to window coordinates) with
///  UIKit's real hitTest — the real front-to-back order — instead
///  of hit-testing the accessory's own subtree. The older routes
///  remain as fallbacks.
- (void)openNowPlayingAtPoint:(CGPoint)pointInWindow {
    // v1.26 (eighth pass, diagnostic only): the routes and their
    // order are v1.25 exactly — only the outcome is logged (which
    // route fired, or all routes failed + bottom-zone dump), plus
    // a 0.35s verify line saying whether Now Playing opened.
    NSString *route = nil;
    if ([self openNowPlayingViaRevealAtPoint:pointInWindow]) route = @"reveal";
    else if (self.revealRetryPending) {
        // v1.27 (third pass): a delayed reveal retry is in flight
        // (tab bar still visible). The retry logs TAP OK / FAILED
        // itself — the other routes need the accessory too, so
        // skip them, and do not log FAILED yet.
        [self diagLog:@"TAP reveal retry pending"];
        return;
    }
    else if ([self openNowPlayingViaHitTest]) route = @"route1";
    else if ([self openNowPlayingViaTapGesture]) route = @"route2";
    else if ([self openNowPlayingViaWidestAccessoryButton]) route = @"route3";
    else {
        // TRACE BUILD: the tap chain's accessibility step is disabled
        // (kTraceDisableTapAccessibility) — do not find/activate the
        // track element (route 4, title-match).
        if (kTraceDisableTapAccessibility) {
            [self diagLog:@"TAP acc route disabled (trace build)"];
        } else {
            id target = [self findNowPlayingTrackElement];
            if (target && [target respondsToSelector:@selector(accessibilityActivate)]) {
                [target accessibilityActivate];
                route = @"route4";
            }
        }
    }
    if (route) {
        [self diagLog:@"TAP OK via %@", route];
        [self scheduleNowPlayingVerify];
    } else {
        [self diagLog:@"TAP all routes FAILED"];
        [self diagLogBottomZoneDump];
    }
}

/// v1.27: main-window accessory search. Tries the content tier,
/// then the geometry tier. The plugin's own bar row is excluded
/// by the locators themselves (isPluginOwnedView), so this can
/// never return the capsule row as the accessory. Trigger points
/// are always computed from the returned accessory's own frame —
/// never hard-coded coordinates (windows are 414 / 420 / 440pt
/// wide on different devices).
/// v1.27 crash fix: only the main window is searched (the window
/// holding tabs.view, else the key window). The first version of
/// this searched EVERY window, so a view from a keyboard/system
/// window could be returned as the "accessory" and then pressed
/// / activated by the tap/swipe paths. The native accessory
/// lives in the main window's tab-bar area; it is never in
/// another window.
- (UIView *)locateAccessoryInMainWindow {
    UITabBarController *tabs = self.tabBarController;
    UIWindow *window = tabs.view.window ?: [self keyWindow];
    if (!window) return nil;
    UIView *found = [self locateAccessoryInView:window];
    if (found) return found;
    found = [self locateAccessoryByGeometryInView:window];
    if (found) return found;
    // v1.27 (third pass): structural tier — find the accessory by
    // WHERE it lives, not by what it contains. After Now Playing
    // is dismissed, SwiftUI may re-add the accessory before its
    // content/controls are populated, so the content tier (needs
    // cover/label) and the geometry tier (needs a UIControl/tap
    // gesture) both miss it even though it is on screen and
    // playing. The iOS 26 tab bar's bottom accessory is hosted
    // in _UIFloatingBarContainerView (its SwiftUI hosting view is
    // FloatingBarHostingView) — both are in the user's DUMP.
    return [self locateAccessoryInFloatingBar:window];
}

/// v1.27 fix #5: frame-only accessory locate, window-wide. The
/// SwiftUI-drawn mini player (_UIGraphicsView, 378x52 just above
/// the tab bar on the owner's 420pt window) has no UIKit cover or
/// label (content tier misses it) and no UIControl or tap gesture
/// (geometry + relaxed tiers miss it), and it may not live inside
/// the floating-bar container (structural tier misses it) — so
/// every tier misses a view that is on screen and playing. This
/// tier matches on frame alone: bottom edge just above the tab
/// bar top (within 24pt), height 30–80pt, width >= 50% of the
/// window. Excludes the plugin's own bar, platters, scroll-view
/// subtrees (list cells), the tab bar itself, and any view whose
/// subtree contains a UITabBar (a wrapper around both accessory
/// and tab bar must never be returned). Bounded (3000 visits)
/// like the v17 sweep. Used only by the tap-reveal locate path
/// (via locateAccessoryInFloatingBar) and the ACC diagnostic —
/// never by playback control, so a wrong return can only make a
/// tap do nothing, never change a track.
- (UIView *)locateAccessoryByFrameInWindow:(UIWindow *)window {
    if (!window || window.bounds.size.height <= 0) return nil;
    UITabBarController *tabs = self.tabBarController;
    CGFloat tabBarTop = 0;
    if (tabs && tabs.tabBar) {
        CGRect f = [tabs.tabBar convertRect:tabs.tabBar.bounds toView:window];
        if (f.size.height > 0) tabBarTop = CGRectGetMinY(f);
    }
    if (tabBarTop <= 0) tabBarTop = window.bounds.size.height - 83.0;
    NSInteger remaining = 3000;
    return [self locateAccessoryByFrameFromView:window topContainer:window tabBarTop:tabBarTop remaining:&remaining];
}

- (UIView *)locateAccessoryByFrameFromView:(UIView *)view topContainer:(UIView *)topContainer tabBarTop:(CGFloat)tabBarTop remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return nil;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0) break;
        (*remaining)--;
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([sub isKindOfClass:[UITabBar class]]) continue;
        CGRect frame = [self untransformedFrameOfView:sub inContainer:topContainer];
        CGFloat bottomGap = tabBarTop - CGRectGetMaxY(frame);
        if (bottomGap >= -1.0 && bottomGap <= 24.0 &&
            frame.size.height >= 30.0 && frame.size.height <= 80.0 &&
            frame.size.width >= topContainer.bounds.size.width * 0.5 &&
            ![self diagSubtreeContainsTabBar:sub]) {
            return sub;
        }
        UIView *deeper = [self locateAccessoryByFrameFromView:sub topContainer:topContainer tabBarTop:tabBarTop remaining:remaining];
        if (deeper) return deeper;
    }
    return nil;
}

/// v1.27 fix #5: is this view the native SwiftUI-drawn mini
/// player? Class is a SwiftUI graphics view, frame is the
/// mini-player's frame (wide, ~52pt tall, bottom edge just above
/// the tab bar top), and it is not the plugin's own bar. Used to
/// gate the accessibility activation in the direct-hit route —
/// only a view that passes this check is ever activated, so a tap
/// can never press a tab button, a song row, or the plugin's own
/// capsule. (Tab chrome / scroll-view / plugin-owned ancestors
/// are already excluded by the caller's forbidden check.)
- (BOOL)isNativeMiniPlayerGraphicsView:(UIView *)view inWindow:(UIWindow *)window {
    if (!view || !window) return NO;
    NSString *name = NSStringFromClass([view class]);
    if (![name containsString:@"_UIGraphicsView"]) return NO;
    if ([self isPluginOwnedView:view]) return NO;
    CGRect frame = [view convertRect:view.bounds toView:window];
    if (frame.size.width < window.bounds.size.width * 0.5) return NO;
    if (frame.size.height < 30.0 || frame.size.height > 80.0) return NO;
    UITabBarController *tabs = self.tabBarController;
    CGFloat tabBarTop = 0;
    if (tabs && tabs.tabBar) {
        CGRect f = [tabs.tabBar convertRect:tabs.tabBar.bounds toView:window];
        if (f.size.height > 0) tabBarTop = CGRectGetMinY(f);
    }
    if (tabBarTop <= 0) tabBarTop = window.bounds.size.height - 83.0;
    CGFloat bottomGap = tabBarTop - CGRectGetMaxY(frame);
    if (bottomGap >= -1.0 && bottomGap <= 24.0) return YES;
    // OVERLAP variant (v1.27): the capsule now overlaps the
    // accessory at its real position (the row moved up to it),
    // so a graphics view centred on the capsule is the native
    // mini player at its real coordinates — accept it when its
    // centre lies inside the capsule's frame. (The capsule is
    // plugin-owned and excluded above, and song rows live in
    // scroll views, so no other _UIGraphicsView of this size can
    // pass here.)
    UIView *capsule = self.middleCapsule;
    if (capsule && capsule.window == window) {
        CGRect capsuleFrame = [capsule convertRect:capsule.bounds toView:window];
        CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        if (CGRectContainsPoint(capsuleFrame, center)) return YES;
    }
    return NO;
}

/// v1.27 (third pass): structural accessory locate. Find the
/// iOS 26 floating-bar container in the window, then the
/// bottom-anchored bar inside it. Frame rules only — no content
/// or tappability requirement (that is the point: an accessory
/// that SwiftUI has re-added but not yet populated still has
/// the mini-player's frame). Any view whose subtree contains a
/// UITabBar is rejected (a wrapper around both accessory and
/// tab bar must never be returned — the fifth v1.26 redo
/// pressed Explore that way).
- (UIView *)locateAccessoryInFloatingBar:(UIWindow *)window {
    if (!window) return nil;
    UIView *barContainer = [self findViewWithClassSubstring:@"FloatingBarContainerView" inView:window];
    if (!barContainer) barContainer = [self findViewWithClassSubstring:@"FloatingBarHostingView" inView:window];
    if (barContainer) {
        UIView *found = [self findBottomAnchoredBarInView:barContainer topContainer:window];
        if (found) return found;
    }
    // v1.27 fix #5: the SwiftUI-drawn mini player (_UIGraphicsView)
    // may not live inside the floating-bar container at all — the
    // 14:46 log proved the structural tier above returns nil while
    // the direct-hit probe finds it at 378x52 just above the tab
    // bar. Fall back to a frame-only, window-wide search (no
    // content / tappability requirement — that is the point). The
    // find is logged so the ACC struct= column reports it.
    UIView *frameFound = [self locateAccessoryByFrameInWindow:window];
    if (frameFound) {
        [self diagLog:@"ACC frame-tier found %@ %.0fx%.0f @y=%.0f",
            NSStringFromClass([frameFound class]), frameFound.bounds.size.width,
            frameFound.bounds.size.height, [frameFound convertPoint:CGPointZero toView:window].y];
    }
    return frameFound;
}

/// Recursive class-name search (substring match — the hosting
/// view's class is a mangled Swift generic). Skips scroll-view
/// subtrees like every other locator.
- (UIView *)findViewWithClassSubstring:(NSString *)sub inView:(UIView *)view {
    if (!view || sub.length == 0) return nil;
    for (UIView *s in view.subviews) {
        if ([s isKindOfClass:[UIScrollView class]]) continue;
        if ([NSStringFromClass([s class]) containsString:sub]) return s;
        UIView *deeper = [self findViewWithClassSubstring:sub inView:s];
        if (deeper) return deeper;
    }
    return nil;
}

/// Recursive structural search inside the floating-bar container:
/// first bottom-anchored bar (same frame rules as the diagnostic
/// relaxed tier, via diagViewLooksLikeAccessoryRelaxedGeometry),
/// rejecting full-screen containers, the tab bar itself, platters,
/// plugin-owned views, scroll-view subtrees, and any view whose
/// subtree contains a UITabBar.
- (UIView *)findBottomAnchoredBarInView:(UIView *)view topContainer:(UIView *)topContainer {
    for (UIView *sub in view.subviews) {
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([sub isKindOfClass:[UITabBar class]]) continue;
        if ([self diagViewLooksLikeAccessoryRelaxedGeometry:sub inContainer:topContainer] &&
            ![self diagSubtreeContainsTabBar:sub]) return sub;
        UIView *deeper = [self findBottomAnchoredBarInView:sub topContainer:topContainer];
        if (deeper) return deeper;
    }
    return nil;
}

/// The located accessory, re-locating it if it was never found (the
/// accessory may appear after Safari style was first applied, and in
/// original/scrollCollapse hideAccessory never ran, so accessoryView
/// can be nil even though the accessory is on screen).
- (UIView *)ensureAccessoryView {
    UIView *acc = self.accessoryView;
    if (acc && acc.window) return acc;
    UITabBarController *tabs = self.tabBarController;
    if (tabs && tabs.view) {
        UIView *found = [self locateAccessoryInView:tabs.view];
        if (!found) found = [self locateAccessoryByGeometryInView:tabs.view];
        if (found) {
            self.accessoryView = found;
            [self writeAccessoryBreadcrumb:found];
            return found;
        }
    }
    // v1.27: the accessory may live outside tabs.view (another
    // container in the main window, or nested in the tab bar).
    // Search the main window, plugin views excluded — a stale
    // nil here used to kill every tap route and every swipe's
    // accessibility path.
    UIView *winFound = [self locateAccessoryInMainWindow];
    if (winFound) {
        self.accessoryView = winFound;
        [self writeAccessoryBreadcrumb:winFound];
        [self diagLog:@"ACC located via window: %@ %.0fx%.0f",
            NSStringFromClass([winFound class]),
            winFound.bounds.size.width, winFound.bounds.size.height];
        return winFound;
    }
    return nil;
}

/// Manual hit-test that ignores alpha (v7): UIKit's hitTest returns
/// nil for alpha < 0.01, and the accessory is alpha 0 in Safari mode,
/// so the plugin walks the subtree by frames itself. Skips hidden
/// views; ignores alpha and userInteractionEnabled (SwiftUI
/// containers often have interaction disabled while the real button
/// inside has it enabled). Returns the deepest view containing the
/// point, or nil. `point` is in `view`'s own coordinate space.
- (UIView *)manualHitTestInView:(UIView *)view point:(CGPoint)point {
    if (!view) return nil;
    // Front-to-back: the last subview is frontmost.
    NSArray<UIView *> *subs = view.subviews;
    for (NSInteger i = (NSInteger)subs.count - 1; i >= 0; i--) {
        UIView *sub = subs[(NSUInteger)i];
        if (sub.hidden) continue;
        CGPoint p = [view convertPoint:point toView:sub];
        if (CGRectContainsPoint(sub.bounds, p)) {
            UIView *deeper = [self manualHitTestInView:sub point:p];
            return deeper ?: sub;
        }
    }
    return nil;
}

/// Route 0 (v9, main route): REVEAL AND WINDOW HIT-TEST. On tap it
/// briefly restores the native UI in place (unhides the tab bar,
/// sets the accessory alpha back to 1, hides the plugin's own
/// capsule), forces layout, then locates the accessory FRESH and
/// hit-tests the WINDOW at the accessory's track-summary point
/// with UIKit's real hitTest (which works now that alpha is 1 and
/// the capsule is out of the way), presses the UIControl / fires
/// the tap gesture / activates the widest button, and restores
/// everything synchronously in the same run-loop turn — no redraw
/// happens in between, so the tab bar never visibly flashes.
/// Hit-testing the WINDOW (not the accessory's own subtree) is
/// the v9 change: it respects the real front-to-back order, so
/// the hit lands on the app's own track button even when the
/// accessory's subtree walk would miss it. The point used is the
/// user's own tap point when it falls inside the accessory,
/// otherwise the accessory's 25%-width track-summary point. If
/// the trigger opens Now Playing, the sheet covers the restored
/// UI (v11: the capsule is never hidden, it just sits underneath
/// the sheet, and the dismissal transition shrinks it back).
/// Every path restores the plugin's UI, success or failure,
/// so a failed attempt leaves Safari mode exactly as it was.
- (BOOL)openNowPlayingViaRevealAtPoint:(CGPoint)pointInWindow {
    UITabBarController *tabs = self.tabBarController;
    UIWindow *window = tabs.view.window;
    if (!tabs || !tabs.view || !window) return NO;

    // v1.27 (third pass): a delayed retry is already in flight (a
    // second tap inside the 0.15s window) — it owns the tab-bar
    // restore; do not start another and do not touch the tab bar.
    if (self.revealRetryPending) return NO;

    // Save the plugin's UI state so every path can restore it.
    BOOL tabBarWasHidden = CodaIsTabBarHidden(tabs);
    CGFloat accessoryAlpha = self.accessoryView ? self.accessoryView.alpha : -1;
    BOOL accessoryWasHidden = self.accessoryView ? self.accessoryView.hidden : NO;
    BOOL capsuleWasHidden = self.barHost ? self.barHost.hidden : NO;

    // Reveal: unhide the tab bar (the accessory may only exist in
    // the hierarchy while the tab bar is shown), make the
    // accessory visible, and get the plugin's capsule out of the
    // hit-test path.
    CodaSetTabBarHidden(tabs, NO);
    if (self.accessoryView) {
        self.accessoryView.hidden = NO;
        self.accessoryView.alpha = 1.0;
    }
    if (self.barHost) self.barHost.hidden = YES;
    [tabs.view layoutIfNeeded];

    // Locate the accessory FRESH (it may have re-appeared with the
    // tab bar) and hit-test the WINDOW at its track-summary point.
    BOOL triggered = NO;
    UIView *accessory = [self locateAccessoryInView:tabs.view];
    if (!accessory) {
        // v18: cold start, nothing has played yet — the accessory
        // is an empty bar (no cover, no title), so the content
        // check above fails. Fall back to geometry + tappability
        // only; the track area is still tappable even with no
        // content, and that is what the tap has to trigger.
        accessory = [self locateAccessoryByGeometryInView:tabs.view];
    }
    if (!accessory) {
        // v1.27: the accessory may live outside tabs.view — search
        // the main window (plugin views excluded, so the plugin's
        // own capsule row can never be returned here). The
        // 2026-12-11 logs proved the narrow locate misses it on
        // several devices while a main-window search reaches it.
        accessory = [self locateAccessoryInMainWindow];
        if (accessory) {
            [self diagLog:@"TAP reveal acc via window: %@ %.0fx%.0f",
                NSStringFromClass([accessory class]),
                accessory.bounds.size.width, accessory.bounds.size.height];
        }
    }
    if (accessory) {
        triggered = [self triggerAccessory:accessory atPoint:pointInWindow inWindow:window];
        // Restore synchronously, before the next redraw: the tab
        // bar never visibly flashes, and Safari mode is exactly
        // as it was. (If Now Playing opened, the sheet covers the
        // restored UI anyway — v11: the capsule stays underneath
        // it, never hidden, and the dismissal transition shrinks
        // it back.)
        [self restoreAfterRevealWithTabs:tabs tabBarWasHidden:tabBarWasHidden accessoryAlpha:accessoryAlpha accessoryWasHidden:accessoryWasHidden capsuleWasHidden:capsuleWasHidden];
        return triggered;
    }

    // v1.27 fix #4: the locate found nothing on any tier — do NOT
    // add another search tier (the 14:09 log proved the accessory
    // is either absent or unrecognisable after dismissal).
    // Instead, hit-test the window directly at the tap point and
    // just above the tab bar and press whatever UIControl is
    // actually under the finger (tab chrome / list cells / the
    // plugin's own bar are skipped inside that route). If that
    // also fails, ask the app to re-render the playback
    // presentation (refreshPlaybackPresentation — clock + lyrics
    // only, no playback change) and let the 0.15s retry below
    // re-locate: SwiftUI may rebuild the accessory on the next
    // render pass.
    if ([self openNowPlayingViaDirectHitTestAtPoint:pointInWindow inWindow:window]) {
        [self restoreAfterRevealWithTabs:tabs tabBarWasHidden:tabBarWasHidden accessoryAlpha:accessoryAlpha accessoryWasHidden:accessoryWasHidden capsuleWasHidden:capsuleWasHidden];
        return YES;
    }
    if ([self refreshPlaybackPresentationForReveal]) {
        [self diagLog:@"TAP refresh presentation called"];
    } else {
        [self diagLog:@"TAP refresh presentation unavailable"];
    }

    // v1.27 (third pass): the sync locate found nothing on any
    // tier. The accessory may only be re-added / re-populated by
    // SwiftUI on the next run-loop turn after the tab bar became
    // visible — layoutIfNeeded above only does UIKit layout, it
    // does not run SwiftUI's render pass. Keep the tab bar
    // visible and retry once after 0.15s; the retry owns the
    // restore. This is NOT the v1.26 fourth redo's async retry:
    // that one used the diagnostic relaxed locator, which found
    // a tall wrapper containing both accessory and tab bar and
    // pressed Explore. This retry uses only the strict tiers +
    // the floating-bar structural tier above, and the structural
    // tier rejects any view whose subtree contains a UITabBar —
    // so it can never press a tab button. v1.27 fix #4: the retry
    // also tries the direct window hit-test (after the refresh
    // call in the sync path), with the same tab-chrome / scroll
    // view / plugin-bar guards, so a re-rendered but still
    // unrecognisable accessory can still be pressed.
    self.revealRetryPending = YES;
    __weak CodaTweakManager *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong CodaTweakManager *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.revealRetryPending) return;
        strongSelf.revealRetryPending = NO;
        UITabBarController *retryTabs = strongSelf.tabBarController;
        UIWindow *retryWindow = retryTabs.view.window;
        if (!retryTabs || !retryTabs.view || !retryWindow) {
            [strongSelf diagLog:@"TAP reveal retry aborted (no window)"];
            return;
        }
        if (![[strongSelf readStyle] isEqualToString:kStyleSafari] || ![strongSelf isPortraitInterface]) {
            // Style / orientation changed mid-wait — the
            // style-switch path already restores the stock bar;
            // do not touch the tab bar here.
            [strongSelf diagLog:@"TAP reveal retry aborted (style changed)"];
            return;
        }
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
            [strongSelf restoreAfterRevealWithTabs:retryTabs tabBarWasHidden:tabBarWasHidden accessoryAlpha:accessoryAlpha accessoryWasHidden:accessoryWasHidden capsuleWasHidden:capsuleWasHidden];
            [strongSelf diagLog:@"TAP reveal retry aborted (background)"];
            return;
        }
        // v1.27 fix #5: re-hide the capsule before probing. The
        // 1s heartbeat / Now Playing timer can unhide it during
        // the 0.15s wait (refreshBarVisibility sets hidden = NO);
        // the 14:46 log proved the retry's probes then hit the
        // plugin's own CodaMarqueeLabel / CodaBarHostView instead
        // of the native accessory. (refreshBarVisibility is also
        // guarded on revealRetryPending now, so this is belt and
        // braces — and it covers any other path that unhid it.)
        if (strongSelf.barHost) strongSelf.barHost.hidden = YES;
        UIView *retryAccessory = [strongSelf locateAccessoryInView:retryTabs.view];
        if (!retryAccessory) retryAccessory = [strongSelf locateAccessoryByGeometryInView:retryTabs.view];
        if (!retryAccessory) retryAccessory = [strongSelf locateAccessoryInMainWindow];
        BOOL retryTriggered = NO;
        if (retryAccessory) {
            [strongSelf diagLog:@"TAP reveal retry found acc: %@ %.0fx%.0f",
                NSStringFromClass([retryAccessory class]),
                retryAccessory.bounds.size.width, retryAccessory.bounds.size.height];
            retryTriggered = [strongSelf triggerAccessory:retryAccessory atPoint:pointInWindow inWindow:retryWindow];
        } else if ([strongSelf openNowPlayingViaDirectHitTestAtPoint:pointInWindow inWindow:retryWindow]) {
            // v1.27 fix #4: the refresh call in the sync path may
            // have re-rendered the accessory by now — press
            // whatever is actually under the finger, even though
            // the locator still cannot recognise it.
            retryTriggered = YES;
        }
        [strongSelf restoreAfterRevealWithTabs:retryTabs tabBarWasHidden:tabBarWasHidden accessoryAlpha:accessoryAlpha accessoryWasHidden:accessoryWasHidden capsuleWasHidden:capsuleWasHidden];
        if (retryTriggered) {
            [strongSelf diagLog:@"TAP OK via reveal-retry"];
            [strongSelf scheduleNowPlayingVerify];
        } else {
            [strongSelf diagLog:@"TAP reveal retry FAILED"];
            [strongSelf diagLogBottomZoneDump];
        }
    });
    // Do NOT restore here — the retry owns the restore.
    return NO;
}

/// Trigger a located accessory: window hit-test at its
/// track-summary point, walk up to a UIControl and press it;
/// else fire a tap gesture in its subtree; else activate its
/// widest button. Extracted from openNowPlayingViaRevealAtPoint
/// (v1.27 third pass) so the delayed retry uses the exact same
/// trigger — no drift between the two paths. Sets
/// self.accessoryView first (the widest-button route reads it).
- (BOOL)triggerAccessory:(UIView *)accessory atPoint:(CGPoint)pointInWindow inWindow:(UIWindow *)window {
    if (!accessory || !window) return NO;
    self.accessoryView = accessory;
    accessory.hidden = NO;
    accessory.alpha = 1.0;
    CGFloat w = accessory.bounds.size.width;
    CGFloat h = accessory.bounds.size.height;
    if (w <= 0 || h <= 0) return NO;
    // The user's own tap point when it falls inside the
    // accessory; otherwise the 25%-width track-summary point
    // (the capsule sits lower than the accessory once the tab
    // bar is back, so the tap point is usually outside it —
    // the 25% point is the safe one).
    CGPoint trackPoint = [accessory convertPoint:CGPointMake(w * 0.25, h * 0.5) toView:window];
    CGPoint tapInAccessory = [window convertPoint:pointInWindow toView:accessory];
    if (tapInAccessory.x > 0 && tapInAccessory.x < w * 0.7 &&
        tapInAccessory.y > 0 && tapInAccessory.y < h) {
        trackPoint = pointInWindow;
    }
    BOOL triggered = NO;
    UIView *hit = [window hitTest:trackPoint withEvent:nil];
    // Walk up to the nearest UIControl and press it.
    UIView *v = hit;
    while (v && v != window) {
        if ([v isKindOfClass:[UIControl class]]) {
            UIControl *control = (UIControl *)v;
            if (control.enabled) {
                [control sendActionsForControlEvents:UIControlEventTouchUpInside];
                triggered = YES;
            }
            break;
        }
        v = v.superview;
    }
    if (!triggered) triggered = [self fireTapGestureInView:accessory];
    // v1.27 fix #5: the SwiftUI-drawn accessory has no UIKit
    // button or tap gesture, so the two lines above miss it.
    // Activate its accessibility element instead (public API).
    if (!triggered) triggered = [self activateAccessoryViaAccessibility:accessory inWindow:window];
    if (!triggered) triggered = [self openNowPlayingViaWidestAccessoryButton];
    return triggered;
}

/// Restore the plugin's UI after a reveal attempt (sync or
/// delayed retry): re-hide the tab bar if it was hidden, put
/// the accessory back to its saved hidden/alpha, unhide the
/// capsule. Extracted (v1.27 third pass) so both paths restore
/// identically.
- (void)restoreAfterRevealWithTabs:(UITabBarController *)tabs
                  tabBarWasHidden:(BOOL)tabBarWasHidden
                   accessoryAlpha:(CGFloat)accessoryAlpha
                 accessoryWasHidden:(BOOL)accessoryWasHidden
                   capsuleWasHidden:(BOOL)capsuleWasHidden {
    if (!tabs) return;
    if (tabBarWasHidden) CodaSetTabBarHidden(tabs, YES);
    if (self.accessoryView) {
        self.accessoryView.hidden = accessoryWasHidden;
        if (accessoryAlpha >= 0) {
            self.accessoryView.alpha = accessoryAlpha;
        } else {
            // v18: the accessory was unknown before this reveal
            // (cold start, never located — no saved alpha to put
            // back). This route only runs from the Safari capsule
            // tap, so Safari mode is in force: put the accessory
            // back to alpha 0 instead of leaving it at alpha 1
            // until the next heartbeat sweep hides it again.
            self.accessoryView.alpha = 0;
        }
    }
    if (self.barHost) self.barHost.hidden = capsuleWasHidden;
}

/// v1.27 fix #4: is this view part of the tab bar's own chrome
/// (the tab bar itself, a platter, or a tab button)? The direct
/// hit-test route must never press tab chrome — it would switch
/// tabs (the fifth v1.26 redo pressed Explore this way). Note the
/// tab-bar CONTAINER (_UITabBarContainerView) is deliberately NOT
/// chrome: the accessory may live inside it as a sibling of the
/// tab bar, so only the bar / platter / buttons themselves are
/// excluded.
- (BOOL)isTabBarChromeView:(UIView *)view {
    if (!view) return NO;
    if ([view isKindOfClass:[UITabBar class]]) return YES;
    if ([self isPlatterView:view]) return YES;
    NSString *name = NSStringFromClass([view class]);
    if ([name containsString:@"_UITabButton"]) return YES;
    return NO;
}

/// v1.27 fix #4: open Now Playing WITHOUT locating the accessory
/// first. The 2026-12-11 14:09 log proved the locator route is
/// exhausted: after dismissing Now Playing, all four tiers
/// (content / geometry / structural / relaxed) return `-` in every
/// window, the 0.15s retry also fails, and the tap only flashes
/// the tab bar. The accessory is either genuinely absent from the
/// hierarchy or sitting somewhere no tier recognises — adding a
/// fifth tier would be guessing. But the user's finger is ON the
/// capsule, and the capsule sits where the accessory sits (the
/// native mini player floats just above the tab bar): so hit-test
/// the WINDOW directly at the tap point and just above the tab bar
/// with the alpha-ignoring frame walk (manualHitTestInView: —
/// UIKit's hitTest returns nil for alpha < 0.01, and the accessory
/// is alpha 0 in Safari mode), and press whatever UIControl is
/// actually there. Every probe point is first checked against its
/// WHOLE ancestor chain: if any ancestor is tab chrome (tab bar /
/// platter / tab button), a scroll view (a list cell), or the
/// plugin's own bar, the point is skipped — pressing there would
/// switch tabs or press a song row. Only a control OUTSIDE all of
/// those is the accessory's track button. If there is no UIControl,
/// each ancestor's OWN tap gestures are tried (hit + up to 3
/// ancestors, never a subtree walk — that could fire a tab
/// button's gesture). Every hit is logged (class + frame), so a
/// failed tap still proves what is actually under the finger: a
/// tab button means the accessory is truly absent; accessory
/// content means the trigger itself failed.
/// The safe track point is the user's tap point when it falls in
/// the track-summary area (left ~70% of the width); otherwise the
/// 25%-width point at the tap's height — never the transport area
/// (right ~30%), which would press play/pause instead.
/// Probe Y values: the tap point itself, then a scan above the tab
/// bar (the accessory floats just above it) in 8pt steps.
/// Never starts playback, never changes track.
- (BOOL)openNowPlayingViaDirectHitTestAtPoint:(CGPoint)pointInWindow inWindow:(UIWindow *)window {
    if (!window) return NO;
    UITabBarController *tabs = self.tabBarController;
    CGFloat tabBarTop = 0;
    if (tabs && tabs.tabBar) {
        CGRect f = [tabs.tabBar convertRect:tabs.tabBar.bounds toView:window];
        if (f.size.height > 0) tabBarTop = CGRectGetMinY(f);
    }
    if (tabBarTop <= 0) tabBarTop = window.bounds.size.height - 83.0;
    CGFloat w = window.bounds.size.width;
    CGFloat x = pointInWindow.x;
    if (x < 0 || x > w * 0.7) x = w * 0.25;
    CGFloat probeYs[8];
    NSInteger probeCount = 0;
    probeYs[probeCount++] = pointInWindow.y;
    for (CGFloat y = tabBarTop - 12; y > tabBarTop - 64 && probeCount < 8; y -= 8) {
        probeYs[probeCount++] = y;
    }
    for (NSInteger i = 0; i < probeCount; i++) {
        CGFloat y = probeYs[i];
        if (y < 0 || y >= window.bounds.size.height) continue;
        CGPoint p = CGPointMake(x, y);
        UIView *hit = [self manualHitTestInView:window point:p];
        if (!hit) continue;
        [self diagLog:@"TAP direct hit %@ (%.0fx%.0f @y=%.0f) hid=%d a=%.1f at (%.0f,%.0f)",
            NSStringFromClass([hit class]), hit.bounds.size.width, hit.bounds.size.height,
            [hit convertPoint:CGPointZero toView:window].y, (int)hit.hidden, hit.alpha, p.x, p.y];
        // Is the hit inside tab chrome / a scroll view / the
        // plugin's own bar? If so, this probe point cannot be the
        // accessory — skip it (do NOT press, do NOT fire gestures).
        UIView *a = hit;
        BOOL forbidden = NO;
        while (a && a != window) {
            if ([self isTabBarChromeView:a] || [a isKindOfClass:[UIScrollView class]] || [self isPluginOwnedView:a]) { forbidden = YES; break; }
            a = a.superview;
        }
        if (forbidden) continue;
        // v1.27 fix #5: the hit may be the SwiftUI-drawn mini
        // player itself (_UIGraphicsView just above the tab bar) —
        // not a UIControl, no tap gesture on it or its ancestors,
        // so the control walk and gesture attempts below both
        // miss it. Activate its accessibility element instead
        // (checked against the mini-player frame first, so only
        // a real accessory candidate is ever activated).
        UIView *graphicsCandidate = nil;
        UIView *c = hit;
        for (NSInteger level = 0; level < 3 && c && c != window; level++) {
            if ([self isNativeMiniPlayerGraphicsView:c inWindow:window]) { graphicsCandidate = c; break; }
            c = c.superview;
        }
        if (graphicsCandidate && [self activateAccessoryViaAccessibility:graphicsCandidate inWindow:window]) {
            [self diagLog:@"TAP OK via direct-hit-accessibility %@ at (%.0f,%.0f)", NSStringFromClass([graphicsCandidate class]), p.x, p.y];
            return YES;
        }
        // Walk up to a UIControl and press it.
        UIView *v = hit;
        while (v && v != window) {
            if ([v isKindOfClass:[UIControl class]]) {
                UIControl *control = (UIControl *)v;
                if (control.enabled) {
                    [control sendActionsForControlEvents:UIControlEventTouchUpInside];
                    [self diagLog:@"TAP OK via direct-hit %@ at (%.0f,%.0f)", NSStringFromClass([control class]), p.x, p.y];
                    return YES;
                }
                break;
            }
            v = v.superview;
        }
        // No UIControl above the hit: the track area may be a
        // SwiftUI onTapGesture instead of a Button. Try each
        // ancestor's OWN tap gestures (hit + up to 3 ancestors —
        // the gesture for the track area is within a few levels
        // of the hit leaf; never a subtree walk).
        v = hit;
        for (NSInteger level = 0; level < 4 && v && v != window; level++) {
            for (UIGestureRecognizer *gr in v.gestureRecognizers) {
                if ([gr isKindOfClass:[UITapGestureRecognizer class]] && gr.enabled) {
                    if ([self fireGestureRecognizer:gr]) {
                        [self diagLog:@"TAP OK via direct-hit-gesture %@ at (%.0f,%.0f)", NSStringFromClass([v class]), p.x, p.y];
                        return YES;
                    }
                }
            }
            v = v.superview;
        }
    }
    return NO;
}

/// v1.27 fix #4: call PlayerService.refreshPlaybackPresentation()
/// through the Swift trampoline (self in x20) after the same
/// singleton validation as the other direct calls, with a
/// breadcrumb (action 3) written first. Returns YES if it was
/// actually called. Decoded from beta3: it only samples the
/// playback clock, reads the live playback time, updates the
/// lyrics cursor and restarts lyrics transitions — no play/pause,
/// seek or track change — and the app itself calls it on every
/// scene-phase change, so it is a safe re-render trigger: if the
/// accessory was rebuilt by SwiftUI but not yet re-attached, the
/// 0.15s retry after this call may find it. The address is
/// resolved independently (CodaResolveRefreshAddress) so a
/// failure here never gates the direct playback path.
- (BOOL)refreshPlaybackPresentationForReveal {
    uintptr_t addr = CodaResolveRefreshAddress();
    if (!addr) return NO;
    if (!CodaResolvePlayerAddresses()) return NO;
    id svc = CodaPlayerServiceInstance();
    if (!svc) return NO;
    [self writePlayerCallBreadcrumbWithAction:3 service:svc];
    if (!CodaIsValidPlayerService(svc)) return NO;
    CodaSwiftCallVoid(addr, svc);
    return YES;
}

/// Route 1: hit-test the accessory's track-summary area and press the
/// UIControl the app itself put there. The track summary (cover +
/// title) occupies the left ~2/3 of the accessory; the transport
/// buttons are on the right, so hit-test at 25% width to land on the
/// track summary, not a transport button. v7: the accessory is kept
/// IN PLACE (alpha 0, never translated), so its geometry is the
/// on-screen geometry, and the hit-test is the plugin's own frame
/// walk (manualHitTestInView:) because UIKit's hitTest returns nil
/// for alpha < 0.01.
- (BOOL)openNowPlayingViaHitTest {
    UIView *accessory = [self ensureAccessoryView];
    if (!accessory) return NO;
    CGFloat w = accessory.bounds.size.width;
    CGFloat h = accessory.bounds.size.height;
    if (w <= 0 || h <= 0) return NO;
    CGPoint point = CGPointMake(w * 0.25, h * 0.5);
    UIView *hit = [self manualHitTestInView:accessory point:point];
    if (!hit) return NO;
    UIView *v = hit;
    while (v && v != accessory.superview) {
        if ([v isKindOfClass:[UIControl class]]) {
            UIControl *control = (UIControl *)v;
            if (!control.enabled) return NO;
            [control sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        v = v.superview;
    }
    return NO;
}

/// Route 2: fire a UITapGestureRecognizer on the accessory (the
/// track area may be an onTapGesture instead of a Button). Walks the
/// accessory subtree only. Firing goes through the recognizer's own
/// target-action via KVC; the private layout is guarded by
/// @try/@catch, so a mismatch is swallowed, never a crash.
- (BOOL)openNowPlayingViaTapGesture {
    UIView *accessory = [self ensureAccessoryView];
    if (!accessory) return NO;
    return [self fireTapGestureInView:accessory];
}

- (BOOL)fireTapGestureInView:(UIView *)view {
    if (!view) return NO;
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        if ([gr isKindOfClass:[UITapGestureRecognizer class]] && gr.enabled) {
            if ([self fireGestureRecognizer:gr]) return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if ([self fireTapGestureInView:sub]) return YES;
    }
    return NO;
}

- (BOOL)fireGestureRecognizer:(UIGestureRecognizer *)gr {
    @try {
        NSArray *targets = [gr valueForKey:@"targets"];
        if (![targets isKindOfClass:[NSArray class]]) return NO;
        for (id t in targets) {
            id target = [t valueForKey:@"target"];
            NSValue *actionValue = [t valueForKey:@"action"];
            SEL action = NULL;
            if ([actionValue isKindOfClass:[NSValue class]]) {
                action = (SEL)[actionValue pointerValue];
            }
            if (target && action && [target respondsToSelector:action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                return YES;
            }
        }
    } @catch (NSException *e) {
        // Private UIGestureRecognizerTarget layout differs; ignore.
    }
    return NO;
}

/// Route 3: accessibility, positional. The track summary (cover +
/// title) is far wider than any transport button (~36pt), so the
/// widest button in the accessory is the track summary. Requires
/// the widest to be clearly wider than the runner-up, so a
/// 3-button accessory (prev/play/next only) never misfires.
- (BOOL)openNowPlayingViaWidestAccessoryButton {
    // TRACE BUILD: the tap chain's accessibility step is disabled
    // (kTraceDisableTapAccessibility) — see the constant. Log and
    // do nothing; the other tap routes still run.
    if (kTraceDisableTapAccessibility) {
        [self diagLog:@"TAP acc route disabled (trace build)"];
        return NO;
    }
    NSArray<id> *buttons = [self accessoryButtonsSorted];
    if (buttons.count < 2) return NO;
    id widest = nil;
    CGFloat widestWidth = 0;
    CGFloat secondWidth = 0;
    for (id b in buttons) {
        CGRect f = [self accessibilityFrameOf:b];
        CGFloat w = CGRectGetWidth(f);
        if (w > widestWidth) { secondWidth = widestWidth; widestWidth = w; widest = b; }
        else if (w > secondWidth) { secondWidth = w; }
    }
    if (widest && widestWidth > 60.0 && widestWidth > secondWidth * 1.5) {
        if ([widest respondsToSelector:@selector(accessibilityActivate)]) {
            return [widest accessibilityActivate];
        }
    }
    return NO;
}

/// Find the original mini player's track-summary accessibility element
/// inside the accessory subtree ONLY (never the whole tab-bar view):
/// prefer an element whose hint contains "打开正在播放" or "正在播放",
/// else a button whose label matches the current track title.
/// Returns nil when nothing matches — the caller then does nothing.
- (id)findNowPlayingTrackElement {
    UIView *accessory = self.accessoryView;
    if (!accessory) return nil;
    NSString *title = self.lastTrackTitle;
    NSArray<id> *elements = [self accessoryElements];
    for (id el in elements) {
        NSString *hint = nil;
        if ([el respondsToSelector:@selector(accessibilityHint)]) hint = [el accessibilityHint];
        if (hint && ([hint containsString:@"打开正在播放"] || [hint containsString:@"正在播放"])) return el;
    }
    if (title.length > 0) {
        for (id el in elements) {
            NSString *label = nil;
            if ([el respondsToSelector:@selector(accessibilityLabel)]) label = [el accessibilityLabel];
            if (label && [label containsString:title]) return el;
        }
    }
    return nil;
}

#pragma mark - Accessibility fallback (bounded, accessory-only, v5)

/// Maximum number of views/accessibility elements visited in one
/// traversal of the mini-player accessory subtree. The SwiftUI
/// hosting hierarchy can be deep and dense; the v4 unbounded
/// recursive walk of the whole tab-bar view blew up because a
/// subview is often ALSO exposed as an accessibility element, so
/// the same subtrees were re-walked again and again (the old
/// containsObject: check only de-duplicated the output array, it
/// never stopped the re-traversal). The budget makes every
/// traversal provably finite.
static const NSUInteger kAccessibilityVisitBudget = 2000;

/// Bounded depth-first collection of every distinct accessibility
/// element in a subtree. Visits each view and each accessibility
/// element at most once (visited set keyed by pointer), stops at
/// the budget, and recurses into BOTH subviews and
/// accessibilityElements (a SwiftUI hosting view exposes its
/// children as accessibility elements, not as subviews).
static void collectAccessibleElementsInView(UIView *view,
                                            NSMutableArray<id> *out,
                                            NSMutableSet<NSValue *> *visited,
                                            NSUInteger *remaining) {
    if (!view || *remaining == 0) return;
    NSValue *viewKey = [NSValue valueWithNonretainedObject:view];
    if ([visited containsObject:viewKey]) return;
    [visited addObject:viewKey];
    (*remaining)--;

    if (view.isAccessibilityElement) {
        [out addObject:view];
    }
    NSArray *elements = view.accessibilityElements;
    if (elements) {
        for (id element in elements) {
            if (*remaining == 0) return;
            if (![element isKindOfClass:[NSObject class]]) continue;
            NSValue *elemKey = [NSValue valueWithNonretainedObject:element];
            if ([visited containsObject:elemKey]) continue;
            [visited addObject:elemKey];
            (*remaining)--;
            [out addObject:element];
            if ([element isKindOfClass:[UIView class]]) {
                collectAccessibleElementsInView((UIView *)element, out, visited, remaining);
            }
        }
    }
    for (UIView *subview in view.subviews) {
        if (*remaining == 0) return;
        collectAccessibleElementsInView(subview, out, visited, remaining);
    }
}

/// All distinct accessibility elements inside the mini-player
/// accessory subtree, in traversal order. Returns an empty array
/// when the accessory cannot be located. Never walks the whole
/// tab-bar view.
- (NSArray<id> *)accessoryElements {
    UIView *accessory = self.accessoryView;
    if (!accessory) return @[];
    NSMutableArray<id> *found = [NSMutableArray array];
    NSMutableSet<NSValue *> *visited = [NSMutableSet set];
    NSUInteger remaining = kAccessibilityVisitBudget;
    collectAccessibleElementsInView(accessory, found, visited, &remaining);
    return [found copy];
}

/// All accessibility buttons inside the accessory subtree, sorted
/// left to right by screen position.
- (NSArray<id> *)accessoryButtonsSorted {
    NSArray<id> *elements = [self accessoryElements];
    NSMutableArray<id> *buttons = [NSMutableArray array];
    for (id el in elements) {
        if ([el respondsToSelector:@selector(accessibilityTraits)] &&
            ([el accessibilityTraits] & UIAccessibilityTraitButton) != 0) {
            [buttons addObject:el];
        }
    }
    [buttons sortUsingComparator:^NSComparisonResult(id a, id b) {
        CGRect fa = [self accessibilityFrameOf:a];
        CGRect fb = [self accessibilityFrameOf:b];
        CGFloat ca = CGRectGetMidX(fa);
        CGFloat cb = CGRectGetMidX(fb);
        if (ca < cb) return NSOrderedAscending;
        if (ca > cb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return [buttons copy];
}

/// v1.27 fix #5: activate a located accessory through its
/// accessibility elements. The SwiftUI-drawn mini player
/// (_UIGraphicsView) has no UIKit button and no tap gesture, so
/// triggerAccessory's control walk and gesture firing both miss
/// it — but SwiftUI still exposes the track area as an
/// accessibility element, and accessibilityActivate is pure
/// public API (no address, no gesture firing, cannot crash).
/// Preference order: the accessory view itself (if it is a button
/// element), then an element whose label matches the current
/// track title, then the widest button inside the accessory
/// frame. A candidate button must be at least 100pt wide unless
/// its label matches the track title — the transport buttons are
/// ~36pt, so a tap can never start playback or change tracks
/// through this route. Logs the outcome either way.
- (BOOL)activateAccessoryViaAccessibility:(UIView *)accessory inWindow:(UIWindow *)window {
    // TRACE BUILD: the tap chain's accessibility step is disabled
    // (kTraceDisableTapAccessibility) — see the constant. Log and
    // do nothing; the other tap routes still run. This does NOT
    // affect playback accessibility (activateAccessoryButtonForAction:),
    // which is a different method and is untouched.
    if (kTraceDisableTapAccessibility) {
        [self diagLog:@"TAP acc route disabled (trace build)"];
        return NO;
    }
    if (!accessory || !window) return NO;
    CGRect accFrame = [accessory convertRect:accessory.bounds toView:window];
    if (accessory.isAccessibilityElement &&
        (accessory.accessibilityTraits & UIAccessibilityTraitButton) != 0) {
        if ([accessory respondsToSelector:@selector(accessibilityActivate)] &&
            [accessory accessibilityActivate]) {
            [self diagLog:@"TAP accessory activate OK self %@ %.0fx%.0f",
                NSStringFromClass([accessory class]), accFrame.size.width, accFrame.size.height];
            return YES;
        }
    }
    NSMutableArray<id> *found = [NSMutableArray array];
    NSMutableSet<NSValue *> *visited = [NSMutableSet set];
    NSUInteger remaining = kAccessibilityVisitBudget;
    collectAccessibleElementsInView(accessory, found, visited, &remaining);
    NSString *title = self.lastTrackTitle;
    id best = nil;
    CGFloat bestWidth = 0;
    for (id el in found) {
        if (![el respondsToSelector:@selector(accessibilityTraits)]) continue;
        if (([el accessibilityTraits] & UIAccessibilityTraitButton) == 0) continue;
        CGRect f = [self accessibilityFrameOf:el];
        if (CGRectIsEmpty(f) || !CGRectIntersectsRect(f, accFrame)) continue;
        if (title.length > 0 && [el respondsToSelector:@selector(accessibilityLabel)]) {
            NSString *label = [el accessibilityLabel];
            if (label && [label containsString:title]) {
                if ([el respondsToSelector:@selector(accessibilityActivate)] &&
                    [el accessibilityActivate]) {
                    [self diagLog:@"TAP accessory activate OK title-match %@ %.0fx%.0f label=%@",
                        NSStringFromClass([el class]), f.size.width, f.size.height, label];
                    return YES;
                }
            }
        }
        CGFloat w = CGRectGetWidth(f);
        if (w > bestWidth) { bestWidth = w; best = el; }
    }
    // Widest button inside the accessory frame — but never a
    // ~36pt transport button (that would start playback or change
    // tracks). The track area is the wide element.
    if (best && bestWidth >= 100.0 && [best respondsToSelector:@selector(accessibilityActivate)]) {
        if ([best accessibilityActivate]) {
            CGRect f = [self accessibilityFrameOf:best];
            [self diagLog:@"TAP accessory activate OK widest %@ %.0fx%.0f",
                NSStringFromClass([best class]), f.size.width, f.size.height];
            return YES;
        }
    }
    [self diagLog:@"TAP accessory activate FAILED elements=%lu acc=%@ %.0fx%.0f",
        (unsigned long)found.count, NSStringFromClass([accessory class]),
        accFrame.size.width, accFrame.size.height];
    return NO;
}

/// Activate the accessory button for a playback action (0 toggle,
/// 1 previous, 2 next). Label matching is preferred; the positional
/// mapping (prev / play / next) is used only when exactly 3 buttons
/// are present. Returns YES if a button was activated, NO otherwise
/// (the caller then tries the direct path, or does nothing).
- (BOOL)activateAccessoryButtonForAction:(NSInteger)action {
    NSArray<id> *buttons = [self accessoryButtonsSorted];
    if (buttons.count == 0) {
        // v1.27 fix #6: log it — without the count we cannot tell
        // "no buttons exposed" from "buttons exposed but unmatched".
        [self diagLog:@"PLAY acc no buttons act=%ld", (long)action];
        return NO;
    }
    NSArray<NSString *> *keywords = nil;
    if (action == 1) keywords = @[@"上一首", @"上一曲", @"Previous"];
    else if (action == 2) keywords = @[@"下一首", @"下一曲", @"Next"];
    else keywords = @[@"播放", @"暂停", @"Play", @"Pause"];
    for (id button in buttons) {
        NSString *label = nil;
        if ([button respondsToSelector:@selector(accessibilityLabel)]) label = [button accessibilityLabel];
        if (!label) continue;
        for (NSString *keyword in keywords) {
            if ([label containsString:keyword]) {
                if ([button respondsToSelector:@selector(accessibilityActivate)]) {
                    BOOL ok = [button accessibilityActivate];
                    if (!ok) [self diagLog:@"PLAY acc activate FAILED act=%ld label=%@", (long)action, label];
                    return ok;
                }
                [self diagLog:@"PLAY acc no activate method act=%ld label=%@", (long)action, label];
                return NO;
            }
        }
    }
    // No label matched: only trust the positional mapping when the
    // accessory has exactly the three expected buttons.
    if (buttons.count == 3) {
        NSInteger index = (action == 1) ? 0 : (action == 0) ? 1 : 2;
        id target = buttons[(NSUInteger)index];
        if ([target respondsToSelector:@selector(accessibilityActivate)]) {
            BOOL ok = [target accessibilityActivate];
            if (!ok) [self diagLog:@"PLAY acc positional activate FAILED act=%ld", (long)action];
            return ok;
        }
    }
    // v1.27 fix #6: log what the accessory actually exposes, so the
    // next log from another device shows whether prev/next buttons
    // exist at all and what their labels are.
    NSMutableArray<NSString *> *descs = [NSMutableArray array];
    for (id b in buttons) {
        NSString *label = nil;
        if ([b respondsToSelector:@selector(accessibilityLabel)]) label = [b accessibilityLabel];
        CGRect f = [self accessibilityFrameOf:b];
        [descs addObject:[NSString stringWithFormat:@"%@(%.0f)", label ?: @"-", CGRectGetWidth(f)]];
    }
    [self diagLog:@"PLAY acc no match act=%ld buttons=%lu [%@]",
        (long)action, (unsigned long)buttons.count,
        [descs componentsJoinedByString:@", "]];
    return NO;
}

- (CGRect)accessibilityFrameOf:(id)element {
    if ([element isKindOfClass:[UIView class]]) {
        UIView *view = (UIView *)element;
        UIWindow *window = view.window ?: [self keyWindow];
        if (window) return [view convertRect:view.bounds toView:window];
        return view.frame;
    }
    if ([element respondsToSelector:@selector(accessibilityFrame)]) {
        return [element accessibilityFrame];
    }
    return CGRectZero;
}

#pragma mark - Tab button highlight

- (void)applyTabIconAtIndex:(NSInteger)index
                   selected:(BOOL)selected
                     button:(UIButton *)button
               appliedImage:(UIImage * __strong *)appliedImage
               fallbackName:(NSString *)fallbackName {
    if (!button) return;
    UIImage *image = [self tabBarItemImageAtIndex:index selected:selected];
    if (image && image == *appliedImage) return;
    if (image && [self imageHasVisiblePixels:image]) {
        *appliedImage = image;
        [button setImage:image forState:UIControlStateNormal];
        return;
    }
    // No usable tab-bar artwork (missing or fully transparent): fall
    // back to a symbol rather than leaving a blank circle. Only swap
    // when the button has no image or is showing the fallback already
    // is unnecessary — set it whenever we land here with a changed
    // source, and remember the fallback as applied to avoid churn.
    UIImage *fallback = [UIImage systemImageNamed:fallbackName];
    if (fallback && *appliedImage != fallback) {
        *appliedImage = fallback;
        [button setImage:[fallback imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                forState:UIControlStateNormal];
    }
}

/// custom fix: the Now Playing page is a fullScreenCover (full-screen
/// presentation), while settings/login/etc. arrive as sheets or
/// alerts. Only the full-screen cover keeps the Safari bar resident
/// above it; every other modal still covers the bar as before.
- (BOOL)isNowPlayingCoverPresentedInWindow:(UIWindow *)window {
    if (!window) return NO;
    UIViewController *top = [self topmostPresentedViewControllerInWindow:window];
    if (!top || top.isBeingDismissed) return NO;
    UIModalPresentationStyle style = top.modalPresentationStyle;
    return style == UIModalPresentationFullScreen ||
           style == UIModalPresentationOverFullScreen;
}

- (void)refreshTabButtons {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    NSInteger selected = tabs.selectedIndex;
    UIColor *accent = [self accentColor];
    self.homeButton.tintColor =
        (selected == 0) ? accent : [UIColor secondaryLabelColor];
    self.libraryButton.tintColor =
        (selected == 2) ? accent : [UIColor secondaryLabelColor];
    // Icons: keep them in sync with the app's own tab bar (v4). The
    // tab-bar items may not have existed when the row was first built,
    // so re-read them here; only swap when the image actually changed.
    // custom fix: selected-aware image (selectedImage for the active
    // tab), template rendering, and a visible-pixel sanity check with
    // an SF Symbol fallback — the active button must never go blank.
    [self applyTabIconAtIndex:0 selected:(selected == 0)
                       button:self.homeButton
                 appliedImage:&_appliedHomeSourceImage
                 fallbackName:(selected == 0) ? @"house.fill" : @"house"];
    [self applyTabIconAtIndex:2 selected:(selected == 2)
                       button:self.libraryButton
                 appliedImage:&_appliedLibrarySourceImage
                 fallbackName:(selected == 2) ? @"square.stack.fill" : @"square.stack"];
}

- (UIColor *)accentColor {
    UIWindow *window = [self hostWindow];
    UIColor *tint = window.tintColor;
    if (tint) return tint;
    return [UIColor systemBlueColor];
}

#pragma mark - Now Playing display

- (void)startNowPlayingTimer {
    [self stopNowPlayingTimer];
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                      target:self
                                                    selector:@selector(refreshNowPlaying)
                                                    userInfo:nil
                                                     repeats:YES];
    self.nowPlayingTimer = timer;
}

- (void)stopNowPlayingTimer {
    [self.nowPlayingTimer invalidate];
    self.nowPlayingTimer = nil;
}

- (void)refreshNowPlaying {
    if (!self.barHost) return;
    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    NSString *title = info[MPMediaItemPropertyTitle];
    if (title.length == 0) title = @"未在播放";
    NSString *artist = info[MPMediaItemPropertyArtist];
    NSString *album = info[MPMediaItemPropertyAlbumTitle];
    NSString *subtitle = [self subtitleForArtist:artist album:album];

    BOOL trackChanged = ![title isEqualToString:self.lastTrackTitle ?: @""];
    BOOL slide = trackChanged && self.slidePending;
    BOOL slideLeft = self.slideNext;
    self.slidePending = NO;
    self.lastTrackTitle = title;

    void (^applyText)(void) = ^{
        self.titleMarquee.text = title;
        self.subtitleMarquee.text = subtitle;
    };

    if (slide) {
        // Apple Music-style slide: old content slides out one way, new
        // content slides in from the other. Snapshot the old content.
        UIView *content = self.miniContent;
        UIView *snap = [content snapshotViewAfterScreenUpdates:NO];
        if (snap) {
            snap.frame = content.frame;
            [content.superview addSubview:snap];
            applyText();
            CGFloat w = content.bounds.size.width;
            CGFloat dir = slideLeft ? 1.0 : -1.0; // next: new comes from the right
            content.transform = CGAffineTransformMakeTranslation(dir * w, 0);
            content.alpha = 0;
            [UIView animateWithDuration:0.3 delay:0
                                options:UIViewAnimationOptionCurveEaseInOut
                             animations:^{
                snap.transform = CGAffineTransformMakeTranslation(-dir * w, 0);
                snap.alpha = 0;
                content.transform = CGAffineTransformIdentity;
                content.alpha = 1;
            } completion:^(BOOL finished) {
                [snap removeFromSuperview];
            }];
        } else {
            applyText();
        }
    } else if (trackChanged) {
        // Non-swipe track change: a plain crossfade.
        applyText();
        self.miniContent.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{
            self.miniContent.alpha = 1;
        }];
    } else {
        applyText();
    }

    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (artwork) {
        UIImage *image = [artwork imageWithSize:CGSizeMake(60, 60)];
        if (image) self.coverView.image = image;
    } else {
        self.coverView.image = nil;
    }
    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    BOOL ratePlaying = rate && [rate doubleValue] > 0.0;
    // v19: stale-rate guard (see gCodaSeenRealPlayback above).
    // The info-center rate can be 1.0 with a title left over from
    // the previous session even though nothing is playing in this
    // one — trusting it alone flips the capsule to "playing" on
    // cold start. Only trust rate > 0 once this process has seen
    // REAL playback: the track changed, or the elapsed time
    // advanced between two refreshes. A stale rate has a frozen
    // elapsed time and an unchanged title, so it can never pass.
    // (v18 tried reading PlayerService.isPlaying by calling its
    // Swift getter address — that getter is a key-path thunk that
    // takes its object from x20, not x0, so the call crashed the
    // app on launch. Deleted; never call a Swift getter address
    // for the icon again.)
    NSString *rawTitle = info[MPMediaItemPropertyTitle];
    BOOL hasRealTitle = rawTitle.length > 0;
    BOOL playing = NO;
    if (ratePlaying && hasRealTitle) {
        BOOL titleChanged = gCodaLastRawTitle != nil && ![rawTitle isEqualToString:gCodaLastRawTitle];
        NSNumber *elapsedNum = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
        BOOL elapsedAdvanced = NO;
        if (elapsedNum) {
            double elapsed = [elapsedNum doubleValue];
            if (gCodaLastElapsed >= 0 && elapsed > gCodaLastElapsed) elapsedAdvanced = YES;
            gCodaLastElapsed = elapsed;
        }
        if (titleChanged || elapsedAdvanced) gCodaSeenRealPlayback = YES;
        playing = gCodaSeenRealPlayback;
        // Only track the title while rate > 0: a title change that
        // happens while paused must still count as "changed" when
        // the user presses play afterwards.
        gCodaLastRawTitle = [rawTitle copy];
    }
    NSString *symbol = playing ? @"pause.fill" : @"play.fill";
    [self.playPauseButton setImage:[UIImage systemImageNamed:symbol]
                          forState:UIControlStateNormal];
    [self refreshTabButtons];
    [self refreshBarVisibility];
}

- (NSString *)subtitleForArtist:(NSString *)artist album:(NSString *)album {
    BOOL hasArtist = artist.length > 0;
    BOOL hasAlbum = album.length > 0;
    if (hasArtist && hasAlbum) return [NSString stringWithFormat:@"%@ · %@", artist, album];
    if (hasArtist) return artist;
    if (hasAlbum) return album;
    return @"Coda";
}

/// Bar visibility (v11 — rewritten). The bar is NEVER hidden any
/// more: while a modal (e.g. Now Playing) is up, the modal's own
/// view covers the bar, so the bar is invisible in practice — and
/// when the modal dismisses, the bar is already there underneath,
/// so it appears the instant the sheet starts sliding away instead
/// of waiting for a timer tick or a viewDidAppear callback (the v10
/// "comes back late" bug). Hiding it was also what made a
/// shrink-back transition impossible: there was nothing to animate.
/// What this method manages now is Z-ORDER only: while a modal is
/// up the host must sit BELOW the topmost presented view, so it
/// never floats above the sheet; when no modal is up the host must
/// sit above the tab bar's own view. Both checks are no-ops when
/// the order is already right.
- (void)refreshBarVisibility {
    if (!self.barHost) return;
    UIWindow *window = [self hostWindow];
    if (!window || self.barHost.superview != window) return;
    // v1.27 fix #5: a delayed reveal retry is in flight (the tab
    // bar is deliberately visible for 0.15s and the capsule is
    // hidden so the retry can probe the native UI). The 1s
    // heartbeat / Now Playing timer must not unhide the capsule
    // mid-retry — the 14:46 log proved the retry's probes then hit
    // the plugin's own CodaMarqueeLabel / CodaBarHostView instead
    // of the native accessory. The retry's restore puts the
    // capsule back; skipping one visibility tick is harmless.
    if (self.revealRetryPending) return;
    self.barHost.hidden = NO;
    UIViewController *top = [self topmostPresentedViewControllerInWindow:window];
    UIView *topView = top ? top.view : nil;
    // custom fix: over the full-screen Now Playing cover the three
    // buttons stay resident on top (left / capsule / right), like the
    // QQ Music simple-mode player. Sheets and alerts still cover it.
    if (top && [self isNowPlayingCoverPresentedInWindow:window]) {
        [window bringSubviewToFront:self.barHost];
        return;
    }
    if (topView && topView.superview == window) {
        NSUInteger hostIdx = [window.subviews indexOfObject:self.barHost];
        NSUInteger topIdx = [window.subviews indexOfObject:topView];
        if (hostIdx != NSNotFound && topIdx != NSNotFound && hostIdx > topIdx) {
            [window insertSubview:self.barHost belowSubview:topView];
        }
    } else {
        UIView *tabsView = self.tabBarController.view;
        if (tabsView && tabsView.superview == window) {
            NSUInteger hostIdx = [window.subviews indexOfObject:self.barHost];
            NSUInteger tabsIdx = [window.subviews indexOfObject:tabsView];
            if (hostIdx != NSNotFound && tabsIdx != NSNotFound && hostIdx < tabsIdx) {
                [window bringSubviewToFront:self.barHost];
            }
        }
    }
}

/// The topmost presented view controller in this window, or nil when
/// no modal is up. (rootViewController is the tab bar controller in
/// Coda, so the chain covers sheets presented from the tabs.)
- (UIViewController *)topmostPresentedViewControllerInWindow:(UIWindow *)window {
    UIViewController *vc = window.rootViewController ?: self.tabBarController;
    if (!vc || !vc.presentedViewController) return nil;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

/// Now Playing dismissal shrink-back (v11). Called from the
/// viewWillAppear swizzle: when a modal is being dismissed, the
/// presenting VC's viewWillAppear fires at the START of the
/// dismissal, with a transitionCoordinator. The bar row starts
/// slightly shrunk + faded and animates back to full size
/// alongside the dismissal, so it reads as "the player shrinks
/// back into the bottom bar" — the native Apple Music feel. This
/// only runs when a modal is actually being dismissed: at
/// viewWillAppear time the presenting VC still has a
/// presentedViewController, while pushes and first appearances
/// have none, so they never trigger it. No-op outside Safari
/// portrait, and deduped by dismissalTransitionInFlight (several
/// VCs' viewWillAppear can fire for one dismissal).
- (void)nowPlayingDismissalWillBeginFromViewController:(UIViewController *)vc {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self nowPlayingDismissalWillBeginFromViewController:vc]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    if (![self isPortraitInterface]) return;
    if (!self.barHost || !self.barRow) return;
    if (self.dismissalTransitionInFlight) return;
    if (!vc.presentedViewController) return;
    // custom fix: the bar is resident above the Now Playing cover, so
    // there is no shrink-back reveal to animate for it.
    if ([self isNowPlayingCoverPresentedInWindow:[self hostWindow]]) return;
    self.dismissalTransitionInFlight = YES;
    // Start slightly shrunk + faded. The sheet still covers the bar
    // at this point, so nothing pops visibly — it is revealed as the
    // sheet slides away, growing back to full size.
    self.barRow.transform = CGAffineTransformMakeScale(0.92, 0.92);
    self.barRow.alpha = 0.55;
    void (^restore)(void) = ^{
        self.barRow.transform = CGAffineTransformIdentity;
        self.barRow.alpha = 1.0;
    };
    id<UIViewControllerTransitionCoordinator> coordinator = vc.transitionCoordinator;
    if (coordinator) {
        // Tracks the dismissal progress, including an interactive
        // swipe-down drag; if the user cancels the dismissal the
        // system reverses the alongside animation for us.
        [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            restore();
        } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            restore();
            self.dismissalTransitionInFlight = NO;
        }];
    } else {
        [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            restore();
        } completion:^(BOOL finished) {
            restore();
            self.dismissalTransitionInFlight = NO;
        }];
    }
}

#pragma mark - Notifications

- (void)defaultsDidChange:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self defaultsDidChange:note]; });
        return;
    }
    [self applyCurrentStyle];
}

@end

#pragma mark - Page-appearance trigger (v7)

/// UIViewController category: after ANY page appears, re-check the
/// Settings entry. This is the v7 MAIN trigger for the Settings
/// detection — the 1s poll is only a backup. The swizzle is installed
/// once in CodaTweakInit; the replacement calls the original
/// implementation first, then the (cheap, bounded) check, so the
/// "x插件" button appears the moment the Settings page opens
/// instead of up to 1s later — and it fires for pages in ANY
/// window, not just the key window's hierarchy.
@interface UIViewController (CodaTweakAppear)
- (void)codaTweak_viewDidAppear:(BOOL)animated;
- (void)codaTweak_viewWillAppear:(BOOL)animated;
// TRACE BUILD: log every modal presentation (what is presented, from
// what, animated or not) so the native mini-player tap's mechanism
// is visible in the diagnostic log.
- (void)codaTweak_presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^)(void))completion;
@end

@implementation UIViewController (CodaTweakAppear)

- (void)codaTweak_viewDidAppear:(BOOL)animated {
    // After the exchange, this selector holds the ORIGINAL
    // implementation — this call is NOT recursion at runtime.
    [self codaTweak_viewDidAppear:animated];
    [[CodaTweakManager sharedManager] refreshSettingsEntryButton];
    // v8: every page appearance also re-asserts scrollCollapse
    // (the new page's render can reset the minimize behaviour).
    [[CodaTweakManager sharedManager] maintainScrollCollapse];
    // v10: the moment a page appears — including the page under a
    // just-dismissed Now Playing sheet — the Safari bar's z-order
    // is fixed (v11: the bar is never hidden any more, it is
    // already underneath the sheet when it dismisses).
    // Also re-assert orientation / Safari state / leaked-row cleanup.
    [[CodaTweakManager sharedManager] refreshBarVisibility];
    [[CodaTweakManager sharedManager] handleOrientationIfChanged];
    [[CodaTweakManager sharedManager] maintainSafariBar];
    [[CodaTweakManager sharedManager] removeLeakedPluginBarIfNeeded];
}

/// v11: viewWillAppear swizzle — the dismissal-transition trigger.
/// viewWillAppear fires at the START of a dismissal (unlike
/// viewDidAppear, which fires after the animation is done), with a
/// transitionCoordinator, so the bar row can animate back
/// alongside the sheet sliding away. The manager method itself
/// decides whether a modal is actually being dismissed.
- (void)codaTweak_viewWillAppear:(BOOL)animated {
    // After the exchange, this selector holds the ORIGINAL
    // implementation — this call is NOT recursion at runtime.
    [self codaTweak_viewWillAppear:animated];
    [[CodaTweakManager sharedManager] nowPlayingDismissalWillBeginFromViewController:self];
}

/// TRACE BUILD: log the presentation, then call the original (which
/// this selector holds after the exchange). The log only reads
/// class names — it never retains, blocks, or alters the
/// presentation, and the completion block is passed through
/// untouched. Main thread only (presentViewController: is always
/// main); diagLog: drops off-thread calls anyway.
- (void)codaTweak_presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^)(void))completion {
    [self codaTweak_presentViewController:viewControllerToPresent animated:flag completion:completion];
    [[CodaTweakManager sharedManager] diagLog:@"TRACE present %@ from %@ animated=%d",
        CodaShortClassName([viewControllerToPresent class]),
        CodaShortClassName([self class]), (int)flag];
}

@end

/// TRACE BUILD: log UITabBarController selected-index changes
/// (tab switches around the native tap). Same exchange pattern as
/// the viewDidAppear swizzle. The old index is read before the
/// original runs; the log fires only on a real change. Base-class
/// exchange — if Coda's tab bar controller is a subclass that
/// overrides setSelectedIndex: without calling super, its switches
/// will not be logged (a noted limitation, not fixed by guessing).
@interface UITabBarController (CodaTweakTraceTabs)
- (void)codaTweak_setSelectedIndex:(NSInteger)selectedIndex;
@end

@implementation UITabBarController (CodaTweakTraceTabs)

- (void)codaTweak_setSelectedIndex:(NSInteger)selectedIndex {
    NSInteger old = self.selectedIndex;
    // After the exchange, this selector holds the ORIGINAL implementation.
    [self codaTweak_setSelectedIndex:selectedIndex];
    if (old != selectedIndex) {
        [[CodaTweakManager sharedManager] diagLog:@"TRACE tabs selectedIndex %ld->%ld",
            (long)old, (long)selectedIndex];
    }
}

@end

/// Exchange UIViewController.viewDidAppear: with the category method
/// above (once). Standard method_exchangeImplementations: after the
/// exchange, viewDidAppear: runs the category method (which calls the
/// original via codaTweak_viewDidAppear:), and codaTweak_viewDidAppear:
/// runs the original. The check is main-thread only (viewDidAppear
/// is always main) and bounded, so it cannot stall a transition.
static void CodaInstallViewDidAppearSwizzle(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UIViewController class];
        Method orig = class_getInstanceMethod(cls, @selector(viewDidAppear:));
        Method replacement = class_getInstanceMethod(cls, @selector(codaTweak_viewDidAppear:));
        if (orig && replacement) {
            method_exchangeImplementations(orig, replacement);
        }
    });
}

/// v11: same exchange for viewWillAppear: — the dismissal-transition
/// trigger (see codaTweak_viewWillAppear: above). Installed once,
/// next to the viewDidAppear swizzle.
static void CodaInstallViewWillAppearSwizzle(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UIViewController class];
        Method orig = class_getInstanceMethod(cls, @selector(viewWillAppear:));
        Method replacement = class_getInstanceMethod(cls, @selector(codaTweak_viewWillAppear:));
        if (orig && replacement) {
            method_exchangeImplementations(orig, replacement);
        }
    });
}

/// TRACE BUILD: exchange UIViewController.presentViewController:
/// animated:completion: with the category method above (once).
/// Same pattern as the viewDidAppear swizzle. The replacement
/// only logs (presented / presenting class + animated) and then
/// calls the original — it never blocks, alters, or retains
/// anything, and the completion block passes through untouched.
static void CodaInstallPresentViewControllerSwizzle(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UIViewController class];
        Method orig = class_getInstanceMethod(cls, @selector(presentViewController:animated:completion:));
        Method replacement = class_getInstanceMethod(cls, @selector(codaTweak_presentViewController:animated:completion:));
        if (orig && replacement) {
            method_exchangeImplementations(orig, replacement);
        }
    });
}

/// TRACE BUILD: same exchange for UITabBarController.
/// setSelectedIndex: — logs tab changes around the native tap.
/// Base-class exchange (see the category note for the limitation).
static void CodaInstallSelectedIndexSwizzle(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UITabBarController class];
        Method orig = class_getInstanceMethod(cls, @selector(setSelectedIndex:));
        Method replacement = class_getInstanceMethod(cls, @selector(codaTweak_setSelectedIndex:));
        if (orig && replacement) {
            method_exchangeImplementations(orig, replacement);
        }
    });
}

#pragma mark - Constructor (entry point)

__attribute__((constructor)) static void CodaTweakInit(void) {
    @autoreleasepool {
        CodaTweakManager *manager = [CodaTweakManager sharedManager];
        // UI gate: executable name only (v25 — the bundle-ID gate is gone).
        // Playback addresses are resolved at runtime from the running
        // binary's own symbol table, so the bar still appears (and
        // playback still works) in builds other than build 15.
        if (![manager checkTargetApp]) return;
        manager.enabled = YES;
        manager.directPlaybackAvailable = [manager checkDirectPlayback];

        // v1.27 crash fix #2 — crash breadcrumbs: the in-memory log
        // is lost when the app dies, so if the last run ended in a
        // crash, log what it was about to act on. This bypasses the
        // log switch on purpose: it is one line, and it only exists
        // to make the next crash diagnosable.
        NSDictionary *lastPlayer = [[NSUserDefaults standardUserDefaults] objectForKey:kLastPlayerCallDefaultsKey];
        if (lastPlayer) [manager diagLogBreadcrumb:@"CRUMB last direct call: %@", lastPlayer];
        NSDictionary *lastAcc = [[NSUserDefaults standardUserDefaults] objectForKey:kLastAccessoryDefaultsKey];
        if (lastAcc) [manager diagLogBreadcrumb:@"CRUMB last accessory: %@", lastAcc];

        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        // Install (or re-install) once the app is up and the window exists.
        [center addObserver:manager
                   selector:@selector(installIfNeeded)
                       name:UIApplicationDidBecomeActiveNotification
                     object:nil];
        [center addObserver:manager
                   selector:@selector(installIfNeeded)
                       name:UIWindowDidBecomeVisibleNotification
                     object:nil];
        // Live style switching from Settings.bundle / the fork's settings.
        [center addObserver:manager
                   selector:@selector(defaultsDidChange:)
                       name:NSUserDefaultsDidChangeNotification
                     object:nil];

        // v10: rotation — reset first, then re-apply for the new
        // orientation (portrait: current style; landscape: native
        // bar only). The handler no-ops when the portrait state
        // did not actually change, so face-up / face-down device
        // rotations are free. The 1s heartbeat is the backup if a
        // notification is missed.
        [center addObserver:manager
                   selector:@selector(orientationDidChange:)
                       name:UIApplicationDidChangeStatusBarOrientationNotification
                     object:nil];
        [center addObserver:manager
                   selector:@selector(orientationDidChange:)
                       name:UIDeviceOrientationDidChangeNotification
                     object:nil];
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];

        // Install on the main queue, and keep retrying briefly in case
        // the app sets up its root view controller late (v1 fix).
        dispatch_async(dispatch_get_main_queue(), ^{
            // v7: check the Settings entry on EVERY page appearance,
            // not just on the 1s poll (beta3's Settings page must be
            // caught the moment it opens).
            CodaInstallViewDidAppearSwizzle();
            // v11: viewWillAppear swizzle — the Now Playing
            // dismissal shrink-back transition trigger.
            CodaInstallViewWillAppearSwizzle();
            // TRACE BUILD: log modal presentations + tab changes.
            CodaInstallPresentViewControllerSwizzle();
            CodaInstallSelectedIndexSwizzle();
            // TRACE BUILD: start the trace now if the diagnostic
            // log was already ON (it persists across launches);
            // otherwise traceStart runs when the switch is flipped.
            if (manager.diagLogEnabled) [manager traceStart];
            [manager startInstallRetryTimer];
            [manager installIfNeeded];
            // Poll for the Settings page so its nav bar gets the
            // "x插件" entry button (v3) — backup to the swizzle.
            [manager startSettingsEntryTimer];
        });
    }
}
