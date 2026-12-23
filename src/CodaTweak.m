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
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <dlfcn.h>
#import <pthread.h>
#import <unistd.h>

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
// v1.33 test (lyrics toggle): Coda 0.1.8 lock-screen lyrics write
// the current lyric line into MPNowPlayingInfoCenter (title /
// artist), so the plugin bar followed the lyric. This switch
// (settings row 底栏歌词显示, default OFF) decides whether the
// bar follows that text (ON = pre-toggle behaviour) or only ever
// shows the song's own title/artist/album (OFF).
static NSString * const kBarLyricsEnabledDefaultsKey = @"CodaTweakBarLyricsEnabled";
// Test (autoplay mode): 自动播放 selection, default 关闭.
// 0=关闭, 1=首次进入自动播放 (once per process launch),
// 2=每次打开自动播放 (launch + every foreground return).
// Old bool key migrated: ON -> 1 (首次进入).
static NSString * const kAutoPlayModeDefaultsKey = @"CodaTweakAutoPlayMode";
static NSString * const kAutoPlayOnLaunchDefaultsKey = @"CodaTweakAutoPlayOnLaunchEnabled";
// v1.35 test: 探索页已在顶部时点底部探索弹出搜索输入, default OFF.
static NSString * const kExploreTopSearchDefaultsKey = @"CodaTweakExploreTopSearchEnabled";
// custom: intercept the host Now Playing page with the plugin's own
// QQ-style full-screen player (default ON; OFF restores host page).
static NSString * const kCustomPlayerDefaultsKey = @"CodaTweakCustomPlayerEnabled";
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

/// PUBLISHER-SEND TEST BUILD (v1.27, option 4): the native mini
/// player's tap closure — the app's own Button action that sets
/// PlayerService.showNowPlaying = true. It sets the @Published flag
/// via the key-path setter, which updates the value AND emits via
/// the CurrentValueSubject, so SwiftUI presents Now Playing. There
/// is no setter symbol and no CurrentValueSubject.send symbol in
/// the binary (verified by full LC_SYMTAB parse of beta1 and beta3:
/// `send` lives in the Combine framework, not the app), so the
/// closure itself is called instead of resolving `send` by name.
/// The closure is a () -> Void Swift closure; its context (x0) is a
/// box whose first slot is the PlayerService singleton. Calling it
/// runs exactly the code path the native tap runs, so it emits the
/// same way. HIGH RISK test build: if the calling convention or the
/// context layout is wrong, it crashes — the .ips will show the
/// closure as the frame. Only ever called from the Safari tap chain
/// (first in the chain, latency fix), never on launch, never for other taps.
static const char * const kMiniPlayerSetClosurePrefix = "_$s8CodaCore16IOSMiniPlayerBarV14showNowPlaying";
static const char * const kMiniPlayerSetClosureSuffix = "LLyyFyyXEfU_";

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
static const CGFloat kCoverSize = 36.0; // v1.36 test: Safari cover enlarged to match scroll-collapse (user: too small)
static const CGFloat kSwipeCommitDistance = 28.0; // swipe-up / horizontal commit threshold
static const CGFloat kSwipePredictedDistance = 72.0;
static const NSTimeInterval kSlidePendingTimeout = 2.0; // swipe slide: wait this long for the new title
static const CGFloat kDragLiftFactor = 0.35;     // pill follows the finger
static const CGFloat kDragLiftMax = 20.0;
static const CGFloat kMarqueeSpeed = 30.0;       // pt per second
// v1.30 fully drawn scroll-collapse thresholds: collapse after
// scrolling down this far from the anchor; near-top offset at
// or below which the bar is always expanded. Scrolling up
// never expands (user correction 2026-12-14).
static const CGFloat kDrawnCollapseDistance = 24.0;
static const CGFloat kDrawnTopOffset = 24.0;
// Native expanded tab-item metrics measured pixel-by-pixel
// from the user's 1260px-wide (3x, 420pt) comparison
// screenshots 2026-12-14: icon image centres sit 24pt below
// the 62pt glass top (glyph centres 23.8pt), label glyphs
// span y 40.7..49.7pt (centre 45pt), and the three item
// centres are 120pt apart (screen x 90/210/330), not the
// 126pt thirds of the 378pt glass. Icon images render at
// their intrinsic size (house 33x28, safari/library 27x27),
// never forced into a square frame.
static const CGFloat kDrawnTabIconCenterY = 24.0;
static const CGFloat kDrawnTabLabelCenterY = 45.0;
static const CGFloat kDrawnTabLabelHeight = 12.0;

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

/// Fresh (uncached) glass effect instance. On a verdict flip
/// every glass view gets a fresh instance so the iOS 26
/// material re-resolves for the new style in BOTH directions
/// (dark->light could keep the dark material while explicit
/// foregrounds already flipped, iOS 26 video 2026-12-15).
static UIVisualEffect *CodaFreshGlassEffect(void) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass) {
        UIVisualEffect *effect = nil;
        SEL glassEffectSel = NSSelectorFromString(@"glassEffect");
        if ([glassClass respondsToSelector:glassEffectSel]) {
            effect = ((id (*)(id, SEL))objc_msgSend)(glassClass, glassEffectSel);
        }
        if (!effect) effect = [[glassClass alloc] init];
        if ([effect isKindOfClass:[UIVisualEffect class]]) return effect;
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
}

/// A FRESH glass effect for the selected-tab highlight, tinted
/// for the current appearance. This must never reuse
/// CodaGlassEffect's cached instance: tinting that shared
/// effect would tint every capsule/player/tab glass in the
/// bar. Runtime lookup for the same older-SDK reason as above;
/// falls back to a thin system material blur where UIGlassEffect
/// is unavailable.
static UIVisualEffect *CodaTintedGlassEffect(UIColor *tint) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass) {
        UIVisualEffect *effect = [[glassClass alloc] init];
        if ([effect isKindOfClass:[UIVisualEffect class]]) {
            SEL tintSel = NSSelectorFromString(@"setTintColor:");
            if (tint && [effect respondsToSelector:tintSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(effect, tintSel, tint);
            }
            return effect;
        }
    }
    return [UIBlurEffect effectWithStyle:
        UIBlurEffectStyleSystemThinMaterial];
}

/// v1.31 liquidglass6: selected-tab highlight states.
/// Rest 微毛玻璃 = real ultra-thin blur material + whisper
/// of white fill. Drag/press-hold 透亮液态玻璃 = CLEAR
/// UIGlassEffect, no tint/wash, gloss + bright rim.
/// History (device verdicts 2026-12-14): regular glass at
/// rest read as bright liquid capsule (liquidglass4
/// "静止还是液态玻璃背景"); fill-only at rest read as no
/// frost at all (liquidglass5 "静止的时候它根本就不是
/// 毛玻璃"); regular glass on press read as defined
/// capsule but not 透亮 (liquidglass5 "按住的时候不是
/// 透亮液态"); clear glass with white tint read milky
/// (liquidglass3/4). So: rest gets an actual blur
/// material (frost you can see), press gets clear glass
/// with zero tint/wash plus a top gloss gradient so it
/// reads as a bright lens instead of milk.
static UIVisualEffect *CodaHighlightGlassEffect(BOOL dark) {
    (void)dark;
    // liquidglass17: ultra-thin alpha 0.88 read flat
    // colour, backdrop text too sharp vs native
    // (screenshots 2026-12-14: native rest capsule
    // background text strongly diffused, plugin sharp;
    // "实实在在的有模糊上的轻微毛玻璃"). Stronger
    // blur radius (thin material) at alpha 0.55:
    // real diffusion yet see-through (thin alpha 1.0
    // in liquidglass15 read opaque).
    return [UIBlurEffect effectWithStyle:
        UIBlurEffectStyleSystemThinMaterial];
}
/// At-rest fill over the ultra-thin blur. liquidglass6
/// full strength read 太模糊， liquidglass7 alpha 0.5
/// read 又太浅了 (comparison video 2026-12-14: native
/// rest pill is a defined grey-white frosted capsule,
/// ours nearly invisible). Middle ground liquidglass8:
/// blur alpha 0.72, wash back up a touch.
static const CGFloat kCodaHighlightRestFrostAlpha = 0.55;
static UIColor *CodaHighlightWashColor(BOOL dark) {
    // liquidglass13: white wash read 泛白 on device vs
    // native 浅深色浅毛玻璃 (screenshots 2026-12-14:
    // plugin rest pill ~RGB180, native ~RGB117 over the
    // same backdrop). black0.30 then overshot: video
    // 2026-12-14 rest pill read solid mid-grey, user
    // "浅深色还是太深了，改成和原版一致". Midway
    // liquidglass14: black0.15 light / white0.10 dark.
    // liquidglass15: flat grey paint, no frost (device
    // screenshots 2026-12-14 native vs plugin: native
    // capsule ~RGB225-235 with background text diffused
    // through it, plugin flat ~RGB210-220 grey). Real
    // 毛玻璃: systemThinMaterial at alpha 1.0 for actual
    // diffusion, wash cut to a whisper so blurred
    // backdrop content shows through; tone comes from
    // the frost itself, not paint.
    // liquidglass17: wash ~0 so tone/diffusion come
    // from the blur itself, not a colour layer.
    return dark
        ? [UIColor colorWithWhite:1.0 alpha:0.01]
        : [UIColor colorWithWhite:0.0 alpha:0.01];
}
/// Drag body presence (liquidglass8): rim-only read 太
/// 透明了没有液态玻璃的边缘效果 vs native lens in the
/// comparison video. Slight body fill, still transparent,
/// icons/labels above the pill stay crisp.
static UIColor *CodaHighlightDragBodyColor(BOOL dark) {
    return dark
        ? [UIColor colorWithWhite:0.0 alpha:0.03]
        : [UIColor colorWithWhite:1.0 alpha:0.04];
}
/// Soft at-rest rim: native rest pill has no defined bright
/// edge. Separator colour read as a drawn capsule outline.
static UIColor *CodaHighlightRestBorderColor(BOOL dark) {
    // liquidglass13: rim follows the grey wash — soft
    // dark edge in light mode, not a white outline.
    // liquidglass14: softened with the wash (0.10->0.06).
    return dark
        ? [UIColor colorWithWhite:1.0 alpha:0.12]
        : [UIColor colorWithWhite:0.0 alpha:0.06];
}

/// Press-hold/drag liquid glass (liquidglass7): NO effect
/// at all — super-transparent rim-only capsule. Clear
/// UIGlassEffect stacked over the tab glass still blurred
/// the icons/text beneath (liquidglass6 device verdict:
/// "拖动的时候还是模糊的，看不到下面按钮的图案和文字";
/// user then asked "拖动的时候胶囊变超透明液态"), so
/// maximum transparency wins over a real glass effect:
/// frost subview alpha 0, clear fill, bright rim, whisper
/// of gloss, icons/labels lifted above the pill.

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
// (v1.33: the read-side stale-rate guard globals are gone —
// real playback is proven by write-side elapsed advance, see
// seenRealPlaybackWrite. Read elapsed is extrapolated from the
// stale rate and a restored title looks "changed", so the old
// guard passed on cold start.)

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
    ".globl _CodaSwiftCallSeek\n"
    ".private_extern _CodaSwiftCallSeek\n"
    "_CodaSwiftCallSeek:\n"          // x0 = fn, x1 = self, d0 = seconds
    "  stp x20, x30, [sp, #-16]!\n"
    "  mov x16, x0\n"
    "  mov x20, x1\n"
    "  mov x0, #0\n"                 // nil completion closure (fn)
    "  mov x1, #0\n"                 // nil completion closure (ctx)
    "  blr x16\n"
    "  ldp x20, x30, [sp], #16\n"
    "  ret\n"
);
extern void CodaSwiftCallVoid(uintptr_t fn, id self);
extern void CodaSwiftCallSeek(uintptr_t fn, id self, double seconds);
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

/// custom QQ-style player: PlayerService.seek(to:completion:)
/// resolved by symbol shape (prefix + "4seek2to"), validated like
/// the other direct calls. NO when unresolved/unverified — the
/// thin progress bar then stays display-only rather than risking
/// a wrong-address call.
static BOOL CodaSeekPlayerService(double seconds) {
    static uintptr_t seekAddr = 0;
    static BOOL seekResolved = NO;
    if (!seekResolved) {
        seekResolved = YES;
        const struct nlist_64 *symbols = NULL;
        const char *strings = NULL;
        uint32_t count = 0, strsize = 0;
        uintptr_t slide = 0;
        if (CodaMainBinarySymtab(&symbols, &strings, &count,
                                 &strsize, &slide)) {
            const char *prefix = "_$s8CodaCore13PlayerServiceC";
            size_t prefixLen = strlen(prefix);
            for (uint32_t i = 0; i < count; i++) {
                const struct nlist_64 *nl = &symbols[i];
                if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
                if (nl->n_value == 0 || nl->n_sect == 0) continue;
                const char *symName = strings + nl->n_un.n_strx;
                if (strncmp(symName, prefix, prefixLen) != 0) continue;
                if (strstr(symName, "4seek2to") == NULL) continue;
                if (strstr(symName, "acfU") != NULL) continue;
                uintptr_t addr = (uintptr_t)nl->n_value + slide;
                if (!CodaAddressIsInTextSegment(addr)) continue;
                seekAddr = addr;
                break;
            }
        }
    }
    if (seekAddr == 0) return NO;
    if (!CodaResolvePlayerAddresses()) return NO;
    id svc = CodaPlayerServiceInstance();
    if (!svc || !CodaIsValidPlayerService(svc)) return NO;
    CodaSwiftCallSeek(seekAddr, svc, seconds);
    return YES;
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

/// PUBLISHER-SEND TEST BUILD: resolve the mini-player tap closure's
/// runtime address, once. Shape-match (like advanceToNext): the
/// file hash in the mangled name may change between builds, so match
/// by prefix + suffix. The suffix pins the base closure, not the
/// _TA thunk variants (they end in _TA / _TA.76). 0 = could not
/// resolve (the publisher-send route is then skipped and the tap
/// fails exactly as before). Build-independent: works on beta1,
/// beta3, and beta4 (build 19) as long as the closure symbol is
/// present — no hard-coded address.
static uintptr_t gMiniPlayerSetClosureAddr = 0;
static BOOL gMiniPlayerSetClosureResolved = NO;
static uintptr_t CodaResolveMiniPlayerSetClosureAddress(void) {
    if (gMiniPlayerSetClosureResolved) return gMiniPlayerSetClosureAddr;
    gMiniPlayerSetClosureResolved = YES;
    const struct nlist_64 *symbols = NULL;
    const char *strings = NULL;
    uint32_t count = 0, strsize = 0;
    uintptr_t slide = 0;
    if (!CodaMainBinarySymtab(&symbols, &strings, &count, &strsize, &slide)) return 0;
    size_t prefixLen = strlen(kMiniPlayerSetClosurePrefix);
    for (uint32_t i = 0; i < count; i++) {
        const struct nlist_64 *nl = &symbols[i];
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        if (nl->n_value == 0 || nl->n_sect == 0) continue;
        const char *symName = strings + nl->n_un.n_strx;
        if (strncmp(symName, kMiniPlayerSetClosurePrefix, prefixLen) != 0) continue;
        if (!CodaStringEndsWith(symName, kMiniPlayerSetClosureSuffix)) continue;
        uintptr_t addr = (uintptr_t)nl->n_value + slide;
        if (!CodaAddressIsInTextSegment(addr)) continue;
        gMiniPlayerSetClosureAddr = addr;
        return addr;
    }
    return 0;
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

/// A single-line label that scrolls horizontally when its text is too
/// long for the available width, and stays still when it fits.
/// v1.34 (user direction 2026-12-16): no ping-pong marquee — like the
/// lock-screen player, long text scrolls continuously in one
/// direction, a second copy following after a gap so the loop wraps
/// seamlessly with no scroll-back and no jump/reset. Each cycle
/// pauses at the start (text at rest, beginning visible) before
/// scrolling again (user direction 2026-12-16).
/// Never scrolls with Reduce Motion on.
@interface CodaMarqueeLabel : UIView

@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, assign) CGFloat availableWidth;

- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)color;

@end

/// Gap between the end of the text and its repeating copy, so the
/// wrap reads as one continuous lock-screen-style scroll.
static const CGFloat kScrollRepeatGap = 40.0;
/// Pause at the start of each scroll cycle, text at rest.
static const NSTimeInterval kScrollStartPause = 1.8;

@implementation CodaMarqueeLabel {
    UIView *_scrollContent;
    UILabel *_label;
    UILabel *_label2;
    NSInteger _scrollGeneration;
    BOOL _scrolling;
    CGFloat _scrollDistance;
}

- (instancetype)initWithFont:(UIFont *)font textColor:(UIColor *)color {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.font = font;
    self.textColor = color;
    _scrollContent = [[UIView alloc] init];
    [self addSubview:_scrollContent];
    _label = [[UILabel alloc] init];
    _label.font = font;
    _label.textColor = color;
    _label.numberOfLines = 1;
    [_scrollContent addSubview:_label];
    _label2 = [[UILabel alloc] init];
    _label2.font = font;
    _label2.textColor = color;
    _label2.numberOfLines = 1;
    _label2.hidden = YES;
    [_scrollContent addSubview:_label2];
    return self;
}

- (void)setText:(NSString *)text {
    if ([_text isEqualToString:text]) return;
    _text = [text copy];
    _label.text = _text;
    _label2.text = _text;
    [self setNeedsLayout];
    [self restartScroll];
}

- (void)setFont:(UIFont *)font {
    _font = font;
    _label.font = font;
    _label2.font = font;
    [self setNeedsLayout];
    [self restartScroll];
}

- (void)setTextColor:(UIColor *)textColor {
    _textColor = textColor;
    _label.textColor = textColor;
    _label2.textColor = textColor;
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
    _scrollContent.frame = self.bounds;
    // Keep both copies vertically centred; x is driven by the
    // continuous scroll animation on the content layer.
    CGSize size = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, self.bounds.size.height)];
    CGFloat y = (self.bounds.size.height - size.height) / 2.0;
    _label.frame = CGRectMake(0, y, size.width, size.height);
    _label2.frame = CGRectMake(_scrollDistance, y, size.width, size.height);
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
    // A lyric line replaces the title mid-scroll; cancel the old
    // scroll animation first or it keeps dragging the label under
    // the new text.
    [_scrollContent.layer removeAllAnimations];
    _scrollContent.transform = CGAffineTransformIdentity;
    _label2.hidden = YES;
    _scrollDistance = 0;
    if (![self needsScroll]) return;
    _scrolling = YES;
    _scrollDistance = [self textWidth] + kScrollRepeatGap;
    _label2.hidden = NO;
    [self setNeedsLayout];
    // One direction, constant speed, repeating, with a pause at the
    // start of each cycle: hold at 0, then scroll one text+gap
    // width, at which point the second copy sits where the first
    // started, so the repeat lands back on the pause invisibly.
    NSTimeInterval scrollDuration = _scrollDistance / kMarqueeSpeed;
    NSTimeInterval cycleDuration = kScrollStartPause + scrollDuration;
    CAKeyframeAnimation *scroll =
        [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    scroll.values = @[@0, @0, @(-_scrollDistance)];
    scroll.keyTimes = @[@0,
                        @(kScrollStartPause / cycleDuration),
                        @1];
    scroll.duration = cycleDuration;
    scroll.repeatCount = HUGE_VALF;
    scroll.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    scroll.removedOnCompletion = NO;
    [_scrollContent.layer addAnimation:scroll forKey:@"CodaContinuousScroll"];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // Layer animations do not survive being taken out of the window;
    // restart the continuous scroll when the bar comes back.
    if (self.window) [self restartScroll];
}

- (void)removeFromSuperview {
    _scrollGeneration++;
    _scrolling = NO;
    [_scrollContent.layer removeAllAnimations];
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
// v1.33 test (lyrics toggle): 底栏歌词显示, default OFF. The
// cached* fields hold the true song metadata captured from the
// track-start Now Playing write (see noteNowPlayingInfoWrite:);
// lyric-line writes after that never replace them. lastRaw*
// remembers the last raw title/artist seen so a suppressed lyric
// line is logged once per line, not once per refresh.
@property (nonatomic, assign) BOOL barLyricsEnabled;
// Test (autoplay mode): 0=关闭 (default), 1=首次进入, 2=每次打开.
// autoPlayEntryID makes it fire at most once per entry.
@property (nonatomic, assign) NSInteger autoPlayMode;
@property (nonatomic, assign) NSInteger autoPlayEntryID;
@property (nonatomic, assign) NSInteger autoPlayAttempts;
// v1.36 (autoplay latch): fires this entry + elapsed at
// last fire, for post-fire verification / bounded retry.
@property (nonatomic, assign) NSInteger autoPlayFireCount;
@property (nonatomic, assign) double autoPlayFireElapsed;
@property (nonatomic, assign) BOOL autoPlayForceNextAttempt;
// v1.35 test: default OFF.
@property (nonatomic, assign) BOOL exploreTopSearchEnabled;
@property (nonatomic, copy) NSString *cachedSongTitle;
@property (nonatomic, copy) NSString *cachedSongArtist;
@property (nonatomic, copy) NSString *cachedSongAlbum;
@property (nonatomic, assign) double cachedSongDuration;
@property (nonatomic, assign) double lastInfoElapsed;
// v1.33 fix (cold-start play icon): Coda's restoreState writes
// updateMetadata (rate 1.0, elapsed 0, playbackState .playing)
// for the restored PAUSED track and never corrects it, so rate
// alone says "playing" on first entry. Real playback is proven
// only by Now Playing WRITES whose elapsed advances while
// rate > 0 (samplePlaybackClock / lyric publishes); the
// restore/metadata/artwork writes all carry elapsed 0 and the
// toggle write only anchors. Until then the button shows play.
@property (nonatomic, assign) BOOL seenRealPlaybackWrite;
@property (nonatomic, assign) double realPlaybackAnchorElapsed;
@property (nonatomic, copy) NSString *lastRawInfoTitle;
@property (nonatomic, copy) NSString *lastRawInfoArtist;
// v1.33 test (lyrics smooth): song-level identity/title last shown
// on the bars, independent of the lyric line currently displayed,
// plus the last display title (for once-per-line logging) and the
// song identity each surface's cover was last set for.
@property (nonatomic, copy) NSString *lastBarSongIdentity;
@property (nonatomic, copy) NSString *lastBarDisplayTitle;
@property (nonatomic, copy) NSString *lastSafariCoverIdentity;
@property (nonatomic, copy) NSString *lastDrawnCoverIdentity;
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
@property (nonatomic, weak) UIViewController *cachedSettingsVC; // perf: avoid 5000-node rescan every 1s
@property (nonatomic, assign) CFAbsoluteTime lastSettingsSearchTime;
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
// (v1.27 publisher-send latency fix: the 0.4s passthrough verify is
// gone — the tap handler tries the publisher-send first and falls
// back immediately — so there is no async fallback to guard.)
@property (nonatomic, strong) NSMutableSet<UIPanGestureRecognizer *> *capsuleWindowPans;
@property (nonatomic, strong) NSMutableSet<UITapGestureRecognizer *> *capsuleWindowTaps;
@property (nonatomic, weak) UIView *passthroughTargetView;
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
// the same image on every tick.
@property (nonatomic, strong) UIImage *appliedHomeSourceImage;
@property (nonatomic, strong) UIImage *appliedLibrarySourceImage;
// custom: Now Playing page adjustments (bottom inset for the resident
// bar, hidden volume/skip controls, vertical swipe to change track).
@property (nonatomic, weak) UIViewController *npAdjustedController;
@property (nonatomic, weak) UIPanGestureRecognizer *npSwipePan;
@property (nonatomic, assign) BOOL npSwipeCommitted;
@property (nonatomic, assign) CGPoint npSwipeStart;
@property (nonatomic, assign) BOOL npSwipeEligible;
// custom QQ-style player: lyric preview overlay + control masks.
@property (nonatomic, weak) UIView *npPreviewView;
@property (nonatomic, strong) NSArray<UILabel *> *npPreviewLabels;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *npMaskViews;
@property (nonatomic, weak) UITapGestureRecognizer *npBlankTap;
@property (nonatomic, strong) NSDictionary<NSString *, NSValue *> *npAXFrames;
@property (nonatomic, strong) NSArray<NSString *> *npAXLyricLines;
@property (nonatomic, strong) NSArray<NSValue *> *npAXLyricFrames;
@property (nonatomic, assign) BOOL npPanelOpen;
@property (nonatomic, weak) id npLyricsToggleElement;
@property (nonatomic, assign) CGFloat npUtilityMinY;
@property (nonatomic, copy) NSString *npCurrentLyricLine;
@property (nonatomic, copy) NSString *npLyricSongKey;
@property (nonatomic, strong) NSMutableDictionary *npLyricCache;
@property (nonatomic, weak) UIView *npQQPanel;
@property (nonatomic, weak) UILabel *npQQTitleLabel;
@property (nonatomic, weak) UILabel *npQQArtistLabel;
@property (nonatomic, weak) UIButton *npQQFavoriteButton;
@property (nonatomic, weak) UIView *npQQProgressFill;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *npAXElements;
@property (nonatomic, assign) BOOL npFavoriteLiked;
@property (nonatomic, assign) BOOL customPlayerEnabled;
@property (nonatomic, strong) UIViewController *customPlayerController;
@property (nonatomic, assign) BOOL customPlayerFullLyrics;
@property (nonatomic, strong) NSTimer *customPlayerTimer;
@property (nonatomic, assign) NSTimeInterval customPlayerForwardingUntil;
@property (nonatomic, weak) UIVisualEffectView *middleCapsule;
@property (nonatomic, weak) UIView *miniContent;
@property (nonatomic, weak) UIImageView *coverView;
@property (nonatomic, weak) CodaMarqueeLabel *titleMarquee;
@property (nonatomic, weak) CodaMarqueeLabel *subtitleMarquee;
@property (nonatomic, weak) UIButton *playPauseButton;
// v1.30 Safari appearance mirroring (drawn11): resolved page
// appearance for the Safari host, same any-Dark-wins rule as
// the drawn bar. Unspecified until first resolve.
@property (nonatomic, assign) UIUserInterfaceStyle safariAppearanceStyle;
// v1.32 test (user 2026-12-15): ONE shared verdict, the
// Safari player colour logic. Safari side buttons +
// capsule and every scroll-collapse element (expanded
// player, bottom tab bar, collapsed capsule + pill)
// wear this single verdict; no element resolves or
// flips independently while scrolling.
@property (nonatomic, assign) UIUserInterfaceStyle sharedAppearanceStyle;
// v1.31 liquidglass18: page-luminance appearance verdict
// shared by drawn + Safari hosts (dark-mode light pages).
@property (nonatomic, assign) CGFloat appearanceLuminance;
@property (nonatomic, assign) CGFloat appearanceDarkFrac;
@property (nonatomic, assign) CGFloat appearanceLightFrac;
@property (nonatomic, assign) CFAbsoluteTime appearanceSampleTime;
@property (nonatomic, assign) UIUserInterfaceStyle appearancePendingStyle;
@property (nonatomic, assign) CFAbsoluteTime appearancePendingSince;
// v1.31 liquidglass19: foreground-resume burst window.
// Returning from background, both bars showed the wrong
// colour first and corrected ~1s later (0.4s sample
// throttle + 0.25s sustain + 1s heartbeat). Inside this
// window sampling is unthrottled and verdicts apply at
// once; the last verdict is never reset on resume.
@property (nonatomic, assign) CFAbsoluteTime appearanceResumeStart;
@property (nonatomic, assign) CFAbsoluteTime appearanceResumeUntil;
// v1.31 liquidglass22: while a modal (Now Playing) is up or
// dismissing, the appearance verdict is frozen at its
// pre-modal value — the modal's own colour must not be
// sampled (user report 2026-12-14: after leaving Now
// Playing the bar wore the player page colour, then
// corrected). Sampling resumes once dismissal completes.
@property (nonatomic, assign) BOOL appearanceModalFrozen;
// v1.33 test (iOS 26 video 2026-12-15): after leaving
// Now Playing the bar flipped colour repeatedly while
// scrolling the same page, until a tab tap stabilised
// it. Modal exit used to open the page-change immediate
// window, and the scroll-view identity / will-appear
// refreshes after dismissal kept re-opening it, so
// mid-scroll samples of colourful cards flipped the
// verdict. Modal exit now keeps the pre-modal verdict,
// closes any refresh window, re-anchors page identity,
// and this grace period suppresses identity/will-appear
// refreshes (extended while scrolling) until a real
// tab switch or settled page change.
@property (nonatomic, assign) CFAbsoluteTime appearanceModalExitGraceUntil;
@property (nonatomic, assign) CFAbsoluteTime appearanceModalExitTime;
// v1.33 re-issue (user video 2026-12-15): tapping an
// album/artist inside Now Playing dismisses the player
// first and pushes the destination only after dismissal
// finishes (Coda openPlayerDestination /
// finishPlayerDismissal), so the push lands inside the
// modal-exit grace above and was suppressed as same-page
// identity hop — bar kept the old page colour on the new
// dark album page. Anchor = selected tab's navigation
// depth when the modal froze / exited; a depth change
// during grace is a genuine push/pop, never same-page
// scrolling, and ends grace with an immediate recolour.
@property (nonatomic, assign) NSInteger appearanceModalAnchorNavDepth;
// v1.32 test1: scroll freeze. iOS 26 report 2026-12-14:
// scrolling the colourful 推荐 page flipped the bar
// light/dark repeatedly (iOS 27 normal on the same
// build — inference: luminance samples taken mid-scroll
// cross the thresholds as cards pass under the sampled
// rows, sample/render timing differing by OS). While
// the page scrolls (drag/decelerate/pan, or the offset
// is moving between resolves) and for 1.2s after, the
// verdict is frozen; re-evaluation happens on page /
// tab change (new scroll view), foreground, modal exit
// and after scroll settles with a sustained verdict.
@property (nonatomic, assign) CFAbsoluteTime appearanceScrollFreezeUntil;
@property (nonatomic, assign) BOOL appearanceScrollFrozen;
@property (nonatomic, weak) UIScrollView *appearanceLastScroll;
@property (nonatomic, assign) CGPoint appearanceLastOffset;
@property (nonatomic, assign) CFAbsoluteTime appearanceLastResolveTime;
// v1.31 page-change refresh (user report 2026-12-14,
// iOS 27): the scroll-freeze build made page switches
// change colour too slowly (0.4s sample throttle +
// 0.8s sustain + freeze tail). Same-page scrolling
// stays frozen, but a page change (new scroll view,
// tab switch, push/pop appearance, modal exit,
// foreground) opens this short window: sampling is
// unthrottled, scroll-freeze and sustain are bypassed,
// and the verdict applies at once.
@property (nonatomic, assign) CFAbsoluteTime appearancePageRefreshUntil;
@property (nonatomic, assign) NSInteger appearanceLastSelectedIndex;
@property (nonatomic, assign) BOOL appearancePageIdentityKnown;
@property (nonatomic, assign) CFAbsoluteTime appearancePageRefreshLastTrigger;
// v1.33 delayed recheck (user 2026-12-15): a new page's
// background can load slowly (light first, dark seconds
// later) after the immediate page-change verdict. Two
// finite probes at +1.2s/+2.4s re-judge, then freeze as
// before. Generation cancels probes on newer page
// change / modal entry / same-page modal exit.
@property (nonatomic, assign) NSUInteger appearanceRecheckGeneration;
// v1.33 re-issue (user video 2026-12-15): toggling the
// system light/dark mode inside the app recoloured the
// page but not the bar - same-page scroll freeze/hold
// blocked every re-judge and nothing watched the trait.
// Track the window style across resolves; a change is a
// genuine appearance change (like a page change), never
// same-page scrolling, so it opens the immediate window
// plus the finite delayed rechecks. If it happens while
// a modal is up, the modal freeze still holds and the
// refresh is deferred to modal exit instead of the
// same-page keep.
@property (nonatomic, assign) UIUserInterfaceStyle appearanceLastWindowStyle;
@property (nonatomic, assign) BOOL appearanceTraitChangedWhileModal;
// v1.33 re-issue (iOS 26 video 2026-12-15): light->dark
// settled, dark->light flipped back dark while scrolling.
// The dark verdict gate was far easier to pass than the
// light gate (darkFrac alone), so delayed rechecks /
// identity-hop refreshes sampling colourful cards mid-
// scroll re-flipped dark and the strict light gate never
// recovered. For a finite window after a trait change
// the new window style is authoritative unless the page
// background is strongly opposite (light playlist page
// in dark mode / dark artwork page in light mode).
@property (nonatomic, assign) CFAbsoluteTime appearanceTraitRefreshUntil;
// v1.33 re-issue (iOS 26, user 2026-12-15): the finite
// 3.2s trait-refresh window was not enough - dark->light
// still flipped repeatedly while scrolling (delayed
// recheck probes deferred by scrolling landed after the
// window expired and re-opened the immediate window on
// card samples; scroll-view identity hops / will-appear
// refreshes did the same), and only entering an album
// page and coming back settled it. A trait change now
// freezes the verdict at the NEW window style until a
// genuine page navigation (tab switch or nav-depth
// push/pop) - same-page scrolling, identity hops,
// will-appear bursts and recheck probes can never flip
// it. Genuine navigation ends the freeze and the normal
// page-change judgement decides (light playlist page in
// dark mode / dark album page in light mode preserved).
// Unspecified style = freeze inactive.
@property (nonatomic, assign) UIUserInterfaceStyle appearanceTraitFreezeStyle;
@property (nonatomic, assign) NSInteger appearanceTraitFreezeNavDepth;
@property (nonatomic, assign) NSInteger appearanceTraitFreezeSelectedIndex;
@property (nonatomic, assign) CGFloat drawnTabPressFingerX;
// v1.27 optimistic play/pause: the tap flips the icon at once so it
// feels instant; the 1s timer / 0.5s refresh is the source of truth
// and reconciles on the next sync. playPauseShowsPlaying is what the
// button currently displays (YES = pause icon = playing).
// hasOptimisticPlayPause marks a flip not yet confirmed by a sync;
// optimisticPlayPauseTime is when it happened (grace window — see
// refreshNowPlaying).
@property (nonatomic, assign) BOOL playPauseShowsPlaying;
@property (nonatomic, assign) BOOL hasOptimisticPlayPause;
// v1.31 liquidglass21: loading-spinner play state (user request
// 2026-12-14). Tap-to-play on a slow-loading song used to flip
// to the pause icon optimistically, then the sync reverted it
// to play while still buffering. Now tap-to-play (and swipe /
// prev / next into a new track) enters a loading state: a
// spinner replaces the icon on all three play buttons (Safari
// capsule + drawn expanded + drawn pill, shared state) until
// real playback is detected (rate > 0 AND elapsed advancing),
// however long that takes. Tapping during loading pauses
// directly and cancels the spinner.
@property (nonatomic, assign) BOOL playLoading;
@property (nonatomic, strong) NSDate *playLoadingSince;
@property (nonatomic, assign) double playSyncLastElapsed;
@property (nonatomic, strong) NSTimer *playLoadingPollTimer;
// v1.31 liquidglass22: external track change / song tap also
// loads. playIntentPlaying = playback is intended (tap-play,
// swipe, transport, real playback seen, or a new track was
// selected); cleared only by an explicit pause tap. A new
// track identity (title|artist|album|duration) arriving while
// not really playing enters the spinner at once instead of
// showing the play icon and flipping to pause once audio
// starts (user report 2026-12-14).
@property (nonatomic, assign) BOOL playIntentPlaying;
@property (nonatomic, copy) NSString *lastTrackIdentity;
@property (nonatomic, strong) NSDate *optimisticPlayPauseTime;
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
@property (nonatomic, assign) NSUInteger dismissalShrinkGeneration;
@property (nonatomic, assign) BOOL swipeUpHapticFired;
@property (nonatomic, assign) BOOL slideNext; // pending slide direction: YES = next
@property (nonatomic, assign) BOOL slidePending;
@property (nonatomic, strong) NSDate *slidePendingSince; // when the swipe set slidePending (timeout)


// v1.30 fully drawn scroll-collapse bar. drawnActive while the
// drawn bar owns the bottom of the screen (scroll-collapse +
// portrait); the native tab bar + accessory stay hidden through
// the Safari maintain path the whole time. Geometry frames are
// cached from the native chrome before hiding (derived fallback
// per frame). The hidden accessory's exact alpha/interaction are
// remembered so restore is exact.
@property (nonatomic, assign) BOOL drawnActive;
@property (nonatomic, assign) BOOL drawnCollapsed;
@property (nonatomic, assign) BOOL drawnAnimating;
@property (nonatomic, assign) CGFloat drawnMorphProgress;
@property (nonatomic, assign) CGFloat drawnMorphVelocity;
@property (nonatomic, assign) CGFloat drawnMorphTarget;
// Direction-aware tab/capsule morph curve anchors. The left
// button runs ahead of the player on collapse and mirrors on
// expand; anchoring at the retarget point keeps a mid-flight
// reversal continuous (no jump when direction flips).
@property (nonatomic, assign) CGFloat drawnTabCurveAnchorProgress;
@property (nonatomic, assign) CGFloat drawnTabCurveAnchorValue;
@property (nonatomic, assign) CGFloat drawnTransportCurveAnchorValue;
@property (nonatomic, assign) CFTimeInterval drawnMorphLastTimestamp;
@property (nonatomic, assign) BOOL drawnModalSuspended;
// Window-level player pan/tap (drawn12): Safari's capsule
// gestures live on the window and stay responsive through a
// modal dismissal; the drawn player's view-level gestures
// did not (user report 2026-12-14: after closing Now
// Playing in scroll-collapse mode, swiping the player was
// dead for a while; Safari style was fine). Same pattern:
// one pan+tap pair per live window, delegate-gated by
// location to the visible player rect.
@property (nonatomic, strong) NSMutableSet<UIPanGestureRecognizer *> *drawnWindowPans;
@property (nonatomic, strong) NSMutableSet<UITapGestureRecognizer *> *drawnWindowTaps;
@property (nonatomic, assign) CFAbsoluteTime drawnModalResumeTime;
@property (nonatomic, assign) CGFloat drawnAnchorOffset;
@property (nonatomic, assign) CGFloat drawnLastOffset;
@property (nonatomic, assign) NSInteger drawnLastSelected;
// Capsule-tap / tab-switch expand suppression (user
// requirements 2026-12-14): momentum/inertia already in
// motion when the user expands must not re-collapse the
// bar, but a finger actively sliding/dragging may collapse
// it directly, even in the same continuous drag, and even
// when the finger catches the page mid-momentum. While
// suppressed with no finger contact, the anchor tracks the
// momentum offset; once a finger catches the page the
// anchor freezes at the catch offset and collapse is
// measured from it exactly like the normal rule.
@property (nonatomic, assign) BOOL drawnCollapseSuppressed;
@property (nonatomic, assign) CGFloat drawnSuppressArmOffset;
@property (nonatomic, assign) BOOL drawnSuppressHoldLogged;
@property (nonatomic, assign) BOOL drawnSuppressCatchActive;
@property (nonatomic, strong) CADisplayLink *drawnDisplayLink;
@property (nonatomic, strong) CodaPassthroughView *drawnHost;
@property (nonatomic, strong) UIVisualEffectView *drawnExpandedPlayer;
@property (nonatomic, weak) UIView *drawnExpandedContent;
@property (nonatomic, weak) UIImageView *drawnExpandedCover;
@property (nonatomic, weak) CodaMarqueeLabel *drawnExpandedTitle;
@property (nonatomic, weak) CodaMarqueeLabel *drawnExpandedSubtitle;
@property (nonatomic, weak) UIButton *drawnPrevButton;
@property (nonatomic, weak) UIButton *drawnExpandedPlayButton;
@property (nonatomic, weak) UIButton *drawnNextButton;
@property (nonatomic, weak) NSLayoutConstraint *drawnPrevWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *drawnTextsTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *drawnExpandedPlayTrailingConstraint;
@property (nonatomic, weak) NSLayoutConstraint *drawnNextWidthConstraint;
@property (nonatomic, weak) NSLayoutConstraint *drawnNextTrailingConstraint;
@property (nonatomic, strong) UIVisualEffectView *drawnTabGlass;
@property (nonatomic, weak) UIVisualEffectView *drawnTabHighlight;
@property (nonatomic, assign) BOOL drawnTabDragging;
@property (nonatomic, assign) BOOL drawnTabDragLifted;
@property (nonatomic, assign) BOOL drawnTabDragSettling;
@property (nonatomic, assign) CGFloat drawnTabDragGrabOffset;
@property (nonatomic, assign) NSInteger drawnTabDragGeneration;
@property (nonatomic, assign) NSInteger drawnTabDragNearest;
@property (nonatomic, weak) UIPanGestureRecognizer *drawnTabDragPan;
// v1.31 liquidglass6 jelly physics for the dragged pill:
// spring centre follow, velocity squash, lift bounce.
@property (nonatomic, strong) CADisplayLink *drawnTabJellyLink;
@property (nonatomic, assign) CGFloat drawnTabJellyCenterX;
@property (nonatomic, assign) CGFloat drawnTabJellyVelocity;
@property (nonatomic, assign) CGFloat drawnTabJellyTargetX;
@property (nonatomic, assign) CGFloat drawnTabJellySquash;
@property (nonatomic, assign) CGFloat drawnTabJellySquashVelocity;
@property (nonatomic, assign) CGFloat drawnTabJellyLift;
@property (nonatomic, assign) CGFloat drawnTabJellyLiftVelocity;
@property (nonatomic, assign) NSInteger drawnTabJellySettleIndex;
@property (nonatomic, assign) NSInteger drawnTabJellySettleGeneration;
@property (nonatomic, assign) CFTimeInterval drawnTabJellyLastTime;
@property (nonatomic, assign) NSInteger drawnTabPressToken;
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightGloss;
// v1.31 liquidglass7: half-strength frost blur subview
// inside the highlight (alpha 0.5 at rest, 0 while
// dragging) + flag for icons/labels lifted above pill.
@property (nonatomic, weak) UIVisualEffectView *drawnTabHighlightFrost;
// v1.31 liquidglass8 drag liquid edge, strengthened in
// liquidglass12 (user rejected native-glass build,
// reverted to 8, then: no shadow under the pill while
// dragging + visible edge refraction, one whole liquid
// piece): gradient rim (bright specular top/bottom),
// chromatic fringe pair, top bevel highlight, bottom
// refraction band, bottom inner shade. NO drop shadow.
// Opacities follow the jelly lift value in the tick.
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightRim;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightRimMask;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightFringeL;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightFringeR;
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightBottomShade;
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightTopBevel;
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightBottomRefraction;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightInnerBevel;
// liquidglass12 lens detail (user): refraction is a BAND
// ~8pt wide INSIDE the pill perimeter, not a border
// line; tab-bar horizontal edges inside the frame read
// slightly narrower (compression lines inset from the
// pill top/bottom); icon+label under the pill magnify
// ~1.08x. Hard rim line softened accordingly.
@property (nonatomic, weak) CAGradientLayer *drawnTabHighlightBand;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightBandMask;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightEdgeDark;
@property (nonatomic, weak) CAShapeLayer *drawnTabHighlightEdgeLight;
@property (nonatomic, assign) BOOL drawnTabIconsLifted;
// v2.4 privatelens test: private _UILiquidLensView probe +
// lift-only lens for the scroll-collapse expanded tab bar.
// Rest state, Safari/original styles, landscape, widget,
// lyrics and autoplay are untouched; any probe/signature
// failure falls back to the v2.3 hand-drawn pill above.
@property (nonatomic, assign) BOOL drawnLensProbed;
@property (nonatomic, assign) BOOL drawnLensAvailable;
@property (nonatomic, assign) BOOL drawnLensActive;
@property (nonatomic, copy) NSString *drawnLensProbeSummary;
@property (nonatomic, strong) UIView *drawnLensView;
@property (nonatomic, strong) UIView *drawnLensContent;
@property (nonatomic, strong) UIView *drawnLensIdle;
@property (nonatomic, strong) CAShapeLayer *drawnLensIdleMask;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *drawnLensContentIcons;
@property (nonatomic, strong) NSMutableArray<UILabel *> *drawnLensContentLabels;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *drawnLensIdleIcons;
@property (nonatomic, strong) NSMutableArray<UILabel *> *drawnLensIdleLabels;
@property (nonatomic, assign) UIUserInterfaceStyle drawnAppearanceStyle;
@property (nonatomic, strong) NSMutableArray<UIButton *> *drawnTabButtons;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *drawnTabIcons;
@property (nonatomic, strong) NSMutableArray<UILabel *> *drawnTabLabels;
@property (nonatomic, strong) UIVisualEffectView *drawnCapsule;
@property (nonatomic, weak) UIButton *drawnCapsuleButton;
@property (nonatomic, weak) UIImageView *drawnCapsuleIcon;
@property (nonatomic, strong) UIVisualEffectView *drawnPill;
@property (nonatomic, weak) UIView *drawnPillContent;
@property (nonatomic, weak) UIImageView *drawnPillCover;
@property (nonatomic, weak) CodaMarqueeLabel *drawnPillTitle;
@property (nonatomic, weak) CodaMarqueeLabel *drawnPillSubtitle;
@property (nonatomic, weak) UIButton *drawnPillPlayButton;
@property (nonatomic, assign) CGRect drawnPlayerFrame;
@property (nonatomic, assign) CGRect drawnTabFrame;
@property (nonatomic, assign) CGRect drawnCapsuleFrame;
@property (nonatomic, assign) CGRect drawnPillFrame;
@property (nonatomic, assign) CGSize drawnGeometryWindowSize;
@property (nonatomic, strong) UIView *drawnHiddenAccessory;
@property (nonatomic, assign) CGFloat drawnHiddenAccessoryAlpha;
@property (nonatomic, assign) BOOL drawnHiddenAccessoryInteraction;
@property (nonatomic, assign) BOOL drawnAccessoryHiddenByUs;
@property (nonatomic, weak) UIScrollView *drawnScrollView;
@property (nonatomic, weak) UIScrollView *drawnPendingScrollView;
@property (nonatomic, assign) BOOL drawnPendingScrollKnown;
@property (nonatomic, assign) NSInteger drawnPendingScrollCount;
@property (nonatomic, assign) CFAbsoluteTime drawnLastForegroundPreserveTime;
@property (nonatomic, copy) NSString *drawnLastFailure;

+ (instancetype)sharedManager;
- (void)installIfNeeded;
- (void)applyCurrentStyle;
// v1.30 fully drawn scroll-collapse (defined below).
- (void)applyDrawnStyle;
- (void)maintainDrawnBar;
- (void)teardownDrawnStyleWithReason:(NSString *)reason;
- (void)removeAllPluginHostsForLandscape:(NSString *)reason;
- (void)removeAllPluginHostsForLandscape:(NSString *)reason force:(BOOL)force;
- (BOOL)deviceIsLandscape;
- (void)drawnStopDisplayLink;
// v2.4 privatelens (defined with the drawn tab drag code).
- (void)drawnLensProbeIfNeeded;
- (void)drawnLensCleanupWithReason:(NSString *)reason;
- (void)restoreHiddenBottomViews;
- (void)drawnForegroundReturn;
- (void)refreshNowPlaying;
- (void)refreshDrawnNowPlaying;
- (void)applyPlayButtonState;
- (void)setPlayLoading:(BOOL)loading reason:(NSString *)reason;
- (void)notePlaybackSyncRatePlaying:(BOOL)ratePlaying
                            playing:(BOOL)playing
                            elapsed:(NSNumber *)elapsedNum
                       titleChanged:(BOOL)titleChanged
                           identity:(NSString *)identity;
- (void)drawnHideAccessoryWithTabs:(UITabBarController *)tabs;
- (void)drawnRefreshZOrder;
- (void)safariUpdateAppearance;
- (void)drawnUpdateAppearance;
- (void)updateSharedBarAppearance;
- (void)applySafariAppearanceStyle:(UIUserInterfaceStyle)style detail:(NSString *)detail;
- (void)applyDrawnAppearanceStyle:(UIUserInterfaceStyle)style detail:(NSString *)detail;
- (void)appearanceResumeBurst;
- (void)appearancePageChangeRefresh:(NSString *)reason;
- (void)scheduleAppearanceDelayedRecheck:(NSString *)reason;
- (NSInteger)appearanceCurrentNavDepth;
- (void)cancelDismissalShrinkForInteraction:(NSString *)reason;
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
// custom QQ-style player (defined with the NP adjustments below).
- (void)recordLyricPreviewLine:(NSString *)line atElapsed:(double)elapsed;
- (void)layoutNowPlayingPreviewInView:(UIView *)root;
- (void)handleLyricPreviewTap:(UITapGestureRecognizer *)tap;
- (void)setCustomPlayerEnabled:(BOOL)enabled;
- (BOOL)isCustomPlayerOpen;
- (void)openCustomPlayer;
- (void)dismissCustomPlayerAnimated:(BOOL)animated;
- (void)refreshCustomPlayer;
- (void)handleNowPlayingBlankTap:(UITapGestureRecognizer *)tap;
// v1.27 fix #16 (passthrough): hitTest forwarding + window
// recognizers + the 0.4s verify/fallback (defined below their
// callers).
- (UIView *)passthroughTargetForHit:(UIView *)hit point:(CGPoint)point;
- (UIView *)passthroughTargetViewInWindow:(UIWindow *)window;
- (UIView *)findGraphicsViewInView:(UIView *)view inWindow:(UIWindow *)window;
// v1.27 fix #17: move the accessory to the capsule + window-wide
// graphics-view search + the positioned-accessory test.
- (UIView *)findGraphicsViewInWindow:(UIWindow *)window;
- (BOOL)positionAccessoryAtCapsule;
- (BOOL)isPositionedAccessoryView:(UIView *)view;
- (BOOL)isTabBarContainerChromeView:(UIView *)view;
- (void)ensureCapsuleWindowRecognizers;
- (void)handleCapsuleWindowTap:(UITapGestureRecognizer *)tap;
- (BOOL)isNowPlayingOpen;
// custom fix: is the topmost presented VC the full-screen Now Playing
// cover (vs a sheet/alert, which must still cover the bar)?
- (BOOL)isNowPlayingCoverPresentedInWindow:(UIWindow *)window;
- (UIViewController *)topmostPresentedViewControllerInWindow:(UIWindow *)window;
- (void)dismissNowPlayingCoverIfNeeded;
// v1.27 crash fix #2: breadcrumbs — one ring-log line that bypasses
// the log switch (so a previous run's last action survives even
// when the switch was off), and the two NSUserDefaults writers.
- (void)diagLogBreadcrumb:(NSString *)format, ...;
- (void)writePlayerCallBreadcrumbWithAction:(NSInteger)action service:(id)svc;
- (void)writeAccessoryBreadcrumb:(UIView *)view;
- (void)setDiagLogEnabled:(BOOL)enabled;
- (void)setBarLyricsEnabled:(BOOL)enabled;
- (void)setAutoPlayMode:(NSInteger)mode;
- (void)setExploreTopSearchEnabled:(BOOL)enabled;
- (BOOL)focusExploreSearchField:(NSString *)source;
- (void)scheduleAutoPlayForEntry:(NSString *)reason;
- (void)handlePlayPauseTapWithSource:(NSString *)source;
- (void)noteNowPlayingInfoWrite:(NSDictionary *)info;
- (void)resolveBarMetadataFromInfo:(NSDictionary *)info
                             title:(NSString **)outTitle
                            artist:(NSString **)outArtist
                             album:(NSString **)outAlbum;
- (NSString *)subtitleForArtist:(NSString *)artist album:(NSString *)album;
- (NSString *)barSongIdentityForInfo:(NSDictionary *)info
                        displayTitle:(NSString *)displayTitle
                              artist:(NSString *)artist
                               album:(NSString *)album
                           songTitle:(NSString **)outSongTitle;
- (NSString *)barSubtitleForDisplayTitle:(NSString *)title
                                  artist:(NSString *)artist
                                   album:(NSString *)album;
- (void)noteBarDisplayTitle:(NSString *)title songIdentity:(NSString *)identity;
// TRACE BUILD (v1.27 trace): start/stop the showNowPlaying sampler
// and run the report-only symbol scan once. Additive only.
- (void)drawnDisplayLinkTick:(CADisplayLink *)link;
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
- (BOOL)modalCoveringBar; // perf: presented sheet covers bar; skip sweeps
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
/// section exactly: title "CodaTweak v1.28" (v1.28: this build
/// renames it from v1.27 so the installed version is visible), a segmented picker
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
/// Stops NSURLSession at a redirect response so the
/// 检查更新 github.com endpoint can read the release tag
/// from the Location header instead of following it.
@interface CodaUpdateRedirectDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation CodaUpdateRedirectDelegate
- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

@interface CodaAutoPlayModeViewController : UITableViewController
@end

@implementation CodaAutoPlayModeViewController
- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (!self) return nil;
    self.title = @"自动播放";
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView registerClass:[UITableViewCell class]
           forCellReuseIdentifier:@"CodaAutoPlayOptionCell"];
    self.tableView.rowHeight = 54;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"首次进入自动播放：杀掉软件重新打开那一次自动播放，切后台回来不算。\n每次打开自动播放：杀掉重开、切后台回来，都会自动播放。";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaAutoPlayOptionCell"
                                                            forIndexPath:indexPath];
    NSArray<NSString *> *options = @[@"关闭", @"首次进入自动播放", @"每次打开自动播放"];
    cell.textLabel.text = options[(NSUInteger)indexPath.row];
    cell.accessoryType = ([[CodaTweakManager sharedManager] autoPlayMode] == indexPath.row)
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [[CodaTweakManager sharedManager] setAutoPlayMode:indexPath.row];
    [tableView reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

// v2.0 test: merged widget bridge. Shared App Group keys:
// widgetLogEnabled (default OFF), widgetBackgroundMode
// 0=跟随系统(默认) 1=深色模式 2=浅色模式 3=融色模式(v2.1 test).
extern void CWBReloadWidgetTimelines(void);
static NSString *const kWidgetGroupID = @"group.a4cb01159be1f588.1";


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
static NSString *CodaWidgetGroupID(void){ return CWBResolvedGroupID(kWidgetGroupID); }
__attribute__((unused)) static NSString *CodaWidgetGroupSource(void){ (void)CodaWidgetGroupID(); return cwbGroupSource; }
static NSUserDefaults *CodaWidgetDefaults(void){ NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:CodaWidgetGroupID()]; [d registerDefaults:@{@"widgetSpinMode":@2,@"widgetMediumSpinMode":@0,@"widgetBackgroundMode":@3,@"widgetLyricsEnabled":@NO,@"widgetMediumSquareCover":@YES}]; return d; } // v2.3 reissue defaults: 小号转动常规, 中号转动关闭, 中号方形封面开, 小组件背景融色, 小组件歌词关; saved choices win over registered defaults
static BOOL CodaWidgetLyricsEnabled(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetLyricsEnabled"]; return v ? [v boolValue] : NO; } // v2.2 test default OFF
static BOOL CodaWidgetLogEnabled(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetLogEnabled"]; return v ? [v boolValue] : NO; }
static NSInteger CodaWidgetBackgroundMode(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetBackgroundMode"]; if(!v) return 3; return MIN(MAX([v integerValue],0),3); } // default 融色模式
// v2.2 test rename only, speeds/stored values unchanged: 0=关闭 2=常规(默认,原慢速 48/58s) 1=稍快(原常规 24/29s). Display order 关闭-常规-稍快 maps rows 0,1,2 -> stored 0,2,1 so saved choices keep their speed.
static NSInteger CodaWidgetSpinMode(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetSpinMode"]; if(!v) return 2; return MIN(MAX([v integerValue],0),2); }
// v2.3: 小号/中号转动分开,各自 key 各自读取,互不影响。
// widgetSpinMode=小号(默认常规,保留旧保存值);
// widgetMediumSpinMode=中号(默认关闭)。中号未设置时不再跟随
// 小号/旧值,直接默认关闭;已保存的中号选择优先,不被覆盖。
static NSInteger CodaWidgetMediumSpinMode(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetMediumSpinMode"]; if(!v) return 0; return MIN(MAX([v integerValue],0),2); }
static void CodaWidgetMaterializeMediumSpinMode(void){ NSUserDefaults *d=CodaWidgetDefaults(); if(![d objectForKey:@"widgetMediumSpinMode"]){ [d setInteger:0 forKey:@"widgetMediumSpinMode"]; [d synchronize]; } }
// 中号方形封面默认开;已保存的开关选择优先。
static BOOL CodaWidgetMediumSquareCover(void){ id v=[CodaWidgetDefaults() objectForKey:@"widgetMediumSquareCover"]; return v ? [v boolValue] : YES; }

@interface CodaWidgetBackgroundViewController : UITableViewController
@end
@implementation CodaWidgetBackgroundViewController
- (instancetype)init { self=[super initWithStyle:UITableViewStyleInsetGrouped]; if(!self) return nil; self.title=@"小组件背景"; return self; }
- (void)viewDidLoad { [super viewDidLoad]; [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetBackgroundOptionCell"]; self.tableView.rowHeight=54; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)sec { return 4; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell=[t dequeueReusableCellWithIdentifier:@"CodaWidgetBackgroundOptionCell" forIndexPath:ip];
    cell.textLabel.text=@[@"跟随系统",@"深色模式",@"浅色模式",@"融色模式"][(NSUInteger)ip.row];
    cell.accessoryType=(CodaWidgetBackgroundMode()==ip.row)?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSUserDefaults *d=CodaWidgetDefaults(); [d setInteger:ip.row forKey:@"widgetBackgroundMode"]; [d synchronize];
    CWBReloadWidgetTimelines();
    [t reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface CodaWidgetSpinSubtitleCell : UITableViewCell
@end
@implementation CodaWidgetSpinSubtitleCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier { return [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier]; }
@end

@interface CodaWidgetSpinViewController : UITableViewController
@end
@implementation CodaWidgetSpinViewController
- (instancetype)init { self=[super initWithStyle:UITableViewStyleInsetGrouped]; if(!self) return nil; self.title=@"播放转动"; return self; }
- (void)viewDidLoad { [super viewDidLoad]; CodaWidgetMaterializeMediumSpinMode(); [self.tableView registerClass:[CodaWidgetSpinSubtitleCell class] forCellReuseIdentifier:@"CodaWidgetSpinOptionCell"]; [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetSquareCoverCell"]; self.tableView.rowHeight=54; }
// v2.3 test: section0=小号组件三项(不动), section1=中号组件三项,
// 中号选关闭时 section2 出现「中号组件方形封面」开关。
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return CodaWidgetMediumSpinMode()==0 ? 3 : 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)sec { return sec==2 ? 1 : 3; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)sec { return sec==0 ? @"小号组件" : sec==1 ? @"中号组件" : nil; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return (ip.section<2 && ip.row==2) ? 72 : 54; }
- (void)squareCoverSwitchChanged:(UISwitch *)sender {
    NSUserDefaults *d=CodaWidgetDefaults(); [d setBool:sender.isOn forKey:@"widgetMediumSquareCover"]; [d synchronize];
    CWBReloadWidgetTimelines();
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section==2) {
        UITableViewCell *cell=[t dequeueReusableCellWithIdentifier:@"CodaWidgetSquareCoverCell" forIndexPath:ip];
        cell.textLabel.text=@"中号组件方形封面";
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
        UISwitch *sw=[[UISwitch alloc] init];
        sw.on=CodaWidgetMediumSquareCover();
        [sw addTarget:self action:@selector(squareCoverSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView=sw;
        return cell;
    }
    UITableViewCell *cell=[t dequeueReusableCellWithIdentifier:@"CodaWidgetSpinOptionCell" forIndexPath:ip];
    cell.accessoryView=nil;
    cell.textLabel.text=@[@"关闭",@"常规",@"稍快"][(NSUInteger)ip.row];
    cell.detailTextLabel.text=(ip.row==2)?@"小组件帧率限制，可能看起来有掉帧感":nil;
    cell.detailTextLabel.font=[UIFont systemFontOfSize:13];
    cell.detailTextLabel.textColor=[UIColor secondaryLabelColor];
    NSInteger stored=(NSInteger[]){0,2,1}[ip.row];
    NSInteger current=(ip.section==0)?CodaWidgetSpinMode():CodaWidgetMediumSpinMode();
    cell.accessoryType=(current==stored)?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section>1) return;
    if (ip.section==0) CodaWidgetMaterializeMediumSpinMode(); // 改小号前先冻结中号旧值,兜底
    NSUserDefaults *d=CodaWidgetDefaults();
    [d setInteger:(NSInteger[]){0,2,1}[ip.row] forKey:(ip.section==0?@"widgetSpinMode":@"widgetMediumSpinMode")];
    [d synchronize];
    CWBReloadWidgetTimelines();
    [t reloadData];
    // Stay on page: two groups + conditional switch are set together.
}
@end

// v2.0 test fix: the 小组件背景 row needs UITableViewCellStyleValue1
// (title + right detail + chevron), like the 自动播放 row. Registering
// plain UITableViewCell for its id made dequeue...forIndexPath: return a
// Default-style cell with no detailTextLabel; the old code then discarded
// that dequeued cell and returned a hand-built Value1 cell instead. The
// table displayed the blank dequeued cell (no text/detail/chevron, and
// willDisplayCell's rounded card background landed on the other cell, so
// the section's top corners were square). Registering this subclass makes
// the dequeued cell itself Value1, so the returned cell is the dequeued
// cell, exactly as every working row behaves.
@interface CodaWidgetValue1Cell : UITableViewCell
@end
@implementation CodaWidgetValue1Cell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    return [super initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseIdentifier];
}
@end

@interface CodaPluginSettingsViewController : UITableViewController
@property (nonatomic, strong) UISegmentedControl *styleSegmentedControl;
// v1.26 (thirteenth pass): while YES, the "复制到剪贴板" row shows
// "已复制" (restored to "复制到剪贴板" ~1.5s later).
@property (nonatomic, assign) BOOL copyFeedbackShown;
// 检查更新 row (below the repository row): in-flight guard
// plus transient feedback text (正在检查… / 已是最新版本 /
// 检查失败，请稍后再试); nil shows the plain 检查更新 title.
@property (nonatomic, assign) BOOL updateCheckInFlight;
@property (nonatomic, copy) NSString *updateFeedbackText;
@property (nonatomic, assign) BOOL widgetCopyFeedbackShown;
@property (nonatomic, assign) BOOL widgetClearFeedbackShown;
@end

@implementation CodaPluginSettingsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (!self) return nil;
    self.title = @"CodaTweak v2.4";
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
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaUpdateCheckCell"];
    [self.tableView registerClass:[CodaWidgetValue1Cell class] forCellReuseIdentifier:@"CodaWidgetBackgroundCell"];
    [self.tableView registerClass:[CodaWidgetValue1Cell class] forCellReuseIdentifier:@"CodaWidgetSpinCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetLogSwitchCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetLyricsSwitchCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetLogClearCell"];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"CodaWidgetLogCopyCell"];
    // Settings UI matched to Coda's native grouped settings:
    // light-grey page, large-radius cards, hairline separators
    // inset to the card content, generous row heights. Dynamic
    // system colours keep dark mode correct automatically.
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 20, 0, 20);
    self.tableView.rowHeight = 54;
    if (@available(iOS 15.0, *)) {
        self.tableView.sectionHeaderTopPadding = 18;
    }
}

/// Large-radius card background for a cell, rounding only the
/// outer corners of each section (first row top, last row
/// bottom), like Coda's native grouped cards.
- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger rows = [tableView numberOfRowsInSection:indexPath.section];
    CACornerMask corners = 0;
    if (indexPath.row == 0) corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    if (indexPath.row == rows - 1) corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 24;
    card.layer.maskedCorners = corners;
    card.layer.masksToBounds = YES;
    cell.backgroundView = card;
    UIView *selected = [[UIView alloc] init];
    selected.backgroundColor = [UIColor tertiarySystemFillColor];
    selected.layer.cornerRadius = 24;
    selected.layer.maskedCorners = corners;
    selected.layer.masksToBounds = YES;
    cell.selectedBackgroundView = selected;
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
    // NOTE: do not hide the last row's separator with a huge
    // left separatorInset (e.g. 10000): on current iOS the
    // default cell layout also offsets textLabel by that
    // inset, pushing centred titles （复制到剪贴板 / 检查更新）
    // offscreen and leaving blank rows. Inset-grouped style
    // already omits the separator below a section's last row.
    cell.separatorInset = UIEdgeInsetsMake(0, 20, 0, 20);
    cell.layoutMargins = UIEdgeInsetsMake(0, 20, 0, 20);
    cell.preservesSuperviewLayoutMargins = NO;
}

// Section headers/footers intentionally use the system
// default views (titleForHeader/FooterInSection only),
// exactly as before the rounded-corner change, so their
// font sizes/weights are unchanged. A custom 13pt
// header/footer shrank them (user correction 2026-12-14:
// only the corner radius may change).

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSegmentedControl];
    // v2.0 test fix (user video 2026-12-17): returning from the
    // 小组件背景 submenu ghosted rows (duplicated 小组件背景 /
    // 诊断日志 titles stacked). Reloading five sections one by
    // one inside viewWillAppear ran during the pop transition,
    // so the table rebuilt cells mid-animation and snapshots
    // overlapped. Refresh once, after the transition finishes
    // (immediately when not animated), with a single reloadData.
    if (!animated) {
        [self.tableView reloadData];
        return;
    }
    __weak typeof(self) weakSelf = self;
    id<UIViewControllerTransitionCoordinator> coordinator = self.transitionCoordinator;
    if (coordinator) {
        [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || context.isCancelled) return;
            [strongSelf refreshSegmentedControl];
            [strongSelf.tableView reloadData];
        }];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.tableView reloadData];
        });
    }
}

- (void)refreshSegmentedControl {
    CodaTweakManager *manager = [CodaTweakManager sharedManager];
    NSString *current = [manager readStyle];
    NSInteger index = 0; // 原始版本 default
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 6; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    // v1.26 (thirteenth pass): section 1 is now 4 rows — log text,
    // log switch, clear, copy to clipboard.
    // v1.26 (repo link): section 2 is the repo link row plus
    // the 检查更新 row below it, at the very bottom.
    if (section == 0) return 1;
    if (section == 1) return 4; // 自动播放 + 底栏歌词显示 + 探索按钮搜索开关 + 简洁播放页
    // v1.33 re-issue (2026-12-15, user: 没开日志，日志内容怎么
    // 出来了): log preview row exists only while the switch is
    // ON. Off = switch/clear/copy only, no log content shown
    // (launch breadcrumb lines included), on every re-entry.
    if (section == 2) return 3; // 小组件背景 + 播放转动 + 小组件歌词显示
    // User 2026-12-17: 插件仓库 / 检查更新 below 小组件, above 诊断日志.
    if (section == 3) return 2; // 插件仓库 + 检查更新
    if (section == 4)
        return [[CodaTweakManager sharedManager] diagLogEnabled] ? 4 : 3;
    // Bottom card: 小组件日志开关 / 清空小组件日志 / 复制小组件日志.
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"底栏样式";
    if (section == 2) return @"小组件";
    if (section == 4) return @"诊断日志";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"Safari 风格：竖屏底栏收成小胶囊，左推荐、右音乐库，中间上划进探索，左右滑动切歌";
    }
    if (section == 4) {
        // v1.26 (thirteenth pass): footer mentions the switch and the
        // copy button, so the section explains itself.
        return @"切后台回来、点胶囊后，打开这里截图发给开发者。关掉“诊断日志”就不再记新日志；“复制到剪贴板”把全部日志复制到剪贴板。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetBackgroundCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = @"小组件背景";
            cell.textLabel.textAlignment = NSTextAlignmentLeft;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            NSInteger mode = CodaWidgetBackgroundMode();
            cell.detailTextLabel.text = mode == 1 ? @"深色模式" : mode == 2 ? @"浅色模式" : mode == 3 ? @"融色模式" : @"跟随系统";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.accessoryView = nil;
            return cell;
        }
        if (indexPath.row == 1) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetSpinCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = @"播放转动";
            cell.textLabel.textAlignment = NSTextAlignmentLeft;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            NSInteger mode = CodaWidgetSpinMode();
            NSInteger mMode = CodaWidgetMediumSpinMode();
            cell.detailTextLabel.text = [NSString stringWithFormat:@"小 %@ · 中 %@",
                mode == 0 ? @"关闭" : mode == 2 ? @"常规" : @"稍快",
                mMode == 0 ? @"关闭" : mMode == 2 ? @"常规" : @"稍快"];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.accessoryView = nil;
            return cell;
        }
        if (indexPath.row == 2) {
            // v2.2 test: 小组件歌词显示 switch, default OFF. On =
            // widget title line follows the lock-screen lyric line;
            // off = true song name, exactly as formal.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetLyricsSwitchCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"小组件歌词显示";
            cell.textLabel.textAlignment = NSTextAlignmentLeft;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.detailTextLabel.text = nil;
            cell.accessoryType = UITableViewCellAccessoryNone;
            UISwitch *sw = (UISwitch *)cell.accessoryView;
            if (!sw || ![sw isKindOfClass:[UISwitch class]]) {
                sw = [[UISwitch alloc] init];
                cell.accessoryView = sw;
            }
            [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
            [sw addTarget:self action:@selector(widgetLyricsSwitchChanged:)
         forControlEvents:UIControlEventValueChanged];
            sw.on = CodaWidgetLyricsEnabled();
            return cell;
        }
    }
    if (indexPath.section == 4) {
        // Row mapping: preview row only when log ON; when OFF
        // rows shift up (0=switch, 1=clear, 2=copy).
        NSInteger diagRow = [[CodaTweakManager sharedManager] diagLogEnabled]
            ? indexPath.row : indexPath.row + 1;
        if (diagRow == 0) {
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
                    [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:20],
                    [label.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-20],
                    [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:12],
                    [label.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-12],
                ]];
            }
            label.text = [[CodaTweakManager sharedManager] diagLogText];
            return cell;
        }
        if (diagRow == 1) {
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
        if (diagRow == 3) {
            // v1.26 (thirteenth pass): copy the whole log to the
            // clipboard. Title is exactly "复制到剪贴板"; it flips
            // to "已复制" for ~1.5s after a tap (copyFeedbackShown).
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagClearCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = self.copyFeedbackShown ? @"已复制" : @"复制到剪贴板";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
            return cell;
        }
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaDiagClearCell" forIndexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = @"清空诊断日志";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [UIColor systemRedColor];
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }
    if (indexPath.section == 5) {
        if (indexPath.row == 0) {
            // 小组件日志开关, bottom card with clear/copy (user 2026-12-17).
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetLogSwitchCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"小组件日志";
            cell.textLabel.textAlignment = NSTextAlignmentLeft;
            cell.textLabel.textColor = [UIColor labelColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            UISwitch *sw = (UISwitch *)cell.accessoryView;
            if (!sw || ![sw isKindOfClass:[UISwitch class]]) { sw = [[UISwitch alloc] init]; cell.accessoryView = sw; }
            [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
            [sw addTarget:self action:@selector(widgetLogSwitchChanged:) forControlEvents:UIControlEventValueChanged];
            sw.on = CodaWidgetLogEnabled();
            return cell;
        }
        if (indexPath.row == 1) {
            // 清空小组件日志, below 小组件日志开关.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetLogClearCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = self.widgetClearFeedbackShown ? @"已清空小组件日志" : @"清空小组件日志";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.accessoryView = nil;
            return cell;
        }
        if (indexPath.row == 2) {
            // 复制小组件日志, last row of the panel.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaWidgetLogCopyCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = self.widgetCopyFeedbackShown ? @"已复制小组件日志" : @"复制小组件日志";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            cell.accessoryView = nil;
            return cell;
        }
    }
    if (indexPath.section == 3) {
        if (indexPath.row == 1) {
            // 检查更新 row, below the repository row. Same look
            // as the repository row (centered, blue text); the
            // title flips to transient feedback while checking
            // / when already latest / on failure.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaUpdateCheckCell" forIndexPath:indexPath];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = self.updateFeedbackText ?: @"检查更新";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
            return cell;
        }
        // v1.26 (repo link): the plugin-repo link row, below the
        // 小组件 section and above the diagnostic-log section.
        // Same look as the copy/clear rows (centered, blue text);
        // tapping opens the repo in Safari (see didSelectRow).
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaRepoLinkCell" forIndexPath:indexPath];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = @"插件仓库：github.com/meizijiu-18/CodaTweak";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 3) {
            // custom: 简洁播放页 intercept switch (default ON).
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaCustomPlayerSwitchCell"];
            if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                      reuseIdentifier:@"CodaCustomPlayerSwitchCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"简洁播放页";
            cell.detailTextLabel.text = @"点胶囊打开插件自绘播放页；歌词需在主程序开启锁屏歌词，关掉恢复原播放页";
            cell.detailTextLabel.numberOfLines = 0;
            cell.detailTextLabel.font = [UIFont systemFontOfSize:15];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            UISwitch *sw = (UISwitch *)cell.accessoryView;
            if (!sw || ![sw isKindOfClass:[UISwitch class]]) {
                sw = [[UISwitch alloc] init];
                cell.accessoryView = sw;
            }
            [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
            [sw addTarget:self action:@selector(customPlayerSwitchChanged:)
         forControlEvents:UIControlEventValueChanged];
            sw.on = [[CodaTweakManager sharedManager] customPlayerEnabled];
            return cell;
        }
        if (indexPath.row == 2) {
            // v1.35 test: 探索按钮搜索开关 (default OFF).
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaExploreSearchSwitchCell"];
            if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                      reuseIdentifier:@"CodaExploreSearchSwitchCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"探索按钮搜索开关";
            cell.detailTextLabel.text = @"探索页已在顶部时，点击底部探索弹出搜索输入";
            cell.detailTextLabel.numberOfLines = 0;
            cell.detailTextLabel.font = [UIFont systemFontOfSize:15];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.accessoryType = UITableViewCellAccessoryNone;
            UISwitch *sw = (UISwitch *)cell.accessoryView;
            if (!sw || ![sw isKindOfClass:[UISwitch class]]) {
                sw = [[UISwitch alloc] init];
                cell.accessoryView = sw;
            }
            [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
            [sw addTarget:self action:@selector(exploreTopSearchSwitchChanged:)
         forControlEvents:UIControlEventValueChanged];
            sw.on = [[CodaTweakManager sharedManager] exploreTopSearchEnabled];
            return cell;
        }
        if (indexPath.row == 0) {
            // Test (autoplay mode): selection row -> push list
            // 关闭 / 首次进入自动播放 / 每次打开自动播放.
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaAutoPlayModeCell"];
            if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                                      reuseIdentifier:@"CodaAutoPlayModeCell"];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.textLabel.text = @"自动播放";
            NSInteger mode = [[CodaTweakManager sharedManager] autoPlayMode];
            cell.detailTextLabel.text = mode == 2 ? @"每次打开自动播放"
                                      : mode == 1 ? @"首次进入自动播放" : @"关闭";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.accessoryView = nil;
            return cell;
        }
        // Row 1: 底栏歌词显示 (default OFF). Caption is the
        // subtitle inside this row, under the title (user
        // 2026-12-16), not a section footer below the card.
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"CodaLyricsSwitchCell"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                  reuseIdentifier:@"CodaLyricsSwitchCell"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"底栏歌词显示";
        cell.detailTextLabel.text = @"只有滚动收缩和 Safari 风格才能显示歌词";
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:15];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryNone;
        UISwitch *sw = (UISwitch *)cell.accessoryView;
        if (!sw || ![sw isKindOfClass:[UISwitch class]]) {
            sw = [[UISwitch alloc] init];
            cell.accessoryView = sw;
        }
        [sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
        [sw addTarget:self action:@selector(barLyricsSwitchChanged:)
     forControlEvents:UIControlEventValueChanged];
        sw.on = [[CodaTweakManager sharedManager] barLyricsEnabled];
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
            [seg.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:20],
            [seg.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-20],
            [seg.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [seg.heightAnchor constraintEqualToConstant:38],
        ]];
    }
    [self refreshSegmentedControl];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 && indexPath.row == 0) return 70;
    if (indexPath.section == 1 && indexPath.row == 1) return 88; // title + subtitle
    if (indexPath.section == 1 && indexPath.row == 2) return 88; // title + subtitle
    if (indexPath.section == 4 && indexPath.row == 0 &&
        [[CodaTweakManager sharedManager] diagLogEnabled])
        return UITableViewAutomaticDimension;
    return 56;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 4 && indexPath.row == 0 &&
        [[CodaTweakManager sharedManager] diagLogEnabled]) return 300;
    return 70;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 0) {
        CodaAutoPlayModeViewController *vc = [[CodaAutoPlayModeViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (indexPath.section == 2 && indexPath.row == 0) {
        CodaWidgetBackgroundViewController *vc = [[CodaWidgetBackgroundViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (indexPath.section == 2 && indexPath.row == 1) {
        CodaWidgetSpinViewController *vc = [[CodaWidgetSpinViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (indexPath.section == 5 && indexPath.row == 1) {
        NSURL *dir = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:CodaWidgetGroupID()];
        if (dir) [[NSFileManager defaultManager] removeItemAtURL:[dir URLByAppendingPathComponent:@"bridge-log.txt"] error:nil];
        self.widgetClearFeedbackShown = YES;
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:5] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return;
            strongSelf.widgetClearFeedbackShown = NO;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:5] withRowAnimation:UITableViewRowAnimationNone];
        });
        return;
    }
    if (indexPath.section == 5 && indexPath.row == 2) {
        NSURL *dir = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:CodaWidgetGroupID()];
        NSString *log = dir ? [NSString stringWithContentsOfURL:[dir URLByAppendingPathComponent:@"bridge-log.txt"] encoding:NSUTF8StringEncoding error:nil] : nil;
        [UIPasteboard generalPasteboard].string = log.length ? log : @"(小组件日志为空)";
        self.widgetCopyFeedbackShown = YES;
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:5] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf; if (!strongSelf) return;
            strongSelf.widgetCopyFeedbackShown = NO;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:5] withRowAnimation:UITableViewRowAnimationNone];
        });
        return;
    }
    if (indexPath.section == 3 && indexPath.row == 0) {
        // v1.26 (repo link): open the plugin repo in Safari. No
        // in-app webview, no confirmation dialog, no long press.
        NSURL *url = [NSURL URLWithString:@"https://github.com/meizijiu-18/CodaTweak"];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        return;
    }
    if (indexPath.section == 3 && indexPath.row == 1) {
        [self checkForUpdates];
        return;
    }
    NSInteger diagRow = [[CodaTweakManager sharedManager] diagLogEnabled]
        ? indexPath.row : indexPath.row + 1;
    if (indexPath.section == 4 && diagRow == 2) {
        CodaTweakManager *manager = [CodaTweakManager sharedManager];
        [manager.diagLogLines removeAllObjects];
        [manager diagLog:@"LOG cleared by user"];
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:4] withRowAnimation:UITableViewRowAnimationNone];
    }
    if (indexPath.section == 4 && diagRow == 3) {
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
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:4] withRowAnimation:UITableViewRowAnimationNone];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.copyFeedbackShown = NO;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:4] withRowAnimation:UITableViewRowAnimationNone];
        });
    }
}

#pragma mark - Check for updates

/// Numeric version components from a string like
/// "CodaTweak v1.30" or tag "v1.31.2": first digit run with
/// dots, split into integers. Empty when no digits found.
- (NSArray<NSNumber *> *)versionComponentsFromString:(NSString *)string {
    if (!string.length) return @[];
    NSUInteger start = NSNotFound;
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar c = [string characterAtIndex:i];
        if (c >= '0' && c <= '9') { start = i; break; }
    }
    if (start == NSNotFound) return @[];
    NSUInteger end = start;
    while (end < string.length) {
        unichar c = [string characterAtIndex:end];
        if (!((c >= '0' && c <= '9') || c == '.')) break;
        end++;
    }
    NSString *numeric = [string substringWithRange:NSMakeRange(start, end - start)];
    NSMutableArray<NSNumber *> *components = [NSMutableArray array];
    for (NSString *part in [numeric componentsSeparatedByString:@"."]) {
        if (part.length) [components addObject:@([part integerValue])];
    }
    return components;
}

/// YES when candidate is numerically newer than current
/// (component-wise, missing components count as 0).
- (BOOL)version:(NSArray<NSNumber *> *)candidate
    isNewerThan:(NSArray<NSNumber *> *)current {
    NSUInteger count = MAX(candidate.count, current.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger c = i < candidate.count ? candidate[i].integerValue : 0;
        NSInteger v = i < current.count ? current[i].integerValue : 0;
        if (c != v) return c > v;
    }
    return NO;
}

/// Show transient feedback in the 检查更新 row, reverting
/// to the plain title after ~2s (unless superseded).
- (void)showUpdateFeedback:(NSString *)text {
    self.updateFeedbackText = text;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:3]
                  withRowAnimation:UITableViewRowAnimationNone];
    if (!text) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (![strongSelf.updateFeedbackText isEqualToString:text]) return;
        strongSelf.updateFeedbackText = nil;
        [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:3]
                            withRowAnimation:UITableViewRowAnimationNone];
    });
}

/// 检查更新: query the latest CodaTweak release through
/// several endpoints, in order, until one succeeds:
///   1. jsDelivr package metadata (versions[0].version)
///   2. github.com releases/latest redirect Location header
///   3. api.github.com releases/latest (tag_name)
/// api.github.com is unreachable from some phone networks
/// (device report 2026-12-14: 检查失败 on v1.29), so it is
/// only the final fallback. The version is compared
/// numerically with the current plugin version (parsed from
/// the settings title, e.g. v1.30 / v1.29). Newer: open the
/// release page in Safari. Equal/older: 已是最新版本. All
/// endpoints failing: brief failure text, no crash. Every
/// endpoint result/failure is diag-logged.
- (void)finishUpdateCheckWithVersion:(NSString *)version
                              source:(NSString *)source
                             current:(NSArray<NSNumber *> *)current {
    self.updateCheckInFlight = NO;
    NSArray<NSNumber *> *latest =
        [self versionComponentsFromString:version];
    if (!latest.count || !current.count) {
        [[CodaTweakManager sharedManager]
            diagLog:@"UPDATE check failed source=%@ version=%@ current=%@",
            source ?: @"none", version ?: @"none",
            self.title ?: @""];
        [self showUpdateFeedback:@"检查失败，请稍后再试"];
        return;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSNumber *component in latest) {
        [parts addObject:component.stringValue];
    }
    NSString *normalized = [parts componentsJoinedByString:@"."];
    if ([self version:latest isNewerThan:current]) {
        [[CodaTweakManager sharedManager]
            diagLog:@"UPDATE available version=%@ source=%@ current=%@",
            normalized, source ?: @"none", self.title ?: @""];
        [self showUpdateFeedback:nil];
        NSURL *page = [NSURL URLWithString:[NSString stringWithFormat:
            @"https://github.com/meizijiu-18/CodaTweak/releases/tag/v%@",
            normalized]];
        [[UIApplication sharedApplication] openURL:page
                                           options:@{}
                                 completionHandler:nil];
    } else {
        [[CodaTweakManager sharedManager]
            diagLog:@"UPDATE latest version=%@ source=%@ current=%@",
            normalized, source ?: @"none", self.title ?: @""];
        [self showUpdateFeedback:@"已是最新版本"];
    }
}

- (void)tryUpdateEndpointAtIndex:(NSInteger)index
                         current:(NSArray<NSNumber *> *)current {
    if (index > 2) {
        self.updateCheckInFlight = NO;
        [[CodaTweakManager sharedManager]
            diagLog:@"UPDATE check failed endpoints=3 current=%@",
            self.title ?: @""];
        [self showUpdateFeedback:@"检查失败，请稍后再试"];
        return;
    }
    NSArray<NSString *> *sources =
        @[@"jsdelivr", @"github-redirect", @"github-api"];
    NSArray<NSString *> *urls = @[
        @"https://data.jsdelivr.com/v1/packages/gh/meizijiu-18/CodaTweak",
        @"https://github.com/meizijiu-18/CodaTweak/releases/latest",
        @"https://api.github.com/repos/meizijiu-18/CodaTweak/releases/latest",
    ];
    NSString *source = sources[(NSUInteger)index];
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:urls[(NSUInteger)index]]
           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
       timeoutInterval:10.0];
    [request setValue:@"CodaTweak" forHTTPHeaderField:@"User-Agent"];
    if (index == 0) {
        [request setValue:@"application/json"
            forHTTPHeaderField:@"Accept"];
    } else if (index == 2) {
        [request setValue:@"application/vnd.github+json"
            forHTTPHeaderField:@"Accept"];
    }
    NSURLSessionConfiguration *configuration =
        [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 10.0;
    configuration.timeoutIntervalForResource = 15.0;
    // Only the github.com endpoint needs redirect handling:
    // stop at the 302 so the tag can be read from Location.
    CodaUpdateRedirectDelegate *delegate = (index == 1)
        ? [[CodaUpdateRedirectDelegate alloc] init] : nil;
    __block NSURLSession *session = [NSURLSession
        sessionWithConfiguration:configuration
                        delegate:delegate
                   delegateQueue:nil];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response,
                              NSError *error) {
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSInteger status = 0;
            NSDictionary *headers = nil;
            if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
                status = http.statusCode;
                headers = http.allHeaderFields;
            }
            if (error) {
                [[CodaTweakManager sharedManager]
                    diagLog:@"UPDATE endpoint=%@ failed status=%ld "
                             "error=%@:%ld %@",
                    source, (long)status, error.domain,
                    (long)error.code,
                    error.localizedDescription ?: @"none"];
                [strongSelf tryUpdateEndpointAtIndex:index + 1
                                              current:current];
                return;
            }
            NSString *version = nil;
            NSString *reason = nil;
            if (index == 1) {
                NSString *location = headers[@"Location"]
                    ?: headers[@"location"];
                NSString *marker = @"/releases/tag/";
                NSRange markerRange =
                    [location rangeOfString:marker];
                if (status >= 300 && status < 400 &&
                    markerRange.location != NSNotFound) {
                    NSString *tail = [location substringFromIndex:
                        markerRange.location + markerRange.length];
                    version = [tail componentsSeparatedByString:@"/"]
                        .firstObject;
                    NSRange query = [version rangeOfCharacterFromSet:
                        [NSCharacterSet characterSetWithCharactersInString:
                            @"?#"]];
                    if (query.location != NSNotFound) {
                        version = [version substringToIndex:query.location];
                    }
                } else {
                    reason = [NSString stringWithFormat:
                        @"no redirect tag location=%@",
                        location ?: @"none"];
                }
            } else if (status < 200 || status >= 300) {
                reason = @"http status";
            } else {
                NSError *jsonError = nil;
                id json = data.length
                    ? [NSJSONSerialization JSONObjectWithData:data
                                                      options:0
                                                        error:&jsonError]
                    : nil;
                if (index == 0) {
                    id versions = [json isKindOfClass:[NSDictionary class]]
                        ? ((NSDictionary *)json)[@"versions"] : nil;
                    id first = [versions isKindOfClass:[NSArray class]]
                        ? ((NSArray *)versions).firstObject : nil;
                    id value = [first isKindOfClass:[NSDictionary class]]
                        ? ((NSDictionary *)first)[@"version"] : nil;
                    if ([value isKindOfClass:[NSString class]]) {
                        version = value;
                    }
                } else {
                    id value = [json isKindOfClass:[NSDictionary class]]
                        ? ((NSDictionary *)json)[@"tag_name"] : nil;
                    if ([value isKindOfClass:[NSString class]]) {
                        version = value;
                    }
                }
                if (!version.length) {
                    reason = [NSString stringWithFormat:
                        @"parse jsonError=%@",
                        jsonError.localizedDescription ?: @"none"];
                }
            }
            if (![strongSelf versionComponentsFromString:version].count) {
                [[CodaTweakManager sharedManager]
                    diagLog:@"UPDATE endpoint=%@ failed status=%ld "
                             "version=%@ reason=%@",
                    source, (long)status, version ?: @"none",
                    reason ?: @"invalid version"];
                [strongSelf tryUpdateEndpointAtIndex:index + 1
                                              current:current];
                return;
            }
            [[CodaTweakManager sharedManager]
                diagLog:@"UPDATE endpoint=%@ success status=%ld version=%@",
                source, (long)status, version];
            [strongSelf finishUpdateCheckWithVersion:version
                                              source:source
                                             current:current];
        });
    }];
    [task resume];
}

- (void)checkForUpdates {
    if (self.updateCheckInFlight) return;
    self.updateCheckInFlight = YES;
    [self showUpdateFeedback:@"正在检查…"];
    NSArray<NSNumber *> *current =
        [self versionComponentsFromString:self.title];
    if (!current.count) {
        self.updateCheckInFlight = NO;
        [[CodaTweakManager sharedManager]
            diagLog:@"UPDATE check failed current=%@",
            self.title ?: @""];
        [self showUpdateFeedback:@"检查失败，请稍后再试"];
        return;
    }
    [self tryUpdateEndpointAtIndex:0 current:current];
}

/// v1.26 (thirteenth pass): the diagnostic-log switch. Off stops
/// new lines (existing lines stay); on resumes recording.
- (void)diagLogSwitchChanged:(UISwitch *)sender {
    [[CodaTweakManager sharedManager] setDiagLogEnabled:sender.isOn];
    // Preview row appears/disappears with the switch at once.
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:4]
                  withRowAnimation:UITableViewRowAnimationNone];
}

- (void)widgetLyricsSwitchChanged:(UISwitch *)sender {
    NSUserDefaults *d = CodaWidgetDefaults();
    [d setBool:sender.isOn forKey:@"widgetLyricsEnabled"];
    [d synchronize];
    CWBReloadWidgetTimelines();
}

- (void)widgetLogSwitchChanged:(UISwitch *)sender {
    NSUserDefaults *d = CodaWidgetDefaults();
    [d setBool:sender.isOn forKey:@"widgetLogEnabled"];
    [d synchronize];
}

/// v1.33 test (lyrics toggle): 底栏歌词显示 switch.
- (void)barLyricsSwitchChanged:(UISwitch *)sender {
    [[CodaTweakManager sharedManager] setBarLyricsEnabled:sender.isOn];
}

/// v1.35 test: 探索按钮搜索开关 switch (default OFF).
- (void)exploreTopSearchSwitchChanged:(UISwitch *)sender {
    [[CodaTweakManager sharedManager] setExploreTopSearchEnabled:sender.isOn];
}

- (void)customPlayerSwitchChanged:(UISwitch *)sender {
    [[CodaTweakManager sharedManager] setCustomPlayerEnabled:sender.isOn];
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
        // v1.33 test (lyrics toggle): default OFF.
        id lyricsEnabled = [[NSUserDefaults standardUserDefaults] objectForKey:kBarLyricsEnabledDefaultsKey];
        manager.barLyricsEnabled = lyricsEnabled ? [lyricsEnabled boolValue] : NO;
        // Test (autoplay mode): default 关闭; old bool ON -> 首次进入.
        id autoPlayMode = [[NSUserDefaults standardUserDefaults] objectForKey:kAutoPlayModeDefaultsKey];
        if (autoPlayMode) {
            manager.autoPlayMode = MIN(MAX([autoPlayMode integerValue], 0), 2);
        } else {
            id oldAutoPlay = [[NSUserDefaults standardUserDefaults] objectForKey:kAutoPlayOnLaunchDefaultsKey];
            manager.autoPlayMode = (oldAutoPlay && [oldAutoPlay boolValue]) ? 1 : 0;
        }
        // v1.35 test: default OFF.
        id exploreSearch = [[NSUserDefaults standardUserDefaults] objectForKey:kExploreTopSearchDefaultsKey];
        manager.exploreTopSearchEnabled = exploreSearch ? [exploreSearch boolValue] : NO;
        id customPlayer = [[NSUserDefaults standardUserDefaults] objectForKey:kCustomPlayerDefaultsKey];
        manager.customPlayerEnabled = customPlayer ? [customPlayer boolValue] : YES;
        manager.lastInfoElapsed = -1;
        manager.realPlaybackAnchorElapsed = -1;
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
    return kStyleOriginal; // default (user 2026-12-16: 默认原始)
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
        // v1.32: landscape is completely untouched in all
        // three styles (user report 2026-12-14: iOS 26
        // landscape native bar flipped colour while
        // scrolling). Clear every plugin appearance
        // override and pending appearance window so no
        // portrait verdict can leak into the native bar;
        // appearance sampling/updating is portrait-gated
        // below, so nothing re-applies it in landscape.
        self.barHost.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
        self.drawnHost.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
        self.appearanceResumeUntil = 0;
        self.appearancePageRefreshUntil = 0;
        self.appearanceScrollFreezeUntil = 0;
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        [self diagLog:@"FG appearance landscape-untouched style=%@", style];
        [self removeAllPluginHostsForLandscape:@"apply"];
        [self restoreStockBar];
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1); // Never
        return;
    }

    if ([style isEqualToString:kStyleSafari]) {
        [self teardownDrawnStyleWithReason:@"style-safari"];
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
        // v1.30: fully drawn bar (user direction 2026-12-14).
        // Native tab bar + accessory stay hidden like Safari
        // style; minimize behaviour is Never so the system does
        // not also try to minimise the hidden bar. Collapse /
        // expand is driven by scroll offset in the drawn module.
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1); // Never
        [self applyDrawnStyle];
    } else {
        // original: stock bar, tab bar always visible.
        [self teardownDrawnStyleWithReason:@"style-original"];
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
        // Test (autoplay mode 2 每次打开): foreground return
        // auto-plays current song, once per return, any
        // orientation. No-op for 关闭 / 首次进入.
        [strongSelf scheduleAutoPlayForEntry:@"foreground"];
        // Landscape: remove plugin hosts before the first
        // visible frame, ahead of the dedupe below (apply's
        // landscape branch sweeps + restores original state).
        if (![strongSelf isPortraitInterface]) {
            [strongSelf applyCurrentStyle];
            return;
        }
        // Dedupe: the foreground notification can fire twice
        // within ~0.3s per return. Ignore a repeat within 1s so
        // the 10s heartbeat window is not restarted and the log
        // is not filled with duplicate windows.
        if (CFAbsoluteTimeGetCurrent() - strongSelf.lastForegroundReturnTime < 1.0) return;
        strongSelf.lastForegroundReturnTime = CFAbsoluteTimeGetCurrent();
        [strongSelf diagLog:@"FG notification received"];
        // liquidglass19: correct bar colour on the first
        // visible frame after return (both styles).
        [strongSelf appearanceResumeBurst];
        // v1.26 (thirteenth pass): tap the currently selected tab
        // button once, 0.4s after the return, so the UI is back
        // before the tap. The 1s dedupe above guarantees one
        // schedule per return. The tap itself is guarded inside
        // foregroundAutoTapCurrentTab (scroll-collapse + portrait
        // only; other styles never fire).
        __weak typeof(strongSelf) weakTap = strongSelf;
        if ([[strongSelf readStyle] isEqualToString:kStyleScrollCollapse]) {
            // v1.30 fully drawn: no simulated tap on return and
            // no offset re-derivation — the collapsed/expanded
            // state is sticky across background returns. Run now
            // and again after layout settles (baseline reset).
            [strongSelf drawnForegroundReturn];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakTap) strongTap = weakTap;
                if (strongTap) [strongTap drawnForegroundReturn];
            });
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakTap) strongTap = weakTap;
                if (strongTap) [strongTap foregroundAutoTapCurrentTab];
            });
        }
    }];
    // v1.32: remove plugin hosts BEFORE the background
    // snapshot is taken, so a landscape return never shows
    // the plugin bar for even one frame. Portrait hosts are
    // untouched (the sweep no-ops in portrait).
    for (NSNotificationName name in @[
            UIApplicationWillResignActiveNotification,
            UIApplicationDidEnterBackgroundNotification]) {
        [[NSNotificationCenter defaultCenter]
            addObserverForName:name
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.enabled) return;
            [strongSelf removeAllPluginHostsForLandscape:
                [note.name isEqualToString:
                    UIApplicationWillResignActiveNotification]
                    ? @"resign-active" : @"background"];
        }];
    }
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
    if (self.drawnActive) {
        [self diagLog:@"FG DRAWN auto-tap suppressed (fully drawn)"];
        return;
    }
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
    if (enabled) { [self traceStart]; }
    else { [self traceStop]; }
}

/// v1.33 test (lyrics toggle): persist 底栏歌词显示 and refresh
/// both bars at once so flipping it mid-song takes effect
/// immediately.
- (void)setBarLyricsEnabled:(BOOL)enabled {
    _barLyricsEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kBarLyricsEnabledDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self diagLog:@"FG lyrics-toggle %@", enabled ? @"on" : @"off"];
    [self refreshNowPlaying];
    [self refreshDrawnNowPlaying];
}

/// Test (autoplay mode): persist selection 0=关闭 (default),
/// 1=首次进入自动播放, 2=每次打开自动播放. Changing it does
/// not play right away; it takes effect on the next entry.
- (void)setAutoPlayMode:(NSInteger)mode {
    _autoPlayMode = MIN(MAX(mode, 0), 2);
    [[NSUserDefaults standardUserDefaults] setInteger:_autoPlayMode
                                               forKey:kAutoPlayModeDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self diagLog:@"FG autoplay-mode %ld", (long)_autoPlayMode];
}

/// v1.35 test: persist 探索按钮搜索开关 (default OFF).
- (void)setExploreTopSearchEnabled:(BOOL)enabled {
    _exploreTopSearchEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kExploreTopSearchDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self diagLog:@"FG explore-top-search %@", enabled ? @"on" : @"off"];
}

- (void)setCustomPlayerEnabled:(BOOL)enabled {
    _customPlayerEnabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kCustomPlayerDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self diagLog:@"FG custom-player %@", enabled ? @"on" : @"off"];
    if (!enabled) [self dismissCustomPlayerAnimated:YES];
}

/// v1.35 test: focus the Explore page search input. SwiftUI
/// search fields surface as a UISearchBar or a UITextField
/// (placeholder usually contains 搜索); search the selected
/// tab's view tree for the first visible, enabled one and make
/// it first responder so the keyboard/search input pops up.
/// Logs what was found (or the counts when nothing was) so a
/// device log can prove which surface Coda uses.
- (BOOL)focusExploreSearchField:(NSString *)source {
    UITabBarController *tabs = self.tabBarController;
    UIView *root = tabs.selectedViewController.view;
    if (!root) {
        [self diagLog:@"FG explore-search no-root source=%@", source ?: @"-"];
        return NO;
    }
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    UISearchBar *searchBar = nil;
    UITextField *searchField = nil;
    NSInteger fields = 0, bars = 0;
    while (stack.count) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (!v.hidden && v.alpha > 0.01) {
            if ([v isKindOfClass:[UISearchBar class]]) {
                bars++;
                if (!searchBar) searchBar = (UISearchBar *)v;
            } else if ([v isKindOfClass:[UITextField class]]) {
                UITextField *tf = (UITextField *)v;
                fields++;
                if (!searchField && tf.enabled &&
                    ([tf.placeholder containsString:@"搜索"] ||
                     [NSStringFromClass([tf class]) containsString:@"Search"]))
                    searchField = tf;
            }
        }
        [stack addObjectsFromArray:v.subviews];
    }
    UIView *target = searchBar ?: searchField;
    if (!target) {
        [self diagLog:@"FG explore-search no-field source=%@ bars=%ld fields=%ld",
            source ?: @"-", (long)bars, (long)fields];
        return NO;
    }
    BOOL ok = [target becomeFirstResponder];
    [self diagLog:@"FG explore-search focus source=%@ class=%@ ok=%d bars=%ld fields=%ld",
        source ?: @"-", NSStringFromClass([target class]), (int)ok,
        (long)bars, (long)fields];
    return ok;
}

/// Test (autoplay mode): one fire per entry. Launch fires for
/// mode 1 and 2; foreground return fires only for mode 2
/// (每次打开). Control-center pull-down is not a foreground
/// return, so it never triggers this.
- (void)scheduleAutoPlayForEntry:(NSString *)reason {
    BOOL isLaunch = [reason isEqualToString:@"launch"];
    if (self.autoPlayMode == 0) return;
    if (!isLaunch && self.autoPlayMode != 2) return;
    self.autoPlayEntryID += 1;
    self.autoPlayAttempts = 0;
    self.autoPlayFireCount = 0;
    self.autoPlayFireElapsed = -1;
    NSInteger entryID = self.autoPlayEntryID;
    [self diagLog:@"FG autoplay armed reason=%@ mode=%ld entry=%ld",
        reason, (long)self.autoPlayMode, (long)entryID];
    [self autoPlayAttemptForEntry:entryID reason:reason];
}

- (void)autoPlayAttemptForEntry:(NSInteger)entryID reason:(NSString *)reason {
    if (entryID != self.autoPlayEntryID || self.autoPlayMode == 0) return;
    self.autoPlayAttempts += 1;
    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    // Already REALLY playing: never toggle (that would pause).
    // playIntentPlaying alone is not proof: pausing in Coda's
    // own Now Playing page (or lock screen / headset) never
    // goes through the plugin tap handler, so the intent stays
    // YES while the song is paused — trusting it made every-
    // open autoplay skip after a player-page pause. Real
    // playback = rate > 0 after a real-playback write (the
    // cold-start restore write says rate 1.0 for a paused
    // track, so rate alone proves nothing either).
    double rate = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
    // Foreground return: rate > 0 is real playback (a pause in
    // the player page / lock screen / control center / headset
    // disconnect writes rate 0; only the cold-launch restore
    // write fakes rate 1.0, so launch still needs the
    // real-playback-write proof). This also covers play
    // started in the player page moments before entry, before
    // seenRealPlaybackWrite could prove it — firing then
    // would toggle-pause a playing song.
    // v1.36 (autoplay latch): a FAILED fire leaves
    // playLoading=YES forever (spinner only ends on elapsed
    // advancing) with rate possibly stuck at 1.0. Trusting
    // rate>0 on foreground then skipped every later entry —
    // one failed autoplay latched all following ones until a
    // manual play+pause cleared loading. A loading state
    // older than 4s is a failed/stale load, never proof of
    // playback: fall through to clear-stale + fire below.
    NSTimeInterval entryLoadingAge = self.playLoadingSince ?
        [[NSDate date] timeIntervalSinceDate:self.playLoadingSince] : 999;
    BOOL staleLoading = self.playLoading && entryLoadingAge > 4.0;
    BOOL forceAttempt = self.autoPlayForceNextAttempt;
    self.autoPlayForceNextAttempt = NO;
    BOOL reallyPlaying = rate > 0 && !staleLoading && !forceAttempt &&
        (self.seenRealPlaybackWrite ||
         ![reason isEqualToString:@"launch"]);
    if (reallyPlaying) {
        [self diagLog:@"FG autoplay skip already-playing reason=%@ attempts=%ld rate=%.2f seenReal=%d intent=%d loading=%d",
            reason, (long)self.autoPlayAttempts, rate,
            (int)self.seenRealPlaybackWrite,
            (int)self.playIntentPlaying, (int)self.playLoading];
        return;
    }
    if (self.playLoading) {
        NSTimeInterval loadingAge = self.playLoadingSince ?
            [[NSDate date] timeIntervalSinceDate:self.playLoadingSince] : 999;
        if (loadingAge < 3.0 && self.autoPlayAttempts < 20) {
            // A load the user just started may still land;
            // firing now would hit tap-during-loading = pause.
            // Wait and re-check instead.
            [self diagLog:@"FG autoplay wait-loading reason=%@ attempts=%ld age=%.1f",
                reason, (long)self.autoPlayAttempts, loadingAge];
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf autoPlayAttemptForEntry:entryID reason:reason];
            });
            return;
        }
        // Stale spinner (paused in the player page while
        // loading): clear it so the fire below is a play,
        // not a tap-during-loading pause.
        [self diagLog:@"FG autoplay clear-stale-loading reason=%@ age=%.1f rate=%.2f intent=%d fires=%ld",
            reason, loadingAge, rate,
            (int)self.playIntentPlaying, (long)self.autoPlayFireCount];
        [self setPlayLoading:NO reason:@"autoplay-entry"];
        self.playIntentPlaying = NO;
        self.playPauseShowsPlaying = NO;
    }
    if (self.playIntentPlaying && rate <= 0) {
        // External pause left the intent set; clear it so this
        // entry (and the icon) start from paused.
        [self diagLog:@"FG autoplay stale-intent cleared reason=%@ attempts=%ld",
            reason, (long)self.autoPlayAttempts];
        self.playIntentPlaying = NO;
        self.playPauseShowsPlaying = NO;
    }
    NSString *title = self.cachedSongTitle;
    if (title.length == 0) title = info[MPMediaItemPropertyTitle];
    BOOL appActive = [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
    if (title.length > 0 && appActive) {
        [self diagLog:@"FG autoplay fire reason=%@ title=%@ attempts=%ld",
            reason, title, (long)self.autoPlayAttempts];
        // Same path as tapping the bar play button (spinner,
        // optimistic state, accessory/direct route).
        self.playPauseShowsPlaying = NO;
        self.autoPlayFireCount += 1;
        self.autoPlayFireElapsed =
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] ?
            [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue] : -1;
        [self handlePlayPauseTapWithSource:@"autoplay-entry"];
        // v1.36: verify the fire actually landed. Still
        // loading with frozen elapsed after 6s = failed fire;
        // clear the latch and retry (max 2 fires per entry).
        // Playing (loading ended / elapsed advanced) = done,
        // never toggle again this entry.
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || entryID != strongSelf.autoPlayEntryID ||
                strongSelf.autoPlayMode == 0) return;
            NSDictionary *vinfo = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
            double vrate = [vinfo[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
            double velapsed = vinfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] ?
                [vinfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue] : -1;
            BOOL advanced = velapsed >= 0 && strongSelf.autoPlayFireElapsed >= 0 &&
                velapsed > strongSelf.autoPlayFireElapsed + 0.4;
            if (!strongSelf.playLoading || advanced) {
                [strongSelf diagLog:@"FG autoplay verify-ok reason=%@ fires=%ld rate=%.2f elapsed=%.1f loading=%d",
                    reason, (long)strongSelf.autoPlayFireCount, vrate, velapsed,
                    (int)strongSelf.playLoading];
                return;
            }
            [strongSelf diagLog:@"FG autoplay verify-failed reason=%@ fires=%ld rate=%.2f elapsed=%.1f fireElapsed=%.1f intent=%d",
                reason, (long)strongSelf.autoPlayFireCount, vrate, velapsed,
                strongSelf.autoPlayFireElapsed, (int)strongSelf.playIntentPlaying];
            if (strongSelf.autoPlayFireCount >= 2) return;
            [strongSelf setPlayLoading:NO reason:@"autoplay-verify-retry"];
            strongSelf.playIntentPlaying = NO;
            strongSelf.playPauseShowsPlaying = NO;
            strongSelf.autoPlayForceNextAttempt = YES;
            [strongSelf autoPlayAttemptForEntry:entryID reason:reason];
        });
        return;
    }
    if (self.autoPlayAttempts >= 20) {
        [self diagLog:@"FG autoplay give-up no-song reason=%@ attempts=%ld title=%@ active=%d",
            reason, (long)self.autoPlayAttempts, title ?: @"", appActive];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf autoPlayAttemptForEntry:entryID reason:reason];
    });
}

/// v1.33 test (lyrics toggle): every MPNowPlayingInfoCenter
/// write passes here first (swizzled setter, installed in the
/// constructor before playback can start). Coda 0.1.8's
/// lock-screen lyrics (NowPlayingManager.publishLyric /
/// NowPlayingLyricsFormat.metadata(song:artist:lyric:)) rewrite
/// title/artist with the current lyric line while duration,
/// album and artwork stay the song's. The track-start write
/// (updateMetadata: elapsed 0, no artwork yet, new duration /
/// album) carries the true song data — cache that, and treat
/// later title/artist changes on the same duration+album as
/// lyric lines that must not reach the bar while the toggle is
/// OFF. The cache is maintained regardless of the toggle so
/// flipping OFF mid-song restores the song text at once.

/// v2.2 test (scroll hitch fix): the legacy v1.37 publishWidgetInfo
/// is REMOVED. WidgetBridge.writeInfo is the sole App Group
/// publisher (title/artist/album/elapsed/duration/playing/stamp/
/// coverName, lyricLine); the legacy path duplicated those writes
/// and, every ~0.9s on the main thread, rendered the artwork at
/// 500px, JPEG-encoded it, atomically rewrote cover.jpg (which the
/// widget no longer reads -- it loads coverName) and called
/// reloadAllTimelines. Device log 2026-12-20 proved the cost:
/// nowPlayingWrite max 43-48ms once per second, hitch25/hitch50
/// every second while scrolling, all other tasks ~0. Removing the
/// duplicate publish changes no widget data, lyric suppression,
/// true-song cache or lock-screen behaviour (the info dict still
/// passes through untouched below).

- (void)noteNowPlayingInfoWrite:(NSDictionary *)info {
    if (![info isKindOfClass:[NSDictionary class]] || info.count == 0) {
        self.cachedSongTitle = nil;
        self.cachedSongArtist = nil;
        self.cachedSongAlbum = nil;
        self.cachedSongDuration = 0;
        self.lastInfoElapsed = -1;
        self.seenRealPlaybackWrite = NO;
        self.realPlaybackAnchorElapsed = -1;
        self.lastRawInfoTitle = nil;
        self.lastRawInfoArtist = nil;
        return;
    }
    NSString *title = info[MPMediaItemPropertyTitle];
    if (![title isKindOfClass:[NSString class]] || title.length == 0) return;
    NSString *artist = info[MPMediaItemPropertyArtist];
    if (![artist isKindOfClass:[NSString class]]) artist = nil;
    NSString *album = info[MPMediaItemPropertyAlbumTitle];
    if (![album isKindOfClass:[NSString class]]) album = nil;
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    double elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime]
        ? [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue] : -1;
    BOOL hasArtwork = info[MPMediaItemPropertyArtwork] != nil;
    BOOL titleChanged = ![title isEqualToString:self.lastRawInfoTitle ?: @""];
    BOOL artistChanged = ![(artist ?: @"") isEqualToString:self.lastRawInfoArtist ?: @""];

    NSString *reason = nil;
    if (!self.cachedSongTitle) {
        reason = @"first";
    } else if (duration > 0 && self.cachedSongDuration > 0 &&
               fabs(duration - self.cachedSongDuration) > 1.5) {
        reason = @"duration";
    } else if (album.length > 0 && self.cachedSongAlbum.length > 0 &&
               ![album isEqualToString:self.cachedSongAlbum]) {
        reason = @"album";
    } else if (elapsed >= 0 && elapsed <= 1.0 && !hasArtwork &&
               (titleChanged || artistChanged)) {
        // Track-start write: elapsed reset and artwork not loaded
        // yet. A seek back to 0 republishes the lyric WITH the
        // artwork already in the info dict, so it cannot poison
        // the cache through this branch.
        reason = @"track-start";
    }
    if (reason) {
        BOOL sameSong = [title isEqualToString:self.cachedSongTitle ?: @""] &&
            [(artist ?: @"") isEqualToString:self.cachedSongArtist ?: @""] &&
            [(album ?: @"") isEqualToString:self.cachedSongAlbum ?: @""];
        self.cachedSongTitle = title;
        self.cachedSongArtist = artist;
        self.cachedSongAlbum = album;
        if (duration > 0) self.cachedSongDuration = duration;
        if (!sameSong) {
            [self diagLog:@"FG lyrics-song-cache reason=%@ title=%@ artist=%@ album=%@ dur=%.0f elapsed=%.1f artwork=%d",
                reason, title, artist ?: @"", album ?: @"",
                duration, elapsed, hasArtwork];
        }
    } else if ((titleChanged || artistChanged) &&
               (![title isEqualToString:self.cachedSongTitle ?: @""] ||
                ![(artist ?: @"") isEqualToString:self.cachedSongArtist ?: @""])) {
        // Same song (duration+album unchanged), text moved: a
        // lyric line. Logged once per line; the bar resolver
        // keeps showing the cached song while the toggle is OFF.
        [self diagLog:@"FG lyrics-suppressed toggle=%@ rawTitle=%@ rawArtist=%@ keep=%@ elapsed=%.1f",
            self.barLyricsEnabled ? @"on" : @"off",
            title, artist ?: @"", self.cachedSongTitle ?: @"", elapsed];
    }
    // Cold-start guard evidence (see seenRealPlaybackWrite):
    // anchor on the first rate>0 write past 0, prove playback
    // when a later write's elapsed has advanced past it.
    double writeRate = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
    if (writeRate > 0 && (elapsed > 0.01 ||
        (self.playIntentPlaying && elapsed >= 0))) {
        if (self.realPlaybackAnchorElapsed < 0) {
            self.realPlaybackAnchorElapsed = elapsed;
        } else if (!self.seenRealPlaybackWrite &&
                   elapsed > self.realPlaybackAnchorElapsed + 0.4) {
            self.seenRealPlaybackWrite = YES;
            [self diagLog:@"FG play-state real-playback-write elapsed=%.1f anchor=%.1f",
                elapsed, self.realPlaybackAnchorElapsed];
        }
    } else if (writeRate <= 0 || elapsed < 0 ||
               (elapsed <= 0.01 && !self.playIntentPlaying)) {
        // Pause / metadata / restore write: re-anchor next play.
        if (!self.seenRealPlaybackWrite)
            self.realPlaybackAnchorElapsed = -1;
    }
    // custom QQ-style player: record lyric lines for the preview.
    // A title that differs from the cached song title on the same
    // song is the current lock-screen lyric line; accumulate them
    // with their elapsed times (persisted per song) so the preview
    // can show previous/current/next lines. Next lines only exist
    // after they have played once (or via the AX lyric scrape).
    if (self.cachedSongTitle.length > 0 &&
        ![title isEqualToString:self.cachedSongTitle] && elapsed >= 0) {
        [self recordLyricPreviewLine:title atElapsed:elapsed];
    }
    self.lastRawInfoTitle = title;
    self.lastRawInfoArtist = artist;
    if (elapsed >= 0) self.lastInfoElapsed = elapsed;
    // No publishWidgetInfo here: WidgetBridge.writeInfo publishes
    // to the App Group (see removal note above).
}

/// v1.33 test (lyrics toggle): the ONLY title/artist/album
/// source for both bars (Safari capsule + drawn players).
/// Toggle ON: raw Now Playing text, exactly the pre-toggle
/// behaviour (bar follows the lock-screen lyric). Toggle OFF:
/// the cached song data whenever the cache matches the current
/// duration; raw text only when there is no usable cache yet
/// (e.g. first poll before any track-start write was seen).
- (void)resolveBarMetadataFromInfo:(NSDictionary *)info
                             title:(NSString **)outTitle
                            artist:(NSString **)outArtist
                             album:(NSString **)outAlbum {
    NSString *rawTitle = info[MPMediaItemPropertyTitle];
    NSString *rawArtist = info[MPMediaItemPropertyArtist];
    NSString *rawAlbum = info[MPMediaItemPropertyAlbumTitle];
    if (!self.barLyricsEnabled && self.cachedSongTitle.length > 0) {
        double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
        BOOL durationMatches = duration <= 0 || self.cachedSongDuration <= 0 ||
            fabs(duration - self.cachedSongDuration) <= 1.5;
        if (durationMatches) {
            if (outTitle) *outTitle = self.cachedSongTitle;
            if (outArtist) *outArtist = self.cachedSongArtist;
            if (outAlbum) *outAlbum = self.cachedSongAlbum;
            return;
        }
    }
    if (outTitle) *outTitle = rawTitle;
    if (outArtist) *outArtist = rawArtist;
    if (outAlbum) *outAlbum = rawAlbum;
}

/// v1.33 test (lyrics smooth): song-level identity for the bars,
/// modelled on the lock-screen player — there the title follows
/// the lyric line while the song (subtitle, artwork, transport)
/// stays put, so a lyric line must never look like a track
/// change. Identity therefore comes from the cached song data
/// whenever the cache matches the current duration, whichever
/// way the lyrics toggle is set; only with no usable cache does
/// it fall back to the display text. Also returns the true song
/// title (for the stale-rate guard / accessibility matching).
- (NSString *)barSongIdentityForInfo:(NSDictionary *)info
                        displayTitle:(NSString *)displayTitle
                              artist:(NSString *)artist
                               album:(NSString *)album
                           songTitle:(NSString **)outSongTitle {
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    if (self.cachedSongTitle.length > 0) {
        BOOL durationMatches = duration <= 0 || self.cachedSongDuration <= 0 ||
            fabs(duration - self.cachedSongDuration) <= 1.5;
        if (durationMatches) {
            if (outSongTitle) *outSongTitle = self.cachedSongTitle;
            return [NSString stringWithFormat:@"%@|%@|%@|%.0f",
                self.cachedSongTitle, self.cachedSongArtist ?: @"",
                self.cachedSongAlbum ?: @"",
                duration > 0 ? duration : self.cachedSongDuration];
        }
    }
    if (outSongTitle) *outSongTitle = displayTitle;
    if (displayTitle.length == 0) return nil;
    return [NSString stringWithFormat:@"%@|%@|%@|%.0f",
        displayTitle, artist ?: @"", album ?: @"", duration];
}

/// v1.33 test (lyrics smooth): subtitle shown while a lyric line
/// is the title. The lock screen shows "song · artist" there
/// (that composite is exactly what Coda writes into the artist
/// field for a lyric line), so use it as-is instead of appending
/// the album again. Constant across lyric lines of one song, so
/// its marquee is never restarted by a line change.
- (NSString *)barSubtitleForDisplayTitle:(NSString *)title
                                  artist:(NSString *)artist
                                   album:(NSString *)album {
    if (self.barLyricsEnabled && self.cachedSongTitle.length > 0 &&
        title.length > 0 && ![title isEqualToString:self.cachedSongTitle] &&
        artist.length > 0) {
        return artist;
    }
    return [self subtitleForArtist:artist album:album];
}

/// v1.33 test (lyrics smooth): log a lyric-line-only update once
/// per line (the shared last-display-title makes the second bar
/// refresh in the same tick a no-op here).
- (void)noteBarDisplayTitle:(NSString *)title songIdentity:(NSString *)identity {
    BOOL changed = ![title isEqualToString:self.lastBarDisplayTitle ?: @""];
    self.lastBarDisplayTitle = title;
    if (changed && self.barLyricsEnabled &&
        self.cachedSongTitle.length > 0 &&
        ![title isEqualToString:self.cachedSongTitle]) {
        [self diagLog:@"FG lyrics-smooth lyric-only title=%@ song=%@",
            title, self.cachedSongTitle];
    }
    (void)identity;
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
- (BOOL)modalCoveringBar {
    UIViewController *presented = self.tabBarController.presentedViewController;
    return presented != nil && !presented.isBeingDismissed;
}

- (void)diagLogScrollHeartbeat {
    if (![NSThread isMainThread]) return;
    if (!self.enabled) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;
    if (self.drawnActive) return;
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
    if ([self modalCoveringBar]) return; // perf: sheet covers bar
    // v10: portrait only — never re-assert .onScrollDown in landscape.
    if (![self isPortraitInterface]) return;
    // v1.30 fully drawn: heartbeat maintenance for the drawn
    // bar (native chrome stays hidden, behaviour stays Never).
    [self maintainDrawnBar];
}

#pragma mark - Orientation (v10: portrait only)

/// YES when the app's interface is portrait. The plugin only
/// modifies the bottom bar in portrait (the fork's "竖屏时这样改，
/// 横屏不变"). The host window's aspect ratio is the primary
/// signal — it tracks the interface orientation on iPhone
/// reliably, including during rotation — with statusBarOrientation
/// as a cross-check.
- (BOOL)deviceIsLandscape {
    UIDeviceOrientation d = [UIDevice currentDevice].orientation;
    return d == UIDeviceOrientationLandscapeLeft ||
           d == UIDeviceOrientationLandscapeRight;
}

- (BOOL)isPortraitInterface {
    // v1.32 hard landscape sweep: on foreground return the
    // window bounds can still carry the pre-background
    // (portrait) size for the first frames while the
    // interface is already landscape — the status-bar
    // orientation is the earlier signal, so landscape
    // there wins over a lagging window aspect.
    UIInterfaceOrientation sb =
        [UIApplication sharedApplication].statusBarOrientation;
    if (sb == UIInterfaceOrientationLandscapeLeft ||
        sb == UIInterfaceOrientationLandscapeRight) return NO;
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
    BOOL wasPortrait = self.orientationKnown ? self.lastKnownPortrait : portrait;
    if (self.orientationKnown && portrait == self.lastKnownPortrait) return;
    self.lastKnownPortrait = portrait;
    self.orientationKnown = YES;
    if (portrait && !wasPortrait) {
        // Rotated back to portrait: SwiftUI may have rebuilt the
        // accessory (a new view) — drop the cached reference so
        // the re-apply locates the CURRENT accessory, never a
        // stale twin that is still in a window (the heartbeat's
        // re-locate guard only fires when the cached view is
        // gone/detached, so a stale twin would never be replaced).
        self.accessoryView = nil;
        self.passthroughTargetView = nil;
    }
    [self applyCurrentStyle];
    if (portrait && !wasPortrait) {
        // v1.30 flash fix: the immediate apply above can run while
        // SwiftUI is still re-laying out the portrait accessory
        // (a new view, or transient frames that fail the locator's
        // geometry/content checks), so hideAccessory finds nothing
        // and the native bar appears at alpha 1 until the next
        // re-apply — the flash after rotating back to portrait.
        // Re-apply the Safari guard in a short burst so a rebuilt
        // accessory is caught within ~0.1s of appearing instead of
        // up to 0.5s later; maintainSafariBar is idempotent and
        // portrait-gated, so a stale tick (rotated away again) is
        // a harmless no-op. The 0.5s tick is the original safety
        // net, retained.
        __weak typeof(self) weakSelf = self;
        const NSTimeInterval burstDelays[] = {0.1, 0.2, 0.35, 0.5};
        for (int i = 0; i < 4; i++) {
            NSTimeInterval d = burstDelays[i];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                [strongSelf diagLog:@"ROTFLASH burst t=%.2f acc=%@ accWin=%d tabHidden=%d",
                    d,
                    strongSelf.accessoryView ? NSStringFromClass([strongSelf.accessoryView class]) : @"nil",
                    strongSelf.accessoryView.window ? 1 : 0,
                    CodaIsTabBarHidden(strongSelf.tabBarController) ? 1 : 0];
                [strongSelf maintainSafariBar];
                [strongSelf maintainDrawnBar];
            });
        }
    }
}

/// Orientation notifications land here; the actual work is in
/// handleOrientationIfChanged (which no-ops when nothing changed,
/// so face-up / face-down device rotations are free).
- (void)orientationDidChange:(NSNotification *)note {
    (void)note;
    // Hard rule (user 2026-12-14): landscape adds NOTHING at
    // the bottom — hide/remove everything plugin there. The
    // device-orientation signal arrives BEFORE the interface
    // rotation animation, while statusBarOrientation/window
    // aspect still read portrait, so waiting for
    // handleOrientationIfChanged left the plugin bar in the
    // rotation transition snapshot overlapping the native
    // landscape bar. Tear down now, before the animation.
    if ([self deviceIsLandscape] && [self isPortraitInterface] &&
        (self.drawnActive || self.barHost.superview ||
         self.drawnHost.superview)) {
        [self removeAllPluginHostsForLandscape:@"rotation-pre" force:YES];
        [self diagLog:@"FG landscape rotation-pre teardown device-landscape"];
    }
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
    self.barHost.overrideUserInterfaceStyle =
        UIUserInterfaceStyleUnspecified;
    [self.barHost removeFromSuperview];
    self.barHost = nil;
    self.barRow = nil;
    [self stopNowPlayingTimer];
}

/// v1.32 hard landscape sweep (user 2026-12-14: "切后台底栏
/// 还是会出现你自己的底栏重叠，给我移除不要出现"). The
/// previous cleanup keyed off barHost/drawnActive flags, so a
/// drawnHost still sitting in the window with drawnActive
/// already NO was never swept, and nothing removed hosts
/// before the background snapshot. Landscape means REMOVED
/// from the superview — not hidden — for both hosts and any
/// orphan CodaBarHostView twin, in every style. Portrait
/// re-entry rebuilds/re-attaches through the normal apply
/// paths. No-op in portrait; logs only when something was
/// actually removed, so the 1s heartbeat sweep stays quiet.
- (BOOL)isPluginClassView:(UIView *)view {
    NSString *name = NSStringFromClass([view class]);
    return [name isEqualToString:@"CodaPassthroughView"] ||
           [name isEqualToString:@"CodaBarHostView"] ||
           [name isEqualToString:@"CodaMarqueeLabel"] ||
           view == self.barHost || view == self.drawnHost;
}

- (void)collectPluginRootsInView:(UIView *)view
                            into:(NSMutableArray<UIView *> *)roots
                          budget:(NSInteger *)budget {
    if (!view || *budget <= 0) return;
    for (UIView *sub in [view.subviews copy]) {
        if (*budget <= 0) return;
        (*budget)--;
        if ([self isPluginClassView:sub]) {
            [roots addObject:sub]; // root only; subtree goes with it
            continue;
        }
        [self collectPluginRootsInView:sub into:roots budget:budget];
    }
}

/// Hide/show the native tab bar AND its container ancestors
/// (class name contains TabBar, below tabs.view). Portrait
/// restore goes through restoreStockBar (original style);
/// Safari/drawn portrait keep it hidden as before.
- (void)setNativeTabBarChromeHidden:(BOOL)hidden {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    UIView *v = tabs.tabBar;
    while (v && v != tabs.view) {
        if (v == tabs.tabBar ||
            [NSStringFromClass([v class]) containsString:@"TabBar"]) {
            if (v.hidden != hidden)
                [self diagLog:@"FG native-tabbar %@ hidden=%d alpha=%.2f",
                    NSStringFromClass([v class]), (int)hidden,
                    hidden ? 0.0 : 1.0];
            v.hidden = hidden;
            v.alpha = hidden ? 0.0 : 1.0;
        }
        v = v.superview;
    }
}

- (void)restoreNativeChromeForLandscape {
    // Original landscape state (Coda 0.1.7 IOSMainWindow:
    // NativeTabBarVisibility hidesBar:isPhoneLandscape —
    // LandscapeChromeBar replaces the tab bar, accessory
    // off): native tab bar stays HIDDEN. Unhiding it put
    // its platter over the chrome bar's player (the
    // landscape bottom overlap). Clear only what the
    // plugin changed; alpha/hidden of the accessory stay
    // Coda's (forcing it visible adds a second player).
    UITabBarController *tabs = self.tabBarController;
    if (tabs) {
        // CodaSetTabBarHidden alone is ineffective here
        // (log: tabBar hidden=0 alpha=1.00 at 0,356 despite
        // it — SwiftUI re-shows): actually hide the tab bar
        // and its container wrapper. Re-asserted on every
        // sweep (apply/rotation/foreground/heartbeat).
        CodaSetTabBarHidden(tabs, YES);
        [self setNativeTabBarChromeHidden:YES];
        tabs.tabBar.transform = CGAffineTransformIdentity;
        tabs.tabBar.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
        tabs.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
    }
    for (UIView *v in @[self.accessoryView ?: [NSNull null],
                        self.drawnHiddenAccessory ?: [NSNull null],
                        self.passthroughTargetView ?: [NSNull null]]) {
        if (![v isKindOfClass:[UIView class]]) continue;
        v.transform = CGAffineTransformIdentity;
        v.layer.mask = nil;
        v.userInteractionEnabled = YES;
        v.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
    }
    [self restoreHiddenBottomViews];
    self.accessoryView = nil;
    self.passthroughTargetView = nil;
    self.drawnHiddenAccessory = nil;
    self.drawnAccessoryHiddenByUs = NO;
}

- (void)removeAllPluginHostsForLandscape:(NSString *)reason {
    [self removeAllPluginHostsForLandscape:reason force:NO];
}

- (void)removeAllPluginHostsForLandscape:(NSString *)reason force:(BOOL)force {
    if (!force && [self isPortraitInterface]) return;
    BOOL wasDrawnActive = self.drawnActive;
    if (wasDrawnActive) {
        [self teardownDrawnStyleWithReason:
            [NSString stringWithFormat:@"landscape-%@", reason]];
    }
    self.drawnActive = NO;
    [self drawnStopDisplayLink];
    [self removePluginBar];
    // Recursive sweep of EVERY window: the previous pass only
    // checked window top-level CodaBarHostView, so a drawn host
    // (plain CodaPassthroughView) reparented below a modal
    // container or inside another view survived it — the
    // hosts-removed log fired yet the overlap stayed.
    NSMutableArray<UIView *> *roots = [NSMutableArray array];
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        NSInteger budget = 8000;
        [self collectPluginRootsInView:w into:roots budget:&budget];
    }
    // Cached hosts wherever they currently sit.
    if (self.barHost.superview &&
        ![roots containsObject:self.barHost])
        [roots addObject:self.barHost];
    if (self.drawnHost.superview &&
        ![roots containsObject:self.drawnHost])
        [roots addObject:self.drawnHost];
    for (UIView *root in roots) [root removeFromSuperview];
    [self restoreNativeChromeForLandscape];
    if (roots.count || wasDrawnActive) {
        [self diagLog:@"FG landscape hosts-removed reason=%@ roots=%lu active=%d",
            reason, (unsigned long)roots.count, (int)wasDrawnActive];
    }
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
    // v1.30: this maintain path also serves the fully drawn
    // scroll-collapse bar (same native hide + sweep machinery);
    // Safari-only steps below are gated on !drawn.
    if (![self isPortraitInterface]) return;
    BOOL drawn = self.drawnActive &&
        [[self readStyle] isEqualToString:kStyleScrollCollapse];
    if (!drawn && ![[self readStyle] isEqualToString:kStyleSafari]) return;
    if ([self modalCoveringBar]) return; // perf: no full-tree sweeps under a sheet; viewDidAppear+heartbeat resume on exit
    UITabBarController *tabs = self.tabBarController;
    // v11: hide the tab bar UNCONDITIONALLY here. The old code only
    // set it when CodaIsTabBarHidden said NO, but that getter can
    // report YES while SwiftUI has re-rendered the bar back in, so
    // the bar stayed visible under the capsules. Setting hidden on
    // an already-hidden bar is a visual no-op.
    CodaSetTabBarHidden(tabs, YES);
    [self setNativeTabBarChromeHidden:YES];
    // v11/v15: retry the accessory hide when it was never located
    // or when the cached view is DETACHED from the window
    // (SwiftUI can rebuild the accessory and keep the old view
    // alive but off-window). v1.27 fix #17: the "hide" is now the
    // MOVE to the capsule (alpha 1, masked) — re-apply it every
    // tick (idempotent) so a SwiftUI rebuild or a reset transform
    // is corrected within 1s; hideAccessory re-locates when the
    // cached view is gone.
    if (drawn) {
        // Drawn style: accessory hidden exactly (alpha 0,
        // interaction off) — never positioned at a capsule.
        [self drawnHideAccessoryWithTabs:tabs];
    } else if (!self.accessoryView || !self.accessoryView.window) {
        [self hideAccessory];
    } else {
        [self positionAccessoryAtCapsule];
    }
    // v1.27 fix #17 (swipe recovery): re-ensure the capsule's
    // window recognizers every tick (idempotent) — if a window
    // change ever dropped them, a swipe-up after returning from
    // Now Playing would be dead until the next install, and the
    // owner reported exactly that dead window.
    if (!drawn) {
        [self ensureCapsuleWindowRecognizers];
        if (!self.barHost) [self showBarRow];
        [self refreshBarVisibility];
        [self safariUpdateAppearance];
    } else {
        [self drawnRefreshZOrder];
    }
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
    if (!drawn && overlapStillVisible) {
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
    if (![self isPortraitInterface]) return;
    if (!self.barHost) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) {
        if (self.drawnActive) {
            // Drawn style owns the bottom: drop a leaked Safari
            // host WITHOUT restoring sweep-hidden native chrome
            // (removePluginBar would un-hide it).
            if (self.barHostWindowConstraints) {
                [NSLayoutConstraint deactivateConstraints:self.barHostWindowConstraints];
                self.barHostWindowConstraints = nil;
            }
            [self.barHost removeFromSuperview];
            self.barHost = nil;
            self.barRow = nil;
            [self diagLog:@"FG DRAWN repair leaked-safari-host-removed"];
        } else {
            [self removePluginBar];
        }
    }
}

#pragma mark - Stock bar restore (original / scrollCollapse)

- (void)restoreStockBar {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    // v1.32 landscape/original: native chrome traits are
    // the system's alone — clear any override that could
    // have reached the tab bar / accessory.
    tabs.tabBar.overrideUserInterfaceStyle =
        UIUserInterfaceStyleUnspecified;
    tabs.overrideUserInterfaceStyle =
        UIUserInterfaceStyleUnspecified;

    // Show the native tab bar again (no-op where the API is absent).
    // Landscape exception: original Coda hides it there
    // (LandscapeChromeBar replaces it) — showing it overlaps.
    BOOL landscape = ![self isPortraitInterface] ||
        [self deviceIsLandscape];
    CodaSetTabBarHidden(tabs, landscape ? YES : NO);
    [self setNativeTabBarChromeHidden:landscape];
    // Move the accessory back on-screen AND visible again (Safari
    // sets alpha 0; the transform is identity since v7).
    // v1.27 fix #17: Safari now moves the accessory to the capsule
    // (transform + alpha 1 + layer mask), so the restore must also
    // clear the mask — otherwise the accessory stays clipped to
    // the capsule rect in original / scrollCollapse mode. The
    // passthrough graphics view gets the same reset (it may have
    // been moved on its own in the sibling case).
    if (self.accessoryView) {
        self.accessoryView.overrideUserInterfaceStyle =
            UIUserInterfaceStyleUnspecified;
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
    if (![self isPortraitInterface] || [self deviceIsLandscape]) return;
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;

    // 1. Hide the native tab bar (iOS 26 public API, runtime lookup).
    // v1.30 flash fix: hide UNCONDITIONALLY, like maintainSafariBar
    // (v11) — the getter can report YES while SwiftUI has
    // re-rendered the bar back in during a rotation, so a
    // conditional hide can miss it and the native bar flashes.
    CodaSetTabBarHidden(tabs, YES);

    // 2. Position the mini-player bottom accessory at the
    // capsule (fix #17; on cold start the capsule does not exist
    // yet, so hideAccessory above could only alpha-0 it).
    [self hideAccessory];

    // 3. Show our three elements.
    [self showBarRow];

    // v1.27 fix #17: now that the capsule exists, position the
    // accessory at its frame (idempotent — a no-op when the
    // hide above already positioned it).
    [self positionAccessoryAtCapsule];

    // 4. Keep the Now Playing display fresh.
    [self startNowPlayingTimer];
    [self refreshNowPlaying];
}

/// Locate the mini-player bottom accessory inside tabBarController.view
/// and get it out of sight in Safari mode. v7–v16 hid it IN PLACE
/// with alpha 0 (never translate it off-screen). v1.27 fix #17
/// moves it instead: positionAccessoryAtCapsule translates it
/// down to the capsule's frame (alpha 1, masked to the capsule
/// rect) so the passthrough can hand SwiftUI a real touch inside
/// its bounds. If the capsule does not exist yet (cold start,
/// bar row not built), fall back to alpha 0 until the next tick
/// positions it. There is deliberately NO frosted mask (v3): the
/// plugin hides the tab bar and the accessory; if the accessory
/// cannot be located we do nothing and rely on the tab-bar hiding.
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
        if (![self positionAccessoryAtCapsule]) {
            already.alpha = 0;
        }
        return;
    }
    self.accessoryView = nil;

    UIView *found = [self locateAccessoryInView:container];
    if (found) {
        self.accessoryView = found;
        if (![self positionAccessoryAtCapsule]) {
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
    if (view == self.barHost || view == self.drawnHost) return YES;
    for (UIView *v = view; v; v = v.superview) {
        if (v == self.barHost || v == self.drawnHost) return YES;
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

/// v1.27 rotation bug: is this tab-bar container chrome, not the
/// accessory? The _UITabBarContainerWrapperView (420x83, the tab
/// bar's wrapper) passes the relaxed structural geometry (height
/// 1-160) and its subtree holds no UITabBar (the tab bar is a
/// sibling inside _UITabBarContainerView, not a child of the
/// wrapper), so the relaxed tier returns it as the "accessory"
/// after a rotation — and the move then masks the wrong view
/// while the real accessory stays visible. The real accessory
/// is _UITabAccessoryContainer ("TabAccessoryContainer", no
/// "TabBarContainer" substring), so this check can never reject
/// it. Every accessory locator and the move step must skip it.
- (BOOL)isTabBarContainerChromeView:(UIView *)view {
    if (!view) return NO;
    NSString *name = NSStringFromClass([view class]);
    return [name containsString:@"TabBarContainer"];
}

/// v1.30: is this view inside the tab bar controller's presented
/// view controller (e.g. the Now Playing fullScreenCover)? The
/// mini player is never inside a modal — it lives in tabs.view /
/// the floating bar. The Now Playing volume slider IS inside the
/// modal, and the window-wide locator can mistake it for the
/// accessory (its frame matches: 297x32, wide, short,
/// bottom-anchored — the v1.29-log proved it with the ACC line).
/// Any view inside the modal must never be returned as the
/// accessory, and its subtree must never be searched.
- (BOOL)isInPresentedViewController:(UIView *)view {
    if (!view) return NO;
    UITabBarController *tabs = self.tabBarController;
    UIViewController *presented = tabs.presentedViewController;
    if (!presented || !presented.view) return NO;
    return view == presented.view || [view isDescendantOfView:presented.view];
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
        // v1.27 rotation bug: never return tab-bar container
        // chrome (the _UITabBarContainerWrapperView passes the
        // relaxed geometry and holds no UITabBar in its subtree).
        if ([self isTabBarContainerChromeView:sub]) continue;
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
        if ([self isInPresentedViewController:sub]) continue;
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
        // v1.27 rotation bug: never return tab-bar container
        // chrome (see locateAccessoryFromView).
        if ([self isTabBarContainerChromeView:sub]) continue;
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
        if ([self isInPresentedViewController:sub]) continue;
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
        if (sub == self.barHost || sub == self.drawnHost) continue;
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
    if (!view || view == self.barHost || view == self.drawnHost) return NO;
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
    if (![self isPortraitInterface]) return;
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
        // custom: icons are drawn the way Coda's own native tab bar
        // draws them (house.fill / the custom library-stack glyph,
        // accent #EC4949 selected, primary 80% unselected) instead of
        // reading UITabBarItem images — on iOS 26/27 the selected
        // item's image comes back as white glass-lens artwork and the
        // active button rendered as a blank circle.
        UIView *home = [self circleButtonWithImage:[self codaHomeTabIcon]
                                      fallbackName:@"house.fill"
                                            action:@selector(homeButtonTapped:)];
        self.homeButton = (UIButton *)[home viewWithTag:1001];
        UIView *middle = [self buildMiddleCapsule];
        UIView *library = [self circleButtonWithImage:[self codaLibraryTabIcon]
                                         fallbackName:@"square.stack.fill"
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
        [self safariUpdateAppearance];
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
    [self safariUpdateAppearance];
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


/// custom: Coda's native tab-bar artwork, reproduced in the plugin.
/// Native bar (GlassTabBar/TabBarItemLabel): 推荐 = house with .fill
/// variant, semibold, 23pt; 音乐库 = LibraryStackIcon custom glyph
/// (stacked layers over a rounded square with a beamed double note
/// cut out), 26pt; selected tint Theme.accent #EC4949, unselected
/// primary at 80%. Both are template images so tint always applies
/// and the active button can never go blank.
- (UIImage *)codaHomeTabIcon {
    static UIImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:23
                                                            weight:UIImageSymbolWeightSemibold];
        icon = [[[UIImage systemImageNamed:@"house.fill"]
                    imageByApplyingSymbolConfiguration:config]
                    imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return icon;
}

- (UIImage *)codaLibraryTabIcon {
    static UIImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Geometry ported from Coda's LibraryStackIcon (units of the
        // square's width; glyph height 1.33 units, centred in 26pt).
        const CGFloat side = 26.0;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 3.0);
        CGFloat unit = MIN(side, side / 1.33);
        CGPoint origin = CGPointMake((side - unit) / 2.0,
                                     (side - unit * 1.33) / 2.0);
        // Grid helpers as blocks capturing unit/origin.
        CGPoint (^pt)(CGFloat, CGFloat) = ^CGPoint(CGFloat x, CGFloat y) {
            return CGPointMake(origin.x + x * unit, origin.y + y * unit);
        };
        CGRect (^rc)(CGFloat, CGFloat, CGFloat, CGFloat) =
            ^CGRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
                return CGRectMake(origin.x + x * unit, origin.y + y * unit,
                                  w * unit, h * unit);
            };
        UIBezierPath *stack = [UIBezierPath bezierPath];
        const CGFloat layer = 0.076;
        const CGFloat layerY[2] = {0.0, 0.153};
        const CGFloat layerW[2] = {0.53, 0.76};
        for (int i = 0; i < 2; i++) {
            [stack appendPath:[UIBezierPath
                bezierPathWithRoundedRect:rc((1 - layerW[i]) / 2, layerY[i],
                                             layerW[i], layer)
                             cornerRadius:layer / 2 * unit]];
        }
        [stack appendPath:[UIBezierPath
            bezierPathWithRoundedRect:rc(0, 0.33, 1, 1)
                         cornerRadius:0.19 * unit]];
        UIBezierPath *note = [UIBezierPath bezierPath];
        const CGFloat top = 0.33;
        [note moveToPoint:pt(0.356, top + 0.262)];
        [note addLineToPoint:pt(0.729, top + 0.186)];
        [note addLineToPoint:pt(0.729, top + 0.320)];
        [note addLineToPoint:pt(0.356, top + 0.392)];
        [note closePath];
        [note appendPath:[UIBezierPath bezierPathWithRect:rc(0.356, top + 0.30, 0.062, 0.40)]];
        [note appendPath:[UIBezierPath bezierPathWithRect:rc(0.669, top + 0.22, 0.060, 0.44)]];
        const CGFloat headX[2] = {0.312, 0.626};
        const CGFloat headY[2] = {0.700, 0.660};
        for (int i = 0; i < 2; i++) {
            CGRect headRect = CGRectMake(-0.112 * unit, -0.080 * unit,
                                         0.224 * unit, 0.160 * unit);
            UIBezierPath *head = [UIBezierPath bezierPathWithOvalInRect:headRect];
            CGAffineTransform t = CGAffineTransformMakeTranslation(
                pt(headX[i], top + headY[i]).x, pt(headX[i], top + headY[i]).y);
            t = CGAffineTransformRotate(t, -M_PI / 7.0);
            [head applyTransform:t];
            [note appendPath:head];
        }
        UIBezierPath *glyph = [UIBezierPath bezierPath];
        [glyph appendPath:stack];
        [glyph appendPath:note];
        glyph.usesEvenOddFillRule = YES;
        [[UIColor blackColor] setFill];
        [glyph fill];
        UIImage *drawn = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        icon = [drawn imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return icon;
}

// Forward declaration: defined with the accessibility fallback below.
static void collectAccessibleElementsInView(UIView *view,
                                            NSMutableArray<id> *out,
                                            NSMutableSet<NSValue *> *visited,
                                            NSUInteger *remaining);

#pragma mark - Now Playing page adjustments (custom)

/// custom: while the Safari bar stays resident over the full-screen
/// Now Playing cover, make the page yield space at the bottom so its
/// utility row (device / comments / queue / lyrics) is fully visible
/// and tappable above the three buttons, hide the volume strip and
/// the previous/next buttons, and add vertical swipe track change
/// (swipe up = next, swipe down = previous). Called from
/// refreshBarVisibility on every tick; all steps are idempotent.
- (void)applyNowPlayingAdjustmentsInWindow:(UIWindow *)window {
    UIViewController *top = [self topmostPresentedViewControllerInWindow:window];
    BOOL npUp = top && [self isNowPlayingCoverPresentedInWindow:window] &&
                !top.isBeingDismissed;
    // custom player: our own page needs no overlay adjustments, and
    // a host cover that appears by any other route is replaced by
    // the custom page (unless we forwarded to it on purpose for
    // 收藏/评论/播放列表).
    if (top && top == self.customPlayerController) npUp = NO;
    else if (npUp && self.customPlayerEnabled &&
             [NSDate timeIntervalSinceReferenceDate] > self.customPlayerForwardingUntil) {
        [self diagLog:@"CPLAYER replace host cover"];
        UIViewController *presenter = top.presentingViewController;
        if (presenter) [presenter dismissViewControllerAnimated:NO completion:nil];
        else [top dismissViewControllerAnimated:NO completion:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ [self openCustomPlayer]; });
        npUp = NO;
    }
    if (!npUp) {
        if (self.npAdjustedController) {
            self.npAdjustedController.additionalSafeAreaInsets = UIEdgeInsetsZero;
            self.npAdjustedController = nil;
        }
        [self.npPreviewView removeFromSuperview];
        [self.npQQPanel removeFromSuperview];
        for (UIView *mask in self.npMaskViews.allValues) {
            [mask removeFromSuperview];
        }
        return;
    }
    // 1) Bottom inset: the bar occupies kBarHeight above a bottom gap
    // of max(safeBottom + kBarBottomGap, kBarBottomMin); the page
    // already respects the safe area, so only the excess is added.
    CGFloat safeBottom = window.safeAreaInsets.bottom;
    CGFloat gap = MAX(safeBottom + kBarBottomGap, kBarBottomMin);
    CGFloat extra = MAX(0, gap + kBarHeight - safeBottom) + 4;
    if (self.npAdjustedController != top ||
        fabs(top.additionalSafeAreaInsets.bottom - extra) > 0.5) {
        top.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, extra, 0);
        self.npAdjustedController = top;
        [self diagLog:@"NPADJ inset=%.0f safe=%.0f", extra, safeBottom];
    }
    // 2) Hide volume strip + previous/next buttons (best effort at
    // the view level; SwiftUI may draw some glyphs without a backing
    // view — counts are logged so a device log shows what was found).
    // Throttled: SwiftUI may rebuild the controls on track change,
    // so re-check periodically, not on every visibility tick.
    static NSTimeInterval lastHideCheck = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - lastHideCheck > 1.5) {
        lastHideCheck = now;
        [self hideNowPlayingControlsInView:top.view];
    }
    // 3) Vertical swipe recognizer on the page (once per page view).
    if (!self.npSwipePan || self.npSwipePan.view != top.view) {
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleNowPlayingSwipe:)];
        pan.cancelsTouchesInView = NO;
        pan.delegate = (id<UIGestureRecognizerDelegate>)self;
        [top.view addGestureRecognizer:pan];
        self.npSwipePan = pan;
        [self diagLog:@"NPADJ swipe installed"];
    }
    // 4) QQ-style lyric preview + control masks + blank tap to
    // return from full lyrics to the artwork.
    if (!self.npBlankTap || self.npBlankTap.view != top.view) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleNowPlayingBlankTap:)];
        tap.cancelsTouchesInView = NO;
        tap.delegate = (id<UIGestureRecognizerDelegate>)self;
        [top.view addGestureRecognizer:tap];
        self.npBlankTap = tap;
    }
    [self layoutNowPlayingPreviewInView:top.view];
}

/// Recursive, budgeted walk of the Now Playing subtree hiding:
///  - MPVolumeView (the system volume slider) and small leaf views
///    sharing its row band (the speaker glyphs beside it);
///  - any small view whose accessibility label is 上一首/下一首.
/// Ancestors that contain other controls are never hidden.
- (void)hideNowPlayingControlsInView:(UIView *)root {
    if (!root) return;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSMutableArray<UIView *> *volumeViews = [NSMutableArray array];
    NSInteger budget = 4000, hiddenSkip = 0;
    while (stack.count && budget-- > 0) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (v != root && v != self.barHost) {
            if ([v isKindOfClass:[MPVolumeView class]]) {
                [volumeViews addObject:v];
            } else {
                NSString *label = v.accessibilityLabel;
                static NSSet *hideLabels = nil;
                static dispatch_once_t once;
                dispatch_once(&once, ^{
                    hideLabels = [NSSet setWithArray:@[
                        @"上一首", @"下一首", @"播放", @"暂停",
                        @"随机播放", @"循环模式", @"歌词"]];
                });
                if ([hideLabels containsObject:label ?: @""] &&
                    v.bounds.size.width <= 140 && v.bounds.size.height <= 140 &&
                    v.subviews.count <= 2) {
                    // Not hidden=YES: the preview/masks cover these
                    // visually, and keeping the view alive keeps its
                    // accessibility frame available for positioning.
                    if (v.userInteractionEnabled) hiddenSkip++;
                    v.userInteractionEnabled = NO;
                }
            }
        }
        for (UIView *sub in v.subviews) {
            if (sub != self.barHost) [stack addObject:sub];
        }
    }
    NSInteger hiddenVolume = 0;
    for (UIView *vol in volumeViews) {
        if (!vol.hidden) { vol.hidden = YES; hiddenVolume++; }
        vol.userInteractionEnabled = NO;
        // Speaker glyphs beside the slider: small leaf views whose
        // centre sits in the slider's row band.
        CGRect band = [vol convertRect:vol.bounds toView:root];
        NSMutableArray<UIView *> *walk = [NSMutableArray arrayWithObject:root];
        NSInteger b2 = 4000;
        while (walk.count && b2-- > 0) {
            UIView *v = walk.lastObject;
            [walk removeLastObject];
            if (v != root && v != vol && v.subviews.count == 0 &&
                v.bounds.size.width > 0 && v.bounds.size.width <= 64 &&
                v.bounds.size.height > 0 && v.bounds.size.height <= 40) {
                CGRect f = [v convertRect:v.bounds toView:root];
                CGFloat cy = CGRectGetMidY(f);
                if (cy >= CGRectGetMinY(band) - 6 &&
                    cy <= CGRectGetMaxY(band) + 6 &&
                    !CGRectIntersectsRect(f, band)) {
                    v.hidden = YES;
                }
            }
            for (UIView *sub in v.subviews) {
                if (sub != self.barHost) [walk addObject:sub];
            }
        }
    }
    static NSInteger lastLogged = -1;
    NSInteger code = hiddenVolume * 100 + hiddenSkip;
    if ((hiddenVolume || hiddenSkip) && code != lastLogged) {
        lastLogged = code;
        [self diagLog:@"NPADJ hid volume=%ld skip=%ld",
            (long)hiddenVolume, (long)hiddenSkip];
    }
}

/// Vertical swipe on Now Playing: up = next, down = previous.
/// Threshold 64pt with vertical dominance, haptic on commit, and the
/// touch must not start inside a scroll view (lyrics / queue /
/// comments keep their scrolling) or on the bottom utility band /
/// progress scrubber band. cancelsTouchesInView is NO and the
/// recognizer runs simultaneously, so original gestures keep working;
/// a committed swipe only fires the track change on release.
- (void)handleNowPlayingSwipe:(UIPanGestureRecognizer *)pan {
    UIView *view = pan.view;
    if (!view) return;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            self.npSwipeCommitted = NO;
            self.npSwipeStart = [pan locationInView:view];
            self.npSwipeEligible = [self nowPlayingSwipeEligibleAtPoint:self.npSwipeStart
                                                                 inView:view];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.npSwipeEligible || self.npSwipeCommitted) break;
            CGPoint t = [pan translationInView:view];
            if (fabs(t.y) > 64 && fabs(t.y) > fabs(t.x) * 1.6) {
                self.npSwipeCommitted = YES;
                UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleLight];
                [gen prepare];
                [gen impactOccurred];
            }
            break;
        }
        case UIGestureRecognizerStateEnded: {
            if (!self.npSwipeEligible) break;
            CGPoint t = [pan translationInView:view];
            CGPoint vel = [pan velocityInView:view];
            BOOL flick = fabs(vel.y) > 900 && fabs(t.y) > 36 &&
                         fabs(t.y) > fabs(t.x) * 1.6;
            if (self.npSwipeCommitted || flick) {
                BOOL next = (t.y < 0);
                [self diagLog:@"NPADJ swipe %@ dy=%.0f vy=%.0f",
                    next ? @"next" : @"prev", t.y, vel.y];
                [self swipeTrackLeft:next];
            }
            self.npSwipeEligible = NO;
            self.npSwipeCommitted = NO;
            break;
        }
        default:
            self.npSwipeEligible = NO;
            self.npSwipeCommitted = NO;
            break;
    }
}

- (BOOL)nowPlayingSwipeEligibleAtPoint:(CGPoint)point inView:(UIView *)view {
    // Bottom band (utility row + resident bar) and the progress
    // scrubber band keep their own gestures.
    CGFloat bottomBand = self.npUtilityMinY > 0
        ? self.npUtilityMinY - 8 : view.bounds.size.height - 150;
    if (point.y > bottomBand) return NO;
    // Inside a scroll view (lyrics / queue / comments) scrolling wins.
    UIView *hit = [view hitTest:point withEvent:nil];
    for (UIView *v = hit; v && v != view; v = v.superview) {
        if ([v isKindOfClass:[UIScrollView class]]) return NO;
        if ([v isKindOfClass:[MPVolumeView class]]) return NO;
    }
    return YES;
}

#pragma mark - QQ-style lyric preview (custom)

/// Host artwork/lyrics state: NowPlayingView keeps it in
/// @AppStorage("player.singleColumnLyricsVisible"), default true
/// (lyrics). Artwork mode is the stored false.
- (BOOL)nowPlayingShowsArtwork {
    id v = [[NSUserDefaults standardUserDefaults]
        objectForKey:@"player.singleColumnLyricsVisible"];
    return v ? ![v boolValue] : NO;
}

/// Accumulate one lyric line (from the lock-screen lyric title
/// writes) for the current song, persisted so next lines exist on
/// replay. Capped: 30 songs, 240 lines per song.
- (void)recordLyricPreviewLine:(NSString *)line atElapsed:(double)elapsed {
    if (line.length == 0 || self.cachedSongTitle.length == 0) return;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%.0f",
        self.cachedSongTitle, self.cachedSongArtist ?: @"",
        self.cachedSongDuration];
    self.npLyricSongKey = key;
    self.npCurrentLyricLine = line;
    if (!self.npLyricCache) {
        NSDictionary *stored = [[NSUserDefaults standardUserDefaults]
            dictionaryForKey:@"CodaTweakLyricPreviewCache"];
        self.npLyricCache = stored ? [stored mutableCopy]
                                    : [NSMutableDictionary dictionary];
    }
    NSMutableArray *lines = [self.npLyricCache[key] mutableCopy]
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
    self.npLyricCache[key] = [lines copy];
    while (self.npLyricCache.count > 30) {
        [self.npLyricCache removeObjectForKey:self.npLyricCache.allKeys.firstObject];
    }
    [[NSUserDefaults standardUserDefaults]
        setObject:self.npLyricCache forKey:@"CodaTweakLyricPreviewCache"];
}

/// Preview lines around the current one: [prev2, prev, current, next].
/// Source order: AX-scraped host lyric column (has next lines) when
/// it contains the current line, else the accumulated cache.
- (NSArray<NSString *> *)lyricPreviewLines {
    NSString *current = self.npCurrentLyricLine;
    if (current.length == 0) return @[];
    NSArray<NSString *> *all = nil;
    NSUInteger idx = NSNotFound;
    if (self.npAXLyricLines.count > 2) {
        NSUInteger found = [self.npAXLyricLines indexOfObject:current];
        if (found != NSNotFound) { all = self.npAXLyricLines; idx = found; }
    }
    if (!all) {
        if (!self.npLyricCache) {
            NSDictionary *stored = [[NSUserDefaults standardUserDefaults]
                dictionaryForKey:@"CodaTweakLyricPreviewCache"];
            self.npLyricCache = stored ? [stored mutableCopy]
                                        : [NSMutableDictionary dictionary];
        }
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (NSDictionary *entry in self.npLyricCache[self.npLyricSongKey ?: @""]) {
            if ([entry[@"s"] isKindOfClass:[NSString class]]) {
                [texts addObject:entry[@"s"]];
            }
        }
        all = texts;
        idx = [all indexOfObject:current];
        if (idx == NSNotFound) {
            // Current line not cached yet (first play): it is the
            // last known line, previous ones precede it.
            NSMutableArray *withCurrent = [texts mutableCopy];
            [withCurrent addObject:current];
            all = withCurrent;
            idx = all.count - 1;
        }
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSInteger offset = -2; offset <= 1; offset++) {
        NSInteger i = (NSInteger)idx + offset;
        [out addObject:(i >= 0 && i < (NSInteger)all.count) ? all[i] : @""];
    }
    return out;
}

/// Throttled AX scan of the Now Playing subtree: frames of the
/// controls we hide/cover (SwiftUI children are accessibility
/// elements, not subviews), the lyrics toggle element, and any
/// static-text lyric lines the mounted lyric column exposes.
- (void)scanNowPlayingAccessibilityInView:(UIView *)root {
    static NSTimeInterval lastScan = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - lastScan < 1.5) return;
    lastScan = now;
    NSMutableArray<id> *found = [NSMutableArray array];
    NSMutableSet<NSValue *> *visited = [NSMutableSet set];
    NSUInteger remaining = 6000;
    collectAccessibleElementsInView(root, found, visited, &remaining);
    static NSSet *controlLabels = nil;
    static NSSet *uiLabels = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        controlLabels = [NSSet setWithArray:@[
            @"上一首", @"下一首", @"播放", @"暂停", @"随机播放",
            @"循环模式", @"歌词", @"歌曲评论", @"待播清单",
            @"播放队列", @"更多操作", @"收藏", @"已收藏"]];
        uiLabels = [NSSet setWithArray:@[
            @"暂无歌词", @"歌词加载失败", @"纯音乐", @"母带",
            @"正在加载", @"收起播放页", @"歌词翻译", @"罗马音"]];
    });
    NSMutableDictionary<NSString *, NSValue *> *frames =
        [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *lyricTexts = [NSMutableArray array];
    NSMutableArray<NSValue *> *lyricFrames = [NSMutableArray array];
    BOOL panelOpen = NO;
    for (id el in found) {
        if (![el respondsToSelector:@selector(accessibilityLabel)]) continue;
        NSString *label = [el accessibilityLabel];
        if (label.length == 0) continue;
        CGRect frame = [self accessibilityFrameOf:el];
        if ([controlLabels containsObject:label]) {
            if (!CGRectIsEmpty(frame) && !frames[label]) {
                frames[label] = [NSValue valueWithCGRect:
                    [root convertRect:frame fromView:nil]];
            }
            if ([label isEqualToString:@"歌词"]) {
                self.npLyricsToggleElement = el;
            }
            if (!self.npAXElements) {
                self.npAXElements = [NSMutableDictionary dictionary];
            }
            self.npAXElements[label] = el;
            if ([label isEqualToString:@"收藏"] ||
                [label isEqualToString:@"已收藏"]) {
                NSString *value = [el respondsToSelector:
                    @selector(accessibilityValue)]
                    ? [el accessibilityValue] : nil;
                UIAccessibilityTraits traits = [el respondsToSelector:
                    @selector(accessibilityTraits)]
                    ? [el accessibilityTraits] : 0;
                self.npFavoriteLiked =
                    [label isEqualToString:@"已收藏"] ||
                    (traits & UIAccessibilityTraitSelected) != 0 ||
                    [value containsString:@"已收藏"] ||
                    [value containsString:@"已喜欢"];
            }
            if (([label isEqualToString:@"歌曲评论"] ||
                 [label isEqualToString:@"待播清单"] ||
                 [label isEqualToString:@"播放队列"]) &&
                [el respondsToSelector:@selector(accessibilityTraits)] &&
                ([el accessibilityTraits] & UIAccessibilityTraitSelected)) {
                panelOpen = YES;
            }
            continue;
        }
        // Candidate lyric line: static text, not a button, not UI
        // chrome, not the song title/artist, reasonable length.
        UIAccessibilityTraits traits = [el respondsToSelector:
            @selector(accessibilityTraits)] ? [el accessibilityTraits] : 0;
        if ((traits & UIAccessibilityTraitButton) != 0) continue;
        if ([uiLabels containsObject:label]) continue;
        if ([label isEqualToString:self.cachedSongTitle ?: @""]) continue;
        if (label.length < 2 || label.length > 80) continue;
        if ([label hasPrefix:@"打开专辑"]) continue;
        if (![lyricTexts containsObject:label]) {
            [lyricTexts addObject:label];
            if (!CGRectIsEmpty(frame)) {
                [lyricFrames addObject:[NSValue valueWithCGRect:
                    [root convertRect:frame fromView:nil]]];
            }
        }
    }
    if (frames.count > 0) self.npAXFrames = frames;
    self.npPanelOpen = panelOpen;
    if (lyricFrames.count > 0) self.npAXLyricFrames = lyricFrames;
    if (lyricTexts.count > 2) {
        BOOL changed = ![lyricTexts isEqualToArray:self.npAXLyricLines ?: @[]];
        self.npAXLyricLines = lyricTexts;
        if (changed) {
            [self diagLog:@"NPADJ ax-lyrics count=%lu first=%@",
                (unsigned long)lyricTexts.count,
                lyricTexts.firstObject ?: @""];
        }
    }
    static NSString *lastFrameLog = nil;
    NSString *frameLog = [NSString stringWithFormat:@"%@",
        [frames.allKeys sortedArrayUsingSelector:@selector(compare:)]];
    if (![frameLog isEqualToString:lastFrameLog ?: @""]) {
        lastFrameLog = frameLog;
        [self diagLog:@"NPADJ ax-frames %@", frameLog];
    }
}

- (UIView *)nowPlayingMaskForKey:(NSString *)key inView:(UIView *)root {
    if (!self.npMaskViews) {
        self.npMaskViews = [NSMutableDictionary dictionary];
    }
    UIView *mask = self.npMaskViews[key];
    if (!mask) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:
                UIBlurEffectStyleSystemUltraThinMaterialDark]];
        blur.layer.cornerRadius = 12;
        blur.layer.masksToBounds = YES;
        mask = blur;
        self.npMaskViews[key] = mask;
    }
    if (mask.superview != root) [root addSubview:mask];
    return mask;
}

/// Forward a tap to a host control by accessibility label
/// (收藏 / 歌曲评论 / 待播清单 / 歌词), reusing the host's own
/// action and state. Returns NO when the element is not exposed.
- (BOOL)activateNowPlayingControlWithLabel:(NSString *)label {
    id element = self.npAXElements[label];
    if (!element && [label isEqualToString:@"待播清单"]) {
        element = self.npAXElements[@"播放队列"];
    }
    BOOL ok = NO;
    if (element && [element respondsToSelector:@selector(accessibilityActivate)]) {
        ok = [element accessibilityActivate];
    }
    [self diagLog:@"NPADJ forward %@ ok=%d", label, ok];
    return ok;
}

- (void)handleQQFavoriteTap:(UIButton *)sender {
    [self activateNowPlayingControlWithLabel:@"收藏"];
}
- (void)handleQQCommentTap:(UIButton *)sender {
    [self activateNowPlayingControlWithLabel:@"歌曲评论"];
}
- (void)handleQQQueueTap:(UIButton *)sender {
    [self activateNowPlayingControlWithLabel:@"待播清单"];
}

/// Seek via PlayerService.seek(to:completion:) resolved by symbol
/// prefix at runtime; validated like the other direct calls.
/// Swift convention: self in x20, seconds in d0, nil completion
/// closure in x0/x1 (see CodaSwiftCallSeek trampoline below the
/// other PlayerService trampolines — declared here via the
/// seek helper in the bridge section).
- (void)seekNowPlayingToFraction:(double)fraction {
    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    if (duration <= 0) duration = self.cachedSongDuration;
    if (duration <= 0) return;
    double target = MAX(0, MIN(duration, fraction * duration));
    BOOL ok = CodaSeekPlayerService(target);
    [self diagLog:@"NPADJ seek frac=%.3f target=%.1f ok=%d",
        fraction, target, ok];
}

- (void)handleQQProgressGesture:(UIGestureRecognizer *)gesture {
    UIView *track = gesture.view;
    if (!track || track.bounds.size.width <= 0) return;
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateChanged) {
        CGFloat x = [gesture locationInView:track].x;
        double fraction = MAX(0, MIN(1, x / track.bounds.size.width));
        if (gesture.state == UIGestureRecognizerStateEnded) {
            [self seekNowPlayingToFraction:fraction];
        }
    }
}

/// QQ简洁版 layout (artwork mode): one plugin panel covers the
/// host's whole lower stack (metadata / progress / transport /
/// volume / utility — all hidden underneath), and inside it:
/// lyric preview lines in the middle area, the title/artist row
/// sunk to just above the three-button bar with 收藏/评论/播放列表
/// on its right, and a thin progress bar under that row.
/// Full-lyrics / comments / queue modes: panel hidden, host page
/// shows, transport+volume+lyrics-button masked individually.
- (void)layoutNowPlayingPreviewInView:(UIView *)root {
    [self scanNowPlayingAccessibilityInView:root];
    BOOL artwork = [self nowPlayingShowsArtwork];
    BOOL qqMode = artwork && !self.npPanelOpen;
    NSDictionary<NSString *, NSValue *> *frames = self.npAXFrames ?: @{};
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;

    CGFloat utilityMinY = 0;
    for (NSString *label in @[@"歌曲评论", @"待播清单", @"播放队列", @"歌词"]) {
        NSValue *v = frames[label];
        if (v) {
            CGFloat y = CGRectGetMinY(v.CGRectValue);
            if (utilityMinY == 0 || y < utilityMinY) utilityMinY = y;
        }
    }
    if (utilityMinY > 0) self.npUtilityMinY = utilityMinY;

    // Build the QQ panel once.
    UIView *panel = self.npQQPanel;
    if (!panel) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:
                UIBlurEffectStyleSystemUltraThinMaterialDark]];
        UIView *content = blur.contentView;

        UIView *lyricArea = [[UIView alloc] init];
        lyricArea.tag = 9300;
        [content addSubview:lyricArea];
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        NSArray<NSNumber *> *alphas = @[@0.35, @0.55, @1.0, @0.55];
        for (NSUInteger i = 0; i < 4; i++) {
            UILabel *label = [[UILabel alloc] init];
            label.textColor = [[UIColor whiteColor]
                colorWithAlphaComponent:alphas[i].doubleValue];
            label.font = i == 2
                ? [UIFont systemFontOfSize:21 weight:UIFontWeightSemibold]
                : [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
            label.numberOfLines = 1;
            label.lineBreakMode = NSLineBreakByTruncatingTail;
            [lyricArea addSubview:label];
            [labels addObject:label];
        }
        self.npPreviewLabels = labels;
        UITapGestureRecognizer *lyricTap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleLyricPreviewTap:)];
        [lyricArea addGestureRecognizer:lyricTap];

        UILabel *title = [[UILabel alloc] init];
        title.textColor = [UIColor whiteColor];
        title.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
        title.numberOfLines = 1;
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        [content addSubview:title];
        self.npQQTitleLabel = title;

        UILabel *artist = [[UILabel alloc] init];
        artist.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
        artist.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
        artist.numberOfLines = 1;
        artist.lineBreakMode = NSLineBreakByTruncatingTail;
        [content addSubview:artist];
        self.npQQArtistLabel = artist;

        NSArray<NSString *> *icons = @[@"heart", @"text.bubble", @"list.bullet"];
        NSArray<NSString *> *actions = @[@"handleQQFavoriteTap:",
            @"handleQQCommentTap:", @"handleQQQueueTap:"];
        for (NSUInteger i = 0; i < icons.count; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
            UIImageSymbolConfiguration *config =
                [UIImageSymbolConfiguration configurationWithPointSize:21
                    weight:UIImageSymbolWeightRegular];
            [button setImage:[[UIImage systemImageNamed:icons[i]]
                imageByApplyingSymbolConfiguration:config]
                forState:UIControlStateNormal];
            button.tintColor = [UIColor whiteColor];
            button.tag = 9100 + (NSInteger)i;
            [button addTarget:self action:NSSelectorFromString(actions[i])
                forControlEvents:UIControlEventTouchUpInside];
            [content addSubview:button];
            if (i == 0) self.npQQFavoriteButton = button;
        }

        // 24pt-tall transparent hit area, 3pt visual line centred.
        UIView *track = [[UIView alloc] init];
        track.backgroundColor = [UIColor clearColor];
        [content addSubview:track];
        track.tag = 9200;
        UIView *line = [[UIView alloc] init];
        line.backgroundColor = [[UIColor whiteColor]
            colorWithAlphaComponent:0.25];
        line.layer.cornerRadius = 1.5;
        line.tag = 9201;
        line.userInteractionEnabled = NO;
        [track addSubview:line];
        UIView *fill = [[UIView alloc] init];
        fill.backgroundColor = [UIColor whiteColor];
        fill.layer.cornerRadius = 1.5;
        [line addSubview:fill];
        self.npQQProgressFill = fill;
        UITapGestureRecognizer *seekTap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleQQProgressGesture:)];
        [track addGestureRecognizer:seekTap];
        UIPanGestureRecognizer *seekPan = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleQQProgressGesture:)];
        [track addGestureRecognizer:seekPan];

        panel = blur;
        self.npQQPanel = panel;
    }
    if (panel.superview != root) [root addSubview:panel];
    panel.hidden = !qqMode;

    if (qqMode) {
        // Panel covers the host lower stack: from just under the
        // cover (utility row minus the ~330pt control stack) down
        // to just above the resident three-button bar.
        CGFloat safeBottom = root.window.safeAreaInsets.bottom;
        CGFloat gap = MAX(safeBottom + kBarBottomGap, kBarBottomMin);
        CGFloat barTop = height - gap - kBarHeight;
        CGFloat panelBottom = barTop - 6;
        CGFloat panelTop = utilityMinY > 0 ? utilityMinY - 332
                                           : panelBottom - 380;
        panelTop = MAX(120, panelTop);
        panel.frame = CGRectMake(0, panelTop, width, panelBottom - panelTop);
        [root bringSubviewToFront:panel];

        CGFloat panelHeight = panel.bounds.size.height;
        // Title row sunk to the bottom, thin progress under it.
        CGFloat progressY = panelHeight - 16;
        CGFloat titleRowY = progressY - 58;
        CGFloat buttonsWidth = 3 * 48;
        self.npQQTitleLabel.frame = CGRectMake(24, titleRowY,
            MAX(0, width - 24 - buttonsWidth - 8), 26);
        self.npQQArtistLabel.frame = CGRectMake(24, titleRowY + 27,
            MAX(0, width - 24 - buttonsWidth - 8), 20);
        NSString *songTitle = self.cachedSongTitle ?: @"";
        if (![self.npQQTitleLabel.text isEqualToString:songTitle]) {
            self.npQQTitleLabel.text = songTitle;
        }
        NSString *songArtist = self.cachedSongArtist ?: @"";
        if (![self.npQQArtistLabel.text isEqualToString:songArtist]) {
            self.npQQArtistLabel.text = songArtist;
        }
        for (NSUInteger i = 0; i < 3; i++) {
            UIButton *button = [panel viewWithTag:9100 + (NSInteger)i];
            button.frame = CGRectMake(width - buttonsWidth + i * 48 - 12,
                titleRowY + 2, 48, 48);
        }
        // Favorite state sync (heart filled + accent when liked).
        UIImageSymbolConfiguration *favConfig =
            [UIImageSymbolConfiguration configurationWithPointSize:21
                weight:UIImageSymbolWeightRegular];
        [self.npQQFavoriteButton setImage:
            [[UIImage systemImageNamed:
                self.npFavoriteLiked ? @"heart.fill" : @"heart"]
                imageByApplyingSymbolConfiguration:favConfig]
            forState:UIControlStateNormal];
        self.npQQFavoriteButton.tintColor = self.npFavoriteLiked
            ? [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1]
            : [UIColor whiteColor];

        UIView *track = [panel viewWithTag:9200];
        track.frame = CGRectMake(24, progressY - 10, width - 48, 24);
        UIView *line = [panel viewWithTag:9201];
        line.frame = CGRectMake(0, 10.5, width - 48, 3);
        NSDictionary *info =
            [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
        double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
        if (duration <= 0) duration = self.cachedSongDuration;
        double elapsed = [info[MPNowPlayingInfoPropertyElapsedPlaybackTime]
            doubleValue];
        double fraction = duration > 0
            ? MAX(0, MIN(1, elapsed / duration)) : 0;
        self.npQQProgressFill.frame = CGRectMake(0, 0,
            track.bounds.size.width * fraction, 3);

        // Lyric preview fills the middle area above the title row.
        UIView *lyricArea = [panel viewWithTag:9300];
        lyricArea.frame = CGRectMake(0, 0, width, titleRowY);
        NSArray<NSString *> *lines = [self lyricPreviewLines];
        CGFloat lyricsHeight = MAX(0, titleRowY - 12);
        CGFloat labelHeight = lyricsHeight / 4.0;
        for (NSUInteger i = 0; i < self.npPreviewLabels.count; i++) {
            UILabel *label = self.npPreviewLabels[i];
            label.frame = CGRectMake(24, 6 + labelHeight * i,
                width - 48, labelHeight);
            label.textAlignment = NSTextAlignmentLeft;
            label.contentMode = UIViewContentModeCenter;
            NSString *text = i < lines.count ? lines[i] : @"";
            if (![label.text isEqualToString:text]) label.text = text;
        }
    }

    // Masks outside QQ mode: lyrics utility button always (device /
    // more live in the covered stack or metadata row), transport
    // buttons in full-lyrics/panel modes.
    NSMutableSet<NSString *> *wanted = [NSMutableSet set];
    if (!qqMode) {
        [wanted addObjectsFromArray:@[@"歌词", @"上一首", @"下一首",
            @"播放", @"暂停", @"随机播放", @"循环模式"]];
    }
    for (NSString *label in wanted) {
        NSValue *v = frames[label];
        UIView *mask = [self nowPlayingMaskForKey:label inView:root];
        if (v) {
            mask.frame = CGRectInset(v.CGRectValue, -2, -2);
            mask.hidden = NO;
            [root bringSubviewToFront:mask];
        } else {
            mask.hidden = YES;
        }
    }
    for (NSString *key in self.npMaskViews.allKeys) {
        if (![wanted containsObject:key]) {
            self.npMaskViews[key].hidden = YES;
        }
    }
    if (self.barHost.superview == root.window) {
        [root.window bringSubviewToFront:self.barHost];
    }
}

/// Toggle host artwork <-> full lyrics, preferring the host's own
/// lyrics button (accessibility activate), falling back to flipping
/// its AppStorage defaults key.
- (void)toggleNowPlayingLyrics {
    id element = self.npLyricsToggleElement;
    BOOL ok = NO;
    if (element && [element respondsToSelector:@selector(accessibilityActivate)]) {
        ok = [element accessibilityActivate];
    }
    [self diagLog:@"NPADJ lyrics-toggle ax=%d artwork=%d",
        ok, [self nowPlayingShowsArtwork]];
    if (!ok) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        BOOL artwork = [self nowPlayingShowsArtwork];
        [defaults setBool:artwork
                   forKey:@"player.singleColumnLyricsVisible"];
    }
}

- (void)handleLyricPreviewTap:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateEnded) {
        [self toggleNowPlayingLyrics];
    }
}

/// Full-lyrics mode: tapping blank space returns to the artwork
/// (host logic only collapses its controls). Taps on buttons or in
/// the bottom utility/progress band are left alone; lyric-line taps
/// (seek) are approximated by excluding cached button frames only —
/// logged so device feedback can tighten this if needed.
- (void)handleNowPlayingBlankTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    if ([self nowPlayingShowsArtwork] || self.npPanelOpen) return;
    UIView *view = tap.view;
    CGPoint point = [tap locationInView:view];
    CGFloat bottomBand = self.npUtilityMinY > 0
        ? self.npUtilityMinY - 8 : view.bounds.size.height - 150;
    if (point.y > bottomBand) return;
    for (NSValue *v in self.npAXFrames.allValues) {
        if (CGRectContainsPoint(CGRectInset(v.CGRectValue, -8, -8), point)) {
            return;
        }
    }
    for (NSValue *v in self.npAXLyricFrames) {
        // Tapping a lyric line seeks in the host; only blank space
        // returns to the artwork.
        if (CGRectContainsPoint(CGRectInset(v.CGRectValue, -4, -4), point)) {
            return;
        }
    }
    UIView *hit = [view hitTest:point withEvent:nil];
    if ([hit isKindOfClass:[UIControl class]]) return;
    [self diagLog:@"NPADJ blank-tap return artwork y=%.0f hit=%@",
        point.y, NSStringFromClass([hit class])];
    [self toggleNowPlayingLyrics];
}


#pragma mark - Custom QQ-style player page (custom)

/// The plugin's own full-screen player, replacing the host Now
/// Playing cover. No grabber, no tap-cover dismiss, no swipe-down
/// close: leave via the resident side buttons, swipe up/down to
/// change track, play/pause on the capsule.
- (BOOL)isCustomPlayerOpen {
    return self.customPlayerController != nil &&
           self.customPlayerController.presentingViewController != nil &&
           !self.customPlayerController.isBeingDismissed;
}

- (void)openCustomPlayer {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs || [self isCustomPlayerOpen]) return;
    if (tabs.presentedViewController) return;
    UIViewController *vc = self.customPlayerController;
    if (!vc) {
        vc = [[UIViewController alloc] init];
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        self.customPlayerController = vc;
        [self buildCustomPlayerView:vc.view];
    }
    self.customPlayerFullLyrics = NO;
    __weak typeof(self) weakSelf = self;
    [tabs presentViewController:vc animated:YES completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [strongSelf refreshCustomPlayer];
        UIWindow *window = [strongSelf hostWindow];
        if (window && strongSelf.barHost.superview == window) {
            [window bringSubviewToFront:strongSelf.barHost];
        }
    }];
    [self.customPlayerTimer invalidate];
    self.customPlayerTimer = [NSTimer scheduledTimerWithTimeInterval:0.25
        repeats:YES block:^(NSTimer *t) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf isCustomPlayerOpen]) {
                [t invalidate];
                return;
            }
            [strongSelf refreshCustomPlayer];
        }];
    [self diagLog:@"CPLAYER open"];
}

- (void)dismissCustomPlayerAnimated:(BOOL)animated {
    [self.customPlayerTimer invalidate];
    self.customPlayerTimer = nil;
    UIViewController *vc = self.customPlayerController;
    if (vc.presentingViewController) {
        [vc.presentingViewController dismissViewControllerAnimated:animated
                                                         completion:nil];
    }
}

- (void)buildCustomPlayerView:(UIView *)root {
    root.backgroundColor = [UIColor blackColor];
    UIImageView *bg = [[UIImageView alloc] init];
    bg.tag = 9400;
    bg.contentMode = UIViewContentModeScaleAspectFill;
    bg.clipsToBounds = YES;
    [root addSubview:bg];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:
            UIBlurEffectStyleSystemUltraThinMaterialDark]];
    blur.tag = 9401;
    blur.userInteractionEnabled = NO;
    [root addSubview:blur];
    UIView *shade = [[UIView alloc] init];
    shade.tag = 9402;
    shade.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.25];
    shade.userInteractionEnabled = NO;
    [root addSubview:shade];

    UIImageView *cover = [[UIImageView alloc] init];
    cover.tag = 9410;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 12;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.backgroundColor = [UIColor tertiarySystemFillColor];
    [root addSubview:cover];

    // Four lyric preview lines (tap -> full lyrics).
    UIView *lyricArea = [[UIView alloc] init];
    lyricArea.tag = 9420;
    [root addSubview:lyricArea];
    NSArray<NSNumber *> *alphas = @[@0.35, @0.55, @1.0, @0.55];
    for (NSUInteger i = 0; i < 4; i++) {
        UILabel *label = [[UILabel alloc] init];
        label.tag = 9421 + (NSInteger)i;
        label.textColor = [[UIColor whiteColor]
            colorWithAlphaComponent:alphas[i].doubleValue];
        label.font = i == 2
            ? [UIFont systemFontOfSize:21 weight:UIFontWeightSemibold]
            : [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
        label.numberOfLines = 1;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [lyricArea addSubview:label];
    }
    UITapGestureRecognizer *lyricTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleCustomLyricTap:)];
    [lyricArea addGestureRecognizer:lyricTap];

    // Full lyrics scroll (hidden until lyric tap).
    UIScrollView *full = [[UIScrollView alloc] init];
    full.tag = 9430;
    full.hidden = YES;
    full.showsVerticalScrollIndicator = NO;
    [root addSubview:full];
    UITapGestureRecognizer *blankTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleCustomLyricTap:)];
    [full addGestureRecognizer:blankTap];

    UILabel *title = [[UILabel alloc] init];
    title.tag = 9440;
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
    title.numberOfLines = 1;
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    [root addSubview:title];
    UILabel *artist = [[UILabel alloc] init];
    artist.tag = 9441;
    artist.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.65];
    artist.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    artist.numberOfLines = 1;
    artist.lineBreakMode = NSLineBreakByTruncatingTail;
    [root addSubview:artist];

    NSArray<NSString *> *icons = @[@"heart", @"text.bubble", @"list.bullet"];
    NSArray<NSString *> *actions = @[@"handleCustomFavoriteTap:",
        @"handleCustomCommentTap:", @"handleCustomQueueTap:"];
    for (NSUInteger i = 0; i < icons.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:21
                weight:UIImageSymbolWeightRegular];
        [button setImage:[[UIImage systemImageNamed:icons[i]]
            imageByApplyingSymbolConfiguration:config]
            forState:UIControlStateNormal];
        button.tintColor = [UIColor whiteColor];
        button.tag = 9450 + (NSInteger)i;
        [button addTarget:self action:NSSelectorFromString(actions[i])
            forControlEvents:UIControlEventTouchUpInside];
        [root addSubview:button];
    }

    UIView *track = [[UIView alloc] init];
    track.tag = 9460;
    [root addSubview:track];
    UIView *line = [[UIView alloc] init];
    line.tag = 9461;
    line.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.25];
    line.layer.cornerRadius = 1.5;
    line.userInteractionEnabled = NO;
    [track addSubview:line];
    UIView *fill = [[UIView alloc] init];
    fill.tag = 9462;
    fill.backgroundColor = [UIColor whiteColor];
    fill.layer.cornerRadius = 1.5;
    [line addSubview:fill];
    UITapGestureRecognizer *seekTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleQQProgressGesture:)];
    [track addGestureRecognizer:seekTap];
    UIPanGestureRecognizer *seekPan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleQQProgressGesture:)];
    [track addGestureRecognizer:seekPan];

    UIPanGestureRecognizer *swipe = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleCustomPlayerSwipe:)];
    swipe.cancelsTouchesInView = NO;
    swipe.delegate = (id<UIGestureRecognizerDelegate>)self;
    [root addGestureRecognizer:swipe];
}

- (void)handleCustomLyricTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    self.customPlayerFullLyrics = !self.customPlayerFullLyrics;
    [self refreshCustomPlayer];
}

- (void)handleCustomPlayerSwipe:(UIPanGestureRecognizer *)pan {
    if (self.customPlayerFullLyrics) return; // lyrics scroll wins
    UIView *view = pan.view;
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint start = [pan locationInView:view];
        // Bottom band (title row / progress / resident bar) keeps
        // its own touches.
        self.npSwipeEligible = start.y < view.bounds.size.height - 170;
        self.npSwipeStart = start;
        self.npSwipeCommitted = NO;
        return;
    }
    if (!self.npSwipeEligible || self.npSwipeCommitted) return;
    if (pan.state == UIGestureRecognizerStateChanged ||
        pan.state == UIGestureRecognizerStateEnded) {
        CGPoint now = [pan locationInView:view];
        CGFloat dy = now.y - self.npSwipeStart.y;
        CGFloat dx = now.x - self.npSwipeStart.x;
        if (fabs(dy) > 64 && fabs(dy) > fabs(dx) * 1.5) {
            self.npSwipeCommitted = YES;
            [self diagLog:@"CPLAYER swipe dy=%.0f", dy];
            [self swipeTrackLeft:dy < 0];
        }
    }
}

/// 收藏/评论/播放列表 live only inside the host page (SwiftUI
/// views + async store calls, no reliable ObjC entry). Forward by
/// opening the host page and activating its own control; favorite
/// then returns here, comment/queue stay on the host panel.
- (void)forwardToHostControl:(NSString *)label returnAfter:(BOOL)returnAfter {
    self.customPlayerForwardingUntil =
        [NSDate timeIntervalSinceReferenceDate] + 30;
    [self dismissCustomPlayerAnimated:NO];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (![strongSelf openNowPlayingViaPublisherSend]) {
            UIWindow *window = [strongSelf hostWindow];
            CGPoint center = CGPointMake(window.bounds.size.width / 2,
                                         window.bounds.size.height - 60);
            [strongSelf openNowPlayingAtPoint:center];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf2 = weakSelf;
            if (!strongSelf2) return;
            UIWindow *window = [strongSelf2 hostWindow];
            UIViewController *top =
                [strongSelf2 topmostPresentedViewControllerInWindow:window];
            if (top) [strongSelf2 scanNowPlayingAccessibilityInView:top.view];
            BOOL ok = [strongSelf2 activateNowPlayingControlWithLabel:label];
            [strongSelf2 diagLog:@"CPLAYER forward %@ ok=%d", label, ok];
            if (returnAfter) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) strongSelf3 = weakSelf;
                    if (!strongSelf3) return;
                    strongSelf3.customPlayerForwardingUntil = 0;
                    [strongSelf3 dismissNowPlayingCoverIfNeeded];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        [weakSelf openCustomPlayer];
                    });
                });
            }
        });
    });
}

- (void)handleCustomFavoriteTap:(UIButton *)sender {
    [self forwardToHostControl:@"收藏" returnAfter:YES];
}
- (void)handleCustomCommentTap:(UIButton *)sender {
    [self forwardToHostControl:@"歌曲评论" returnAfter:NO];
}
- (void)handleCustomQueueTap:(UIButton *)sender {
    [self forwardToHostControl:@"待播清单" returnAfter:NO];
}

- (void)refreshCustomPlayer {
    UIViewController *vc = self.customPlayerController;
    if (!vc || !vc.isViewLoaded) return;
    UIView *root = vc.view;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;
    if (width <= 0 || height <= 0) return;
    CGFloat safeTop = root.safeAreaInsets.top;
    CGFloat safeBottom = root.window ? root.window.safeAreaInsets.bottom
                                     : root.safeAreaInsets.bottom;
    CGFloat gap = MAX(safeBottom + kBarBottomGap, kBarBottomMin);
    CGFloat barTop = height - gap - kBarHeight;

    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    UIImage *coverImage = artwork
        ? [artwork imageWithSize:CGSizeMake(width, width)] : nil;
    if (!coverImage) coverImage = self.coverView.image;
    UIImageView *bg = [root viewWithTag:9400];
    bg.frame = root.bounds;
    if (coverImage && bg.image != coverImage) bg.image = coverImage;
    [root viewWithTag:9401].frame = root.bounds;
    [root viewWithTag:9402].frame = root.bounds;

    CGFloat progressY = barTop - 18;
    CGFloat titleRowY = progressY - 62;
    BOOL fullLyrics = self.customPlayerFullLyrics;
    UIImageView *cover = [root viewWithTag:9410];
    CGFloat coverSide = MIN(width - 48, MAX(160, titleRowY - safeTop - 190));
    cover.frame = CGRectMake((width - coverSide) / 2, safeTop + 24,
                             coverSide, coverSide);
    cover.hidden = fullLyrics;
    if (coverImage && cover.image != coverImage) cover.image = coverImage;

    UIView *lyricArea = [root viewWithTag:9420];
    CGFloat lyricTop = CGRectGetMaxY(cover.frame) + 16;
    lyricArea.frame = CGRectMake(0, lyricTop, width,
                                 MAX(0, titleRowY - lyricTop - 8));
    lyricArea.hidden = fullLyrics;
    NSArray<NSString *> *lines = [self lyricPreviewLines];
    CGFloat labelHeight = lyricArea.bounds.size.height / 4.0;
    for (NSUInteger i = 0; i < 4; i++) {
        UILabel *label = [lyricArea viewWithTag:9421 + (NSInteger)i];
        label.frame = CGRectMake(24, labelHeight * i, width - 48, labelHeight);
        NSString *text = i < lines.count ? lines[i] : @"";
        if (i == 2 && text.length == 0) {
            text = @"暂无歌词（需开启锁屏歌词）";
        }
        if (![label.text isEqualToString:text]) label.text = text;
    }

    UIScrollView *full = [root viewWithTag:9430];
    full.hidden = !fullLyrics;
    if (fullLyrics) {
        full.frame = CGRectMake(0, safeTop + 24, width,
                                MAX(0, titleRowY - safeTop - 32));
        [self layoutCustomFullLyrics:full];
    }

    UILabel *title = [root viewWithTag:9440];
    UILabel *artist = [root viewWithTag:9441];
    CGFloat buttonsWidth = 3 * 48;
    title.frame = CGRectMake(24, titleRowY,
        MAX(0, width - 24 - buttonsWidth - 8), 26);
    artist.frame = CGRectMake(24, titleRowY + 27,
        MAX(0, width - 24 - buttonsWidth - 8), 20);
    NSString *songTitle = self.cachedSongTitle ?: @"";
    if (![title.text isEqualToString:songTitle]) title.text = songTitle;
    NSString *songArtist = self.cachedSongArtist ?: @"";
    if (![artist.text isEqualToString:songArtist]) artist.text = songArtist;
    for (NSUInteger i = 0; i < 3; i++) {
        UIButton *button = [root viewWithTag:9450 + (NSInteger)i];
        button.frame = CGRectMake(width - buttonsWidth + i * 48 - 12,
                                  titleRowY + 2, 48, 48);
    }
    UIView *track = [root viewWithTag:9460];
    track.frame = CGRectMake(24, progressY - 10, width - 48, 24);
    UIView *line = [root viewWithTag:9461];
    line.frame = CGRectMake(0, 10.5, width - 48, 3);
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    if (duration <= 0) duration = self.cachedSongDuration;
    double elapsed = [info[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
    double rate = [info[MPNowPlayingInfoPropertyPlaybackRate] doubleValue];
    NSDate *stamp = info[MPNowPlayingInfoPropertyPlaybackDate];
    if (rate > 0 && stamp) {
        elapsed += [[NSDate date] timeIntervalSinceDate:stamp] * rate;
    }
    double fraction = duration > 0 ? MAX(0, MIN(1, elapsed / duration)) : 0;
    [root viewWithTag:9462].frame = CGRectMake(0, 0,
        track.bounds.size.width * fraction, 3);
    UIWindow *window = [self hostWindow];
    if (window && self.barHost.superview == window) {
        [window bringSubviewToFront:self.barHost];
    }
}

/// Full lyrics from the accumulated per-song cache (lock-screen
/// lyric writes). Current line highlighted and kept centred.
- (void)layoutCustomFullLyrics:(UIScrollView *)full {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSDictionary *entry in self.npLyricCache[self.npLyricSongKey ?: @""]) {
        if ([entry[@"s"] isKindOfClass:[NSString class]]) {
            [texts addObject:entry[@"s"]];
        }
    }
    if (texts.count == 0 && self.npCurrentLyricLine.length > 0) {
        [texts addObject:self.npCurrentLyricLine];
    }
    NSString *signature = [NSString stringWithFormat:@"%@|%lu|%@",
        self.npLyricSongKey ?: @"", (unsigned long)texts.count,
        self.npCurrentLyricLine ?: @""];
    if ([signature isEqualToString:[full.layer valueForKey:@"cplayerSig"] ?: @""]) {
        return;
    }
    [full.layer setValue:signature forKey:@"cplayerSig"];
    for (UIView *sub in [full.subviews copy]) [sub removeFromSuperview];
    CGFloat width = full.bounds.size.width;
    CGFloat y = 40;
    CGFloat currentY = -1;
    if (texts.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:
            CGRectMake(24, y, width - 48, 60)];
        empty.text = @"暂无歌词\n需在主程序开启锁屏歌词，播放后逐行积累";
        empty.numberOfLines = 0;
        empty.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.6];
        empty.font = [UIFont systemFontOfSize:16];
        [full addSubview:empty];
        y += 80;
    }
    for (NSString *text in texts) {
        BOOL current = [text isEqualToString:self.npCurrentLyricLine ?: @""];
        UILabel *label = [[UILabel alloc] initWithFrame:
            CGRectMake(24, y, width - 48, 34)];
        label.text = text;
        label.numberOfLines = 1;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.font = current
            ? [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold]
            : [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
        label.textColor = [[UIColor whiteColor]
            colorWithAlphaComponent:current ? 1.0 : 0.55];
        [full addSubview:label];
        if (current) currentY = y;
        y += 38;
    }
    full.contentSize = CGSizeMake(width, y + 40);
    if (currentY >= 0) {
        CGFloat target = MAX(0, currentY - full.bounds.size.height / 2);
        [full setContentOffset:CGPointMake(0, target) animated:YES];
    }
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
    cover.layer.cornerRadius = 10;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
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
    UIImageSymbolConfiguration *playPauseConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:14.5
                                                        weight:UIImageSymbolWeightRegular];
    [playPause setImage:[[UIImage systemImageNamed:@"play.fill"]
                            imageByApplyingSymbolConfiguration:playPauseConfig]
               forState:UIControlStateNormal];
    playPause.tintColor = [UIColor labelColor];
    [playPause addTarget:self action:@selector(playPauseTapped:) forControlEvents:UIControlEventTouchUpInside];
    [playPause setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.playPauseButton = playPause;
    [content addSubview:playPause];

    [NSLayoutConstraint activateConstraints:@[
        [cover.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:4],
        [cover.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [cover.widthAnchor constraintEqualToConstant:kCoverSize],
        [cover.heightAnchor constraintEqualToConstant:kCoverSize],

        [texts.leadingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:8],
        [texts.trailingAnchor constraintEqualToAnchor:playPause.leadingAnchor constant:2],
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
        // perf: while a sheet (Settings / Now Playing / plugin
        // settings) covers the bar, the 1s full-tree maintenance
        // only steals main-thread time from scrolling that sheet.
        // Orientation still runs; the rest resumes on dismissal
        // (viewDidAppear + next heartbeat).
        if ([strongSelf modalCoveringBar]) {
            [strongSelf handleOrientationIfChanged];
            return;
        }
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
        [strongSelf handleOrientationIfChanged]; [strongSelf removeAllPluginHostsForLandscape:@"heartbeat"];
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
        if (sub.tag == 9001) {
            sub.tintColor = [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
            return YES;
        }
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
    entry.tintColor = [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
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

    // perf: findSettingsViewController content-scans up to 5000
    // views (incl. accessibilityLabel) per VC, overlapping
    // subtrees, and this ran every 1s + every viewDidAppear —
    // the settings-scroll stutter. Reuse the found controller
    // while it is in a window; throttle negative searches.
    UIViewController *settingsVC = self.cachedSettingsVC;
    if (!settingsVC || !settingsVC.view.window) {
        self.cachedSettingsVC = nil;
        CFAbsoluteTime nowS = CFAbsoluteTimeGetCurrent();
        if (nowS - self.lastSettingsSearchTime < 2.0 && ![self modalCoveringBar]) return; // sheet just opened: search now
        self.lastSettingsSearchTime = nowS;
        settingsVC = [self findSettingsViewController];
        self.cachedSettingsVC = settingsVC;
    }
    if (settingsVC) {
        UINavigationItem *navItem = settingsVC.navigationItem;
        BOOL hasButton = NO;
        for (UIBarButtonItem *item in navItem.leftBarButtonItems) {
            if ([item.title isEqualToString:@"x插件"]) {
                item.tintColor = [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
                hasButton = YES; break;
            }
        }
        if (!hasButton) {
            UIBarButtonItem *entry =
                [[UIBarButtonItem alloc] initWithTitle:@"x插件"
                                                 style:UIBarButtonItemStylePlain
                                                target:self
                                                action:@selector(settingsEntryButtonTapped:)];
            entry.tintColor = [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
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
    if ([touch.view isDescendantOfView:self.drawnPrevButton] ||
        [touch.view isDescendantOfView:self.drawnNextButton] ||
        [touch.view isDescendantOfView:self.drawnExpandedPlayButton] ||
        [touch.view isDescendantOfView:self.drawnPillPlayButton]) return NO;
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
    // Drawn player window pan/tap (drawn12): accept only
    // touches beginning inside the visible player rect
    // (expanded player or compact pill; at the settled
    // endpoints the hidden twin sits at the same morph rect,
    // so checking both frames is exact), never on the
    // transport buttons (they keep their own UIControl
    // touches), scroll-collapse portrait only, and never
    // while a modal is up — EXCEPT a modal already being
    // dismissed, mirroring Safari fix #17: presentedView-
    // Controller stays non-nil for the whole dismissal
    // animation (~0.4s) and that window is exactly when the
    // first swipe after closing Now Playing was eaten.
    if ([self.drawnWindowPans containsObject:gestureRecognizer] ||
        [self.drawnWindowTaps containsObject:gestureRecognizer]) {
        if (!self.drawnActive) return NO;
        if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return NO;
        if (![self isPortraitInterface]) return NO;
        UIViewController *presented = self.tabBarController.presentedViewController;
        if (presented && !presented.isBeingDismissed) return NO;
        UIWindow *window = touch.window ?: [self hostWindow];
        if (!window || !self.drawnHost) return NO;
        CGPoint p = [touch locationInView:window];
        BOOL inside = NO;
        for (UIView *player in @[self.drawnExpandedPlayer ?: [NSNull null],
                                 self.drawnPill ?: [NSNull null]]) {
            if (![player isKindOfClass:[UIView class]]) continue;
            CGRect f = [player convertRect:player.bounds toView:window];
            if (CGRectContainsPoint(f, p)) { inside = YES; break; }
        }
        if (!inside) return NO;
        for (UIButton *button in @[self.drawnPrevButton ?: [NSNull null],
                                   self.drawnNextButton ?: [NSNull null],
                                   self.drawnExpandedPlayButton ?: [NSNull null],
                                   self.drawnPillPlayButton ?: [NSNull null]]) {
            if (![button isKindOfClass:[UIButton class]]) continue;
            if (button.hidden || button.alpha < 0.01) continue;
            CGRect f = [button convertRect:button.bounds toView:window];
            if (CGRectContainsPoint(f, p)) return NO;
        }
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
    // custom: the Now Playing vertical swipe observes alongside the
    // page's own gestures; originals keep priority (eligibility
    // excludes scroll views and the bottom bands).
    if (gestureRecognizer == self.npSwipePan ||
        otherGestureRecognizer == self.npSwipePan) return YES;
    // custom QQ-style player: blank tap (return to artwork) observes
    // alongside the lyrics scroll view's own gestures.
    if (gestureRecognizer == self.npBlankTap ||
        otherGestureRecognizer == self.npBlankTap) return YES;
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
    // custom player: capsule touch stays with the plugin; the
    // window tap opens our page instead of the host cover.
    if (self.customPlayerEnabled) return nil;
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

/// Is this view the accessory we deliberately positioned at the
/// capsule (fix #17) — the located container, the passthrough
/// graphics view, or anything inside either? The v17 bottom
/// sweep and the v16 overlap detector must skip it: it is
/// alpha 1 BY DESIGN (moved + masked, covered by the capsule),
/// so treating it as "visible chrome to hide" or "overlap to
/// re-apply" would undo the move every heartbeat. A stale twin
/// (a different accessory view) is NOT skipped — it is still
/// detected and re-hidden. The last clause covers a graphics
/// view that is a sibling of the container (fix #16 "no
/// target"): it counts as positioned when it passes the
/// mini-player frame check and its centre is inside the
/// capsule's frame (the move put it there).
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

/// v1.27 fix #17: move the native mini-player accessory DOWN to
/// the capsule's frame, so a real finger tap on the capsule lands
/// inside the accessory and the passthrough forwarding hands
/// SwiftUI a touch it accepts. Fix #16 failed on the 15 Pro
/// (iOS 26.4): the accessory sits at y=711–763 while the capsule
/// (and the tap) is at y≈775–824 — ~37pt apart, no overlap — so
/// a forwarded touch fell outside the graphics view's bounds and
/// SwiftUI ignored it. The move is a transform (never a frame
/// change — SwiftUI owns layout; a transform does not fight it),
/// centre-aligned on the capsule: the accessory keeps its own
/// width (it is wider than the capsule) and only its centre
/// moves. Which view moves depends on the structure, decided at
/// runtime: if the graphics view lives INSIDE the container, the
/// container moves (the graphics view follows, and its effective
/// alpha follows the container's); if it is a SIBLING, the
/// graphics view moves on its own (the container stays put at
/// alpha 0, invisible). Alpha is 1 — an alpha-0 touch is
/// unproven (the owner's fix-#16 tap went slow: passthrough
/// missed, 0.4s verify + accessibility fallback), and alpha 1
/// removes that unknown. The parts sticking out sideways past
/// the capsule are clipped by a layer mask to the capsule rect
/// (a mask affects rendering only, never touch delivery), so
/// nothing of the native bar shows beside the capsule.
/// Idempotent: if the transform / alpha / mask already match,
/// it is a no-op (the 1s heartbeat calls it every tick).
/// SwiftUI may rebuild the accessory or reset the transform;
/// the heartbeat re-applies the move within one tick. Never
/// touches the tab bar itself — the accessory and the tab bar
/// are siblings. Returns YES when the accessory is positioned.
/// When the capsule does not exist yet (cold start, bar row not
/// built), returns NO and the caller falls back to alpha 0.
- (BOOL)positionAccessoryAtCapsule {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self positionAccessoryAtCapsule]; });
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
    // v1.27 rotation bug: the cached accessory may be tab-bar
    // container chrome (the _UITabBarContainerWrapperView, cached
    // by the relaxed structural tier after a rotation). It is in
    // a window, so the nil/detached check below would trust it —
    // and the move would mask the wrong view while the real
    // accessory stays visible (the rotation log: acc=wrapper,
    // "no graphics view", then a move of the wrapper). Reject it
    // and re-locate; never move/mask it.
    if (acc && acc.window && [self isTabBarContainerChromeView:acc]) {
        [self diagLog:@"TAP move rejecting chrome acc=%@ (re-locating)", NSStringFromClass([acc class])];
        self.accessoryView = nil;
        self.passthroughTargetView = nil;
        acc = nil;
    }
    if (!acc || !acc.window) {
        acc = [self ensureAccessoryView];
        if (acc && [self isTabBarContainerChromeView:acc]) {
            // The locator still returned chrome — fall back to
            // the frame tier, which found the real container in
            // the rotation log (378x48 @y=773) and rejects the
            // 83pt-tall wrapper by height.
            [self diagLog:@"TAP move locate returned chrome acc=%@ (frame-tier fallback)", NSStringFromClass([acc class])];
            self.accessoryView = nil;
            self.passthroughTargetView = nil;
            acc = [self locateAccessoryByFrameInWindow:window];
            if (acc) {
                self.accessoryView = acc;
                [self writeAccessoryBreadcrumb:acc];
            }
        }
        if (!acc || !acc.window) return NO;
        if ([self isTabBarContainerChromeView:acc]) {
            self.accessoryView = nil;
            return NO;
        }
        // Fresh accessory: the cached graphics target was
        // searched from the old (possibly wrong) acc — re-search
        // from this one.
        self.passthroughTargetView = nil;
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
        // No graphics view to move — hide the accessory CONTAINER
        // itself (alpha 0) so it never shows, even when the
        // graphics view cannot be found. acc was validated above,
        // so it is the real container here, never a wrapper. The
        // next tick restores alpha 1 and moves it once the
        // graphics view is found.
        if (acc.alpha != 0.0) { acc.alpha = 0.0; }
        if (acc.layer.mask) { acc.layer.mask = nil; }
        // Throttled: the heartbeat calls this every second, and a
        // missing graphics view must not flood the ring log.
        static NSTimeInterval lastNoGraphicsLog = 0;
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        if (now - lastNoGraphicsLog > 5.0) {
            lastNoGraphicsLog = now;
            [self diagLog:@"TAP move no graphics view (acc=%@) — hiding container alpha=0", NSStringFromClass([acc class])];
        }
        return NO;
    }
    BOOL insideContainer = [graphics isDescendantOfView:acc];
    UIView *mover = insideContainer ? acc : graphics;
    // The mover's ORIGINAL frame (transform-independent — its
    // centre never moves under a transform), so the offset is
    // computed from where SwiftUI laid it out, not from where a
    // previous move left it.
    CGRect capsuleFrame = [capsule convertRect:capsule.bounds toView:window];
    if (capsuleFrame.size.width <= 0 || capsuleFrame.size.height <= 0) return NO;
    CGRect origFrame = [self untransformedFrameOfView:mover inContainer:window];
    CGFloat dx = CGRectGetMidX(capsuleFrame) - CGRectGetMidX(origFrame);
    CGFloat dy = CGRectGetMidY(capsuleFrame) - CGRectGetMidY(origFrame);
    CGAffineTransform expected = CGAffineTransformMakeTranslation(dx, dy);
    CGAffineTransform current = mover.transform;
    BOOL transformOK = (fabs(current.a - 1.0) < 0.01 && fabs(current.d - 1.0) < 0.01 &&
                        fabs(current.b) < 0.01 && fabs(current.c) < 0.01 &&
                        fabs(current.tx - dx) < 0.5 && fabs(current.ty - dy) < 0.5);
    BOOL changed = NO;
    if (!transformOK) { mover.transform = expected; changed = YES; }
    if (mover.alpha != 1.0) { mover.alpha = 1.0; changed = YES; }
    // Mask rect: the capsule's frame in the mover's local
    // coordinates (the transform is already applied, so the
    // conversion accounts for it), clamped to the mover's bounds.
    CGRect maskRect = [capsule convertRect:capsule.bounds toView:mover];
    maskRect = CGRectIntersection(maskRect, mover.bounds);
    BOOL maskOK = NO;
    if (!CGRectIsEmpty(maskRect) && [mover.layer.mask isKindOfClass:[CAShapeLayer class]]) {
        CAShapeLayer *oldMask = (CAShapeLayer *)mover.layer.mask;
        // Rotation can change the mover's bounds while the mask
        // layer keeps its old frame — the path alone is not enough
        // to judge the mask: a stale frame renders the (correct)
        // path at the wrong place, so the accessory peeks out
        // beside the capsule after rotating back to portrait
        // (the transform survives, the mask does not). The frame
        // must match the mover's bounds too.
        CGRect oldFrame = oldMask.frame;
        BOOL frameOK = (fabs(oldFrame.origin.x - mover.bounds.origin.x) < 0.5 &&
                        fabs(oldFrame.origin.y - mover.bounds.origin.y) < 0.5 &&
                        fabs(oldFrame.size.width - mover.bounds.size.width) < 0.5 &&
                        fabs(oldFrame.size.height - mover.bounds.size.height) < 0.5);
        if (frameOK && oldMask.path) {
            CGRect oldRect = CGPathGetBoundingBox(oldMask.path);
            maskOK = (fabs(oldRect.origin.x - maskRect.origin.x) < 0.5 &&
                      fabs(oldRect.origin.y - maskRect.origin.y) < 0.5 &&
                      fabs(oldRect.size.width - maskRect.size.width) < 0.5 &&
                      fabs(oldRect.size.height - maskRect.size.height) < 0.5);
        }
    }
    if (!CGRectIsEmpty(maskRect) && !maskOK) {
        CAShapeLayer *mask = [CAShapeLayer layer];
        // Set the frame explicitly: a mask layer created with only
        // a path has a zero frame, and a bounds change (rotation)
        // leaves a stale frame behind, so the mask renders at the
        // wrong place and the accessory peeks out. The frame pins
        // the path to the mover's local coordinates.
        mask.frame = mover.bounds;
        mask.path = [UIBezierPath bezierPathWithRect:maskRect].CGPath;
        mover.layer.mask = mask;
        changed = YES;
    }
    if (insideContainer) {
        // The graphics view follows the container — make sure it
        // carries no stale transform of its own (a previous
        // sibling-case move) and no mask of its own.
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
    [self diagLog:@"TAP accessory moved %@ %@ dx=%.0f dy=%.0f alpha=1 mask=(%.0f,%.0f,%.0fx%.0f)",
        NSStringFromClass([mover class]),
        insideContainer ? @"(container, graphics inside)" : @"(graphics sibling)",
        dx, dy, maskRect.origin.x, maskRect.origin.y, maskRect.size.width, maskRect.size.height];
    return YES;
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
/// finds out whether it worked. LATENCY FIX (v1.27 publisher-send):
/// try the publisher-send FIRST, synchronously — it is the route
/// that works on all phones, and the key-path setter flips the flag
/// synchronously, so a getter re-read confirms it immediately with
/// no 0.4s wait. If it opened Now Playing (or the passthrough
/// already did), return. If not, fall back to the existing chain
/// immediately (openNowPlayingAtPoint:, publisher-send first, then
/// reveal → direct hit → tap gesture → widest button →
/// accessibility). A tap must never start playback or change a
/// track — the fallback only ever opens Now Playing.
- (void)handleCapsuleWindowTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    if (![self isPortraitInterface]) return;
    if (self.revealRetryPending) return;
    UIWindow *window = (UIWindow *)tap.view;
    if (![window isKindOfClass:[UIWindow class]]) window = [self hostWindow];
    if (!window) return;
    CGPoint pointInWindow = [tap locationInView:window];
    if (self.customPlayerEnabled) {
        if (![self isCustomPlayerOpen]) [self openCustomPlayer];
        return;
    }
    [self diagLog:@"TAP passthrough tap at (%.0f,%.0f) style=safari acc=%p",
        pointInWindow.x, pointInWindow.y, self.accessoryView];
    // Publisher-send first: if the passthrough already opened it,
    // the flag is set and there is nothing to do; if the closure
    // flips it, Now Playing opens immediately — no 0.4s wait.
    if ([self isShowNowPlayingFlagSet]) {
        [self diagLog:@"TAP already open (passthrough), skip"];
        return;
    }
    if ([self openNowPlayingViaPublisherSend]) {
        [self diagLog:@"TAP OK via publisher-send (first)"];
        [self scheduleNowPlayingVerify];
        return;
    }
    // Publisher-send did not open it — fall back immediately (no
    // 0.4s wait). openNowPlayingAtPoint: tries publisher-send first
    // again (harmless — the guards fail fast if unresolvable) and
    // then the other routes in their previous order.
    [self diagLog:@"TAP publisher-send first failed, fallback now"];
    [self openNowPlayingAtPoint:pointInWindow];
}

/// v1.31: cancel the Now Playing dismissal shrink-back the
/// moment the user interacts (tab tap / swipe-up to explore).
/// The shrink (0.92 scale + 0.55 alpha, animated alongside the
/// dismissal) is meant to be revealed growing back as the sheet
/// leaves; if the user switches tab immediately after exit the
/// still-running animation reads as a shrink-blur flicker
/// (user report 2026-12-14; waiting a moment = animation done
/// = no flicker). Pin identity/alpha with animations removed.
- (void)cancelDismissalShrinkForInteraction:(NSString *)reason {
    if (!self.dismissalTransitionInFlight) return;
    self.dismissalShrinkGeneration++;
    self.dismissalTransitionInFlight = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.barRow.layer removeAllAnimations];
    self.barRow.transform = CGAffineTransformIdentity;
    self.barRow.alpha = 1.0;
    [CATransaction commit];
    [self diagLog:@"FG safari dismissal-shrink cancelled reason=%@",
        reason ?: @"-"];
}

- (void)swipeUpToExplore {
    [self cancelDismissalShrinkForInteraction:@"swipe-up-explore"];
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    // custom fix: from the resident bar over Now Playing, swipe-up
    // leaves the player and lands on explore.
    [self dismissNowPlayingCoverIfNeeded];
    if (tabs.selectedIndex == 1) {
        // v1.35 test (user 2026-12-16): already on 探索 — swipe up
        // on the bar returns the page to its top instead of doing
        // nothing. Pushed stack pops to root first (native
        // re-tap behaviour); otherwise animate the main scroll
        // view to -adjustedContentInset.top.
        UIViewController *vc = tabs.selectedViewController;
        UINavigationController *nav =
            [vc isKindOfClass:[UINavigationController class]]
                ? (UINavigationController *)vc
                : vc.navigationController;
        if (nav && nav.viewControllers.count > 1) {
            [self diagLog:@"FG safari swipe-up-top pop-to-root depth=%ld",
                (long)nav.viewControllers.count];
            [nav popToRootViewControllerAnimated:YES];
            return;
        }
        UIScrollView *scroll = [self mainScrollViewForSelectedTab];
        if (!scroll) {
            [self diagLog:@"FG safari swipe-up-top no-scroll"];
            return;
        }
        CGFloat topOffset = -scroll.adjustedContentInset.top;
        if (self.exploreTopSearchEnabled &&
            scroll.contentOffset.y <= topOffset + 1) {
            // Already at the top: pop the search input instead.
            [self diagLog:@"FG safari swipe-up-top at-top search=1 offY=%.0f",
                scroll.contentOffset.y];
            [self focusExploreSearchField:@"safari-swipe-up"];
            return;
        }
        [self diagLog:@"FG safari swipe-up-top fromOffY=%.0f topOffY=%.0f insetTop=%.0f",
            scroll.contentOffset.y, topOffset,
            scroll.adjustedContentInset.top];
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,
                                              topOffset)
                        animated:YES];
        return;
    }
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
    self.slidePendingSince = [NSDate date];
    // New track may load slowly: spinner until it really plays.
    self.playPauseShowsPlaying = YES;
    self.playIntentPlaying = YES;
    [self setPlayLoading:YES reason:left ? @"swipe-next" : @"swipe-prev"];
    // Poll early for the new metadata: the info-center title often
    // lags the track change, and the 0.5s post-action refresh / 1s
    // timer would fire the slide late. These one-shot checks are
    // harmless if the title hasn't changed yet (refreshNowPlaying
    // keeps slidePending until it does, or it times out).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refreshNowPlaying]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refreshNowPlaying]; });
    [self performPlayerAction:left ? 2 : 1];
}

- (void)homeButtonTapped:(id)sender {
    [self selectTab:0];
}

- (void)libraryButtonTapped:(id)sender {
    [self selectTab:2];
}

- (void)selectTab:(NSInteger)index {
    [self cancelDismissalShrinkForInteraction:@"tab-tap"];
    UITabBarController *tabs = self.tabBarController;
    if (!tabs) return;
    // custom fix: side buttons stay resident over Now Playing; tapping
    // one exits the player to that tab.
    [self dismissNowPlayingCoverIfNeeded];
    if (tabs.selectedIndex == index) {
        // v1.35 (user 2026-12-16): Safari side buttons
        // (推荐/音乐库) re-tapped on their own page must return
        // to the top, like native re-tap. Previously this only
        // popped a pushed stack and did nothing at the root, so
        // a scrolled root page never went back up. Same route
        // as the v1.35 explore swipe-up-top: pushed stack pops
        // to root first, otherwise animate the main scroll view
        // to -adjustedContentInset.top.
        UIViewController *vc = tabs.selectedViewController;
        UINavigationController *nav =
            [vc isKindOfClass:[UINavigationController class]]
                ? (UINavigationController *)vc
                : vc.navigationController;
        if (nav && nav.viewControllers.count > 1) {
            [self diagLog:@"FG safari reselect-top pop-to-root sel=%ld depth=%ld",
                (long)index, (long)nav.viewControllers.count];
            [nav popToRootViewControllerAnimated:YES];
        } else {
            UIScrollView *scroll = [self mainScrollViewForSelectedTab];
            if (!scroll) {
                [self diagLog:@"FG safari reselect-top no-scroll sel=%ld",
                    (long)index];
            } else {
                CGFloat topOffset = -scroll.adjustedContentInset.top;
                [self diagLog:@"FG safari reselect-top sel=%ld fromOffY=%.0f topOffY=%.0f insetTop=%.0f",
                    (long)index, scroll.contentOffset.y, topOffset,
                    scroll.adjustedContentInset.top];
                [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,
                                                      topOffset)
                                animated:YES];
            }
        }
    } else {
        tabs.selectedIndex = index;
    }
    [self refreshTabButtons];
}

/// Spinner overlay for a play button while loading: a medium
/// activity indicator centred where the icon sits, coloured
/// with the button tint (appearance-aware via the same tint
/// updates that colour the icon). The button stays tappable —
/// tapping during loading pauses (user requirement).
- (UIActivityIndicatorView *)playSpinnerForButton:(UIButton *)button {
    if (!button) return nil;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:[UIActivityIndicatorView class]])
            return (UIActivityIndicatorView *)sub;
    }
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.hidesWhenStopped = YES;
    spinner.userInteractionEnabled = NO;
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:spinner];
    [NSLayoutConstraint activateConstraints:@[
        [spinner.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [spinner.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    return spinner;
}

/// Render the shared play state on all three buttons (Safari
/// capsule, drawn expanded, drawn pill): loading = spinner,
/// no icon; playing = pause icon; paused = play icon.
- (void)applyPlayButtonState {
    NSArray<UIButton *> *buttons = @[
        self.playPauseButton ?: (UIButton *)[NSNull null],
        self.drawnExpandedPlayButton ?: (UIButton *)[NSNull null],
        self.drawnPillPlayButton ?: (UIButton *)[NSNull null]];
    for (id obj in buttons) {
        if (![obj isKindOfClass:[UIButton class]]) continue;
        UIButton *button = obj;
        UIActivityIndicatorView *spinner = [self playSpinnerForButton:button];
        if (self.playLoading) {
            [button setImage:nil forState:UIControlStateNormal];
            spinner.color = button.tintColor;
            [spinner startAnimating];
        } else {
            [spinner stopAnimating];
            BOOL drawn = (button != self.playPauseButton);
            NSString *symbol = self.playPauseShowsPlaying
                ? @"pause.fill" : @"play.fill";
            UIImage *image = [UIImage systemImageNamed:symbol];
            // Smaller glyph only; every button frame (tap area)
            // stays exactly as before.
            UIImageSymbolConfiguration *config =
                [UIImageSymbolConfiguration
                    configurationWithPointSize:(drawn ? 15.5 : 14.5)
                                        weight:UIImageSymbolWeightRegular];
            image = [image imageByApplyingSymbolConfiguration:config];
            [button setImage:image forState:UIControlStateNormal];
        }
    }
}

/// Enter/leave the loading state. Entering starts a 0.25s poll
/// so the spinner hands over to the pause icon promptly once
/// playback really starts; leaving stops it. No timeout: a
/// slow song keeps the spinner until it plays or the user
/// taps to pause (user requirement).
- (void)setPlayLoading:(BOOL)loading reason:(NSString *)reason {
    if (self.playLoading == loading) { [self applyPlayButtonState]; return; }
    self.playLoading = loading;
    self.playLoadingSince = loading ? [NSDate date] : nil;
    [self diagLog:@"FG play-state %@ reason=%@",
        loading ? @"loading" : @"loading-end", reason];
    [self.playLoadingPollTimer invalidate];
    self.playLoadingPollTimer = nil;
    if (loading) {
        self.playLoadingPollTimer = [NSTimer
            scheduledTimerWithTimeInterval:0.25
                                    target:self
                                  selector:@selector(playLoadingPollTick)
                                  userInfo:nil
                                   repeats:YES];
    }
    [self applyPlayButtonState];
}

- (void)playLoadingPollTick {
    if (!self.playLoading) {
        [self.playLoadingPollTimer invalidate];
        self.playLoadingPollTimer = nil;
        return;
    }
    [self refreshNowPlaying];
    if (self.drawnActive) [self refreshDrawnNowPlaying];
}

/// Shared sync verdict from refreshNowPlaying /
/// refreshDrawnNowPlaying. While loading, only REAL playback
/// (rate > 0 and elapsed advancing between syncs) ends the
/// spinner — a not-yet-playing sync keeps it, never reverting
/// to the play icon (the reported flip-flop). Outside loading
/// the previous grace-window behaviour is unchanged.
- (void)notePlaybackSyncRatePlaying:(BOOL)ratePlaying
                            playing:(BOOL)playing
                            elapsed:(NSNumber *)elapsedNum
                       titleChanged:(BOOL)titleChanged
                           identity:(NSString *)identity {
    double elapsed = elapsedNum ? [elapsedNum doubleValue] : -1;
    double prevElapsed = self.playSyncLastElapsed;
    BOOL elapsedAdvanced = NO;
    if (elapsed >= 0) {
        if (prevElapsed >= 0 && elapsed > prevElapsed + 0.02)
            elapsedAdvanced = YES;
        self.playSyncLastElapsed = elapsed;
    }
    // liquidglass22: new track identity = a song was tapped,
    // the queue auto-advanced, or a swipe/transport landed.
    // First identity after launch only records (stale leftover
    // metadata must not spin). A changed identity is playback
    // intent by itself — even from paused, tapping a song
    // means play it — so unless audio is already really
    // advancing, enter loading now; never show the play icon
    // and flip to pause when the load finishes.
    BOOL identityChanged = identity.length > 0 &&
        self.lastTrackIdentity.length > 0 &&
        ![identity isEqualToString:self.lastTrackIdentity];
    if (identity.length > 0) self.lastTrackIdentity = identity;
    if (identityChanged) {
        // v1.32 pause audit: metadata identity can settle
        // (album/duration arriving) right after an explicit
        // pause tap; that must not resurrect the loading
        // spinner / playing intent the user just cancelled.
        // A real song tap later (outside this window, or
        // with rate already playing) still spins as before.
        if (!self.playIntentPlaying && !ratePlaying &&
            self.hasOptimisticPlayPause &&
            self.optimisticPlayPauseTime &&
            [[NSDate date] timeIntervalSinceDate:
                self.optimisticPlayPauseTime] < 2.5) {
            [self diagLog:@"FG play-state identity-after-pause ignored identity=%@", identity];
            self.playPauseShowsPlaying = NO;
            [self applyPlayButtonState];
            return;
        }
        self.playIntentPlaying = YES;
        // Elapsed from the previous track proves nothing about
        // this one; require a fresh advance to end loading.
        self.playSyncLastElapsed = elapsed;
        elapsedAdvanced = NO;
        if (!self.playLoading) {
            // Always spin on first sight of a new track: rate
            // can read 1.0 and the stale-rate guard can call it
            // playing while elapsed is still frozen at 0 during
            // the load — that is exactly the reported flip.
            // The 0.25s poll ends the spinner as soon as
            // elapsed really advances, so a fast song only
            // spins briefly, like native.
            self.playPauseShowsPlaying = YES;
            [self diagLog:@"FG play-state track-change inferred identity=%@ rate=%d elapsed=%.1f",
                identity, (int)ratePlaying, elapsed];
            [self setPlayLoading:YES reason:@"track-change"];
            return;
        }
    }
    // Same track restarted (tapping the current song again):
    // elapsed fell back near zero while rate stopped and
    // playback was intended/showing. Seek-while-playing keeps
    // rate > 0, seek-while-paused has no intent — neither spins.
    if (!self.playLoading && !identityChanged && !ratePlaying &&
        (self.playIntentPlaying || self.playPauseShowsPlaying) &&
        prevElapsed > 2.0 && elapsed >= 0 && elapsed < 2.0 &&
        elapsed < prevElapsed - 2.0) {
        self.playPauseShowsPlaying = YES;
        [self diagLog:@"FG play-state restart inferred prev=%.1f elapsed=%.1f",
            prevElapsed, elapsed];
        [self setPlayLoading:YES reason:@"song-tap"];
        return;
    }
    if (self.playLoading) {
        if (ratePlaying && elapsedAdvanced && self.seenRealPlaybackWrite) {
            NSTimeInterval waited = self.playLoadingSince ?
                [[NSDate date] timeIntervalSinceDate:self.playLoadingSince] : 0;
            [self diagLog:@"FG play-state playing detected waited=%.1fs", waited];
            self.hasOptimisticPlayPause = NO;
            self.playPauseShowsPlaying = YES;
            self.playIntentPlaying = YES;
            [self setPlayLoading:NO reason:@"playing"];
        }
        // else: still loading — keep the spinner.
        return;
    }
    BOOL graceActive = self.hasOptimisticPlayPause &&
        self.optimisticPlayPauseTime &&
        [[NSDate date] timeIntervalSinceDate:self.optimisticPlayPauseTime] < 1.5;
    if (!graceActive || playing == self.playPauseShowsPlaying) {
        self.hasOptimisticPlayPause = NO;
        self.playPauseShowsPlaying = playing;
        if (playing) self.playIntentPlaying = YES;
        [self applyPlayButtonState];
    }
}

/// One tap handler for all three play buttons.
/// paused -> loading spinner + toggle; loading -> pause
/// directly (play icon, spinner cancelled); playing -> pause.
- (void)handlePlayPauseTapWithSource:(NSString *)source {
    if (self.playLoading) {
        [self diagLog:@"FG play-state tap-during-loading pause src=%@", source];
        self.playIntentPlaying = NO;
        self.playPauseShowsPlaying = NO;
        self.hasOptimisticPlayPause = YES;
        self.optimisticPlayPauseTime = [NSDate date];
        [self setPlayLoading:NO reason:@"tap-pause"];
        [self performPlayerAction:0];
        return;
    }
    if (self.playPauseShowsPlaying) {
        self.playIntentPlaying = NO;
        self.playPauseShowsPlaying = NO;
        self.hasOptimisticPlayPause = YES;
        self.optimisticPlayPauseTime = [NSDate date];
        [self applyPlayButtonState];
        [self performPlayerAction:0];
        return;
    }
    self.playIntentPlaying = YES;
    self.playPauseShowsPlaying = YES;
    self.hasOptimisticPlayPause = YES;
    self.optimisticPlayPauseTime = [NSDate date];
    [self setPlayLoading:YES reason:source];
    [self performPlayerAction:0];
}

- (void)playPauseTapped:(id)sender {
    [self handlePlayPauseTapWithSource:@"safari-tap"];
}

/// Kept for existing callers: icon state now renders through
/// applyPlayButtonState (spinner wins while loading).
- (void)setPlayPauseButtonPlaying:(BOOL)playing {
    self.playPauseShowsPlaying = playing;
    [self applyPlayButtonState];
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
///
/// LATENCY FIX: read the showNowPlaying flag synchronously (getter
/// only, never a setter). YES when the flag is already set — Now
/// Playing is opening or open, so no tap route needs to run. NO
/// when it cannot be read (resolution / singleton failure) — the
/// caller then runs the routes as usual.
- (BOOL)isShowNowPlayingFlagSet {
    if (!CodaResolvePlayerAddresses()) return NO;
    id svc = CodaPlayerServiceInstance();
    if (!svc || !CodaIsValidPlayerService(svc)) return NO;
    uintptr_t getterAddr = CodaResolveShowNowPlayingAddress();
    if (getterAddr == 0) return NO;
    return CodaPlayerShowNowPlaying(getterAddr, svc);
}
/// PUBLISHER-SEND TEST BUILD (v1.27, option 4 — FIRST in the Safari
/// tap chain, latency fix): set PlayerService.showNowPlaying = true by
/// calling the native mini player's own tap closure. The closure is
/// the app's Button action for the mini player; calling it runs the
/// exact code path the native tap runs (key-path set -> value update
/// + CurrentValueSubject emit -> SwiftUI presents Now Playing).
/// Only runs when the getter currently reads false (if already true,
/// there is nothing to do). Returns YES only when the getter reads
/// true immediately after the call (synchronous verify — the
/// key-path setter updates the value synchronously, so no 0.4s wait
/// is needed); returns NO (and logs why) if the direct path is
/// unavailable, the singleton is unverified, the getter cannot be
/// resolved, the flag is already true, or the closure cannot be
/// resolved — or if the flag still reads false after the call, in
/// which case the caller falls back to the other routes immediately.
/// Main thread only (PlayerService is @MainActor); the tap chain is
/// main-thread only. The closure is called as a plain C function: it
/// is a () -> Void Swift closure whose context arrives in x0 (the C
/// first-argument register), and it reads the PlayerService from [x0]
/// — so a C call passing the context box in x0 is exactly what it
/// expects. Do NOT use the Swift trampolines here: they force x0=0 /
/// self into x20, which would hand the closure a null context and
/// crash on [x0]. The context box is a stack buffer [PlayerService,
/// 0]; the closure only reads [x0] synchronously and never passes
/// the box onward, so it cannot be retained past the call. A wrong
/// calling convention here crashes — that is the known risk of this
/// test build; the .ips will show the closure as the frame.
- (BOOL)openNowPlayingViaPublisherSend {
    if (!CodaResolvePlayerAddresses()) {
        [self diagLog:@"TAP publisher send skipped (no direct path)"];
        return NO;
    }
    id svc = CodaPlayerServiceInstance();
    if (!svc || !CodaIsValidPlayerService(svc)) {
        [self diagLog:@"TAP publisher send skipped (bad singleton)"];
        return NO;
    }
    uintptr_t getterAddr = CodaResolveShowNowPlayingAddress();
    if (getterAddr == 0) {
        [self diagLog:@"TAP publisher send skipped (no getter)"];
        return NO;
    }
    if (CodaPlayerShowNowPlaying(getterAddr, svc)) {
        [self diagLog:@"TAP publisher send skipped (already open)"];
        return NO;
    }
    uintptr_t closureAddr = CodaResolveMiniPlayerSetClosureAddress();
    if (closureAddr == 0) {
        [self diagLog:@"TAP publisher send skipped (no closure)"];
        return NO;
    }
    void *box[2];
    box[0] = (__bridge void *)svc;
    box[1] = NULL;
    [self diagLog:@"TAP publisher send showNowPlaying=true closure=%p", (void *)closureAddr];
    typedef void (*MiniPlayerSetClosureFn)(void *);
    MiniPlayerSetClosureFn fn = (MiniPlayerSetClosureFn)closureAddr;
    fn((void *)box);
    // LATENCY FIX: verify synchronously — the key-path setter updates
    // the value synchronously, so the getter must read true right
    // away. YES means Now Playing is opening; the caller stops here.
    // NO (flag still false) means the closure did not flip it; the
    // caller falls back to the other routes immediately (no 0.4s wait).
    if (CodaPlayerShowNowPlaying(getterAddr, svc)) {
        [self diagLog:@"TAP publisher send verified showNowPlaying=1"];
        return YES;
    }
    [self diagLog:@"TAP publisher send called but flag still 0"];
    return NO;
}

- (void)openNowPlayingAtPoint:(CGPoint)pointInWindow {
    // v1.26 (eighth pass, diagnostic only): the routes and their
    // order are v1.25 exactly — only the outcome is logged (which
    // route fired, or all routes failed + bottom-zone dump), plus
    // a 0.35s verify line saying whether Now Playing opened.
    // LATENCY FIX (v1.27 publisher-send): the publisher-send runs
    // FIRST now (it is the route that works on all phones, verified
    // synchronously inside the call); the other routes are fallbacks
    // in their previous order. If the flag is already set (the
    // passthrough already worked), there is nothing to do.
    NSString *route = nil;
    if ([self isShowNowPlayingFlagSet]) {
        [self diagLog:@"TAP already open, skip chain"];
        return;
    }
    if ([self openNowPlayingViaPublisherSend]) route = @"publisher-send";
    else if ([self openNowPlayingViaRevealAtPoint:pointInWindow]) route = @"reveal";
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
        // v1.27 rotation bug: never return tab-bar container
        // chrome (see locateAccessoryFromView) — belt and braces,
        // the 30-80pt height rule already rejects the 83pt wrapper.
        if ([self isTabBarContainerChromeView:sub]) continue;
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([sub isKindOfClass:[UITabBar class]]) continue;
        if ([self isInPresentedViewController:sub]) continue;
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
    // v1.27 fix #17: the accessory may have been MOVED down to
    // the capsule frame (positionAccessoryAtCapsule) — its
    // transformed frame then sits ~37–63pt below the tab-bar top,
    // so the original-position check above fails. A moved
    // accessory is centred on the capsule: accept it when its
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
        // v1.27 rotation bug: never return tab-bar container
        // chrome — the _UITabBarContainerWrapperView (420x83)
        // passes the relaxed geometry (height 1-160) and holds
        // no UITabBar in its subtree, so without this skip the
        // structural tier returns it as the "accessory" after a
        // rotation and the move masks the wrong view.
        if ([self isTabBarContainerChromeView:sub]) continue;
        if ([self isPluginOwnedView:sub]) continue;
        if ([self isPlatterView:sub]) continue;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([sub isKindOfClass:[UITabBar class]]) continue;
        if ([self isInPresentedViewController:sub]) continue;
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
        if ((![[strongSelf readStyle] isEqualToString:kStyleSafari] && !strongSelf.drawnActive) || ![strongSelf isPortraitInterface]) {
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
        if (strongSelf.drawnHost) strongSelf.drawnHost.hidden = YES;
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
    if (self.drawnActive && self.drawnHost) self.drawnHost.hidden = NO;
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


#pragma mark - Page luminance appearance (liquidglass18)

/// Sample the page's own luminance (window rendered at
/// 6% scale with both plugin hosts hidden, rows 5%-85%
/// so chrome/accessory areas do not vote). Native iOS 26
/// chrome adapts to content luminance; trait sources do
/// not: in system dark on a light page (user video
/// 2026-12-14, beige playlist page) window/scroll/tab
/// traits flip-flopped dark/light and any-Dark-wins kept
/// both plugin bars dark grey with white icons while the
/// original bar went light. Luminance is the page
/// verdict; traits are only the fallback when sampling
/// fails. Throttled to one render per 0.4s.
- (CGFloat)pageLuminanceSampled:(BOOL *)outOK {
    if (outOK) *outOK = NO;
    // v1.32: never sample (window render) in landscape.
    if (![self isPortraitInterface]) return -1;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (self.appearanceSampleTime > 0 &&
        now - self.appearanceSampleTime < 0.4 &&
        now >= self.appearanceResumeUntil &&
        now >= self.appearancePageRefreshUntil) {
        if (outOK) *outOK = YES;
        return self.appearanceLuminance;
    }
    UIWindow *window = [self hostWindow];
    if (!window || window.bounds.size.width < 10) return -1;
    CGFloat scale = 0.06;
    CGSize size = CGSizeMake(window.bounds.size.width * scale,
                             window.bounds.size.height * scale);
    BOOL barHidden = self.barHost.layer.hidden;
    BOOL drawnHidden = self.drawnHost.layer.hidden;
    self.barHost.layer.hidden = YES;
    self.drawnHost.layer.hidden = YES;
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(ctx, scale, scale);
    [window.layer renderInContext:ctx];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    self.barHost.layer.hidden = barHidden;
    self.drawnHost.layer.hidden = drawnHidden;
    CGImageRef cg = img.CGImage;
    if (!cg) return -1;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w < 4 || h < 4) return -1;
    NSMutableData *data = [NSMutableData dataWithLength:w * h * 4];
    CGContextRef bmp = CGBitmapContextCreate(
        data.mutableBytes, w, h, 8, w * 4,
        CGColorSpaceCreateDeviceRGB(),
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (!bmp) return -1;
    CGContextDrawImage(bmp, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(bmp);
    const uint8_t *px = data.bytes;
    // v1.32 test1: median luminance, not mean. Colourful
    // cards scrolling through the sampled rows dragged
    // the mean across the verdict thresholds (iOS 26
    // flip report); the median tracks the page's own
    // background and ignores minority card colours.
    long hist[256] = {0};
    long count = 0, darkCount = 0, lightCount = 0;
    size_t y0 = (size_t)(h * 0.02), y1 = (size_t)(h * 0.98);
    // v1.32 dark-mode fix (iOS 26 report 2026-12-14):
    // a dark page with one large light album card made
    // the whole-page dominant bin read light, so the
    // drawn bar flipped white on dark pages. Judge the
    // page BACKGROUND instead: pixels in the left/right
    // margin strips (page bg shows there, cards are
    // inset) vote in hist; whole-page dark/light pixel
    // fractions gate the verdict in the resolver.
    size_t margin = w / 12; if (margin < 1) margin = 1;
    for (size_t y = y0; y < y1; y++) {
        for (size_t x = 0; x < w; x++) {
            const uint8_t *p = px + (y * w + x) * 4;
            int lumByte = (int)(0.2126 * p[0] +
                                0.7152 * p[1] +
                                0.0722 * p[2]);
            if (lumByte < 0) lumByte = 0;
            if (lumByte > 255) lumByte = 255;
            if (lumByte <= 64) darkCount++;
            if (lumByte >= 150) lightCount++;
            if (x < margin || x >= w - margin)
                hist[lumByte]++;
            count++;
        }
    }
    if (!count) return -1;
    self.appearanceDarkFrac =
        (CGFloat)darkCount / (CGFloat)count;
    self.appearanceLightFrac =
        (CGFloat)lightCount / (CGFloat)count;
    // v1.31 whole-page verdict (user: judge the whole
    // page's overall light/dark, not the bar area):
    // dominant background = smoothed histogram mode
    // over the full page height (hosts hidden above).
    // Scrolling cards/text are minority colours and
    // cannot drag the mode across thresholds the way
    // a mean/median over content could.
    long binCount[32] = {0};
    for (int i = 0; i < 256; i++) binCount[i / 8] += hist[i];
    int bestBin = 0; long bestScore = -1;
    for (int b = 0; b < 32; b++) {
        long score = binCount[b] * 2 +
            (b > 0 ? binCount[b - 1] : 0) +
            (b < 31 ? binCount[b + 1] : 0);
        if (score > bestScore) { bestScore = score; bestBin = b; }
    }
    CGFloat result = ((CGFloat)bestBin * 8.0 + 4.0) / 255.0;
    // liquidglass20: a black sample (lum < 0.10) taken
    // during the resume window is the window rendered
    // before its first real frame (user log 2026-12-14:
    // resume lum=0.04 -> dark, then lum=0.93 -> light).
    // Do not cache it, so the next burst phase re-samples
    // instead of the throttle replaying the black frame.
    if (result < 0.10 &&
        now < self.appearanceResumeUntil) {
        if (outOK) *outOK = YES;
        return result;
    }
    self.appearanceLuminance = result;
    self.appearanceSampleTime = now;
    if (outOK) *outOK = YES;
    return self.appearanceLuminance;
}

/// Selected tab's navigation-stack depth (0 = unknown).
/// SwiftUI NavigationStack pushes raise the UIKit nav
/// depth, so this distinguishes a real push/pop from a
/// same-page scroll-view identity hop.
- (NSInteger)appearanceCurrentNavDepth {
    UITabBarController *tabs = self.tabBarController;
    UIViewController *sel = tabs.selectedViewController;
    if (!sel) return 0;
    // Selected tab may be the nav controller itself, a
    // hosting controller inside it, or a hosting
    // controller containing the SwiftUI stack's nav
    // controller as a child — check all three, take the
    // deepest stack found.
    NSInteger best = 0;
    NSMutableArray<UIViewController *> *queue =
        [NSMutableArray arrayWithObject:sel];
    if (sel.navigationController)
        [queue addObject:sel.navigationController];
    NSUInteger seen = 0;
    while (queue.count > 0 && seen < 64) {
        UIViewController *vc = queue.firstObject;
        [queue removeObjectAtIndex:0];
        seen++;
        if ([vc isKindOfClass:[UINavigationController class]]) {
            NSInteger d = (NSInteger)
                ((UINavigationController *)vc).viewControllers.count;
            if (d > best) best = d;
        }
        [queue addObjectsFromArray:vc.childViewControllers];
    }
    return best;
}

/// Shared appearance verdict for drawn + Safari hosts.
/// Luminance first (light >= 0.60, dark <= 0.40, middle
/// band keeps the current style — hysteresis), traits
/// only as fallback. A flip must persist 0.25s before it
/// applies (navigation transitions flip traits and
/// content briefly; logs showed dark/light flip-flop).
/// First resolve (current unspecified) applies at once.
- (UIUserInterfaceStyle)resolvePageAppearanceCurrent:
        (UIUserInterfaceStyle)current
        scroll:(UIScrollView *)scroll
        accessory:(UIView *)accessory
        detail:(NSString **)outDetail {
    UITabBarController *tabs = self.tabBarController;
    UIWindow *window = [self hostWindow];
    UIUserInterfaceStyle winStyle = window ?
        window.traitCollection.userInterfaceStyle :
        UIUserInterfaceStyleUnspecified;
    UIUserInterfaceStyle scrollStyle = scroll ?
        scroll.traitCollection.userInterfaceStyle :
        UIUserInterfaceStyleUnspecified;
    UIUserInterfaceStyle accStyle = accessory ?
        accessory.traitCollection.userInterfaceStyle :
        UIUserInterfaceStyleUnspecified;
    UIUserInterfaceStyle tabStyle = tabs ?
        tabs.tabBar.traitCollection.userInterfaceStyle :
        UIUserInterfaceStyleUnspecified;
    // liquidglass22 modal freeze: any presented modal on the
    // tab controller or the selected tab's stack (Now
    // Playing, settings, ...) freezes the verdict at the
    // pre-modal value. presentedViewController stays
    // non-nil through the whole dismissal, so the exit
    // animation is covered too; sampling resumes on the
    // first resolve after it clears, with the sample cache
    // invalidated so the page underneath is re-read at once.
    BOOL modalUp = tabs.presentedViewController != nil ||
        tabs.selectedViewController.presentedViewController != nil;
    // System light/dark toggled in-app (see property
    // note): window trait change opens the immediate
    // recolour window + delayed rechecks, bypassing
    // scroll freeze/hold and modal-exit grace for this
    // finite window only; afterwards same-page freeze
    // resumes exactly as before. While a modal is up
    // the freeze is untouched and exit refreshes.
    if (winStyle != UIUserInterfaceStyleUnspecified) {
        BOOL traitChanged =
            self.appearanceLastWindowStyle !=
                UIUserInterfaceStyleUnspecified &&
            winStyle != self.appearanceLastWindowStyle;
        if (traitChanged) {
            CFAbsoluteTime nowT = CFAbsoluteTimeGetCurrent();
            [self diagLog:@"FG appearance trait-change "
                "%ld->%ld modal=%d keep=%ld",
                (long)self.appearanceLastWindowStyle,
                (long)winStyle, (int)modalUp, (long)current];
            if (modalUp) {
                self.appearanceTraitChangedWhileModal = YES;
            } else {
                // Freeze at the new style until genuine
                // navigation (see property note); cancel
                // pending recheck probes so none can land
                // later and re-open judgement on this page.
                self.appearanceModalExitGraceUntil = 0;
                self.appearanceTraitRefreshUntil = 0;
                self.appearanceTraitFreezeStyle = winStyle;
                self.appearanceTraitFreezeNavDepth =
                    [self appearanceCurrentNavDepth];
                self.appearanceTraitFreezeSelectedIndex =
                    tabs ? tabs.selectedIndex : -1;
                self.appearanceRecheckGeneration++;
                self.appearancePageRefreshUntil = 0;
                self.appearanceScrollFreezeUntil = 0;
                self.appearanceScrollFrozen = NO;
                self.appearanceSampleTime = 0;
                self.appearancePendingStyle =
                    UIUserInterfaceStyleUnspecified;
                [self diagLog:@"FG appearance trait-freeze "
                    "keep=%ld depth=%ld sel=%ld",
                    (long)winStyle,
                    (long)self.appearanceTraitFreezeNavDepth,
                    (long)self.appearanceTraitFreezeSelectedIndex];
            }
        }
        self.appearanceLastWindowStyle = winStyle;
    }
    if (modalUp && current != UIUserInterfaceStyleUnspecified) {
        if (!self.appearanceModalFrozen) {
            self.appearanceRecheckGeneration++;
            self.appearanceModalFrozen = YES;
            self.appearanceModalAnchorNavDepth =
                [self appearanceCurrentNavDepth];
            [self diagLog:@"FG appearance modal-freeze keep=%ld "
                "depth=%ld", (long)current,
                (long)self.appearanceModalAnchorNavDepth];
        }
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        if (outDetail) *outDetail = @"src=modal-freeze";
        return current;
    }
    if (!modalUp && self.appearanceModalFrozen) {
        // v1.33: modal exit is NOT a page change — the
        // page underneath is the same page, so keep the
        // pre-modal verdict and do not open the immediate
        // recolour window. Close any window a dismissal
        // will-appear opened, re-anchor identity to the
        // (possibly recreated) scroll view so its hop is
        // not read as a page change, and freeze same-page
        // scrolling from here.
        CFAbsoluteTime nowM = CFAbsoluteTimeGetCurrent();
        self.appearanceModalFrozen = NO;
        self.appearanceModalExitTime = nowM;
        NSInteger depthM = [self appearanceCurrentNavDepth];
        BOOL traitWhileModal =
            self.appearanceTraitChangedWhileModal;
        self.appearanceTraitChangedWhileModal = NO;
        if (self.appearanceModalAnchorNavDepth > 0 &&
            depthM > 0 &&
            depthM != self.appearanceModalAnchorNavDepth) {
            // Destination was pushed before this resolve:
            // genuine navigation, not same-page exit.
            // Recolour immediately from the new page; any
            // trait freeze ends here too.
            self.appearanceModalExitGraceUntil = 0;
            self.appearanceTraitFreezeStyle =
                UIUserInterfaceStyleUnspecified;
            self.appearancePageRefreshUntil = nowM + 0.6;
            self.appearanceScrollFreezeUntil = 0;
            self.appearanceSampleTime = 0;
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            [self diagLog:@"FG appearance modal-exit-nav "
                "depth=%ld->%ld refresh=1 trait=%d",
                (long)self.appearanceModalAnchorNavDepth,
                (long)depthM, (int)traitWhileModal];
            [self scheduleAppearanceDelayedRecheck:
                @"modal-exit-nav"];
            // fall through to normal sampling below
        } else if (traitWhileModal &&
                   winStyle != UIUserInterfaceStyleUnspecified) {
            // Theme toggled inside the modal (Coda settings
            // sheet), back on the same page: freeze at the
            // new style until genuine navigation, exactly
            // like a non-modal trait change.
            self.appearanceTraitFreezeStyle = winStyle;
            self.appearanceTraitFreezeNavDepth = depthM;
            self.appearanceTraitFreezeSelectedIndex =
                tabs ? tabs.selectedIndex : -1;
            self.appearanceRecheckGeneration++;
            self.appearanceModalExitGraceUntil = nowM + 1.0;
            self.appearancePageRefreshUntil = 0;
            self.appearanceScrollFreezeUntil = 0;
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            if (scroll != nil) {
                self.appearanceLastScroll = scroll;
                self.appearanceLastOffset = scroll.contentOffset;
            }
            if (tabs && tabs.selectedIndex >= 0)
                self.appearanceLastSelectedIndex = tabs.selectedIndex;
            self.appearancePageIdentityKnown = YES;
            [self diagLog:@"FG appearance trait-freeze "
                "keep=%ld depth=%ld sel=%ld modal-exit",
                (long)winStyle, (long)depthM,
                (long)self.appearanceTraitFreezeSelectedIndex];
            if (outDetail) *outDetail = @"src=trait-freeze";
            return winStyle;
        } else {
        if (depthM > 0)
            self.appearanceModalAnchorNavDepth = depthM;
        self.appearanceRecheckGeneration++;
        self.appearanceModalExitGraceUntil = nowM + 1.0;
        self.appearancePageRefreshUntil = 0;
        self.appearanceScrollFreezeUntil = nowM + 1.2;
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        if (scroll != nil) {
            self.appearanceLastScroll = scroll;
            self.appearanceLastOffset = scroll.contentOffset;
        }
        if (tabs && tabs.selectedIndex >= 0)
            self.appearanceLastSelectedIndex = tabs.selectedIndex;
        self.appearancePageIdentityKnown = YES;
        [self diagLog:@"FG appearance modal-exit keep=%ld "
            "freeze=1 grace=1.0 scroll=%p sel=%ld",
            (long)current, scroll,
            (long)(tabs ? tabs.selectedIndex : -1)];
        if (outDetail) *outDetail = @"src=modal-exit-keep";
        return current;
        }
    }
    // Trait freeze gate (see property note): hold the
    // new-mode verdict on this page no matter what
    // scrolling / identity hops / will-appear bursts do;
    // only a tab switch or nav-depth push/pop is genuine
    // navigation and ends it with a normal page-change
    // judgement.
    if (self.appearanceTraitFreezeStyle !=
            UIUserInterfaceStyleUnspecified) {
        NSInteger selTF = tabs ? tabs.selectedIndex : -1;
        NSInteger depthTF = [self appearanceCurrentNavDepth];
        BOOL tabNavTF = selTF >= 0 &&
            self.appearanceTraitFreezeSelectedIndex >= 0 &&
            selTF != self.appearanceTraitFreezeSelectedIndex;
        BOOL depthNavTF =
            self.appearanceTraitFreezeNavDepth > 0 &&
            depthTF > 0 &&
            depthTF != self.appearanceTraitFreezeNavDepth;
        if (tabNavTF || depthNavTF) {
            CFAbsoluteTime nowTF = CFAbsoluteTimeGetCurrent();
            [self diagLog:@"FG appearance trait-freeze end "
                "reason=%@ depth=%ld->%ld sel=%ld->%ld",
                tabNavTF ? @"tab" : @"nav",
                (long)self.appearanceTraitFreezeNavDepth,
                (long)depthTF,
                (long)self.appearanceTraitFreezeSelectedIndex,
                (long)selTF];
            self.appearanceTraitFreezeStyle =
                UIUserInterfaceStyleUnspecified;
            self.appearanceModalExitGraceUntil = 0;
            self.appearancePageRefreshUntil = nowTF + 0.6;
            self.appearanceScrollFreezeUntil = 0;
            self.appearanceSampleTime = 0;
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            [self scheduleAppearanceDelayedRecheck:
                @"trait-freeze-end"];
            // fall through to normal sampling below
        } else {
            if (scroll != nil) {
                self.appearanceLastScroll = scroll;
                self.appearanceLastOffset = scroll.contentOffset;
            }
            if (selTF >= 0)
                self.appearanceLastSelectedIndex = selTF;
            self.appearancePageIdentityKnown = YES;
            self.appearanceLastResolveTime =
                CFAbsoluteTimeGetCurrent();
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            if (outDetail) *outDetail = @"src=trait-freeze";
            return self.appearanceTraitFreezeStyle;
        }
    }
    // v1.32 test1 scroll freeze (see property note):
    // never re-judge colour from content scrolling under
    // the bar. A new scroll view (page push / tab
    // switch) is not frozen, so entering a light/dark
    // page still adapts; foreground resume and modal
    // exit bypass via their own paths.
    {
        CFAbsoluteTime nowF = CFAbsoluteTimeGetCurrent();
        BOOL resumingF = nowF < self.appearanceResumeUntil;
        // Page change = new scroll-view identity or tab
        // switch since the last resolve. That refreshes
        // detection immediately (user: same-page scroll
        // must not change colour, changing page must
        // refresh at once); same-scroll scrolling below
        // stays frozen exactly as before.
        NSInteger selectedF = tabs ? tabs.selectedIndex : -1;
        UIScrollView *lastScrollF = self.appearanceLastScroll;
        BOOL scrollActiveF =
            (scroll != nil &&
             (scroll.isDragging || scroll.isDecelerating ||
              scroll.panGestureRecognizer.state ==
                  UIGestureRecognizerStateBegan ||
              scroll.panGestureRecognizer.state ==
                  UIGestureRecognizerStateChanged)) ||
            // v1.33: identity can hop to a nested scroll
            // view that is not itself dragging while the
            // previous one is — that hop is mid-scroll,
            // not a page change.
            (lastScrollF != nil && lastScrollF != scroll &&
             (lastScrollF.isDragging ||
              lastScrollF.isDecelerating ||
              lastScrollF.panGestureRecognizer.state ==
                  UIGestureRecognizerStateBegan ||
              lastScrollF.panGestureRecognizer.state ==
                  UIGestureRecognizerStateChanged));
        // v1.31 (iOS 26 still flipping while scrolling):
        // main-scroll identity can hop between nested
        // scroll views mid-scroll, and each hop opened
        // the page-refresh bypass — colour flipped while
        // scrolling despite the freeze. Identity change
        // only counts as a page change when not actively
        // scrolling; real push/pop/tab changes also fire
        // willAppear/tab-switch refreshes.
        BOOL tabChangedF = selectedF >= 0 &&
            self.appearancePageIdentityKnown &&
            selectedF != self.appearanceLastSelectedIndex;
        if (tabChangedF)
            self.appearanceModalExitGraceUntil = 0;
        BOOL inModalGraceF =
            nowF < self.appearanceModalExitGraceUntil;
        // v1.33 re-issue: album/artist tapped inside Now
        // Playing pushes AFTER dismissal, inside grace.
        // Nav-depth change = genuine push/pop; end grace
        // and recolour now. Same-page scrolling never
        // changes depth, so the iOS 26 exit freeze holds.
        NSInteger depthF = [self appearanceCurrentNavDepth];
        BOOL modalNavF = inModalGraceF &&
            self.appearanceModalAnchorNavDepth > 0 &&
            depthF > 0 &&
            depthF != self.appearanceModalAnchorNavDepth;
        if (modalNavF) {
            [self diagLog:@"FG appearance modal-exit-nav "
                "depth=%ld->%ld refresh=1",
                (long)self.appearanceModalAnchorNavDepth,
                (long)depthF];
            self.appearanceModalExitGraceUntil = 0;
            inModalGraceF = NO;
        }
        BOOL pageChanged = self.appearancePageIdentityKnown &&
            (modalNavF ||
             ((scroll != nil && self.appearanceLastScroll != nil &&
               scroll != self.appearanceLastScroll) &&
              !scrollActiveF && !inModalGraceF) ||
             tabChangedF);
        if (selectedF >= 0)
            self.appearanceLastSelectedIndex = selectedF;
        if (scroll != nil || selectedF >= 0)
            self.appearancePageIdentityKnown = YES;
        if (pageChanged) {
            self.appearancePageRefreshUntil = nowF + 0.6;
            self.appearanceScrollFreezeUntil = 0;
            self.appearanceSampleTime = 0;
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            [self diagLog:@"FG appearance page-change refresh "
                "reason=identity sel=%ld scroll=%p keep=%ld",
                (long)selectedF, scroll, (long)current];
            [self scheduleAppearanceDelayedRecheck:@"identity"];
        }
        BOOL pageRefreshingF =
            nowF < self.appearancePageRefreshUntil;
        BOOL sameScroll = scroll != nil &&
            scroll == self.appearanceLastScroll;
        BOOL offsetMoving = sameScroll &&
            self.appearanceLastResolveTime > 0 &&
            nowF - self.appearanceLastResolveTime < 2.0 &&
            (fabs(scroll.contentOffset.x -
                  self.appearanceLastOffset.x) > 30.0 ||
             fabs(scroll.contentOffset.y -
                  self.appearanceLastOffset.y) > 30.0);
        BOOL scrolling = scroll != nil &&
            (scroll.isDragging || scroll.isDecelerating ||
             scroll.panGestureRecognizer.state ==
                 UIGestureRecognizerStateBegan ||
             scroll.panGestureRecognizer.state ==
                 UIGestureRecognizerStateChanged ||
             offsetMoving);
        if (scroll != nil) {
            self.appearanceLastScroll = scroll;
            self.appearanceLastOffset = scroll.contentOffset;
        }
        self.appearanceLastResolveTime = nowF;
        if (scrolling && nowF < self.appearanceModalExitGraceUntil)
            self.appearanceModalExitGraceUntil = nowF + 1.5;
        if (scrolling && !resumingF && !pageRefreshingF &&
            current != UIUserInterfaceStyleUnspecified) {
            self.appearanceScrollFreezeUntil = nowF + 1.2;
        }
        if (!resumingF && !pageRefreshingF &&
            current != UIUserInterfaceStyleUnspecified &&
            nowF < self.appearanceScrollFreezeUntil) {
            if (!self.appearanceScrollFrozen) {
                self.appearanceScrollFrozen = YES;
                [self diagLog:@"FG appearance scroll-freeze "
                    "keep=%ld dragging=%d decel=%d moving=%d",
                    (long)current,
                    (int)(scroll && scroll.isDragging),
                    (int)(scroll && scroll.isDecelerating),
                    (int)offsetMoving];
            }
            self.appearancePendingStyle =
                UIUserInterfaceStyleUnspecified;
            if (outDetail)
                *outDetail = @"src=scroll-freeze";
            return current;
        }
        if (self.appearanceScrollFrozen) {
            self.appearanceScrollFrozen = NO;
            self.appearanceSampleTime = 0;
            [self diagLog:@"FG appearance scroll-freeze end "
                "keep=%ld", (long)current];
        }
    }
    BOOL sampled = NO;
    CGFloat lum = [self pageLuminanceSampled:&sampled];
    BOOL resuming =
        CFAbsoluteTimeGetCurrent() < self.appearanceResumeUntil;
    BOOL pageRefreshing =
        CFAbsoluteTimeGetCurrent() <
            self.appearancePageRefreshUntil;
    // liquidglass20: black/unrendered samples must never
    // flip the verdict. During resume the window can
    // render black before its first real frame
    // (lum ~0.04 in the user log), and liquidglass19
    // applied that instantly as a dark verdict, so in
    // light mode the bar flashed dark then light. Same
    // guard when the window is hidden or a modal covers
    // the page. A genuinely near-black page sampled
    // normally (visible, no modal, not resuming) still
    // counts as dark.
    BOOL blackIgnored = NO;
    if (sampled && lum < 0.10 &&
        (resuming || !window || window.hidden ||
         tabs.presentedViewController != nil)) {
        sampled = NO;
        blackIgnored = YES;
        [self diagLog:@"FG appearance black-sample ignored "
            "lum=%.2f resuming=%d keep=%ld",
            lum, resuming, (long)current];
    }
    UIUserInterfaceStyle verdict = current;
    NSString *src = blackIgnored ? @"black-ignore" : @"keep";
    // v1.32 test1: wider hysteresis band (was
    // 0.60/0.40) so colourful pages sit in the keep
    // band instead of crossing a threshold.
    // Asymmetric gates: light only on a genuinely
    // light page (light margin background AND most of
    // the page light AND little dark), so a dark page
    // with light cards can never flip the bar white;
    // dark when the margin background is dark or a
    // large share of the page is dark.
    BOOL traitRefreshing =
        CFAbsoluteTimeGetCurrent() <
            self.appearanceTraitRefreshUntil &&
        winStyle != UIUserInterfaceStyleUnspecified;
    if (sampled && traitRefreshing) {
        // New window style wins unless the page background
        // is strongly opposite (see property note).
        BOOL strongLight = lum >= 0.75 &&
            self.appearanceLightFrac >= 0.35;
        BOOL strongDark = lum <= 0.25 &&
            self.appearanceDarkFrac >= 0.35;
        if (winStyle == UIUserInterfaceStyleLight && strongDark) {
            verdict = UIUserInterfaceStyleDark;
        } else if (winStyle == UIUserInterfaceStyleDark && strongLight) {
            verdict = UIUserInterfaceStyleLight;
        } else {
            verdict = winStyle;
        }
        src = @"trait-refresh";
    } else if (sampled && lum >= 0.60 &&
        self.appearanceLightFrac >= 0.30 &&
        self.appearanceDarkFrac <= 0.45) {
        // Symmetric gates (v1.33 re-issue): margin-strip
        // background luminance decides; whole-page fractions
        // only gate. The old dark gate (darkFrac alone)
        // flipped light pages with dark cards back to dark
        // during scroll-time rechecks, with no symmetric
        // path back to light.
        verdict = UIUserInterfaceStyleLight; src = @"lum";
    } else if (sampled && lum <= 0.40 &&
               self.appearanceDarkFrac >= 0.30 &&
               self.appearanceLightFrac <= 0.45) {
        verdict = UIUserInterfaceStyleDark; src = @"lum";
    } else if (sampled && pageRefreshing && lum < 0.50 &&
               self.appearanceDarkFrac >= 0.55 &&
               self.appearanceLightFrac <= 0.25) {
        verdict = UIUserInterfaceStyleDark; src = @"lum-strong";
    } else if (sampled && pageRefreshing && lum > 0.50 &&
               self.appearanceLightFrac >= 0.55 &&
               self.appearanceDarkFrac <= 0.25) {
        verdict = UIUserInterfaceStyleLight; src = @"lum-strong";
    } else if (!sampled &&
               current != UIUserInterfaceStyleUnspecified &&
               (resuming || pageRefreshing || blackIgnored)) {
        // Resume with no sample yet (window not rendered):
        // keep the preserved verdict, never flip to the
        // trait/system default for the first frames.
        verdict = current;
        src = blackIgnored ? @"black-ignore" : @"resume-keep";
    } else if (!sampled) {
        // Trait fallback: page-light beats window-dark
        // (dark-mode light page), page-dark beats
        // window-light (light-mode dark page).
        BOOL pageLight = scrollStyle == UIUserInterfaceStyleLight ||
            accStyle == UIUserInterfaceStyleLight ||
            tabStyle == UIUserInterfaceStyleLight;
        BOOL pageDark = scrollStyle == UIUserInterfaceStyleDark ||
            accStyle == UIUserInterfaceStyleDark ||
            tabStyle == UIUserInterfaceStyleDark;
        if (winStyle == UIUserInterfaceStyleDark && pageLight &&
            tabStyle != UIUserInterfaceStyleDark) {
            verdict = UIUserInterfaceStyleLight;
        } else if (pageDark) {
            verdict = UIUserInterfaceStyleDark;
        } else if (pageLight) {
            verdict = UIUserInterfaceStyleLight;
        } else {
            verdict = winStyle == UIUserInterfaceStyleDark
                ? UIUserInterfaceStyleDark
                : UIUserInterfaceStyleLight;
        }
        src = @"trait";
    }
    if (outDetail) {
        *outDetail = [NSString stringWithFormat:
            @"lum=%.2f darkF=%.2f lightF=%.2f src=%@ win=%ld scroll=%ld acc=%ld tab=%ld",
            sampled ? lum : -1.0, self.appearanceDarkFrac,
            self.appearanceLightFrac, src, (long)winStyle,
            (long)scrollStyle, (long)accStyle, (long)tabStyle];
    }
    // v1.31 hard rule (iOS 26 scrolling flips): outside
    // the page-change immediate window and foreground
    // resume, the verdict NEVER changes — same-page
    // scrolling, however colourful, cannot flip the
    // bar. Only page/tab/modal/foreground changes open
    // those windows. (Sustain path below now only
    // reachable if a future caller re-opens it.)
    if (!resuming && !pageRefreshing &&
        current != UIUserInterfaceStyleUnspecified &&
        verdict != current) {
        static CFAbsoluteTime lastHoldLog = 0;
        CFAbsoluteTime nowH = CFAbsoluteTimeGetCurrent();
        if (nowH - lastHoldLog > 2.0) {
            lastHoldLog = nowH;
            [self diagLog:@"FG appearance hold keep=%ld "
                "would=%ld lum=%.2f src=%@ scroll-freeze",
                (long)current, (long)verdict,
                sampled ? lum : -1.0, src];
        }
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        if (outDetail)
            *outDetail = @"src=scroll-freeze-hold";
        return current;
    }
    if (resuming || pageRefreshing ||
        current == UIUserInterfaceStyleUnspecified ||
        verdict == current) {
        if (pageRefreshing && verdict != current &&
            verdict != UIUserInterfaceStyleUnspecified) {
            [self diagLog:@"FG appearance page-change flip "
                "%ld->%ld lum=%.2f src=%@ immediate",
                (long)current, (long)verdict,
                sampled ? lum : -1.0, src];
        }
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        return verdict == UIUserInterfaceStyleUnspecified
            ? UIUserInterfaceStyleLight : verdict;
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (self.appearancePendingStyle != verdict) {
        self.appearancePendingStyle = verdict;
        self.appearancePendingSince = now;
        return current;
    }
    // v1.32 test1: 0.8s sustain (was 0.25s) — a flip
    // must hold after scrolling settles, not just
    // between two heartbeat samples.
    if (now - self.appearancePendingSince >= 0.8) {
        self.appearancePendingStyle =
            UIUserInterfaceStyleUnspecified;
        [self diagLog:@"FG appearance flip %ld->%ld "
            "lum=%.2f src=%@ sustain=0.8",
            (long)current, (long)verdict,
            sampled ? lum : -1.0, src];
        return verdict;
    }
    return current;
}

/// liquidglass19: foreground-resume appearance burst.
/// The last verdict (drawnAppearanceStyle /
/// safariAppearanceStyle) is preserved across background
/// and never reset; here we only re-sample luminance
/// immediately (first frame) and again at +0.1/+0.25s,
/// applying instantly with no sustain delay, so the bar
/// colour is already correct when it becomes visible.
- (void)appearanceResumeSample:(NSString *)phase {
    self.appearanceSampleTime = 0;
    NSString *style = [self readStyle];
    if ([style isEqualToString:kStyleScrollCollapse]) {
        [self drawnUpdateAppearance];
    } else if ([style isEqualToString:kStyleSafari]) {
        [self safariUpdateAppearance];
    }
    [self diagLog:@"FG appearance resume phase=%@ dt=%.2fs "
        "drawn=%ld safari=%ld lum=%.2f",
        phase,
        CFAbsoluteTimeGetCurrent() - self.appearanceResumeStart,
        (long)self.drawnAppearanceStyle,
        (long)self.safariAppearanceStyle,
        self.appearanceLuminance];
}

- (void)appearanceResumeBurst {
    if (![self isPortraitInterface]) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    self.appearanceResumeStart = now;
    // liquidglass20: window covers the 0.5s retry phase
    // so black samples stay ignored until a valid one
    // lands.
    self.appearanceResumeUntil = now + 0.8;
    self.appearancePendingStyle = UIUserInterfaceStyleUnspecified;
    [self appearanceResumeSample:@"0"];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.1 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) [strongSelf appearanceResumeSample:@"0.1"];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.25 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) [strongSelf appearanceResumeSample:@"0.25"];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.5 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) [strongSelf appearanceResumeSample:@"0.5"];
    });
}

/// Page-change appearance refresh: open the immediate
/// window and re-sample now / +0.15 / +0.35s (push/pop
/// transitions render the new page over ~0.35s, so the
/// later phases read the settled page; each phase is
/// unthrottled and bypasses freeze + sustain in the
/// resolver). While a modal is up the phases skip, so
/// Now Playing's own colour is never sampled; modal
/// exit re-opens the window in the resolver.
- (void)appearanceDelayedRecheckProbe:(NSUInteger)generation
                                delay:(double)delay
                               reason:(NSString *)reason
                                retry:(NSInteger)retry {
    if (generation != self.appearanceRecheckGeneration) return;
    if (![self isPortraitInterface]) return;
    UITabBarController *tabs = self.tabBarController;
    if (tabs.presentedViewController != nil ||
        tabs.selectedViewController.presentedViewController != nil)
        return;
    if (CFAbsoluteTimeGetCurrent() <
            self.appearanceModalExitGraceUntil)
        return;
    // Trait freeze: a probe must never re-open judgement
    // on the frozen page (probes deferred by scrolling
    // landing after the old finite window were the flip).
    if (self.appearanceTraitFreezeStyle !=
            UIUserInterfaceStyleUnspecified)
        return;
    // v1.33 re-issue: a probe landing mid-scroll samples
    // cards, not the page background, and could flip the
    // verdict the immediate window just settled (iOS 26
    // dark->light flipped back while scrolling). Defer
    // the probe until scrolling settles (bounded).
    UIScrollView *ms = [self mainScrollViewForSelectedTab];
    BOOL scrollingNow = ms != nil &&
        (ms.isDragging || ms.isDecelerating ||
         ms.panGestureRecognizer.state ==
             UIGestureRecognizerStateBegan ||
         ms.panGestureRecognizer.state ==
             UIGestureRecognizerStateChanged);
    if (scrollingNow && retry < 4) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.8 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [weakSelf appearanceDelayedRecheckProbe:generation
                                              delay:delay
                                             reason:reason
                                              retry:retry + 1];
        });
        return;
    }
    CFAbsoluteTime nowR = CFAbsoluteTimeGetCurrent();
    self.appearancePageRefreshUntil = nowR + 0.35;
    self.appearanceScrollFreezeUntil = 0;
    self.appearanceSampleTime = 0;
    self.appearancePendingStyle =
        UIUserInterfaceStyleUnspecified;
    [self diagLog:@"FG appearance delayed-recheck "
        "delay=%.1f reason=%@ keep=%ld retry=%ld",
        delay, reason ?: @"-",
        (long)self.sharedAppearanceStyle, (long)retry];
    [self updateSharedBarAppearance];
}

- (void)scheduleAppearanceDelayedRecheck:(NSString *)reason {
    NSUInteger generation = ++self.appearanceRecheckGeneration;
    __weak typeof(self) weakSelf = self;
    for (NSNumber *delay in @[@1.2, @2.4]) {
        double d = [delay doubleValue];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(d * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            [weakSelf appearanceDelayedRecheckProbe:generation
                                              delay:d
                                             reason:reason
                                              retry:0];
        });
    }
}

- (void)appearancePageChangeRefresh:(NSString *)reason {
    if (![self isPortraitInterface]) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // Trait freeze: will-appear bursts on the frozen page
    // (lazy hosting controllers while scrolling) must not
    // re-open the immediate window. A tab switch or a
    // nav-depth change is genuine navigation: end the
    // freeze and refresh normally.
    if (self.appearanceTraitFreezeStyle !=
            UIUserInterfaceStyleUnspecified) {
        UITabBarController *tabsTF = self.tabBarController;
        NSInteger selTF = tabsTF ? tabsTF.selectedIndex : -1;
        NSInteger depthTF = [self appearanceCurrentNavDepth];
        BOOL genuineTF =
            [reason isEqualToString:@"tab-switch"] ||
            (selTF >= 0 &&
             self.appearanceTraitFreezeSelectedIndex >= 0 &&
             selTF != self.appearanceTraitFreezeSelectedIndex) ||
            (self.appearanceTraitFreezeNavDepth > 0 &&
             depthTF > 0 &&
             depthTF != self.appearanceTraitFreezeNavDepth);
        if (!genuineTF) {
            static CFAbsoluteTime lastTFLog = 0;
            if (now - lastTFLog > 2.0) {
                lastTFLog = now;
                [self diagLog:@"FG appearance trait-freeze "
                    "suppress refresh reason=%@ keep=%ld",
                    reason ?: @"-",
                    (long)self.appearanceTraitFreezeStyle];
            }
            return;
        }
        [self diagLog:@"FG appearance trait-freeze end "
            "reason=%@ depth=%ld->%ld sel=%ld->%ld",
            reason ?: @"-",
            (long)self.appearanceTraitFreezeNavDepth,
            (long)depthTF,
            (long)self.appearanceTraitFreezeSelectedIndex,
            (long)selTF];
        self.appearanceTraitFreezeStyle =
            UIUserInterfaceStyleUnspecified;
    }
    // v1.33: dismissal will-appear bursts (and lazy
    // hosting controllers appearing while scrolling
    // after Now Playing exit) must not re-open the
    // immediate recolour window on the same page.
    // A real tab switch always refreshes and ends grace.
    if ([reason isEqualToString:@"tab-switch"]) {
        self.appearanceModalExitGraceUntil = 0;
    } else if (now < self.appearanceModalExitGraceUntil &&
               self.appearanceModalAnchorNavDepth > 0 &&
               [self appearanceCurrentNavDepth] > 0 &&
               [self appearanceCurrentNavDepth] !=
                   self.appearanceModalAnchorNavDepth) {
        // Genuine push/pop after modal exit (album/artist
        // from Now Playing): never suppress.
        [self diagLog:@"FG appearance modal-exit-nav "
            "depth=%ld->%ld refresh=1 reason=%@",
            (long)self.appearanceModalAnchorNavDepth,
            (long)[self appearanceCurrentNavDepth],
            reason ?: @"-"];
        self.appearanceModalExitGraceUntil = 0;
    } else if (now < self.appearanceModalExitGraceUntil) {
        UIScrollView *ls = self.appearanceLastScroll;
        BOOL scrollingNow = ls != nil &&
            (ls.isDragging || ls.isDecelerating ||
             ls.panGestureRecognizer.state ==
                 UIGestureRecognizerStateBegan ||
             ls.panGestureRecognizer.state ==
                 UIGestureRecognizerStateChanged);
        if (scrollingNow ||
            now - self.appearanceModalExitTime < 1.0) {
            static CFAbsoluteTime lastGraceLog = 0;
            if (now - lastGraceLog > 2.0) {
                lastGraceLog = now;
                [self diagLog:@"FG appearance modal-exit grace "
                    "suppress refresh reason=%@ scrolling=%d",
                    reason ?: @"-", (int)scrollingNow];
            }
            return;
        }
    }
    // Coalesce: one push fires willAppear on several
    // nested controllers; one burst covers them all.
    if (now - self.appearancePageRefreshLastTrigger < 0.12 &&
        now < self.appearancePageRefreshUntil) return;
    self.appearancePageRefreshLastTrigger = now;
    self.appearancePageRefreshUntil = now + 0.6;
    self.appearanceScrollFreezeUntil = 0;
    self.appearancePendingStyle = UIUserInterfaceStyleUnspecified;
    [self diagLog:@"FG appearance page-change refresh reason=%@",
        reason ?: @"-"];
    __weak typeof(self) weakSelf = self;
    void (^phase)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        UITabBarController *tabs = strongSelf.tabBarController;
        if (tabs.presentedViewController != nil ||
            tabs.selectedViewController.presentedViewController != nil)
            return;
        strongSelf.appearanceSampleTime = 0;
        NSString *style = [strongSelf readStyle];
        if ([style isEqualToString:kStyleScrollCollapse]) {
            [strongSelf drawnUpdateAppearance];
        } else if ([style isEqualToString:kStyleSafari]) {
            [strongSelf safariUpdateAppearance];
        }
    };
    phase();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.15 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), phase);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.35 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), phase);
    [self scheduleAppearanceDelayedRecheck:reason];
}

#pragma mark - Safari appearance mirroring

/// Resolve the interface style the Safari bar should wear:
/// the same any-Dark-wins page verdict as the drawn bar
/// (drawnResolveAppearanceStyle). The Safari host sits on
/// the window and inherits its light traits, so over a dark
/// page in light mode its glass rendered washed-out white
/// with dark content (user report 2026-12-14: Safari style
/// has the same light-mode whiteness the drawn bar had).
/// Page-side sources: current tab's main scroll view, the
/// located native accessory, the native tab bar.
- (UIUserInterfaceStyle)safariResolveAppearanceStyle:(NSString **)outDetail {
    UIUserInterfaceStyle current = self.sharedAppearanceStyle !=
        UIUserInterfaceStyleUnspecified ? self.sharedAppearanceStyle
        : self.safariAppearanceStyle;
    return [self resolvePageAppearanceCurrent:current
        scroll:[self mainScrollViewForSelectedTab]
        accessory:self.accessoryView detail:outDetail];
}

/// Border CGColors do not re-resolve on trait change; walk
/// the Safari row's glass views (side buttons + capsule)
/// and refresh them for the resolved style.
- (void)safariRefreshGlassBordersInView:(UIView *)view
                                 border:(CGColorRef)border {
    if ([view isKindOfClass:[UIVisualEffectView class]]) {
        view.layer.borderColor = border;
    }
    for (UIView *sub in view.subviews) {
        [self safariRefreshGlassBordersInView:sub border:border];
    }
}

/// Fresh glass effect per visual-effect view on a verdict
/// flip, so the material re-resolves atomically with the
/// explicit foregrounds in both directions.
- (void)safariRefreshGlassEffectsInView:(UIView *)view {
    if ([view isKindOfClass:[UIVisualEffectView class]] &&
        ((UIVisualEffectView *)view).effect != nil) {
        ((UIVisualEffectView *)view).effect = CodaFreshGlassEffect();
    }
    for (UIView *sub in view.subviews) {
        [self safariRefreshGlassEffectsInView:sub];
    }
}

/// Apply the resolved style to the Safari host (glass +
/// dynamic colours follow the override) with explicit
/// foregrounds like the drawn bar: white content over a
/// dark page in light mode. Light pages and system dark
/// mode keep the original colours exactly. Appearance
/// only — geometry, gestures and the selected accent are
/// untouched. Change-only: no work and no log unless the
/// style actually flips. Re-resolved on maintain (1s
/// heartbeat + page appearance), showBarRow and the 1s
/// Now Playing refresh, so page pushes flip it promptly.
- (void)safariUpdateAppearance {
    if (![self isPortraitInterface]) return;
    if (!self.barHost || self.drawnActive) return;
    if (![[self readStyle] isEqualToString:kStyleSafari]) return;
    [self updateSharedBarAppearance];
}

/// Single shared verdict (Safari player logic) applied to
/// every bar element atomically: Safari side buttons +
/// capsule player, drawn expanded player + bottom tab
/// bar + collapsed capsule/pill. Resolved once here;
/// no element re-resolves on its own path/timing, so
/// same-page scrolling cannot flip one element while
/// another holds (iOS 26 side-button report), and a
/// page change flips all together immediately.
- (void)updateSharedBarAppearance {
    if (![self isPortraitInterface]) return;
    NSString *detail = nil;
    UIUserInterfaceStyle style =
        [self safariResolveAppearanceStyle:&detail];
    BOOL changed = style != self.sharedAppearanceStyle;
    self.sharedAppearanceStyle = style;
    self.safariAppearanceStyle = style;
    self.drawnAppearanceStyle = style;
    if (self.barHost && !self.drawnActive &&
        [[self readStyle] isEqualToString:kStyleSafari])
        [self applySafariAppearanceStyle:style detail:detail];
    if (self.drawnHost)
        [self applyDrawnAppearanceStyle:style detail:detail];
    if (changed)
        [self diagLog:@"FG appearance shared-safari-player "
            "verdict=%ld %@", (long)style, detail ?: @""];
}

- (void)applySafariAppearanceStyle:(UIUserInterfaceStyle)style
                            detail:(NSString *)detail {
    BOOL changed = self.barHost.overrideUserInterfaceStyle != style;
    self.safariAppearanceStyle = style;
    self.barHost.overrideUserInterfaceStyle = style;
    BOOL dark = (style == UIUserInterfaceStyleDark);
    // liquidglass18: foreground follows the resolved page
    // style both ways (dark page in light mode: white;
    // light page in dark mode: dark). labelColor under
    // the host override resolves the same; explicit
    // white/black keeps it unambiguous.
    UIColor *primary = dark ? [UIColor whiteColor]
                            : [UIColor blackColor];
    UIColor *secondary = dark
        ? [UIColor colorWithWhite:1.0 alpha:0.65]
        : [UIColor colorWithWhite:0.0 alpha:0.55];
    self.titleMarquee.textColor = primary;
    self.subtitleMarquee.textColor = secondary;
    self.playPauseButton.tintColor = primary;
    UITraitCollection *traits =
        [UITraitCollection traitCollectionWithUserInterfaceStyle:style];
    CGColorRef border = [[UIColor separatorColor]
        resolvedColorWithTraitCollection:traits].CGColor;
    [self safariRefreshGlassBordersInView:self.barRow border:border];
    if (changed) [self safariRefreshGlassEffectsInView:self.barRow];
    [self refreshTabButtons];
    if (changed)
        [self diagLog:@"FG SAFARI appearance %@ %@",
            dark ? @"dark" : @"light", detail ?: @""];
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
    // custom: Coda's native selected tint (Theme.accent #EC4949),
    // not the window tint.
    UIColor *accent = [UIColor colorWithRed:0.925 green:0.286 blue:0.286 alpha:1.0];
    // Page dark in light mode (Safari appearance mirroring):
    // unselected side icons go white like native over dark
    // glass. Light pages and system dark mode keep the
    // original secondary colour exactly.
    // liquidglass18: unselected follows resolved page
    // style (white on dark page, dark grey on light page
    // even in system dark).
    UIColor *unselected =
        (self.sharedAppearanceStyle != UIUserInterfaceStyleUnspecified
            ? self.sharedAppearanceStyle
            : self.safariAppearanceStyle) == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:1.0 alpha:0.8]
        : [UIColor colorWithWhite:0.0 alpha:0.8];
    self.homeButton.tintColor =
        (selected == 0) ? accent : unselected;
    self.libraryButton.tintColor =
        (selected == 2) ? accent : unselected;
    // custom: self-drawn native-style icons (see codaHomeTabIcon /
    // codaLibraryTabIcon). Same glyph in both states like the native
    // bar; only the tint changes, so the active button cannot blank.
    UIImage *homeIcon = [self codaHomeTabIcon];
    if (homeIcon && [self.homeButton imageForState:UIControlStateNormal] != homeIcon) {
        [self.homeButton setImage:homeIcon forState:UIControlStateNormal];
    }
    UIImage *libraryIcon = [self codaLibraryTabIcon];
    if (libraryIcon && [self.libraryButton imageForState:UIControlStateNormal] != libraryIcon) {
        [self.libraryButton setImage:libraryIcon forState:UIControlStateNormal];
    }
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
    __weak typeof(self) weakSelfNP = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                     repeats:YES
                                                       block:^(NSTimer *t) {
        __strong typeof(weakSelfNP) strongSelf = weakSelfNP;
        if (!strongSelf) { [t invalidate]; return; }
        [strongSelf refreshNowPlaying];
    }];
    self.nowPlayingTimer = timer;
}

- (void)stopNowPlayingTimer {
    [self.nowPlayingTimer invalidate];
    self.nowPlayingTimer = nil;
}

- (void)refreshNowPlaying {
    if (self.drawnActive) [self refreshDrawnNowPlaying];
    if (!self.barHost) return;
    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    // v1.33 test (lyrics toggle): resolved song text (toggle
    // OFF) or raw Now Playing text (toggle ON) — see
    // resolveBarMetadataFromInfo:.
    NSString *title = nil;
    NSString *artist = nil;
    NSString *album = nil;
    [self resolveBarMetadataFromInfo:info title:&title artist:&artist album:&album];
    if (title.length == 0) title = @"未在播放";
    NSString *subtitle = [self barSubtitleForDisplayTitle:title artist:artist album:album];
    // v1.33 test (lyrics smooth): track change is judged on the
    // SONG identity, not the display title — with lyrics ON the
    // title is a lyric line and changes every few seconds, which
    // used to crossfade the whole capsule and re-enter the
    // loading spinner per line. A lyric-only change now falls
    // into the plain applyText path: title text swaps in place,
    // subtitle/cover/transport are untouched.
    NSString *songTitle = nil;
    NSString *songIdentity = [self barSongIdentityForInfo:info
                                             displayTitle:title
                                                   artist:artist
                                                    album:album
                                                songTitle:&songTitle];
    BOOL trackChanged = songIdentity.length > 0 &&
        self.lastBarSongIdentity.length > 0 &&
        ![songIdentity isEqualToString:self.lastBarSongIdentity];
    if (songIdentity.length > 0) self.lastBarSongIdentity = songIdentity;
    [self noteBarDisplayTitle:title songIdentity:songIdentity];
    // Swipe slide: the new track's metadata may not have arrived
    // yet when this refresh runs (the track is still loading), so
    // do NOT consume slidePending on a refresh where the title
    // hasn't changed — that is what lost the slide (the flag was
    // cleared at +0.5s, and the later title change only crossfaded,
    // so the swipe felt like a snap). Keep waiting until the title
    // actually changes, then slide; time out after
    // kSlidePendingTimeout so a later unrelated track change never
    // slides. The old content stays visible while waiting, so the
    // capsule is never empty.
    BOOL slide = NO;
    BOOL slideLeft = self.slideNext;
    if (self.slidePending) {
        if (trackChanged) {
            slide = YES;
            self.slidePending = NO;
            self.slidePendingSince = nil;
        } else {
            NSTimeInterval waited = self.slidePendingSince ?
                [[NSDate date] timeIntervalSinceDate:self.slidePendingSince] : 0;
            if (waited > kSlidePendingTimeout) {
                self.slidePending = NO;
                self.slidePendingSince = nil;
                [self diagLog:@"SLIDE timeout (no new title in %.1fs)", waited];
            }
            // else: metadata not ready yet — keep slidePending; the
            // next refresh will check again.
        }
    }
    self.lastTrackTitle = songTitle.length > 0 ? songTitle : title;

    void (^applyText)(void) = ^{
        // Marquee setText already no-ops on identical text, so an
        // unchanged subtitle keeps its scroll position/offset.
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

    // v1.33 test (lyrics smooth): artwork belongs to the song,
    // not the lyric line — only (re)set it when this surface has
    // not shown this song's cover yet. Reassigning a freshly
    // rendered image every refresh flickered the whole player.
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (artwork) {
        if (![songIdentity isEqualToString:self.lastSafariCoverIdentity ?: @""] ||
            !self.coverView.image) {
            UIImage *image = [artwork imageWithSize:CGSizeMake(60, 60)];
            if (image) {
                self.coverView.image = image;
                self.lastSafariCoverIdentity = songIdentity;
            }
        }
    } else if (self.coverView.image &&
               ![songIdentity isEqualToString:self.lastSafariCoverIdentity ?: @""]) {
        self.coverView.image = nil;
        self.lastSafariCoverIdentity = songIdentity;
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
    // v1.33 test (lyrics smooth): stale-rate guard keys on the
    // song title, not the lyric line.
    NSString *rawTitle = ((NSString *)info[MPMediaItemPropertyTitle]).length > 0
        ? (songTitle.length > 0 ? songTitle : title) : nil;
    BOOL hasRealTitle = rawTitle.length > 0;
    // v1.33: rate is only trusted after a real-playback write
    // (elapsed advancing in writes); Coda's restore write says
    // rate 1.0 for a paused track, and read-side elapsed is
    // extrapolated from that rate, so neither proves playback.
    BOOL playing = ratePlaying && hasRealTitle &&
        self.seenRealPlaybackWrite;
    // v1.27 optimistic play/pause: the tap already flipped the icon.
    // The sync is the source of truth and always wins — except for a
    // short grace window right after the tap, while the player state
    // is still catching up (the info-center rate / elapsed lag the
    // toggle by up to ~1s). Without it, a slow-starting track would
    // flick the icon back to "play" on the first sync and then to
    // "pause" again once playback actually starts. After the window
    // the next sync applies the true state, so a failed toggle
    // self-corrects within ~2s.
    // liquidglass21: loading spinner / grace handled centrally.
    // v1.33 test (lyrics smooth): spinner identity is the song,
    // so a lyric line never re-enters loading.
    NSString *identity = rawTitle.length > 0 ? songIdentity : nil;
    [self notePlaybackSyncRatePlaying:ratePlaying
                              playing:playing
                              elapsed:info[MPNowPlayingInfoPropertyElapsedPlaybackTime]
                         titleChanged:trackChanged
                             identity:identity];
    if (![self modalCoveringBar]) { // perf: covered bar needs no per-second appearance work
        [self safariUpdateAppearance];
        [self refreshTabButtons];
        [self refreshBarVisibility];
    }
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
    // v1.32: landscape foreground return left the plugin
    // host visible under the native bar (user video
    // 2026-12-14) — this method unhid it unconditionally.
    // Landscape: hosts hidden/removed, native bar only.
    if (![self isPortraitInterface]) return;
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
    // buttons stay resident on top (left / capsule / right). Sheets
    // and alerts still cover the bar as before.
    if (top && [self isNowPlayingCoverPresentedInWindow:window]) {
        [window bringSubviewToFront:self.barHost];
        // custom: page yields bottom space, volume/skip hidden,
        // vertical swipe changes track.
        [self applyNowPlayingAdjustmentsInWindow:window];
        return;
    }
    // custom: restore the page inset once Now Playing is gone.
    [self applyNowPlayingAdjustmentsInWindow:window];
    if (topView) {
        // v1.30: walk up from the presented view to the ancestor
        // that is a direct subview of the window (the modal's
        // window-level container). A SwiftUI fullScreenCover nests
        // the presented view inside a UITransitionView, so
        // topView.superview == window is false and the old code
        // fell through to the no-modal branch — after a rotation
        // rebuild the fresh bar (addSubview: puts it on top) stayed
        // above the sheet. When topView IS a direct window subview
        // the walk is a no-op and the behaviour is unchanged.
        UIView *modalContainer = topView;
        while (modalContainer.superview && modalContainer.superview != window) {
            modalContainer = modalContainer.superview;
        }
        if (modalContainer.superview == window) {
            NSUInteger hostIdx = [window.subviews indexOfObject:self.barHost];
            NSUInteger topIdx = [window.subviews indexOfObject:modalContainer];
            if (hostIdx != NSNotFound && topIdx != NSNotFound && hostIdx > topIdx) {
                [window insertSubview:self.barHost belowSubview:modalContainer];
                [self diagLog:@"BARVIS modal=1 top=%@ direct=%d below=%@",
                    CodaShortClassName([topView class]),
                    (topView.superview == window),
                    CodaShortClassName([modalContainer class])];
            }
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
    NSUInteger shrinkGen = ++self.dismissalShrinkGeneration;
    [self diagLog:@"FG safari dismissal-shrink begin gen=%lu",
        (unsigned long)shrinkGen];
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
            if (shrinkGen != self.dismissalShrinkGeneration) return;
            restore();
            self.dismissalTransitionInFlight = NO;
        }];
    } else {
        [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            restore();
        } completion:^(BOOL finished) {
            if (shrinkGen != self.dismissalShrinkGeneration) return;
            restore();
            self.dismissalTransitionInFlight = NO;
        }];
    }
}

#pragma mark - Fully drawn scroll-collapse bar (v1.30)

/// v1.30: scroll-collapse is FULLY plugin-drawn, at the user's
/// direction (2026-12-14). The native tab bar + accessory stay
/// hidden the whole time in this style (exactly as Safari style
/// hides them, through the same maintain path), and the plugin
/// draws both states itself:
///   expanded: full player pill (cover/title/subtitle/prev/play/
///             next) above a glass tab bar （推荐/探索/音乐库）;
///   collapsed: left 48x48 capsule with the current tab icon,
///             compact pill to its right (play/pause only).
/// State is driven by the current tab's scroll offset, observed
/// every frame with a CADisplayLink in NSRunLoopCommonModes (so
/// it keeps working while the finger is down and the scroll view
/// is tracking — a default-mode timer would pause exactly then).
///
/// State machine (user-corrected 2026-12-14):
///   - collapse when scrolling DOWN past ~24pt from the anchor;
///   - scrolling UP never expands;
///   - expand ONLY when the offset transitions from above the
///     near-top threshold to near the top (<= ~24pt) by scrolling
///     within the SAME scroll view, or the left collapsed capsule
///     is tapped;
///   - once collapsed, stay collapsed through any up/down
///     scrolling, page pushes/pops, and background returns until
///     that same-scroll top transition or capsule tap;
///   - navigation (scroll-view identity change) and foreground
///     return PRESERVE the state and re-anchor; a new page that
///     starts at its top does not expand a collapsed bar;
///   - after a capsule-tap expand, momentum already in
///     motion must NOT re-collapse the bar, but a finger
///     actively sliding may collapse it directly, even in
///     the same continuous drag; scroll up leaves it
///     expanded;
///   - tab switch shows expanded and re-anchors (same
///     momentum-only suppression applies).
/// Initial state derives from the offset only on fresh style
/// entry. Collapse/expand is a spring-driven morph (progress
/// 0=expanded, 1=collapsed) integrated on the display link, so
/// reversing mid-animation keeps position and velocity.
///
/// The anchor is the minimum offset seen since the last expand
/// (so a scroll-up while expanded re-anchors, and the next
/// scroll-down is measured from the highest point reached).

- (void)drawnLogFailure:(NSString *)failure {
    if ([failure isEqualToString:self.drawnLastFailure]) return;
    self.drawnLastFailure = failure;
    [self diagLog:@"FG DRAWN failed %@", failure];
}

/// Recursive platter finder for geometry caching. Bounded; never
/// descends into scroll views (page content) or the presented
/// modal. Returns the first view whose class name has the suffix.
- (UIView *)drawnFindPlatterWithSuffix:(NSString *)suffix
                                inView:(UIView *)view
                             remaining:(NSInteger *)remaining {
    if (!view || *remaining <= 0) return nil;
    for (UIView *sub in view.subviews) {
        if (*remaining <= 0) return nil;
        (*remaining)--;
        if ([sub isKindOfClass:[UIScrollView class]]) continue;
        if ([self isInPresentedViewController:sub]) continue;
        if ([self isPluginOwnedView:sub]) continue;
        if ([NSStringFromClass([sub class]) hasSuffix:suffix]) return sub;
        UIView *found = [self drawnFindPlatterWithSuffix:suffix
                                                  inView:sub
                                               remaining:remaining];
        if (found) return found;
    }
    return nil;
}

/// Cache native geometry BEFORE hiding anything, falling back to
/// derived geometry (screen size + safe area) for any frame that
/// cannot be cached plausibly — e.g. entering from Safari style,
/// where the native bar is already hidden. Measured native on
/// the owner's 420x912 phone: expanded accessory 378x48@21,773,
/// item platter 378x62@21,829, collapsed capsule 48x48@21,836,
/// collapsed pill 302x48@90,836 native; drawn pill uses a
/// tighter 12pt capsule gap (user feedback 2026-12-14: the
/// native 21pt separation looked too split / not harmonious)
/// and SYMMETRIC outer margins aligned with the expanded bar
/// (user correction 2026-12-14: capsule left margin must equal
/// pill right margin, both 21pt on her phone), so the pill is
/// 318x48@81,836 and its right edge aligns with the expanded
/// player/tab bar right edge.
- (void)drawnCacheGeometryWithTabs:(UITabBarController *)tabs
                            window:(UIWindow *)window {
    CGSize winSize = window.bounds.size;
    CGFloat W = winSize.width;
    CGFloat H = winSize.height;
    CGFloat safeBottom = window.safeAreaInsets.bottom;
    CGFloat margin = (W >= 360.0) ? 21.0 : 16.0;
    CGFloat bottomInset = (safeBottom > 0) ? MAX(12.0, safeBottom - 13.0) : 12.0;
    CGFloat tabH = 62.0;
    CGFloat tabY = H - bottomInset - tabH;
    CGRect derivedTab = CGRectMake(margin, tabY, W - 2.0 * margin, tabH);
    CGRect derivedPlayer = CGRectMake(margin, tabY - 8.0 - 48.0,
                                      W - 2.0 * margin, 48.0);
    CGRect derivedCapsule = CGRectMake(margin, tabY + 7.0, 48.0, 48.0);

    CGRect tabFrame = derivedTab;
    CGRect playerFrame = derivedPlayer;
    CGRect capsuleFrame = derivedCapsule;
    NSString *tabSrc = @"derived";
    NSString *playerSrc = @"derived";
    NSString *capsuleSrc = @"derived";

    // Item platter (the native tab-bar glass) — only trust a wide,
    // short frame in the bottom zone of THIS window size.
    NSInteger remaining = 800;
    UIView *itemPlatter = [self drawnFindPlatterWithSuffix:@"_UITabBarItemPlatterView"
                                                    inView:tabs.view
                                                 remaining:&remaining];
    if (itemPlatter) {
        CGRect f = [self untransformedFrameOfView:itemPlatter inContainer:tabs.view];
        // tabs.view may not start at the window origin; convert.
        f = [tabs.view convertRect:f toView:window];
        if (f.size.width > W * 0.8 && f.size.height >= 50.0 && f.size.height <= 80.0 &&
            CGRectGetMaxY(f) > H - 140.0 && CGRectGetMaxY(f) <= H + 1.0) {
            tabFrame = f;
            tabSrc = @"cached";
        }
    }
    // Compact capsule platter — only trust a small square on the left.
    remaining = 800;
    UIView *compactPlatter = [self drawnFindPlatterWithSuffix:@"_UITabBarPlatterView"
                                                       inView:tabs.view
                                                    remaining:&remaining];
    if (compactPlatter) {
        CGRect f = [self untransformedFrameOfView:compactPlatter inContainer:tabs.view];
        f = [tabs.view convertRect:f toView:window];
        if (f.size.width >= 40.0 && f.size.width <= 60.0 &&
            f.size.height >= 40.0 && f.size.height <= 60.0 &&
            f.origin.x < W * 0.3 && CGRectGetMaxY(f) > H - 140.0) {
            capsuleFrame = f;
            capsuleSrc = @"cached";
        }
    }
    // Accessory — only trust the EXPANDED shape (wide). A compact
    // accessory (native minimised at entry) must not become the
    // expanded player frame.
    UIView *acc = [self locateAccessoryInView:tabs.view];
    if (!acc) acc = [self locateAccessoryByGeometryInView:tabs.view];
    if (acc && ![self isPluginOwnedView:acc] && ![self isPlatterView:acc] &&
        acc != tabs.tabBar && ![self isInPresentedViewController:acc]) {
        CGRect f = [self untransformedFrameOfView:acc inContainer:tabs.view];
        f = [tabs.view convertRect:f toView:window];
        if (f.size.width > W * 0.8 && f.size.height >= 40.0 && f.size.height <= 64.0 &&
            CGRectGetMaxY(f) > H - 220.0 && CGRectGetMaxY(f) < CGRectGetMinY(tabFrame) + 8.0) {
            playerFrame = f;
            playerSrc = @"cached";
        }
    }

    // Compact pill: right of the capsule, 12pt gap (tightened
    // from the measured native 21pt at the user's direction
    // 2026-12-14; Safari style's 13pt gaps are the approved
    // reference). Outer margins SYMMETRIC and aligned with the
    // expanded bar (user correction 2026-12-14): capsule left
    // margin = pill right margin = margin (21pt on her phone,
    // 16pt on narrow screens), pill right edge aligned with
    // the expanded player/tab bar right edge. Pin the capsule
    // x to the margin even when its frame was cached, so the
    // symmetry holds in both cached and derived geometry.
    // Non-overlap guard unchanged: only ever shrink or shift
    // the pill, never the capsule.
    capsuleFrame.origin.x = margin;
    CGFloat pillX = CGRectGetMaxX(capsuleFrame) + 12.0;
    CGRect pillFrame = CGRectMake(pillX, CGRectGetMinY(capsuleFrame),
                                  W - pillX - margin, capsuleFrame.size.height);
    if (CGRectGetMinX(pillFrame) < CGRectGetMaxX(capsuleFrame) + 8.0) {
        CGFloat shift = (CGRectGetMaxX(capsuleFrame) + 8.0) - CGRectGetMinX(pillFrame);
        pillFrame.origin.x += shift;
        pillFrame.size.width -= shift;
    }
    if (pillFrame.size.width < 160.0) {
        pillFrame.size.width = W - CGRectGetMinX(pillFrame) - margin;
    }

    self.drawnTabFrame = tabFrame;
    self.drawnPlayerFrame = playerFrame;
    self.drawnCapsuleFrame = capsuleFrame;
    self.drawnPillFrame = pillFrame;
    self.drawnGeometryWindowSize = winSize;
    [self diagLog:@"FG DRAWN geometry win=%.0fx%.0f safeB=%.0f player=%.0fx%.0f@%.0f,%.0f(%@) tab=%.0fx%.0f@%.0f,%.0f(%@) capsule=%.0fx%.0f@%.0f,%.0f(%@) pill=%.0fx%.0f@%.0f,%.0f overlap=%d",
        W, H, safeBottom,
        playerFrame.size.width, playerFrame.size.height,
        playerFrame.origin.x, playerFrame.origin.y, playerSrc,
        tabFrame.size.width, tabFrame.size.height,
        tabFrame.origin.x, tabFrame.origin.y, tabSrc,
        capsuleFrame.size.width, capsuleFrame.size.height,
        capsuleFrame.origin.x, capsuleFrame.origin.y, capsuleSrc,
        pillFrame.size.width, pillFrame.size.height,
        pillFrame.origin.x, pillFrame.origin.y,
        (int)CGRectIntersectsRect(pillFrame, capsuleFrame)];
}

/// A glass container with the standard border, frame-based.
- (UIVisualEffectView *)drawnGlassWithCornerRadius:(CGFloat)radius {
    UIVisualEffectView *glass =
        [[UIVisualEffectView alloc] initWithEffect:CodaGlassEffect()];
    glass.layer.cornerRadius = radius;
    glass.layer.masksToBounds = YES;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor = [UIColor separatorColor].CGColor;
    return glass;
}

/// Player content (cover + title/subtitle marquees + transport
/// buttons) inside a glass pill. With prev/next for the expanded
/// player, play/pause only for the compact pill. Returns the
/// content view; the cover/title/subtitle/play views are handed
/// back through the out-parameters so refresh can update both
/// players. Buttons are handed back too for the gesture-delegate
/// exclusion (a transport tap must never become a player tap).
- (UIView *)drawnBuildPlayerContentInGlass:(UIVisualEffectView *)glass
                             withPrevNext:(BOOL)withPrevNext
                        playTrailingInset:(CGFloat)playTrailingInset
                                    cover:(UIImageView **)outCover
                                    title:(CodaMarqueeLabel **)outTitle
                                 subtitle:(CodaMarqueeLabel **)outSubtitle
                                     prev:(UIButton **)outPrev
                                     play:(UIButton **)outPlay
                                     next:(UIButton **)outNext {
    UIView *content = [[UIView alloc] init];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [glass.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:glass.contentView.leadingAnchor constant:8],
        [content.trailingAnchor constraintEqualToAnchor:glass.contentView.trailingAnchor constant:-8],
        [content.topAnchor constraintEqualToAnchor:glass.contentView.topAnchor constant:3],
        [content.bottomAnchor constraintEqualToAnchor:glass.contentView.bottomAnchor constant:-3],
    ]];

    UIImageView *cover = [[UIImageView alloc] init];
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    // v1.36 test (user 2026-12-16): scroll-collapse cover
    // (expanded and collapsed) is larger; Safari also 36pt.
    cover.layer.cornerRadius = 11;
    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.backgroundColor = [UIColor tertiarySystemFillColor];
    [content addSubview:cover];
    *outCover = cover;

    // Native font sizes measured from the user's comparison
    // screenshots (2026-12-14, "字体大小完全按照图一原版"):
    // title 17pt semibold, subtitle 13pt regular. Expanded
    // player and collapsed pill share this builder, so both
    // match; marquee behaviour unchanged.
    CodaMarqueeLabel *title = [[CodaMarqueeLabel alloc]
        initWithFont:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
           textColor:[UIColor labelColor]];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"未在播放";
    *outTitle = title;

    CodaMarqueeLabel *subtitle = [[CodaMarqueeLabel alloc]
        initWithFont:[UIFont systemFontOfSize:13 weight:UIFontWeightRegular]
           textColor:[UIColor secondaryLabelColor]];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"Coda";
    *outSubtitle = subtitle;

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
        [title.heightAnchor constraintEqualToConstant:22],
        [subtitle.heightAnchor constraintEqualToConstant:17],
    ]];
    [content addSubview:texts];

    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    play.translatesAutoresizingMaskIntoConstraints = NO;
    // Native transport glyphs measured at 3x (2026-12-14):
    // prev/next 28.3x15.7pt, pause 12.3x17pt, play 15.3x17.3pt
    // — Coda's own controlIconSize 20 at REGULAR weight
    // (GlassTabBar.swift). Our semibold 17/19pt rendered
    // 30.2x17 / 15.3x20.3pt, visibly bigger and bolder. All
    // prev/next stay 20pt regular; play glyph is 15.5pt.
    // 36pt frames stay as tap targets.
    UIImageSymbolConfiguration *playConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:15.5
                                                        weight:UIImageSymbolWeightRegular];
    [play setImage:[[UIImage systemImageNamed:@"play.fill"]
                        imageByApplyingSymbolConfiguration:playConfig]
          forState:UIControlStateNormal];
    play.tintColor = [UIColor labelColor];
    [play addTarget:self action:@selector(drawnPlayPauseTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    [play setContentHuggingPriority:UILayoutPriorityRequired
                            forAxis:UILayoutConstraintAxisHorizontal];
    [content addSubview:play];
    *outPlay = play;

    UIButton *prev = nil;
    UIButton *next = nil;
    if (withPrevNext) {
        prev = [UIButton buttonWithType:UIButtonTypeSystem];
        prev.translatesAutoresizingMaskIntoConstraints = NO;
        prev.clipsToBounds = YES;
        UIImageSymbolConfiguration *transportConfig =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                            weight:UIImageSymbolWeightRegular];
        [prev setImage:[[UIImage systemImageNamed:@"backward.fill"]
                            imageByApplyingSymbolConfiguration:transportConfig]
              forState:UIControlStateNormal];
        prev.tintColor = [UIColor labelColor];
        [prev addTarget:self action:@selector(drawnPrevTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [prev setContentHuggingPriority:UILayoutPriorityRequired
                                forAxis:UILayoutConstraintAxisHorizontal];
        [content addSubview:prev];

        next = [UIButton buttonWithType:UIButtonTypeSystem];
        next.translatesAutoresizingMaskIntoConstraints = NO;
        next.clipsToBounds = YES;
        [next setImage:[[UIImage systemImageNamed:@"forward.fill"]
                            imageByApplyingSymbolConfiguration:transportConfig]
              forState:UIControlStateNormal];
        next.tintColor = [UIColor labelColor];
        [next addTarget:self action:@selector(drawnNextTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [next setContentHuggingPriority:UILayoutPriorityRequired
                                forAxis:UILayoutConstraintAxisHorizontal];
        [content addSubview:next];
    }
    if (outPrev) *outPrev = prev;
    if (outNext) *outNext = next;

    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray arrayWithArray:@[
        [cover.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:4],
        [cover.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [cover.widthAnchor constraintEqualToConstant:36],
        [cover.heightAnchor constraintEqualToConstant:36],
        [texts.leadingAnchor constraintEqualToAnchor:cover.trailingAnchor constant:8],
        [texts.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [play.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [play.widthAnchor constraintEqualToConstant:36],
        [play.heightAnchor constraintEqualToConstant:36],
    ]];
    if (withPrevNext) {
        // Native grouping measured at 3x (2026-12-14): button
        // centres 46pt apart (36pt frames, 10pt HStack spacing
        // in Coda's GlassTabBar), next glyph right edge 15pt
        // from the glass edge. Content inset is 8, so the
        // trailing constant is -4. The morph animates widths
        // 36->0 and trailing/texts constants so play and texts
        // land exactly on the compact pill layout.
        NSLayoutConstraint *prevWidth =
            [prev.widthAnchor constraintEqualToConstant:36];
        NSLayoutConstraint *nextWidth =
            [next.widthAnchor constraintEqualToConstant:36];
        NSLayoutConstraint *nextTrailing =
            [next.trailingAnchor constraintEqualToAnchor:content.trailingAnchor
                                                constant:-4];
        NSLayoutConstraint *textsTrailing =
            [texts.trailingAnchor constraintEqualToAnchor:prev.leadingAnchor
                                                constant:-10];
        self.drawnPrevWidthConstraint = prevWidth;
        self.drawnNextWidthConstraint = nextWidth;
        self.drawnNextTrailingConstraint = nextTrailing;
        self.drawnTextsTrailingConstraint = textsTrailing;
        [constraints addObjectsFromArray:@[
            textsTrailing,
            [prev.trailingAnchor constraintEqualToAnchor:play.leadingAnchor constant:-10],
            [prev.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            prevWidth,
            [prev.heightAnchor constraintEqualToConstant:36],
            [play.trailingAnchor constraintEqualToAnchor:next.leadingAnchor constant:-10],
            nextTrailing,
            [next.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            nextWidth,
            [next.heightAnchor constraintEqualToConstant:36],
        ]];
    } else {
        // Play-only layout. Expanded player: play sits 10pt
        // left of flush (user 2026-12-14 "展开状态下播放暂停
        // 按钮往左挪一点吧"); compact pill stays flush. The
        // morph animates this constant back to 0 so the play
        // centre lands exactly on the pill position at the
        // endpoint swap — no jump.
        NSLayoutConstraint *playTrailing =
            [play.trailingAnchor constraintEqualToAnchor:content.trailingAnchor
                                                constant:-playTrailingInset];
        if (playTrailingInset > 0)
            self.drawnExpandedPlayTrailingConstraint = playTrailing;
        [constraints addObjectsFromArray:@[
            [texts.trailingAnchor constraintEqualToAnchor:play.leadingAnchor constant:-8],
            playTrailing,
        ]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return content;
}

/// Install the drawn player's pan + tap on the window (one
/// pair per live window, exactly like Safari's capsule
/// recognizers). Drawn12 fix (user report 2026-12-14: in
/// scroll-collapse mode, after closing Now Playing, swiping
/// the player did nothing for a while; Safari style was
/// fine). Cause: the gestures lived on the player view, so
/// they depended on hit-testing reaching it — during the
/// dismissal the modal/transition view still covers the
/// player, presentedViewController stays non-nil for the
/// whole animation (drawnActionsAllowed rejected every
/// action), and host z-order repair only ran on the 1s
/// heartbeat. Safari is immune because its pan/tap live on
/// the window, location-gated, with fix #17 treating a
/// dismissing sheet as not open. Mirror that here: window
/// recognizers + delegate location gate + dismissing-modal
/// allowance. Tap waits for the pan to fail so a swipe never
/// opens Now Playing. No swipe-up anywhere in this style.
- (void)ensureDrawnWindowRecognizers {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self ensureDrawnWindowRecognizers]; });
        return;
    }
    if (!self.enabled) return;
    if (!self.drawnWindowPans) self.drawnWindowPans = [NSMutableSet set];
    if (!self.drawnWindowTaps) self.drawnWindowTaps = [NSMutableSet set];
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    NSMutableSet *deadPans = [NSMutableSet set];
    for (UIPanGestureRecognizer *gr in self.drawnWindowPans) {
        if (!gr.view || ![windows containsObject:gr.view]) [deadPans addObject:gr];
    }
    [self.drawnWindowPans minusSet:deadPans];
    NSMutableSet *deadTaps = [NSMutableSet set];
    for (UITapGestureRecognizer *gr in self.drawnWindowTaps) {
        if (!gr.view || ![windows containsObject:gr.view]) [deadTaps addObject:gr];
    }
    [self.drawnWindowTaps minusSet:deadTaps];
    for (UIWindow *window in windows) {
        if (!window) continue;
        UIPanGestureRecognizer *pan = nil;
        for (UIPanGestureRecognizer *gr in self.drawnWindowPans) {
            if (gr.view == window) { pan = gr; break; }
        }
        UITapGestureRecognizer *tap = nil;
        for (UITapGestureRecognizer *gr in self.drawnWindowTaps) {
            if (gr.view == window) { tap = gr; break; }
        }
        if (!pan) {
            pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(drawnPlayerPan:)];
            pan.delegate = self;
            [window addGestureRecognizer:pan];
            [self.drawnWindowPans addObject:pan];
        }
        if (!tap) {
            tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(drawnPlayerTap:)];
            tap.delegate = self;
            [tap requireGestureRecognizerToFail:pan];
            [window addGestureRecognizer:tap];
            [self.drawnWindowTaps addObject:tap];
        }
    }
}

/// Log the first player gesture after a modal resume, with
/// the delay since resume, so a returned log proves whether
/// swipe/tap responsiveness is immediate now.
- (void)drawnLogFirstGestureAfterResume:(NSString *)kind {
    if (self.drawnModalResumeTime <= 0) return;
    CFAbsoluteTime dt = CFAbsoluteTimeGetCurrent() - self.drawnModalResumeTime;
    self.drawnModalResumeTime = 0;
    [self diagLog:@"FG DRAWN first-gesture %@ dt=%.2fs after modal resume",
        kind, dt];
}

/// Tab icon: the app's own tab-bar item image first (Coda's
/// original artwork, same approach as the Safari side buttons),
/// SF Symbol fallback per tab. Source is logged once at build.
/// Always template rendering (user screenshot 2026-12-14: the
/// capsule house icon rendered blue because the native image
/// kept its own colours and ignored tintColor); the caller
/// tints selected Coda red / unselected grey, like native.
- (UIImage *)drawnTabIconAtIndex:(NSInteger)index source:(NSString **)outSource {
    UIImage *native = [self tabBarItemImageAtIndex:index];
    if (native) {
        if (outSource) *outSource = @"native";
        return [native imageWithRenderingMode:
                    UIImageRenderingModeAlwaysTemplate];
    }
    NSArray<NSString *> *fallbacks = @[@"house", @"compass", @"music.note"];
    NSString *name = (index >= 0 && index < (NSInteger)fallbacks.count)
        ? fallbacks[(NSUInteger)index] : @"circle";
    UIImage *fallback = [UIImage systemImageNamed:name];
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:23.0
                                                        weight:UIImageSymbolWeightSemibold];
    if (outSource) *outSource = name;
    return [[fallback imageByApplyingSymbolConfiguration:config]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}


/// Alpha (ink) bounding box of an image, in points. The native
/// house/compass tab images carry transparent padding, so at
/// intrinsic frame size their rendered glyph ink is smaller
/// than native (user 2026-12-14: 音乐库 correct, 推荐/探索 too
/// small — the library glyph fills its 27x27 frame, the other
/// two do not). Measured once per icon and cached by caller.
- (CGRect)drawnAlphaInkRectOfImage:(UIImage *)image {
    CGRect full = CGRectMake(0, 0, image.size.width, image.size.height);
    CGImageRef cg = image.CGImage;
    if (!cg) return full;
    size_t pw = CGImageGetWidth(cg);
    size_t ph = CGImageGetHeight(cg);
    if (pw == 0 || ph == 0) return full;
    CGFloat f = MIN(1.0, 160.0 / (CGFloat)MAX(pw, ph));
    size_t w = MAX((size_t)1, (size_t)(pw * f));
    size_t h = MAX((size_t)1, (size_t)(ph * f));
    unsigned char *buf = calloc(w * h, 1);
    if (!buf) return full;
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w,
                                             NULL, kCGImageAlphaOnly);
    if (!ctx) { free(buf); return full; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx);
    size_t minX = w, minY = h, maxX = 0, maxY = 0;
    BOOL found = NO;
    for (size_t y = 0; y < h; y++) {
        for (size_t x = 0; x < w; x++) {
            if (buf[y * w + x] > 12) {
                found = YES;
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
            }
        }
    }
    free(buf);
    if (!found) return full;
    // Bitmap rows are top-down; convert pixel bounds to points.
    return CGRectMake((CGFloat)minX / (CGFloat)w * image.size.width,
                      (CGFloat)minY / (CGFloat)h * image.size.height,
                      (CGFloat)(maxX - minX + 1) / (CGFloat)w * image.size.width,
                      (CGFloat)(maxY - minY + 1) / (CGFloat)h * image.size.height);
}

/// Icon frame for a tab/capsule icon centred at `center`, scaled
/// so the RENDERED GLYPH INK matches the native glyph size.
/// Drawn7 targeted the screenshot-measured ink boxes
/// (推荐 27.0x24.0pt, 探索 23.3x23.3pt) and the user still
/// found both slightly small on device (2026-12-14) — faint
/// anti-aliased edge ink inflates the measured box versus
/// perceived size — so the targets run ~9% larger
/// (推荐 29.4x26.2pt, 探索 25.4x25.4pt). 音乐库 is left
/// exactly as drawn6
/// (intrinsic size, no offset) — the user confirmed it correct.
/// The frame origin compensates asymmetric padding so the ink
/// centre, not the image centre, sits on `center`.
- (CGRect)drawnIconFrameForIndex:(NSInteger)index
                           image:(UIImage *)image
                          center:(CGPoint)center {
    CGSize size = image ? image.size : CGSizeZero;
    if (size.width <= 0 || size.height <= 0)
        size = CGSizeMake(27.0, 27.0);
    if (index == 2 || !image) {
        return CGRectMake(center.x - size.width / 2.0,
                          center.y - size.height / 2.0,
                          size.width, size.height);
    }
    CGSize target = (index == 0) ? CGSizeMake(29.4, 26.2)
                                 : CGSizeMake(25.4, 25.4);
    static NSMutableDictionary<NSString *, NSValue *> *inkCache = nil;
    static dispatch_once_t inkOnce;
    dispatch_once(&inkOnce, ^{ inkCache = [NSMutableDictionary dictionary]; });
    NSString *key = [NSString stringWithFormat:@"%ld-%.1fx%.1f-%.0f",
                     (long)index, size.width, size.height, image.scale];
    NSValue *cached = inkCache[key];
    CGRect ink;
    if (cached) {
        ink = cached.CGRectValue;
    } else {
        ink = [self drawnAlphaInkRectOfImage:image];
        inkCache[key] = [NSValue valueWithCGRect:ink];
        [self diagLog:@"FG DRAWN icon-ink i=%ld img=%.1fx%.1f ink=%.1f,%.1f %.1fx%.1f target=%.1fx%.1f",
            (long)index, size.width, size.height,
            ink.origin.x, ink.origin.y, ink.size.width, ink.size.height,
            target.width, target.height];
    }
    if (ink.size.width <= 0 || ink.size.height <= 0) {
        return CGRectMake(center.x - size.width / 2.0,
                          center.y - size.height / 2.0,
                          size.width, size.height);
    }
    CGFloat scale = 0.5 * (target.width / ink.size.width +
                           target.height / ink.size.height);
    // Only ever enlarge (padding compensation), capped so a
    // mis-measured ink rect can never blow the icon up.
    scale = MIN(MAX(scale, 1.0), 1.75);
    CGSize frameSize = CGSizeMake(size.width * scale, size.height * scale);
    CGPoint inkCenter = CGPointMake(CGRectGetMidX(ink) * scale,
                                    CGRectGetMidY(ink) * scale);
    return CGRectMake(center.x - inkCenter.x, center.y - inkCenter.y,
                      frameSize.width, frameSize.height);
}

/// Build the whole drawn bar once (host + expanded player + tab
/// glass + capsule + compact pill). Frame-based; layout is
/// applied by drawnLayoutElements from the cached geometry.
- (void)drawnBuildIfNeeded {
    if (self.drawnHost) return;

    CodaPassthroughView *host = [[CodaPassthroughView alloc] init];
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                            UIViewAutoresizingFlexibleHeight;
    self.drawnHost = host;

    // Expanded player.
    UIVisualEffectView *player = [self drawnGlassWithCornerRadius:24.0];
    [host addSubview:player];
    self.drawnExpandedPlayer = player;
    UIImageView *cover = nil;
    CodaMarqueeLabel *title = nil;
    CodaMarqueeLabel *subtitle = nil;
    UIButton *prev = nil, *play = nil, *next = nil;
    // v1.31 (user 2026-12-14): expanded player keeps ONLY
    // play/pause — no prev/next buttons. Same play-only layout
    // as the compact pill: play trailing flush with the content
    // trailing edge, texts extend into the freed space. The
    // player frame's right edge is stationary between expanded
    // and pill geometry, so play sits at the exact pill centre
    // in both states and never travels during the morph.
    // Swipe left/right still changes track.
    UIView *content = [self drawnBuildPlayerContentInGlass:player
                                              withPrevNext:NO
                                         playTrailingInset:10.0
                                                     cover:&cover
                                                     title:&title
                                                  subtitle:&subtitle
                                                      prev:&prev
                                                      play:&play
                                                      next:&next];
    self.drawnExpandedContent = content;
    self.drawnExpandedCover = cover;
    self.drawnExpandedTitle = title;
    self.drawnExpandedSubtitle = subtitle;
    self.drawnPrevButton = prev;
    self.drawnExpandedPlayButton = play;
    self.drawnNextButton = next;
    // Player gestures are window-level (drawn12, see
    // ensureDrawnWindowRecognizers) — none on the view itself.

    // Expanded tab glass: three buttons, icon + label.
    UIVisualEffectView *tabGlass = [self drawnGlassWithCornerRadius:31.0];
    [host addSubview:tabGlass];
    self.drawnTabGlass = tabGlass;
    // Selected-tab button-shaped highlight, like native: a
    // FROSTED-GLASS capsule behind the selected tab, spanning
    // most of its slot (user requirements 2026-12-14:
    // "要求和原版一样，底部选中时有一个按钮形状" and
    // "展开状态下，选中的按钮底部原版是有毛玻璃的"). Real
    // UIGlassEffect (fresh tinted instance, never the shared
    // cached effect), clipped to the 124x54 radius-27 rounded
    // rect by the glass helper's masksToBounds. Added before
    // the buttons so it sits behind icon + label, which stay
    // crisp above it; positioned by drawnLayoutElements /
    // drawnRefreshTabSelection and morphed/faded exactly like
    // the old flat wash. Appearance tint is applied by
    // drawnUpdateAppearance.
    UIVisualEffectView *highlight =
        [self drawnGlassWithCornerRadius:27.0];
    // liquidglass7: the highlight's own effect stays nil in
    // BOTH states. Rest frost = ultra-thin blur subview at
    // alpha 0.5 (half strength, 浅一点 like native; full
    // strength was 太模糊 on device). Drag = 超透明液态:
    // frost alpha 0, no tint/wash/gloss haze, rim only, so
    // icons/text/colours beneath show sharp.
    highlight.effect = nil;
    UIVisualEffectView *frost = [[UIVisualEffectView alloc]
        initWithEffect:CodaHighlightGlassEffect(NO)];
    frost.frame = highlight.bounds;
    frost.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                             UIViewAutoresizingFlexibleHeight;
    frost.alpha = kCodaHighlightRestFrostAlpha;
    frost.userInteractionEnabled = NO;
    [highlight.contentView addSubview:frost];
    self.drawnTabHighlightFrost = frost;
    highlight.contentView.backgroundColor =
        CodaHighlightWashColor(NO);
    highlight.layer.borderColor =
        CodaHighlightRestBorderColor(NO).CGColor;
    highlight.userInteractionEnabled = NO;
    // Top gloss for the press/drag liquid lens; alpha 0 at
    // rest (微毛玻璃 has no gloss), faded in on lift.
    CAGradientLayer *gloss = [CAGradientLayer layer];
    gloss.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.55].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    gloss.locations = @[@0.0, @0.55];
    gloss.opacity = 0.0;
    [highlight.contentView.layer addSublayer:gloss];
    self.drawnTabHighlightGloss = gloss;
    // liquidglass8 liquid edge layers (opacity 0 at rest,
    // driven by jelly lift while dragging): bottom inner
    // shade, chromatic fringe pair offset left/right, and
    // a gradient rim masked to a 1.5pt capsule stroke —
    // bright specular top and bottom like the native lens
    // in the comparison video, softer at the sides.
    CAGradientLayer *shade = [CAGradientLayer layer];
    shade.colors = @[
        (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.28].CGColor];
    shade.locations = @[@0.62, @1.0];
    shade.opacity = 0.0;
    [highlight.contentView.layer addSublayer:shade];
    self.drawnTabHighlightBottomShade = shade;
    CAShapeLayer *fringeL = [CAShapeLayer layer];
    fringeL.fillColor = [UIColor clearColor].CGColor;
    fringeL.strokeColor =
        [UIColor colorWithRed:1.0 green:0.25 blue:0.25
                        alpha:0.55].CGColor;
    fringeL.lineWidth = 2.0;
    fringeL.opacity = 0.0;
    [highlight.contentView.layer addSublayer:fringeL];
    self.drawnTabHighlightFringeL = fringeL;
    CAShapeLayer *fringeR = [CAShapeLayer layer];
    fringeR.fillColor = [UIColor clearColor].CGColor;
    fringeR.strokeColor =
        [UIColor colorWithRed:0.25 green:0.45 blue:1.0
                        alpha:0.55].CGColor;
    fringeR.lineWidth = 2.0;
    fringeR.opacity = 0.0;
    [highlight.contentView.layer addSublayer:fringeR];
    self.drawnTabHighlightFringeR = fringeR;
    CAGradientLayer *rim = [CAGradientLayer layer];
    rim.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.55].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.65].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.95].CGColor];
    rim.locations = @[@0.0, @0.35, @0.75, @1.0];
    rim.opacity = 0.0;
    CAShapeLayer *rimMask = [CAShapeLayer layer];
    rimMask.fillColor = [UIColor clearColor].CGColor;
    rimMask.strokeColor = [UIColor whiteColor].CGColor;
    rimMask.lineWidth = 2.0;
    rim.mask = rimMask;
    [highlight.contentView.layer addSublayer:rim];
    self.drawnTabHighlightRim = rim;
    self.drawnTabHighlightRimMask = rimMask;
    // liquidglass12 refraction bevels: bright band just
    // inside the top edge + bright refraction band at the
    // bottom edge + inner bevel stroke, so the pill reads
    // as one solid liquid-glass lens with a refracting
    // edge, not an outline. Opacity 0 at rest.
    CAGradientLayer *topBevel = [CAGradientLayer layer];
    topBevel.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.65].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    topBevel.locations = @[@0.0, @0.22];
    topBevel.opacity = 0.0;
    [highlight.contentView.layer addSublayer:topBevel];
    self.drawnTabHighlightTopBevel = topBevel;
    CAGradientLayer *bottomRefr = [CAGradientLayer layer];
    bottomRefr.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.60].CGColor];
    bottomRefr.locations = @[@0.78, @1.0];
    bottomRefr.opacity = 0.0;
    [highlight.contentView.layer addSublayer:bottomRefr];
    self.drawnTabHighlightBottomRefraction = bottomRefr;
    CAShapeLayer *innerBevel = [CAShapeLayer layer];
    innerBevel.fillColor = [UIColor clearColor].CGColor;
    innerBevel.strokeColor =
        [UIColor colorWithWhite:1.0 alpha:0.40].CGColor;
    innerBevel.lineWidth = 1.0;
    innerBevel.opacity = 0.0;
    [highlight.contentView.layer addSublayer:innerBevel];
    self.drawnTabHighlightInnerBevel = innerBevel;
    CAGradientLayer *band = [CAGradientLayer layer];
    band.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.55].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.10].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.50].CGColor];
    band.locations = @[@0.0, @0.30, @0.70, @1.0];
    band.opacity = 0.0;
    CAShapeLayer *bandMask = [CAShapeLayer layer];
    bandMask.fillColor = [UIColor clearColor].CGColor;
    bandMask.strokeColor = [UIColor whiteColor].CGColor;
    bandMask.lineWidth = 8.0;
    band.mask = bandMask;
    [highlight.contentView.layer addSublayer:band];
    self.drawnTabHighlightBand = band;
    self.drawnTabHighlightBandMask = bandMask;
    CAShapeLayer *edgeDark = [CAShapeLayer layer];
    edgeDark.fillColor = [UIColor clearColor].CGColor;
    edgeDark.strokeColor =
        [UIColor colorWithWhite:0.0 alpha:0.18].CGColor;
    edgeDark.lineWidth = 1.0;
    edgeDark.opacity = 0.0;
    [highlight.contentView.layer addSublayer:edgeDark];
    self.drawnTabHighlightEdgeDark = edgeDark;
    CAShapeLayer *edgeLight = [CAShapeLayer layer];
    edgeLight.fillColor = [UIColor clearColor].CGColor;
    edgeLight.strokeColor =
        [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    edgeLight.lineWidth = 1.0;
    edgeLight.opacity = 0.0;
    [highlight.contentView.layer addSublayer:edgeLight];
    self.drawnTabHighlightEdgeLight = edgeLight;
    // liquidglass15: no implicit animations on any
    // highlight sublayer ever (see UpdateEdgeLayers).
    for (CALayer *sub in highlight.contentView.layer.sublayers) {
        sub.actions = @{@"frame": [NSNull null],
                        @"bounds": [NSNull null],
                        @"position": [NSNull null],
                        @"opacity": [NSNull null],
                        @"path": [NSNull null],
                        @"cornerRadius": [NSNull null],
                        @"backgroundColor": [NSNull null]};
    }
    [tabGlass.contentView addSubview:highlight];
    self.drawnTabHighlight = highlight;
    self.drawnTabButtons = [NSMutableArray array];
    self.drawnTabIcons = [NSMutableArray array];
    self.drawnTabLabels = [NSMutableArray array];
    NSArray<NSString *> *names = @[@"推荐", @"探索", @"音乐库"];
    NSMutableArray<NSString *> *iconSources = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        // liquidglass13: Custom, not System — iOS 26 system
        // buttons paint a grey capsule highlight background
        // while pressed; during press-drag that capsule
        // stayed behind at the pressed tab like a trailing
        // shadow/ghost while the lens pill moved away
        // (user video 2026-12-14 "拖动的时候还是有一个
        // 阴影会移出来"). Icon/label are subviews, touch
        // events identical.
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.adjustsImageWhenHighlighted = NO;
        button.tag = 2000 + i;
        [button addTarget:self action:@selector(drawnTabButtonTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        // v1.31 press-and-slide: touch-down lifts the highlight
        // pill (liquid-glass press), the pan below drags it.
        [button addTarget:self action:@selector(drawnTabTouchDown:withEvent:)
            forControlEvents:UIControlEventTouchDown];
        [button addTarget:self action:@selector(drawnTabTouchCancelled:)
            forControlEvents:UIControlEventTouchCancel |
                             UIControlEventTouchUpOutside];
        [tabGlass.contentView addSubview:button];
        [self.drawnTabButtons addObject:button];

        UIImageView *icon = [[UIImageView alloc] init];
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        NSString *source = nil;
        icon.image = [self drawnTabIconAtIndex:i source:&source];
        [iconSources addObject:source ?: @"?"];
        [button addSubview:icon];
        [self.drawnTabIcons addObject:icon];

        UILabel *label = [[UILabel alloc] init];
        label.text = names[(NSUInteger)i];
        // Native tab label measured from the 3x comparison
        // screenshots: two-character glyphs span 18.7x9pt
        // (ours at 12.5pt spanned 23.7x11.3pt) = 10pt
        // semibold, matching Coda's own TabBarItemLabel
        // titleSize 10 / semibold.
        label.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        [button addSubview:label];
        [self.drawnTabLabels addObject:label];
    }
    [self diagLog:@"FG DRAWN icons %@/%@/%@",
        iconSources[0], iconSources[1], iconSources[2]];
    // v1.31: press-and-slide liquid glass on the expanded tab
    // bar. Pan lives on the tab glass; cancelsTouchesInView
    // (pan default) cancels the button touch once the drag
    // begins, so TouchUpInside never double-fires — release
    // selection is handled in drawnTabDragPan:. Quick taps
    // never begin the pan and keep the exact v1.30 behaviour.
    UIPanGestureRecognizer *tabDrag = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(drawnTabDragPan:)];
    tabDrag.maximumNumberOfTouches = 1;
    [tabGlass addGestureRecognizer:tabDrag];
    self.drawnTabDragPan = tabDrag;
    // v2.4 privatelens: probe once when the scroll-collapse
    // host is built; summary is re-logged at every lift so
    // turning the diagnostic log on later still captures it.
    [self drawnLensProbeIfNeeded];

    // Collapsed capsule (left) + compact pill (right).
    UIVisualEffectView *capsule = [self drawnGlassWithCornerRadius:24.0];
    [host addSubview:capsule];
    self.drawnCapsule = capsule;
    UIButton *capsuleButton = [UIButton buttonWithType:UIButtonTypeSystem];
    capsuleButton.frame = capsule.bounds;
    capsuleButton.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                     UIViewAutoresizingFlexibleHeight;
    [capsuleButton addTarget:self action:@selector(drawnCapsuleTapped:)
        forControlEvents:UIControlEventTouchUpInside];
    [capsule.contentView addSubview:capsuleButton];
    self.drawnCapsuleButton = capsuleButton;
    UIImageView *capsuleIcon = [[UIImageView alloc] init];
    capsuleIcon.contentMode = UIViewContentModeScaleAspectFit;
    capsuleIcon.userInteractionEnabled = NO;
    [capsuleButton addSubview:capsuleIcon];
    self.drawnCapsuleIcon = capsuleIcon;

    UIVisualEffectView *pill = [self drawnGlassWithCornerRadius:24.0];
    [host addSubview:pill];
    self.drawnPill = pill;
    cover = nil; title = nil; subtitle = nil; play = nil;
    content = [self drawnBuildPlayerContentInGlass:pill
                                      withPrevNext:NO
                                 playTrailingInset:0.0
                                             cover:&cover
                                             title:&title
                                          subtitle:&subtitle
                                              prev:NULL
                                              play:&play
                                              next:NULL];
    self.drawnPillContent = content;
    self.drawnPillCover = cover;
    self.drawnPillTitle = title;
    self.drawnPillSubtitle = subtitle;
    self.drawnPillPlayButton = play;
    // (window-level gestures, see above)
}

/// Place every element at its geometry frame and lay out the tab
/// buttons / capsule icon inside their glasses. Skipped while a
/// collapse/expand animation is in flight (it owns the frames).
- (void)drawnLayoutElements {
    if (!self.drawnHost || self.drawnAnimating) return;
    self.drawnExpandedPlayer.frame = self.drawnPlayerFrame;
    self.drawnTabGlass.frame = self.drawnTabFrame;
    self.drawnCapsule.frame = self.drawnCapsuleFrame;
    self.drawnPill.frame = self.drawnPillFrame;

    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    // Native item centres are 120pt apart on the 378pt glass
    // (screen x 90/210/330), i.e. each outer centre sits 6pt
    // inboard of its third; buttons are 130pt wide (tabW+4)
    // and overlap slightly, exactly like the native
    // _UITabButton frames. Icons render at intrinsic image
    // size (house 33x28, safari/library 27x27) — forcing a
    // 32x32 frame inflated safari/library glyphs by ~19%.
    CGFloat buttonW = tabW + 4.0;
    for (NSInteger i = 0; i < (NSInteger)self.drawnTabButtons.count; i++) {
        CGFloat centerX = tabW * ((CGFloat)i + 0.5) -
            ((CGFloat)i - 1.0) * 6.0;
        UIButton *button = self.drawnTabButtons[(NSUInteger)i];
        button.frame = CGRectMake(centerX - buttonW / 2.0, 0,
                                  buttonW, tabH);
        // liquidglass7: while dragging, icons/labels live in
        // the host above the pill; layout must not write
        // button-space frames into them.
        if (!self.drawnTabIconsLifted) {
            UIImageView *icon = self.drawnTabIcons[(NSUInteger)i];
            icon.frame = [self drawnIconFrameForIndex:i
                image:icon.image
                center:CGPointMake(buttonW / 2.0,
                                   kDrawnTabIconCenterY)];
            UILabel *label = self.drawnTabLabels[(NSUInteger)i];
            label.frame = CGRectMake(0,
                kDrawnTabLabelCenterY - kDrawnTabLabelHeight / 2.0,
                buttonW, kDrawnTabLabelHeight);
        }
    }
    // Selected highlight measured native: 124x54pt
    // (tabW-2 x tabH-8), centred on the selected item centre,
    // radius 27 — not the old 116pt slot-minus-10 width.
    NSInteger sel = self.tabBarController ?
        self.tabBarController.selectedIndex : 0;
    if (sel < 0 || sel > 2) sel = 0;
    CGFloat selCenterX = tabW * ((CGFloat)sel + 0.5) -
        ((CGFloat)sel - 1.0) * 6.0;
    if (!self.drawnTabDragging) {
        self.drawnTabHighlight.frame =
            CGRectMake(selCenterX - (tabW - 2.0) / 2.0, 4.0,
                       tabW - 2.0, tabH - 8.0);
        self.drawnTabHighlight.layer.cornerRadius = 27.0;
    }
    self.drawnCapsuleButton.frame = self.drawnCapsule.bounds;
    CGFloat capW = self.drawnCapsuleFrame.size.width;
    CGFloat capH = self.drawnCapsuleFrame.size.height;
    self.drawnCapsuleIcon.frame =
        [self drawnIconFrameForIndex:sel image:self.drawnCapsuleIcon.image
            center:CGPointMake(capW / 2.0, capH / 2.0)];
    // Restore the settled morph endpoint: layout above writes
    // expanded frames for every element, and a stale expanded
    // tab-glass frame surviving while collapsed is exactly the
    // first-frame jump the user filmed on expand. After this,
    // hidden elements sit at their morph rects, ready to
    // animate from the correct start frame.
    [self drawnApplyMorphProgress:self.drawnMorphProgress];
}

/// Resolve the interface style the drawn bar should wear.
/// Root cause of the whitish glass (user screenshot
/// 2026-12-14, light mode over a dark album page): the drawn
/// host sits on the WINDOW and inherits its light traits, so
/// UIGlassEffect renders light and labelColor renders black.
    /// The native bar stays dark because Coda's detail pages set
    /// a dark colour scheme locally (artwork background verdict)
    /// and iOS 26 chrome adapts to the page. Mirror that verdict:
    /// if any page-side source (current scroll view, hidden
    /// native accessory, native tab bar) resolves Dark while the
    /// window is Light, the page is dark; a dark window is dark;
    /// otherwise light. Safari style is untouched (separate host,
    /// no override applied there).
- (UIUserInterfaceStyle)drawnResolveAppearanceStyle:(NSString **)outDetail {
    // Bound to the Safari player logic: same inputs, same
    // shared current verdict — never a drawn-only resolve.
    return [self safariResolveAppearanceStyle:outDetail];
}

/// Apply the resolved style to the drawn host (glass + dynamic
/// colours follow the override) and set explicit foreground
/// colours like native: white over dark glass, dark over light
/// glass, selected tab Coda red, capsule icon red. Change-only:
/// no work and no log unless the style actually flips.
- (void)drawnUpdateAppearance {
    if (![self isPortraitInterface]) return;
    if (!self.drawnHost) return;
    [self updateSharedBarAppearance];
}

- (void)applyDrawnAppearanceStyle:(UIUserInterfaceStyle)style
                           detail:(NSString *)detail {
    BOOL changed = self.drawnHost.overrideUserInterfaceStyle != style;
    self.drawnAppearanceStyle = style;
    self.drawnHost.overrideUserInterfaceStyle = style;
    BOOL dark = (style == UIUserInterfaceStyleDark);
    UIColor *primary = dark ? [UIColor whiteColor]
                            : [UIColor blackColor];
    UIColor *secondary = dark ?
        [UIColor colorWithWhite:1.0 alpha:0.65] :
        [UIColor colorWithWhite:0.0 alpha:0.55];
    self.drawnExpandedTitle.textColor = primary;
    self.drawnPillTitle.textColor = primary;
    self.drawnExpandedSubtitle.textColor = secondary;
    self.drawnPillSubtitle.textColor = secondary;
    self.drawnPrevButton.tintColor = primary;
    self.drawnExpandedPlayButton.tintColor = primary;
    self.drawnNextButton.tintColor = primary;
    self.drawnPillPlayButton.tintColor = primary;
    // Border CGColor does not re-resolve on trait change; refresh.
    UITraitCollection *traits =
        [UITraitCollection traitCollectionWithUserInterfaceStyle:style];
    CGColorRef border = [[UIColor separatorColor]
        resolvedColorWithTraitCollection:traits].CGColor;
    if (changed) {
        // Fresh material instances so glass flips atomically
        // with foregrounds dark->light as well as light->dark.
        self.drawnExpandedPlayer.effect = CodaFreshGlassEffect();
        self.drawnTabGlass.effect = CodaFreshGlassEffect();
        self.drawnCapsule.effect = CodaFreshGlassEffect();
        self.drawnPill.effect = CodaFreshGlassEffect();
        if (!self.drawnTabDragLifted)
            self.drawnTabHighlightFrost.effect =
                CodaHighlightGlassEffect(dark);
    }
    self.drawnExpandedPlayer.layer.borderColor = border;
    self.drawnTabGlass.layer.borderColor = border;
    self.drawnCapsule.layer.borderColor = border;
    self.drawnPill.layer.borderColor = border;
    if (!self.drawnTabDragLifted)
        self.drawnTabHighlight.layer.borderColor =
            CodaHighlightRestBorderColor(dark).CGColor;
    // Selected highlight frosted glass: dark-tinted glass over
    // dark pages, light-tinted glass over light pages, with a
    // whisper of wash in the content view so the button shape
    // reads clearly in both appearances (native look). Fresh
    // effect instance per appearance flip — never tint the
    // shared cached glass effect.
    if (!changed) {
        // Same shared verdict: foregrounds/borders above
        // re-asserted, highlight state untouched.
    } else if (self.drawnTabDragLifted) {
        // Mid press-drag: stay 超透明 rim-only; the settle
        // restores the at-rest frost for the new appearance.
        self.drawnTabHighlight.effect = nil;
        self.drawnTabHighlightFrost.hidden = YES;
        self.drawnTabHighlightFrost.alpha = 0.0;
        self.drawnTabHighlight.contentView.backgroundColor =
            CodaHighlightDragBodyColor(dark);
        [self diagLog:@"FG DRAWN highlight drag "
            "style=liquid-lens-band noshadow mag=1.08 body=%@ dark=%d "
            "src=appearance",
            dark ? @"black0.03" : @"white0.04", (int)dark];
    } else {
        self.drawnTabHighlight.effect = nil;
        self.drawnTabHighlightFrost.hidden = NO;
        self.drawnTabHighlightFrost.alpha =
            kCodaHighlightRestFrostAlpha;
        self.drawnTabHighlight.contentView.backgroundColor =
            CodaHighlightWashColor(dark);
        [self diagLog:@"FG DRAWN highlight rest "
            "style=thin-blur-055 wash=%@ dark=%d "
            "src=appearance",
            dark ? @"white0.01" : @"black0.01", (int)dark];
    }
    [self drawnRefreshTabSelection];
    if (changed)
        [self diagLog:@"FG DRAWN appearance %@ %@",
            dark ? @"dark" : @"light", detail ?: @""];
}

/// Selected-tab highlight + capsule icon. Selected is Coda red
/// (Theme.accent #EC4949 from the official source — NOT the
/// window tint, which rendered the capsule icon blue on device
/// 2026-12-14; the global accentColor is left alone so Safari
/// style is unchanged), unselected grey. Icons are re-read via
/// drawnTabIconAtIndex (template rendering) so a late-appearing
/// native item image replaces the fallback without losing the
/// tint.
- (void)drawnRefreshTabSelection {
    UITabBarController *tabs = self.tabBarController;
    if (!tabs || !self.drawnHost) return;
    NSInteger selected = tabs.selectedIndex;
    UIColor *accent = [UIColor colorWithRed:0.925 green:0.286
                                       blue:0.286 alpha:1.0];
    // Unselected follows native: label colour — black/dark in
    // light mode, white in dark mode (comparison screenshots
    // 2026-12-14: secondary grey was visibly wrong). The drawn
    // host's overrideUserInterfaceStyle makes labelColor
    // resolve for the page appearance in both modes.
    UIColor *grey = (self.sharedAppearanceStyle !=
        UIUserInterfaceStyleUnspecified ? self.sharedAppearanceStyle
        : self.drawnAppearanceStyle) == UIUserInterfaceStyleDark
        ? [UIColor whiteColor] : [UIColor blackColor];
    for (NSInteger i = 0; i < (NSInteger)self.drawnTabButtons.count; i++) {
        // v1.31: while press-dragging, the drag owns the live
        // red tint (nearest tab under the pill).
        BOOL isSelected = self.drawnTabDragging
            ? (i == self.drawnTabDragNearest) : (i == selected);
        UIImageView *icon = self.drawnTabIcons[(NSUInteger)i];
        UIImage *tabIcon = [self drawnTabIconAtIndex:i source:NULL];
        if (tabIcon) icon.image = tabIcon;
        // Keep the frame at the (possibly newly arrived)
        // image's intrinsic size, centred on the native
        // item centre, without disturbing the highlight slide.
        if (!self.drawnAnimating && !self.drawnTabIconsLifted &&
            icon.image && self.drawnTabFrame.size.width > 0) {
            CGFloat buttonW = self.drawnTabFrame.size.width / 3.0 + 4.0;
            icon.frame = [self drawnIconFrameForIndex:i image:icon.image
                center:CGPointMake(buttonW / 2.0, kDrawnTabIconCenterY)];
        }
        icon.tintColor = isSelected ? accent : grey;
        self.drawnTabLabels[(NSUInteger)i].textColor = isSelected ? accent : grey;
    }
    if (selected >= 0 && selected < 3) {
        UIImage *icon = [self drawnTabIconAtIndex:selected source:NULL];
        if (icon) self.drawnCapsuleIcon.image = icon;
        if (!self.drawnAnimating && self.drawnCapsuleIcon.image &&
            self.drawnCapsuleFrame.size.width > 0) {
            self.drawnCapsuleIcon.frame =
                [self drawnIconFrameForIndex:selected
                                       image:self.drawnCapsuleIcon.image
                                      center:CGPointMake(
                    self.drawnCapsuleFrame.size.width / 2.0,
                    self.drawnCapsuleFrame.size.height / 2.0)];
        }
        self.drawnCapsuleIcon.tintColor = accent;
        // Move the button-shaped highlight to the selected slot.
        CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
        CGFloat tabH = self.drawnTabFrame.size.height;
        if (tabW > 0 && tabH > 0 && self.drawnTabHighlight &&
            !self.drawnAnimating && !self.drawnCollapsed &&
            !self.drawnTabDragging) {
            CGFloat selCenterX = tabW * ((CGFloat)selected + 0.5) -
                ((CGFloat)selected - 1.0) * 6.0;
            CGRect target = CGRectMake(
                selCenterX - (tabW - 2.0) / 2.0, 4.0,
                tabW - 2.0, tabH - 8.0);
            if (!CGRectEqualToRect(self.drawnTabHighlight.frame,
                                   target)) {
                if (self.drawnHost.window &&
                    !CGRectIsEmpty(self.drawnTabHighlight.frame) &&
                    !self.drawnAnimating) {
                    [UIView animateWithDuration:0.25
                                          delay:0
                                        options:UIViewAnimationOptionCurveEaseInOut |
                                                UIViewAnimationOptionBeginFromCurrentState
                                     animations:^{
                        self.drawnTabHighlight.frame = target;
                    } completion:nil];
                } else {
                    self.drawnTabHighlight.frame = target;
                }
            }
        }
    }
}

/// Morph helpers. Progress p: 0 = expanded, 1 = collapsed.
/// The spring may overshoot slightly past either end in
/// VELOCITY terms, but geometry NEVER extrapolates past the
/// start/end rects (user video 2026-12-14: on expand the tab
/// bar first appeared higher, then dropped into place).
/// Every frame interpolates strictly between the capsule rect
/// and the final expanded rect, both directions.
static CGFloat CodaDrawnClamp01(CGFloat v) {
    return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);
}
static CGFloat CodaDrawnSmoothStep(CGFloat edge0, CGFloat edge1, CGFloat v) {
    CGFloat t = CodaDrawnClamp01((v - edge0) / (edge1 - edge0));
    return t * t * (3.0 - 2.0 * t);
}
static CGFloat CodaDrawnLerp(CGFloat a, CGFloat b, CGFloat t) {
    return a + (b - a) * t;
}
static CGRect CodaDrawnLerpRect(CGRect a, CGRect b, CGFloat t) {
    return CGRectMake(CodaDrawnLerp(a.origin.x, b.origin.x, t),
                      CodaDrawnLerp(a.origin.y, b.origin.y, t),
                      MAX(1.0, CodaDrawnLerp(a.size.width, b.size.width, t)),
                      MAX(1.0, CodaDrawnLerp(a.size.height, b.size.height, t)));
}

/// Anchored ease-out morph curve. Collapse uses
/// f(u) = 1-(1-u)^k over the remaining progress range;
/// expand mirrors it. Anchoring at the last retarget point
/// means reversing mid-flight remaps only the remaining
/// range, so the presentation value never jumps. Endpoints
/// are exact (0/1), derivative reaches 0 at the landing end,
/// and there is no overshoot.
- (CGFloat)drawnAnchoredProgressForProgress:(CGFloat)pc
                                   exponent:(CGFloat)k
                                anchorValue:(CGFloat)rawAnchorValue {
    if (pc <= 0.0) return 0.0;
    if (pc >= 1.0) return 1.0;
    CGFloat anchorP = CodaDrawnClamp01(self.drawnTabCurveAnchorProgress);
    CGFloat anchorV = CodaDrawnClamp01(rawAnchorValue);
    if (self.drawnMorphTarget > 0.5) {
        // Collapsing toward 1.
        if (pc <= anchorP) {
            if (anchorP <= 0.0) return anchorV;
            return anchorV * pow(pc / anchorP, k);
        }
        CGFloat u = (pc - anchorP) / (1.0 - anchorP);
        return anchorV + (1.0 - anchorV) * (1.0 - pow(1.0 - u, k));
    }
    // Expanding toward 0 (mirror curve).
    if (pc >= anchorP) {
        if (anchorP >= 1.0) return anchorV;
        return anchorV + (1.0 - anchorV) *
            (1.0 - pow((1.0 - pc) / (1.0 - anchorP), k));
    }
    if (anchorP <= 0.0) return anchorV;
    return anchorV * pow(pc / anchorP, k);
}

/// Left-button (tab glass + internals) morph progress. The
/// user still found the left button slow on collapse in
/// drawn7 (pc^0.82 internals, glass frame at pc), so the
/// whole left surface runs ahead of the player frame on an
/// anchored ease-out curve (k=1.9: pc 0.25 -> 0.42,
/// 0.5 -> 0.73, 0.75 -> 0.93), mirrored on expand so the
/// capsule also opens promptly.
- (CGFloat)drawnTabProgressForProgress:(CGFloat)pc {
    return [self drawnAnchoredProgressForProgress:pc
                                         exponent:1.9
                                      anchorValue:
        self.drawnTabCurveAnchorValue];
}

/// Player-content (transport/texts) morph progress. The play
/// button must travel directly and promptly to its final
/// pill position (user 2026-12-14: "收缩时播放键还是没有
/// 马上去到正确位置", then "播放器中间的歌名栏长度变化
/// 不够快"), so content reflow runs on a strong anchored
/// ease-out (k=3.4: pc 0.1 -> 0.30, 0.25 -> 0.62,
/// 0.5 -> 0.91, 0.75 -> 0.99), mirrored on expand. The
/// player frame's right edge is stationary between expanded
/// and pill geometry, so completing the trailing/width
/// reflow early puts play on its final screen position
/// early and keeps it there — no lag, drift, or late settle.
- (CGFloat)drawnTransportProgressForProgress:(CGFloat)pc {
    return [self drawnAnchoredProgressForProgress:pc
                                         exponent:3.4
                                      anchorValue:
        self.drawnTransportCurveAnchorValue];
}

/// Apply one morph frame at progress p. This is the whole
/// native-style transition in one place:
///   - tab glass frame shrinks toward the capsule rect while
///     its icons/labels converge on the capsule centre,
///     unselected icons and all labels fade, and the selected
///     highlight morphs into the capsule inset;
///   - the expanded player frame sinks/narrows into the
///     inline pill frame, prev/next fade+shrink early (their
///     layout widths collapse so cover/title/play reflow
///     continuously into the exact pill layout);
///   - exactly ONE glass per element is visible at every
///     progress point: the morphing expanded player / tab
///     glass stay fully opaque until progress reaches 1,
///     where the pill / capsule (identical frame, identical
///     icon) swap in with no crossfade. The old end crossfade
///     showed both glasses at once at different frames —
///     the double-border / double-icon ghost the user filmed
///     on collapse (2026-12-14).
/// Expand is the exact reverse. No crossfade-only swap, no
/// jump cuts: every frame is a function of p alone, so
/// reversing mid-animation is seamless.
- (void)drawnApplyMorphProgress:(CGFloat)p {
    if (!self.drawnHost) return;
    CGFloat pc = CodaDrawnClamp01(p);

    // Single-surface rule (ghost fix): replacement glasses
    // exist only at the settled collapsed endpoint. During
    // the morph the expanded player and tab glass are the
    // only visible surfaces, so no second border or second
    // selected icon can ever show through.
    self.drawnExpandedPlayer.hidden = (pc >= 1.0);
    self.drawnTabGlass.hidden = (pc >= 1.0);
    self.drawnCapsule.hidden = (pc < 1.0);
    self.drawnPill.hidden = (pc < 1.0);

    // Frames + corner radii. Clamped progress only: the tab
    // glass morphs directly capsule rect <-> final expanded
    // rect with no overshoot above/below either end, so there
    // is no higher-then-drop on expand and no jump on collapse.
    self.drawnExpandedPlayer.frame =
        CodaDrawnLerpRect(self.drawnPlayerFrame, self.drawnPillFrame, pc);
    // Left surface on its own faster curve (see
    // drawnTabProgressForProgress:); player stays on pc.
    CGFloat tabP = [self drawnTabProgressForProgress:pc];
    self.drawnTabGlass.frame =
        CodaDrawnLerpRect(self.drawnTabFrame, self.drawnCapsuleFrame, tabP);
    self.drawnCapsule.frame = self.drawnCapsuleFrame;
    self.drawnPill.frame = self.drawnPillFrame;
    self.drawnExpandedPlayer.layer.cornerRadius = 24.0;
    self.drawnPill.layer.cornerRadius = 24.0;
    self.drawnCapsule.layer.cornerRadius = 24.0;
    self.drawnTabGlass.layer.cornerRadius =
        CodaDrawnLerp(31.0, 24.0, tabP);

    // No glass crossfade at all: alphas stay 1 and the
    // endpoint swap happens at identical frames, so total
    // opacity is constant and no ghost edge appears.
    self.drawnExpandedPlayer.alpha = 1.0;
    self.drawnPill.alpha = 1.0;
    self.drawnTabGlass.alpha = 1.0;
    self.drawnCapsule.alpha = 1.0;

    // No scale transforms on the glasses: a transform settle
    // reads as the bar dropping into place (user video
    // 2026-12-14). Position comes from the clamped frame lerp
    // alone; crossfades happen at identical frames.
    self.drawnCapsule.transform = CGAffineTransformIdentity;
    self.drawnPill.transform = CGAffineTransformIdentity;
    self.drawnExpandedPlayer.transform = CGAffineTransformIdentity;
    self.drawnTabGlass.transform = CGAffineTransformIdentity;

    // Interaction follows the single visible surface.
    self.drawnExpandedPlayer.userInteractionEnabled = (pc < 0.86);
    self.drawnPill.userInteractionEnabled = (pc >= 1.0);
    self.drawnTabGlass.userInteractionEnabled = (pc < 0.5);
    self.drawnCapsule.userInteractionEnabled = (pc >= 1.0);

    // Play/pause only in BOTH states (v1.31): expanded player
    // and pill share the content layout (cover, texts, play
    // right; expanded play 10pt left of flush at rest), and
    // the frame's right edge is stationary, so play only
    // travels that 10pt during the
    // morph and there are no prev/next buttons to fade, shrink
    // or ghost. Only the frame narrows from the left; texts
    // reflow with it. Synchronous layout every morph frame so
    // content tracks the frame exactly, no late settle.
    // Expanded play sits 10pt left of flush at rest; ease its
    // trailing constant to 0 across the morph so its centre
    // travels smoothly onto the pill play centre (flush) and
    // the endpoint swap has no 10pt jump either direction.
    if (self.drawnExpandedPlayTrailingConstraint) {
        self.drawnExpandedPlayTrailingConstraint.constant =
            -10.0 * (1.0 - CodaDrawnClamp01(pc));
    }
    [self.drawnExpandedPlayer layoutIfNeeded];

    // Tab internals converge on the capsule centre in SCREEN
    // space, driven by the SAME progress as the glass/player
    // frame lerp (converge == pc): the selected icon, the
    // highlight, the tab glass edge, and the pill all land
    // together at pc=1. The old converge curve finished at
    // pc=0.88 while the glass kept shrinking to pc=1, so the
    // left button looked slow and its edge ghosted against
    // the capsule (user video 2026-12-14). Labels, unselected
    // icons, and the highlight finish fading well before the
    // endpoint, leaving only the selected icon in the single
    // morphing glass — no duplicate icon, no double border.
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGRect glassBounds = self.drawnTabGlass.bounds;
    // Internals converge on the same faster left-surface
    // curve as the glass frame (tabP, anchored k=1.9):
    // icon, highlight, glass edge all move together and land
    // with the pill at the endpoint — drawn7's pc^0.82
    // internals with the frame at pc still felt slow on the
    // left (user 2026-12-14). Anchoring keeps reversal
    // seamless and no second surface ever shows.
    CGFloat converge = tabP;
    CGFloat labelAlpha = 1.0 - CodaDrawnSmoothStep(0.0, 0.35, pc);
    CGFloat unselectedAlpha =
        1.0 - CodaDrawnSmoothStep(0.05, 0.45, pc);
    NSInteger selected = self.tabBarController ?
        self.tabBarController.selectedIndex : 0;
    if (selected < 0 || selected > 2) selected = 0;
    CGFloat capsuleCenterX = CGRectGetMidX(self.drawnCapsuleFrame);
    CGFloat capsuleCenterY = CGRectGetMidY(self.drawnCapsuleFrame);
    for (NSInteger i = 0; i < (NSInteger)self.drawnTabButtons.count; i++) {
        BOOL isSelected = (i == selected);
        CGFloat slotCenterX = CGRectGetMinX(self.drawnTabFrame) +
            tabW * ((CGFloat)i + 0.5) - ((CGFloat)i - 1.0) * 6.0;
        CGFloat centerX = CodaDrawnLerp(slotCenterX,
            capsuleCenterX, converge) -
            CGRectGetMinX(self.drawnTabGlass.frame);
        UIButton *button = self.drawnTabButtons[(NSUInteger)i];
        CGFloat buttonW = CodaDrawnLerp(tabW + 4.0,
            self.drawnCapsuleFrame.size.width, converge);
        button.frame = CGRectMake(centerX - buttonW / 2.0, 0,
                                  buttonW, glassBounds.size.height);
        UIImageView *icon = self.drawnTabIcons[(NSUInteger)i];
        if (self.drawnTabIconsLifted) continue;
        CGFloat iconCenterY = CodaDrawnLerp(
            CGRectGetMinY(self.drawnTabFrame) + kDrawnTabIconCenterY,
            capsuleCenterY, converge) -
            CGRectGetMinY(self.drawnTabGlass.frame);
        icon.frame = [self drawnIconFrameForIndex:i image:icon.image
            center:CGPointMake(buttonW / 2.0, iconCenterY)];
        icon.alpha = isSelected ? 1.0 : unselectedAlpha;
        CGFloat iconScale = isSelected ? 1.0 :
            CodaDrawnLerp(1.0, 0.72, converge);
        icon.transform = CGAffineTransformMakeScale(iconScale, iconScale);
        UILabel *label = self.drawnTabLabels[(NSUInteger)i];
        CGFloat labelCenterY = CodaDrawnLerp(
            CGRectGetMinY(self.drawnTabFrame) + kDrawnTabLabelCenterY,
            capsuleCenterY + 18.0, converge) -
            CGRectGetMinY(self.drawnTabGlass.frame);
        label.frame = CGRectMake(0,
            labelCenterY - kDrawnTabLabelHeight / 2.0,
            buttonW, kDrawnTabLabelHeight);
        label.alpha = labelAlpha;
    }
    CGFloat highlightCenterX = CodaDrawnLerp(
        CGRectGetMinX(self.drawnTabFrame) +
            tabW * (selected + 0.5) - ((CGFloat)selected - 1.0) * 6.0,
        capsuleCenterX, converge) -
        CGRectGetMinX(self.drawnTabGlass.frame);
    CGFloat highlightCenterY = CodaDrawnLerp(
        CGRectGetMidY(self.drawnTabFrame), capsuleCenterY, converge) -
        CGRectGetMinY(self.drawnTabGlass.frame);
    CGFloat highlightW = CodaDrawnLerp(tabW - 2.0,
        self.drawnCapsuleFrame.size.width - 8.0, converge);
    CGFloat highlightH = CodaDrawnLerp(tabH - 8.0,
        self.drawnCapsuleFrame.size.height - 8.0, converge);
    if (!self.drawnTabDragLifted) {
        self.drawnTabHighlight.frame = CGRectMake(
            highlightCenterX - highlightW / 2.0,
            highlightCenterY - highlightH / 2.0, highlightW, highlightH);
        self.drawnTabHighlight.layer.cornerRadius =
            CodaDrawnLerp(27.0, 20.0, converge);
        self.drawnTabHighlight.alpha =
            1.0 - CodaDrawnSmoothStep(0.50, 0.72, pc);
    }

    CGFloat capW = self.drawnCapsuleFrame.size.width;
    CGFloat capH = self.drawnCapsuleFrame.size.height;
    self.drawnCapsuleButton.frame = self.drawnCapsule.bounds;
    self.drawnCapsuleIcon.frame =
        [self drawnIconFrameForIndex:selected
                               image:self.drawnCapsuleIcon.image
                              center:CGPointMake(capW / 2.0, capH / 2.0)];
    self.drawnCapsuleIcon.alpha = 1.0;
}

/// Advance the morph spring one display-link frame. Semi-
/// implicit integration with substeps; position and velocity
/// persist across direction flips, so interrupting the morph
/// (capsule tap mid-collapse, scroll-down mid-expand) reverses
/// from the current presentation state with no jump.
- (void)drawnUpdateMorphWithTimestamp:(CFTimeInterval)timestamp {
    if (!self.drawnAnimating || !self.drawnHost) return;
    if (self.drawnMorphLastTimestamp <= 0) {
        self.drawnMorphLastTimestamp = timestamp;
        [self drawnApplyMorphProgress:self.drawnMorphProgress];
        return;
    }
    CGFloat dt = (CGFloat)(timestamp - self.drawnMorphLastTimestamp);
    self.drawnMorphLastTimestamp = timestamp;
    if (dt <= 0) return;
    if (dt > 1.0 / 30.0) dt = 1.0 / 30.0;
    // Response ~0.31s, damping ratio ~0.97: fluid settle in
    // ~0.35-0.4s, near-critically damped so the bar lands
    // directly on its final rect with no drop/settle bounce.
    // Drawn6's omega 15.5 / 0.92 tail crept for ~0.15s at
    // the end — capsule felt slow, player hung off-position
    // then hitched into place (user 2026-12-14).
    const CGFloat omega = 20.5;
    const CGFloat stiffness = omega * omega;
    const CGFloat damping = 2.0 * 0.97 * omega;
    CGFloat x = self.drawnMorphProgress;
    CGFloat v = self.drawnMorphVelocity;
    CGFloat target = self.drawnMorphTarget;
    NSInteger steps = MAX(1, (NSInteger)ceil(dt / (1.0 / 240.0)));
    CGFloat h = dt / (CGFloat)steps;
    for (NSInteger i = 0; i < steps; i++) {
        CGFloat accel = stiffness * (target - x) - damping * v;
        v += accel * h;
        x += v * h;
    }
    self.drawnMorphProgress = x;
    self.drawnMorphVelocity = v;
    if (fabs(x - target) < 0.003 && fabs(v) < 0.8) {
        [self drawnApplyCollapsedInstantly:(target > 0.5)];
        return;
    }
    [self drawnApplyMorphProgress:x];
}

/// Show exactly one state, no animation (fresh entry, geometry
/// change, morph settle). Resets every morph-owned value.
- (void)drawnApplyCollapsedInstantly:(BOOL)collapsed {
    self.drawnCollapsed = collapsed;
    self.drawnAnimating = NO;
    self.drawnMorphProgress = collapsed ? 1.0 : 0.0;
    self.drawnMorphVelocity = 0.0;
    self.drawnMorphTarget = self.drawnMorphProgress;
    self.drawnTabCurveAnchorProgress = self.drawnMorphProgress;
    self.drawnTabCurveAnchorValue = self.drawnMorphProgress;
    self.drawnTransportCurveAnchorValue = self.drawnMorphProgress;
    self.drawnMorphLastTimestamp = 0;
    [self drawnLayoutElements];
    [self drawnApplyMorphProgress:self.drawnMorphProgress];
    self.drawnExpandedPlayer.hidden = collapsed;
    self.drawnTabGlass.hidden = collapsed;
    self.drawnCapsule.hidden = !collapsed;
    self.drawnPill.hidden = !collapsed;
}

/// Animated collapse/expand: retarget the morph spring. The
/// state flag flips immediately (actions/logic see the target
/// state); visuals follow progress on the display link.
- (void)drawnSetCollapsed:(BOOL)collapsed
                 animated:(BOOL)animated
                  trigger:(NSString *)trigger
                   offset:(CGFloat)offset {
    if (!self.drawnHost) return;
    CGFloat target = collapsed ? 1.0 : 0.0;
    if (self.drawnCollapsed == collapsed &&
        (!self.drawnAnimating || self.drawnMorphTarget == target)) return;
    [self diagLog:@"FG DRAWN %@ trigger=%@ offY=%.0f anchor=%.0f sel=%ld",
        collapsed ? @"collapse" : @"expand", trigger, offset,
        self.drawnAnchorOffset,
        (long)(self.tabBarController ? self.tabBarController.selectedIndex : -1)];
    if (!animated) {
        [self drawnApplyCollapsedInstantly:collapsed];
        return;
    }
    // Geometry must be final BEFORE the first animation frame:
    // if the window size changed since the cache, re-cache now
    // so the morph interpolates between the correct start/end
    // rects for this window, never a stale frame.
    UIWindow *window = [self hostWindow];
    if (window && self.tabBarController &&
        !CGSizeEqualToSize(self.drawnGeometryWindowSize,
                           window.bounds.size)) {
        [self drawnCacheGeometryWithTabs:self.tabBarController
                                  window:window];
    }
    if (!self.drawnAnimating) {
        // Starting from rest: progress is exactly the opposite
        // endpoint (capsule rect when expanding, expanded rect
        // when collapsing), never a stale mid value.
        self.drawnMorphProgress = collapsed ? 0.0 : 1.0;
        self.drawnMorphVelocity = 0.0;
    }
    // Anchor the left/transport curves at the current presentation
    // value BEFORE flipping direction, so a mid-flight reversal
    // remaps only the remaining range with no jump.
    CGFloat currentPC = CodaDrawnClamp01(self.drawnMorphProgress);
    CGFloat currentTabP = [self drawnTabProgressForProgress:currentPC];
    CGFloat currentTransportP =
        [self drawnTransportProgressForProgress:currentPC];
    self.drawnTabCurveAnchorProgress = currentPC;
    self.drawnTabCurveAnchorValue = currentTabP;
    self.drawnTransportCurveAnchorValue = currentTransportP;
    self.drawnCollapsed = collapsed;
    self.drawnMorphTarget = target;
    // Seed the timestamp NOW so the first display-link tick
    // advances the spring by the real dt instead of spending
    // a dead frame re-posing the start frame (slow start).
    self.drawnMorphLastTimestamp = CACurrentMediaTime();
    self.drawnAnimating = YES;
    // Pose the exact first frame: applyMorphProgress owns
    // hidden/alpha under the single-surface rule, so the
    // first rendered frame is the capsule rect (expand) /
    // expanded rect (collapse) with exactly one glass per
    // element — no initial jump, no ghost duplicate.
    [self drawnApplyMorphProgress:self.drawnMorphProgress];
    [self drawnStartDisplayLink];
}

/// Resolve the current page's main scroll view and track its
/// IDENTITY. The finder runs every tick (it returns the first
/// vertical scroller, before descending into cells, so it is
/// cheap); identity is what separates "user scrolled to the
/// top of this page" (expand) from "a new page started at its
/// top" (preserve). A candidate identity must be stable for
/// two consecutive frames before it commits, so a push/pop
/// transition frame cannot flip the state; while a change is
/// pending the caller pauses the state machine (preserve).
/// forceCommit commits immediately (fresh entry, tab switch,
/// capsule tap, foreground baseline).
/// Returns NO when there is no scroll view. outChanged reports
/// a committed identity change (navigation); outStable NO
/// means a change is pending and state must be preserved.
- (BOOL)drawnResolveScrollView:(UIScrollView **)outScroll
                        offset:(CGFloat *)outOffset
                   forceCommit:(BOOL)forceCommit
                       changed:(BOOL *)outChanged
                        stable:(BOOL *)outStable {
    if (outChanged) *outChanged = NO;
    if (outStable) *outStable = YES;
    UIScrollView *candidate = [self mainScrollViewForSelectedTab];
    UIScrollView *committed = self.drawnScrollView;
    if (candidate == committed) {
        self.drawnPendingScrollView = nil;
        self.drawnPendingScrollKnown = NO;
        self.drawnPendingScrollCount = 0;
        if (outScroll) *outScroll = candidate;
        if (outOffset) *outOffset = candidate ? candidate.contentOffset.y : 0;
        return candidate != nil;
    }
    BOOL committedGone = !committed || !committed.window;
    if (!forceCommit && !committedGone) {
        if (self.drawnPendingScrollKnown &&
            self.drawnPendingScrollView == candidate) {
            self.drawnPendingScrollCount++;
        } else {
            self.drawnPendingScrollView = candidate;
            self.drawnPendingScrollKnown = YES;
            self.drawnPendingScrollCount = 1;
        }
        if (self.drawnPendingScrollCount < 2) {
            if (outStable) *outStable = NO;
            if (outScroll) *outScroll = candidate;
            if (outOffset) *outOffset = candidate ? candidate.contentOffset.y : 0;
            return candidate != nil;
        }
    }
    self.drawnScrollView = candidate;
    self.drawnPendingScrollView = nil;
    self.drawnPendingScrollKnown = NO;
    self.drawnPendingScrollCount = 0;
    if (outChanged) *outChanged = (committed != nil);
    if (outScroll) *outScroll = candidate;
    if (outOffset) *outOffset = candidate ? candidate.contentOffset.y : 0;
    return candidate != nil;
}

/// Current offset with identity committed immediately. Used
/// by actions and fresh entry, never by the per-frame state
/// machine (which needs pending-identity preservation).
- (BOOL)drawnCurrentOffset:(CGFloat *)outOffset {
    return [self drawnResolveScrollView:NULL
                                 offset:outOffset
                            forceCommit:YES
                                changed:NULL
                                 stable:NULL];
}

/// Derive the state from the current offset with no animation.
/// FRESH STYLE ENTRY ONLY: navigation and foreground return
/// preserve the state instead (user correction 2026-12-14).
- (void)drawnDeriveStateFromOffsetWithTrigger:(NSString *)trigger {
    self.drawnCollapseSuppressed = NO;
    self.drawnSuppressCatchActive = NO;
    CGFloat offset = 0;
    if (![self drawnCurrentOffset:&offset]) {
        [self drawnLogFailure:@"derive-no-scroll"];
        [self drawnApplyCollapsedInstantly:NO];
        self.drawnAnchorOffset = 0;
        self.drawnLastOffset = 0;
        return;
    }
    self.drawnLastFailure = nil;
    BOOL collapsed = offset > kDrawnTopOffset;
    self.drawnAnchorOffset = offset;
    self.drawnLastOffset = offset;
    [self diagLog:@"FG DRAWN derive %@ trigger=%@ offY=%.0f sel=%ld",
        collapsed ? @"collapsed" : @"expanded", trigger, offset,
        (long)self.tabBarController.selectedIndex];
    [self drawnApplyCollapsedInstantly:collapsed];
}

/// Arm momentum-only collapse suppression after a capsule-tap
/// or tab-switch expand (user requirements 2026-12-14):
/// inertia already in motion at expand time must not
/// re-collapse the bar, but a finger actively sliding may
/// collapse it directly — even the same continuous drag
/// during which another finger tapped the capsule, and even
/// a finger that catches the page mid-momentum and drags.
/// While suppressed with no finger contact, the anchor
/// tracks the momentum offset; once a finger catches the
/// page the anchor freezes at the catch offset and collapse
/// is measured from it exactly like the normal rule.
/// Finger provably in contact with / dragging THIS scroll
/// view. isDragging alone is UNRELIABLE here: the user's
/// drawn6 log (2026-12-14) shows dragging=1 at capsule-tap
/// arm time with the finger OFF and the page
/// momentum-scrolling — on her iOS 27.3 beta 1 SwiftUI
/// scroll view isDragging does not mean finger-down. Her
/// drawn7 log shows the trustworthy signals: momentum reads
/// dragging=1 decel=1 tracking=0 pan=0, an active drag
/// reads decel=0 tracking=1 pan=2. But requiring
/// !isDecelerating (drawn7/8) broke the finger-catch case
/// (user report 2026-12-14 ~04:27): catching the page
/// mid-momentum and dragging did not collapse until the
/// inertia stopped and she scrolled again — the decel flag
/// lingers after the catch (and while it lingered the
/// anchor kept tracking the offset, so the drag distance
/// never accumulated). Tracking + pan state discriminate
/// on their own: momentum has tracking=0 and pan=0, so
/// either one proving contact is finger evidence, even if
/// isDecelerating still reads YES.
- (BOOL)drawnScrollFingerActivelyDragging:(UIScrollView *)scroll {
    if (!scroll) return NO;
    UIGestureRecognizerState pan = scroll.panGestureRecognizer.state;
    BOOL panActive = (pan == UIGestureRecognizerStateBegan ||
                      pan == UIGestureRecognizerStateChanged);
    return scroll.isTracking || panActive;
}

- (void)drawnArmCollapseSuppressionWithTrigger:(NSString *)trigger
                                        scroll:(UIScrollView *)scroll
                                        offset:(CGFloat)offset {
    self.drawnCollapseSuppressed = YES;
    self.drawnSuppressArmOffset = offset;
    self.drawnSuppressHoldLogged = NO;
    self.drawnSuppressCatchActive = NO;
    [self diagLog:@"FG DRAWN suppress arm trigger=%@ dragging=%d decel=%d tracking=%d pan=%ld finger=%d offY=%.0f",
        trigger, (int)(scroll && scroll.isDragging),
        (int)(scroll && scroll.isDecelerating),
        (int)(scroll && scroll.isTracking),
        (long)(scroll ? scroll.panGestureRecognizer.state : -1),
        (int)[self drawnScrollFingerActivelyDragging:scroll], offset];
}

/// Per-frame tick: morph spring, native-hide drift check,
/// modal suspension, tab-change detection, and the sticky
/// scroll state machine. Scrolling up NEVER expands; expand
/// only on a same-scroll-view transition into the top zone
/// or capsule tap; navigation preserves (user corrections).
- (void)drawnDisplayLinkTick:(CADisplayLink *)link {
    if (!self.drawnActive || !self.enabled) return;
    UITabBarController *tabs = self.tabBarController;
    if (!tabs || !tabs.view.window) return;
    if (![self isPortraitInterface]) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;

    // Morph first, even under a modal, so a transition always
    // settles; the state machine below pauses under modals.
    [self drawnUpdateMorphWithTimestamp:link.timestamp];

    // Native chrome drift: if SwiftUI re-rendered the tab bar or
    // accessory back in, re-hide within this frame. The full
    // maintain (locators + sweep) runs on the 1s heartbeat; here
    // only the cheap checks, and only on actual drift.
    if (!CodaIsTabBarHidden(tabs) || tabs.tabBar.alpha > 0.01) {
        [self maintainSafariBar];
    } else if (self.drawnAccessoryHiddenByUs && self.drawnHiddenAccessory &&
               (self.drawnHiddenAccessory.alpha > 0.01 ||
                self.drawnHiddenAccessory.userInteractionEnabled)) {
        self.drawnHiddenAccessory.alpha = 0.0;
        self.drawnHiddenAccessory.userInteractionEnabled = NO;
        [self diagLog:@"FG DRAWN repair accessory-drifted"];
    }

    // Modal up: our bar sits below it (z-order, maintained on
    // heartbeat/appearance); pause the state machine so scrolling
    // behind a sheet never flips the state.
    BOOL modalUp = tabs.presentedViewController != nil;
    if (modalUp != self.drawnModalSuspended) {
        self.drawnModalSuspended = modalUp;
        [self diagLog:@"FG DRAWN modal %@", modalUp ? @"suspend" : @"resume"];
        if (!modalUp) {
            // Resume IMMEDIATELY on this frame (drawn12): host
            // back above the tab view, visible, interactive,
            // window recognizers re-ensured — never wait for
            // the 1s heartbeat (that wait was the dead-swipe
            // window after closing Now Playing).
            self.drawnHost.hidden = NO;
            self.drawnHost.userInteractionEnabled = YES;
            [self drawnRefreshZOrder];
            [self ensureDrawnWindowRecognizers];
            self.drawnModalResumeTime = CFAbsoluteTimeGetCurrent();
            [self drawnRefreshTabSelection];
            [self refreshDrawnNowPlaying];
        }
    }
    // Z-order every frame (cheap index checks, no-op when
    // already right): below a modal that is up, above the tab
    // view otherwise, repaired within one frame of any
    // SwiftUI reordering instead of up to 1s later.
    [self drawnRefreshZOrder];
    if (modalUp) return;

    // Page pushes/pops flip the page scheme without a tab
    // switch; re-resolve every frame (change-only inside).
    [self drawnUpdateAppearance];

    NSInteger selected = tabs.selectedIndex;
    BOOL tabChanged = (selected != self.drawnLastSelected);
    UIScrollView *scroll = nil;
    CGFloat offset = 0;
    BOOL identityChanged = NO;
    BOOL identityStable = YES;
    BOOL hasScroll = [self drawnResolveScrollView:&scroll
                                           offset:&offset
                                      forceCommit:tabChanged
                                          changed:&identityChanged
                                           stable:&identityStable];

    // Tab switch (not via our buttons, which handle it inline):
    // show expanded and re-anchor on the new tab.
    if (tabChanged) {
        self.drawnLastSelected = selected;
        self.drawnAnchorOffset = offset;
        self.drawnLastOffset = offset;
        [self drawnRefreshTabSelection];
        [self drawnArmCollapseSuppressionWithTrigger:@"tab-switch"
                                              scroll:scroll offset:offset];
        [self drawnSetCollapsed:NO animated:YES
                        trigger:@"tab-switch" offset:offset];
        return;
    }

    // Navigation: a different page's scroll view committed.
    // PRESERVE the state exactly as it is — a collapsed bar
    // stays collapsed on the new page even though it starts at
    // its top; only scrolling that page down and back to its
    // top (same-scroll transition) or the capsule expands.
    if (identityChanged) {
        self.drawnAnchorOffset = offset;
        self.drawnLastOffset = offset;
        if (self.drawnCollapseSuppressed) {
            self.drawnSuppressArmOffset = offset;
            self.drawnSuppressHoldLogged = NO;
            self.drawnSuppressCatchActive = NO;
        }
        [self diagLog:@"FG DRAWN preserve navigation collapsed=%d sel=%ld scroll=%p offY=%.0f",
            (int)self.drawnCollapsed, (long)selected, scroll, offset];
        return;
    }
    if (!identityStable || !hasScroll) return;

    CGFloat previousOffset = self.drawnLastOffset;
    self.drawnLastOffset = offset;

    if (self.drawnCollapsed) {
        // Stay collapsed through any scrolling. Expand ONLY on
        // a same-scroll transition from above the near-top
        // threshold into the top zone (capsule tap is the other
        // path, handled inline). Merely BEING at the top — a
        // freshly pushed page, a foreground return — never
        // expands.
        if (previousOffset > kDrawnTopOffset &&
            offset <= kDrawnTopOffset) {
            self.drawnAnchorOffset = offset;
            [self drawnSetCollapsed:NO animated:YES
                            trigger:@"top" offset:offset];
        }
        return;
    }

    // Expanded. Capsule-tap / tab-switch suppression first:
    // momentum already in motion at expand time must not
    // re-collapse the bar, but an actively sliding finger
    // may collapse it directly (user refinement 2026-12-14:
    // "如果有手指继续滑动则可以直接收缩"). Drag state is
    // polled every frame, also in the top zone.
    if (self.drawnCollapseSuppressed) {
        // Finger evidence from tracking + pan state, NOT
        // isDragging (drawn6 log proof: dragging=1 during
        // finger-off momentum) and NOT gated on
        // !isDecelerating (drawn8 failure: the decel flag
        // lingers after a mid-momentum finger catch, so the
        // catch-drag never collapsed). Momentum has
        // tracking=0 and pan=0 (drawn7 log proof) and can
        // never collapse here; only finger contact can.
        BOOL dragging = [self drawnScrollFingerActivelyDragging:scroll];
        if (dragging) {
            // Finger contact — already dragging at expand
            // time, or catching the page mid-momentum. The
            // anchor stops tracking the offset here, freezing
            // at the catch offset (it tracked the momentum
            // right up to the catch, and was set to the
            // expand offset if the finger was already
            // dragging), so momentum distance before the
            // catch never counts and drag distance after it
            // always accumulates. Normal anchor rule from
            // there: minimum since catch/expand, collapse
            // past the threshold, even if isDecelerating
            // still reads YES.
            if (!self.drawnSuppressCatchActive) {
                self.drawnSuppressCatchActive = YES;
                [self diagLog:@"FG DRAWN suppress catch offY=%.0f anchor=%.0f dragging=%d decel=%d tracking=%d pan=%ld finger=%d",
                    offset, self.drawnAnchorOffset,
                    (int)scroll.isDragging, (int)scroll.isDecelerating,
                    (int)scroll.isTracking,
                    (long)scroll.panGestureRecognizer.state,
                    (int)dragging];
            }
            if (offset < self.drawnAnchorOffset) {
                self.drawnAnchorOffset = offset;
            }
            if (offset > kDrawnTopOffset &&
                offset - self.drawnAnchorOffset >
                    kDrawnCollapseDistance) {
                self.drawnCollapseSuppressed = NO;
                self.drawnSuppressCatchActive = NO;
                [self diagLog:@"FG DRAWN suppress clear active-drag offY=%.0f anchor=%.0f dragging=%d decel=%d tracking=%d pan=%ld finger=%d suppressed=1",
                    offset, self.drawnAnchorOffset,
                    (int)scroll.isDragging, (int)scroll.isDecelerating,
                    (int)scroll.isTracking,
                    (long)scroll.panGestureRecognizer.state,
                    (int)dragging];
                [self drawnSetCollapsed:YES animated:YES
                                trigger:@"scroll-down" offset:offset];
            }
            return;
        }
        // Finger off: momentum/inertia only. It never
        // collapses; the anchor tracks it so a later catch
        // or fresh drag is measured from where the page
        // settled. A catch that ends without collapsing
        // (finger lifted) hands back to momentum tracking.
        if (self.drawnSuppressCatchActive) {
            self.drawnSuppressCatchActive = NO;
            [self diagLog:@"FG DRAWN suppress catch-end offY=%.0f anchor=%.0f dragging=%d decel=%d tracking=%d pan=%ld finger=%d",
                offset, self.drawnAnchorOffset,
                (int)scroll.isDragging, (int)scroll.isDecelerating,
                (int)scroll.isTracking,
                (long)scroll.panGestureRecognizer.state,
                (int)dragging];
        }
        if (!self.drawnSuppressHoldLogged &&
            offset - self.drawnSuppressArmOffset >
                kDrawnCollapseDistance) {
            self.drawnSuppressHoldLogged = YES;
            [self diagLog:@"FG DRAWN suppress hold offY=%.0f armOffY=%.0f dragging=%d decel=%d tracking=%d pan=%ld finger=%d",
                offset, self.drawnSuppressArmOffset,
                (int)scroll.isDragging, (int)scroll.isDecelerating,
                (int)scroll.isTracking,
                (long)scroll.panGestureRecognizer.state, (int)dragging];
        }
        self.drawnAnchorOffset = offset;
        return;
    }

    // Anchor tracks the minimum offset since expand; collapse
    // after scrolling down past the threshold from it.
    // Scrolling up only re-anchors — it never expands (already
    // expanded) and never collapses by itself.
    if (offset < self.drawnAnchorOffset) {
        self.drawnAnchorOffset = offset;
    }
    if (offset <= kDrawnTopOffset) {
        // Top zone is always expanded; anchor stays at the
        // minimum seen, so leaving the top zone scrolling down
        // collapses once past the threshold from that minimum.
        return;
    }
    if (offset - self.drawnAnchorOffset > kDrawnCollapseDistance) {
        [self diagLog:@"FG DRAWN collapse-decision offY=%.0f anchor=%.0f dragging=%d decel=%d tracking=%d pan=%ld finger=%d suppressed=0",
            offset, self.drawnAnchorOffset,
            (int)scroll.isDragging, (int)scroll.isDecelerating,
            (int)scroll.isTracking,
            (long)scroll.panGestureRecognizer.state,
            (int)[self drawnScrollFingerActivelyDragging:scroll]];
        [self drawnSetCollapsed:YES animated:YES
                        trigger:@"scroll-down" offset:offset];
    }
}

- (void)drawnStartDisplayLink {
    if (self.drawnDisplayLink) return;
    CADisplayLink *link =
        [CADisplayLink displayLinkWithTarget:self
                                    selector:@selector(drawnDisplayLinkTick:)];
    [link addToRunLoop:[NSRunLoop mainRunLoop]
               forMode:NSRunLoopCommonModes];
    self.drawnDisplayLink = link;
}

- (void)drawnStopDisplayLink {
    [self.drawnDisplayLink invalidate];
    self.drawnDisplayLink = nil;
}

/// Hide the real accessory exactly (alpha 0, interaction off),
/// remembering its prior state. Locators are the existing
/// modal-containment-guarded ones; a view inside the presented
/// modal is never touched. Failure logs and hides nothing
/// blindly — the tab-bar hide + bottom sweep still cover the
/// visuals, and the heartbeat retries.
- (void)drawnHideAccessoryWithTabs:(UITabBarController *)tabs {
    UIView *acc = self.drawnHiddenAccessory;
    if (acc && (![acc isDescendantOfView:tabs.view] ||
                [self isPluginOwnedView:acc] || [self isPlatterView:acc] ||
                acc == tabs.tabBar || [self isInPresentedViewController:acc])) {
        acc = nil;
    }
    if (!acc) acc = [self locateAccessoryInView:tabs.view];
    if (!acc) acc = [self locateAccessoryByGeometryInView:tabs.view];
    if (!acc || [self isPluginOwnedView:acc] || [self isPlatterView:acc] ||
        acc == tabs.tabBar || ![acc isDescendantOfView:tabs.view]) {
        [self drawnLogFailure:@"no-accessory"];
        return;
    }
    if ([self isInPresentedViewController:acc]) {
        [self drawnLogFailure:[NSString stringWithFormat:@"accessory-in-modal %@",
            NSStringFromClass([acc class])]];
        return;
    }
    self.drawnLastFailure = nil;
    if (self.drawnAccessoryHiddenByUs && self.drawnHiddenAccessory &&
        self.drawnHiddenAccessory != acc) {
        // SwiftUI rebuilt it: restore the old one exactly first.
        self.drawnHiddenAccessory.alpha = self.drawnHiddenAccessoryAlpha;
        self.drawnHiddenAccessory.userInteractionEnabled =
            self.drawnHiddenAccessoryInteraction;
        self.drawnAccessoryHiddenByUs = NO;
        self.drawnHiddenAccessory = nil;
    }
    if (!self.drawnAccessoryHiddenByUs) {
        self.drawnHiddenAccessory = acc;
        self.drawnHiddenAccessoryAlpha = acc.alpha;
        self.drawnHiddenAccessoryInteraction = acc.userInteractionEnabled;
        self.drawnAccessoryHiddenByUs = YES;
        [self diagLog:@"FG DRAWN hide-accessory %@ alpha=%.1f inter=%d",
            NSStringFromClass([acc class]), acc.alpha,
            (int)acc.userInteractionEnabled];
    }
    if (acc.alpha != 0.0) acc.alpha = 0.0;
    if (acc.userInteractionEnabled) acc.userInteractionEnabled = NO;
    // Keep the shared cache pointing at the real accessory so
    // the playback accessibility path can still reach it.
    self.accessoryView = acc;
}

/// Restore the hidden accessory exactly. Idempotent.
- (void)drawnRestoreAccessory {
    UIView *acc = self.drawnHiddenAccessory;
    if (self.drawnAccessoryHiddenByUs && acc) {
        acc.alpha = self.drawnHiddenAccessoryAlpha;
        acc.userInteractionEnabled = self.drawnHiddenAccessoryInteraction;
        [self diagLog:@"FG DRAWN restore-accessory %@ alpha=%.1f inter=%d",
            NSStringFromClass([acc class]), acc.alpha,
            (int)acc.userInteractionEnabled];
    }
    self.drawnAccessoryHiddenByUs = NO;
    self.drawnHiddenAccessory = nil;
}

/// Z-order: below any presented modal, above the tab view
/// otherwise — the same rule refreshBarVisibility applies to
/// the Safari host, for the drawn host.
- (void)drawnRefreshZOrder {
    if (![self isPortraitInterface]) return;
    if (!self.drawnHost) return;
    UIWindow *window = [self hostWindow];
    if (!window || self.drawnHost.superview != window) return;
    UIViewController *top = [self topmostPresentedViewControllerInWindow:window];
    UIView *topView = top ? top.view : nil;
    if (topView) {
        UIView *modalContainer = topView;
        while (modalContainer.superview && modalContainer.superview != window) {
            modalContainer = modalContainer.superview;
        }
        if (modalContainer.superview == window) {
            NSUInteger hostIdx = [window.subviews indexOfObject:self.drawnHost];
            NSUInteger topIdx = [window.subviews indexOfObject:modalContainer];
            if (hostIdx != NSNotFound && topIdx != NSNotFound && hostIdx > topIdx) {
                [window insertSubview:self.drawnHost belowSubview:modalContainer];
                [self diagLog:@"FG DRAWN zorder below-modal %@",
                    CodaShortClassName([modalContainer class])];
            }
        }
    } else {
        UIView *tabsView = self.tabBarController.view;
        if (tabsView && tabsView.superview == window) {
            NSUInteger hostIdx = [window.subviews indexOfObject:self.drawnHost];
            NSUInteger tabsIdx = [window.subviews indexOfObject:tabsView];
            if (hostIdx != NSNotFound && tabsIdx != NSNotFound && hostIdx < tabsIdx) {
                [window bringSubviewToFront:self.drawnHost];
            }
        }
    }
}

/// Enter (or re-assert) the drawn style. Idempotent: called on
/// style entry, every activation, and geometry changes. Native
/// hiding goes through maintainSafariBar (generalised to this
/// style) so the exact Safari hide + sweep machinery is reused.
- (void)applyDrawnStyle {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyDrawnStyle]; });
        return;
    }
    if (![self isPortraitInterface] || [self deviceIsLandscape]) return;
    UITabBarController *tabs = self.tabBarController;
    UIWindow *window = [self hostWindow];
    if (!tabs || !window) {
        [self drawnLogFailure:@"apply-no-tabs-or-window"];
        return;
    }
    BOOL wasActive = self.drawnActive;
    BOOL sizeChanged = !CGSizeEqualToSize(self.drawnGeometryWindowSize,
                                          window.bounds.size);
    if (!wasActive || sizeChanged) {
        // Cache geometry BEFORE hiding (on re-entry from another
        // style the native bar may still be visible; from Safari
        // it is already hidden and derived geometry is used).
        [self drawnCacheGeometryWithTabs:tabs window:window];
    }
    [self drawnBuildIfNeeded];
    self.drawnHost.frame = window.bounds;
    if (self.drawnHost.superview != window) {
        [self.drawnHost removeFromSuperview];
        [window addSubview:self.drawnHost];
    }
    self.drawnActive = YES;
    if (!wasActive) {
        // Fresh entry: identity and state derive from the
        // current page below. Re-asserts (heartbeat, page
        // appearance, geometry) must not clear the committed
        // scroll identity or the sticky state.
        self.drawnLastSelected = tabs.selectedIndex;
        self.drawnScrollView = nil;
        self.drawnPendingScrollView = nil;
        self.drawnPendingScrollKnown = NO;
        self.drawnPendingScrollCount = 0;
    }
    [self drawnLayoutElements];
    [self drawnUpdateAppearance];
    [self drawnRefreshTabSelection];
    // Hide native tab bar + accessory (Safari machinery) and
    // keep it hidden on heartbeat + display-link drift checks.
    [self maintainSafariBar];
    [self drawnRefreshZOrder];
    [self ensureDrawnWindowRecognizers];
    [self drawnStartDisplayLink];
    [self startNowPlayingTimer];
    [self refreshDrawnNowPlaying];
    if (!wasActive) {
        [self diagLog:@"FG DRAWN enter sel=%ld behavior=%ld",
            (long)tabs.selectedIndex,
            (long)CodaGetTabBarMinimizeBehavior(tabs)];
        [self drawnDeriveStateFromOffsetWithTrigger:@"enter"];
    } else if (sizeChanged) {
        // Geometry change while active: preserve the sticky
        // state, re-lay out (or re-apply the morph frame) at
        // the new geometry. Never re-derive from offset.
        [self diagLog:@"FG DRAWN preserve geometry collapsed=%d",
            (int)self.drawnCollapsed];
        if (self.drawnAnimating) {
            [self drawnApplyMorphProgress:self.drawnMorphProgress];
        } else {
            [self drawnApplyCollapsedInstantly:self.drawnCollapsed];
        }
    }
}

/// Heartbeat maintenance for the drawn bar (1s + page
/// appearance, via maintainScrollCollapse): re-hide native
/// chrome, repair host/z-order/selection, refresh metadata.
/// The per-frame state machine lives in the display link.
- (void)maintainDrawnBar {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self maintainDrawnBar]; });
        return;
    }
    if (!self.enabled || !self.tabBarController) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse]) return;
    if (![self isPortraitInterface] || [self deviceIsLandscape]) return;
    if (!self.drawnActive) {
        [self applyDrawnStyle];
        return;
    }
    // Minimize behaviour stays Never: the native bar is hidden,
    // the system must not also try to minimise it.
    if (CodaGetTabBarMinimizeBehavior(self.tabBarController) != 1) {
        CodaSetTabBarMinimizeBehavior(self.tabBarController, 1);
        [self diagLog:@"FG DRAWN behavior reset to never"];
    }
    UIWindow *window = [self hostWindow];
    if (window && !CGSizeEqualToSize(self.drawnGeometryWindowSize,
                                      window.bounds.size)) {
        [self applyDrawnStyle];
        return;
    }
    if (window && self.drawnHost.superview != window) {
        [self.drawnHost removeFromSuperview];
        self.drawnHost.frame = window.bounds;
        [window addSubview:self.drawnHost];
        [self diagLog:@"FG DRAWN repair host-reattached"];
    }
    [self maintainSafariBar];
    [self drawnRefreshZOrder];
    [self ensureDrawnWindowRecognizers];
    [self drawnUpdateAppearance];
    [self drawnRefreshTabSelection];
    [self drawnStartDisplayLink];
    [self refreshDrawnNowPlaying];
}

/// Leave the drawn style: stop the display link, remove our
/// host, restore the accessory exactly, and restore the native
/// bar through the existing stock restore. Idempotent; safe to
/// call when never entered. The caller (applyCurrentStyle) sets
/// the minimize behaviour for the incoming style afterwards.
- (void)teardownDrawnStyleWithReason:(NSString *)reason {
    if (!self.drawnActive) return;
    BOOL wasActive = self.drawnActive;
    self.drawnActive = NO;
    [self drawnStopDisplayLink];
    [self drawnLensCleanupWithReason:@"teardown"];
    self.drawnHost.overrideUserInterfaceStyle =
        UIUserInterfaceStyleUnspecified;
    [self.drawnHost removeFromSuperview];
    self.drawnAnimating = NO;
    self.drawnMorphVelocity = 0.0;
    self.drawnMorphLastTimestamp = 0;
    self.drawnModalSuspended = NO;
    self.drawnCollapseSuppressed = NO;
    self.drawnSuppressCatchActive = NO;
    self.drawnScrollView = nil;
    self.drawnPendingScrollView = nil;
    self.drawnPendingScrollKnown = NO;
    self.drawnPendingScrollCount = 0;
    [self drawnRestoreAccessory];
    if (!self.barHost) [self stopNowPlayingTimer];
    // Native tab bar + sweep-hidden views back, exactly as
    // leaving Safari does it.
    [self restoreStockBar];
    if (wasActive) {
        [self diagLog:@"FG DRAWN exit %@ collapsed=%d", reason,
            (int)self.drawnCollapsed];
    }
}

/// Foreground return: PRESERVE the collapsed/expanded state
/// exactly (user correction 2026-12-14 — no offset
/// re-derivation, no simulated tap). Only the offset baseline
/// resets to wherever the page now sits, so a top-zone offset
/// after the return cannot masquerade as a same-scroll
/// scroll-to-top transition. Called immediately and again
/// after 0.4s in case layout had not settled; the preserve
/// log fires once per return.
- (void)drawnForegroundReturn {
    if (!self.drawnActive) return;
    if (![[self readStyle] isEqualToString:kStyleScrollCollapse] ||
        ![self isPortraitInterface]) return;
    [self maintainDrawnBar];
    CGFloat offset = self.drawnLastOffset;
    BOOL hasScroll = [self drawnCurrentOffset:&offset];
    if (hasScroll) {
        self.drawnAnchorOffset = offset;
        self.drawnLastOffset = offset;
        if (self.drawnCollapseSuppressed) {
            self.drawnSuppressArmOffset = offset;
            self.drawnSuppressHoldLogged = NO;
            self.drawnSuppressCatchActive = NO;
        }
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - self.drawnLastForegroundPreserveTime > 1.0) {
        self.drawnLastForegroundPreserveTime = now;
        [self diagLog:@"FG DRAWN preserve foreground collapsed=%d sel=%ld offY=%.0f",
            (int)self.drawnCollapsed,
            (long)self.tabBarController.selectedIndex, offset];
    }
    [self drawnRefreshTabSelection];
    [self refreshDrawnNowPlaying];
}

#pragma mark - Drawn bar actions

- (BOOL)drawnActionsAllowed {
    // A modal already being dismissed counts as not open
    // (Safari fix #17, mirrored in drawn12):
    // presentedViewController stays non-nil for the whole
    // dismissal animation, and rejecting actions for that
    // window ate the first swipe/tap after closing Now
    // Playing. A modal fully up still blocks everything.
    UIViewController *presented =
        self.tabBarController.presentedViewController;
    return self.drawnActive && self.enabled && self.tabBarController &&
           [[self readStyle] isEqualToString:kStyleScrollCollapse] &&
           [self isPortraitInterface] &&
           (!presented || presented.isBeingDismissed);
}

/// Player tap (expanded or compact): open Now Playing via
/// publisher-send first, existing tap chain as fallback. Never
/// starts playback, never changes track.
- (void)drawnPlayerTap:(UITapGestureRecognizer *)tap {
    if (tap.state != UIGestureRecognizerStateEnded) return;
    if (![self drawnActionsAllowed]) return;
    [self drawnLogFirstGestureAfterResume:@"tap"];
    [self diagLog:@"FG DRAWN player-tap collapsed=%d", (int)self.drawnCollapsed];
    if ([self isShowNowPlayingFlagSet]) {
        [self diagLog:@"FG DRAWN player-tap already open, skip"];
        return;
    }
    if ([self openNowPlayingViaPublisherSend]) {
        [self diagLog:@"FG DRAWN player-tap OK via publisher-send"];
        [self scheduleNowPlayingVerify];
        return;
    }
    UIView *player = self.drawnCollapsed ? self.drawnPill
                                         : self.drawnExpandedPlayer;
    UIWindow *window = player.window ?: [self hostWindow];
    CGPoint point = window
        ? [player convertPoint:CGPointMake(CGRectGetMidX(player.bounds),
                                           CGRectGetMidY(player.bounds))
                        toView:window]
        : CGPointZero;
    [self diagLog:@"FG DRAWN player-tap publisher-send failed, fallback chain"];
    // The reveal fallback briefly unhides native chrome; keep
    // our bar out of its hit-test path and restore afterwards.
    // restoreAfterReveal re-shows the drawn host; the heartbeat /
    // display link re-hide native chrome on the next tick.
    self.drawnHost.hidden = YES;
    [self openNowPlayingAtPoint:point];
    if (!self.revealRetryPending) {
        self.drawnHost.hidden = NO;
        [self maintainDrawnBar];
    }
}

/// Player horizontal swipe: left = next, right = previous, same
/// thresholds and slide as the Safari capsule. Vertical drags
/// do nothing (no swipe-up in this style).
- (void)drawnPlayerPan:(UIPanGestureRecognizer *)pan {
    if (pan.state != UIGestureRecognizerStateEnded) return;
    if (![self drawnActionsAllowed]) return;
    // Window-level recognizer (drawn12): pan.view is the
    // window; measure translation in the visible player.
    UIView *player = self.drawnCollapsed ? self.drawnPill
                                         : self.drawnExpandedPlayer;
    if (!player) return;
    [self drawnLogFirstGestureAfterResume:@"swipe"];
    CGPoint translation = [pan translationInView:player];
    CGPoint velocity = [pan velocityInView:player];
    if (fabs(translation.x) <= fabs(translation.y)) return;
    CGFloat predictedX = translation.x + velocity.x * 0.2;
    BOOL left;
    if (translation.x < -kSwipeCommitDistance || predictedX < -kSwipePredictedDistance) {
        left = YES;
    } else if (translation.x > kSwipeCommitDistance || predictedX > kSwipePredictedDistance) {
        left = NO;
    } else {
        return;
    }
    [self diagLog:@"FG DRAWN swipe %@", left ? @"left(next)" : @"right(prev)"];
    [self swipeTrackLeft:left];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf refreshDrawnNowPlaying];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf refreshDrawnNowPlaying];
    });
}

- (void)drawnSetPlayButtonsPlaying:(BOOL)playing {
    self.playPauseShowsPlaying = playing;
    [self applyPlayButtonState];
}

/// Play/pause (either player): optimistic flip at once on both
/// drawn buttons (shared state with the Safari capsule — the
/// styles are exclusive), then the existing playback action.
- (void)drawnPlayPauseTapped:(id)sender {
    if (![self drawnActionsAllowed]) return;
    [self diagLog:@"FG DRAWN playpause loading=%d playing=%d",
        (int)self.playLoading, (int)self.playPauseShowsPlaying];
    [self handlePlayPauseTapWithSource:@"drawn-tap"];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf refreshDrawnNowPlaying];
    });
}

/// Prev/next (expanded player only): slide-pending like a swipe,
/// then the existing playback action.
- (void)drawnTransportTapped:(NSInteger)action {
    if (![self drawnActionsAllowed]) return;
    [self diagLog:@"FG DRAWN %@", action == 1 ? @"prev" : @"next"];
    self.slideNext = (action == 2);
    self.slidePending = YES;
    self.slidePendingSince = [NSDate date];
    self.playPauseShowsPlaying = YES;
    self.playIntentPlaying = YES;
    [self setPlayLoading:YES reason:action == 2 ? @"next" : @"prev"];
    [self performPlayerAction:action];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf refreshDrawnNowPlaying];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf refreshDrawnNowPlaying];
    });
}

- (void)drawnPrevTapped:(id)sender { [self drawnTransportTapped:1]; }
- (void)drawnNextTapped:(id)sender { [self drawnTransportTapped:2]; }

/// Left collapsed capsule tap: expand, staying on the current
/// tab. Momentum-only suppression is armed so inertia already
/// in motion cannot immediately re-collapse the bar, while a
/// finger actively sliding still may (user requirements
/// 2026-12-14).
- (void)drawnCapsuleTapped:(id)sender {
    if (![self drawnActionsAllowed]) return;
    CGFloat offset = self.drawnLastOffset;
    UIScrollView *scroll = nil;
    [self drawnResolveScrollView:&scroll offset:&offset
                    forceCommit:YES changed:NULL stable:NULL];
    self.drawnAnchorOffset = offset;
    self.drawnLastOffset = offset;
    [self diagLog:@"FG DRAWN capsule-tap offY=%.0f sel=%ld", offset,
        (long)self.tabBarController.selectedIndex];
    [self drawnArmCollapseSuppressionWithTrigger:@"capsule"
                                          scroll:scroll offset:offset];
    [self drawnSetCollapsed:NO animated:YES trigger:@"capsule" offset:offset];
}

/// v1.31 press-and-slide liquid glass (expanded tab bar only,
/// user request 2026-12-14). REWORKED after her device video
/// the same day ("动效做的不像"): the first version stretched
/// the pill with drag velocity (+14%) on top of a transform
/// scale while setting its frame — frame writes under a
/// non-identity transform compound, so the pill became a long
/// flat washed-teal rubber band with smeared icons, clipped
/// inside the tab glass, lagging elastically (heartbeat morph
/// writes also snapped it back). Native instead: compact
/// capsule, slightly enlarged, overflowing the bar top/bottom,
/// clear liquid glass, chromatic rim, crisp icon/label turning
/// red as it passes, tight finger follow, fluid settle.
/// Now: NO transform, NO velocity stretch. On press the pill
/// is reparented to the drawn host (above the tab glass, so it
/// can overflow), swapped to clear drag glass, and grown to a
/// fixed drag size (width x1.13, height tabH+8, capsule
/// radius). During the drag only its frame origin moves,
/// centre tracking the finger with the grab offset preserved.
/// On release it springs to the nearest tab's rest rect, then
/// reparents back behind the buttons with the exact at-rest
/// effect — no visual jump. Icons/labels are never inside the
/// pill; only their tint changes.
- (CGFloat)drawnTabCenterXForIndex:(NSInteger)i tabW:(CGFloat)tabW {
    return tabW * ((CGFloat)i + 0.5) - ((CGFloat)i - 1.0) * 6.0;
}
- (BOOL)drawnTabDragAllowed {
    return [self drawnActionsAllowed] && !self.drawnCollapsed &&
           !self.drawnAnimating && self.drawnMorphProgress <= 0.0 &&
           self.drawnTabGlass && self.drawnTabHighlight &&
           self.drawnHost && self.drawnTabFrame.size.width > 0;
}
/// Rest rect of the highlight for tab i, in HOST coordinates.
- (CGRect)drawnTabHighlightRestRectForIndex:(NSInteger)i {
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGFloat centerX = CGRectGetMinX(self.drawnTabFrame) +
        [self drawnTabCenterXForIndex:i tabW:tabW];
    return CGRectMake(centerX - (tabW - 2.0) / 2.0,
                      CGRectGetMinY(self.drawnTabFrame) + 4.0,
                      tabW - 2.0, tabH - 8.0);
}
/// Drag size: compact capsule like native — a touch wider
/// than rest, taller than the bar so it overflows top/bottom.
- (CGSize)drawnTabHighlightDragSize {
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    return CGSizeMake((tabW - 2.0) * 1.16, tabH + 12.0);
}
- (CGFloat)drawnTabDragClampedCenterX:(CGFloat)centerX {
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat minX = CGRectGetMinX(self.drawnTabFrame) +
        [self drawnTabCenterXForIndex:0 tabW:tabW];
    CGFloat maxX = CGRectGetMinX(self.drawnTabFrame) +
        [self drawnTabCenterXForIndex:2 tabW:tabW];
    return MIN(MAX(centerX, minX), maxX);
}
- (NSInteger)drawnTabDragNearestForCenterX:(CGFloat)centerX {
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    NSInteger nearest = 0;
    CGFloat best = CGFLOAT_MAX;
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat cx = CGRectGetMinX(self.drawnTabFrame) +
            [self drawnTabCenterXForIndex:i tabW:tabW];
        CGFloat d = fabs(centerX - cx);
        if (d < best) { best = d; nearest = i; }
    }
    return nearest;
}
- (void)drawnTabDragApplyTintForNearest:(NSInteger)nearest {
    UIColor *accent = [UIColor colorWithRed:0.925 green:0.286
                                       blue:0.286 alpha:1.0];
    UIColor *grey = [UIColor labelColor];
    for (NSInteger i = 0; i < 3 &&
         i < (NSInteger)self.drawnTabIcons.count; i++) {
        UIColor *c = (i == nearest) ? accent : grey;
        self.drawnTabIcons[(NSUInteger)i].tintColor = c;
        self.drawnTabLabels[(NSUInteger)i].textColor = c;
        if (i < (NSInteger)self.drawnLensContentIcons.count) {
            self.drawnLensContentIcons[(NSUInteger)i].tintColor = c;
            self.drawnLensContentLabels[(NSUInteger)i].textColor = c;
            self.drawnLensIdleIcons[(NSUInteger)i].tintColor = c;
            self.drawnLensIdleLabels[(NSUInteger)i].textColor = c;
        }
    }
}
/// liquidglass7 layering: while dragging, the pill sits in
/// the host overlay ABOVE the tab glass (overflow) but the
/// icons/labels must stay crisp ABOVE the pill (user:
/// "看不到下面那些按钮的图案和文字" / "拖动的时候胶囊
/// 变超透明液态"). Icons/labels are interaction-disabled,
/// so reparenting them to the host (frames converted)
/// does not affect button touches or the pan. Restored
/// into their buttons on settle finish, frames recomputed
/// with the exact layout formula — no jump.
- (void)drawnTabLiftIconsAbovePill {
    if (self.drawnTabIconsLifted || !self.drawnHost) return;
    for (NSInteger i = 0; i < 3 &&
         i < (NSInteger)self.drawnTabButtons.count; i++) {
        UIButton *button = self.drawnTabButtons[(NSUInteger)i];
        UIImageView *icon = self.drawnTabIcons[(NSUInteger)i];
        UILabel *label = self.drawnTabLabels[(NSUInteger)i];
        CGRect iconRect = [self.drawnHost convertRect:icon.frame
                                             fromView:button];
        CGRect labelRect = [self.drawnHost convertRect:label.frame
                                              fromView:button];
        [icon removeFromSuperview];
        [label removeFromSuperview];
        [self.drawnHost addSubview:icon];
        [self.drawnHost addSubview:label];
        icon.frame = iconRect;
        label.frame = labelRect;
    }
    self.drawnTabIconsLifted = YES;
}
- (void)drawnTabRestoreIconsIntoButtons {
    if (!self.drawnTabIconsLifted) return;
    self.drawnTabIconsLifted = NO;
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGFloat buttonW = tabW + 4.0;
    for (NSInteger i = 0; i < 3 &&
         i < (NSInteger)self.drawnTabButtons.count; i++) {
        UIButton *button = self.drawnTabButtons[(NSUInteger)i];
        UIImageView *icon = self.drawnTabIcons[(NSUInteger)i];
        UILabel *label = self.drawnTabLabels[(NSUInteger)i];
        [icon removeFromSuperview];
        [label removeFromSuperview];
        [button addSubview:icon];
        [button addSubview:label];
        icon.alpha = 1.0;
        icon.transform = CGAffineTransformIdentity;
        icon.frame = [self drawnIconFrameForIndex:i
            image:icon.image
            center:CGPointMake(buttonW / 2.0,
                               kDrawnTabIconCenterY)];
        label.alpha = 1.0;
        label.transform = CGAffineTransformIdentity;
        label.frame = CGRectMake(0,
            kDrawnTabLabelCenterY - kDrawnTabLabelHeight / 2.0,
            buttonW, kDrawnTabLabelHeight);
        (void)tabH;
    }
}

/// liquidglass8: keep edge layers glued to the pill
/// bounds; opacities follow jelly lift (0 rest, 1 drag)
/// so press/settle crossfade with the spring, no pop.
- (void)drawnTabHighlightUpdateEdgeLayers {
    if (!self.drawnTabHighlight) return;
    // liquidglass15 shadow audit: edge layers are plain
    // CALayers added to contentView.layer; setting
    // frame/opacity/path per jelly tick without disabling
    // actions gave each an implicit ~0.25s CABasicAnimation,
    // so BottomShade (black0.28) and friends chased the
    // lens with delay — the grey capsule slowly emerging
    // behind the drag (device video 2026-12-14, frost
    // proven hidden, no drop shadow, Custom buttons).
    // All layer writes are instant now.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect b = self.drawnTabHighlight.bounds;
    CGFloat lift = MIN(MAX(self.drawnTabJellyLift, 0.0), 1.0);
    self.drawnTabHighlightGloss.frame = b;
    self.drawnTabHighlightGloss.opacity = 0.7 * lift;
    self.drawnTabHighlightBottomShade.frame = b;
    self.drawnTabHighlightBottomShade.opacity = lift;
    self.drawnTabHighlightRim.frame = b;
    self.drawnTabHighlightRim.opacity = 0.5 * lift;
    self.drawnTabHighlightRimMask.frame = b;
    self.drawnTabHighlightRimMask.path =
        [UIBezierPath bezierPathWithRoundedRect:
            CGRectInset(b, 1.0, 1.0)
            cornerRadius:(b.size.height - 2.0) / 2.0].CGPath;
    self.drawnTabHighlightFringeL.frame = b;
    self.drawnTabHighlightFringeL.opacity = 0.7 * lift;
    self.drawnTabHighlightFringeL.path =
        [UIBezierPath bezierPathWithRoundedRect:
            CGRectOffset(CGRectInset(b, 1.0, 1.0), -1.8, 0)
            cornerRadius:(b.size.height - 2.0) / 2.0].CGPath;
    self.drawnTabHighlightFringeR.frame = b;
    self.drawnTabHighlightFringeR.opacity = 0.7 * lift;
    self.drawnTabHighlightFringeR.path =
        [UIBezierPath bezierPathWithRoundedRect:
            CGRectOffset(CGRectInset(b, 1.0, 1.0), 1.8, 0)
            cornerRadius:(b.size.height - 2.0) / 2.0].CGPath;
    self.drawnTabHighlightTopBevel.frame = b;
    self.drawnTabHighlightTopBevel.opacity = lift;
    self.drawnTabHighlightBottomRefraction.frame = b;
    self.drawnTabHighlightBottomRefraction.opacity = lift;
    self.drawnTabHighlightInnerBevel.frame = b;
    self.drawnTabHighlightInnerBevel.opacity = lift;
    self.drawnTabHighlightInnerBevel.path =
        [UIBezierPath bezierPathWithRoundedRect:
            CGRectInset(b, 3.0, 3.0)
            cornerRadius:(b.size.height - 6.0) / 2.0].CGPath;
    self.drawnTabHighlightBand.frame = b;
    self.drawnTabHighlightBand.opacity = lift;
    self.drawnTabHighlightBandMask.frame = b;
    self.drawnTabHighlightBandMask.path =
        [UIBezierPath bezierPathWithRoundedRect:
            CGRectInset(b, 4.5, 4.5)
            cornerRadius:(b.size.height - 9.0) / 2.0].CGPath;
    // Bar horizontal edges inside the frame read slightly
    // narrower: displaced edge lines inset 5pt from pill
    // top/bottom (dark line + light line just inside it).
    UIBezierPath *darkPath = [UIBezierPath bezierPath];
    [darkPath moveToPoint:CGPointMake(16.0, 5.0)];
    [darkPath addLineToPoint:
        CGPointMake(b.size.width - 16.0, 5.0)];
    [darkPath moveToPoint:
        CGPointMake(16.0, b.size.height - 5.0)];
    [darkPath addLineToPoint:CGPointMake(
        b.size.width - 16.0, b.size.height - 5.0)];
    self.drawnTabHighlightEdgeDark.frame = b;
    self.drawnTabHighlightEdgeDark.opacity = lift;
    self.drawnTabHighlightEdgeDark.path = darkPath.CGPath;
    UIBezierPath *lightPath = [UIBezierPath bezierPath];
    [lightPath moveToPoint:CGPointMake(16.0, 6.5)];
    [lightPath addLineToPoint:
        CGPointMake(b.size.width - 16.0, 6.5)];
    [lightPath moveToPoint:
        CGPointMake(16.0, b.size.height - 6.5)];
    [lightPath addLineToPoint:CGPointMake(
        b.size.width - 16.0, b.size.height - 6.5)];
    self.drawnTabHighlightEdgeLight.frame = b;
    self.drawnTabHighlightEdgeLight.opacity = lift;
    self.drawnTabHighlightEdgeLight.path = lightPath.CGPath;
    // No drop shadow under the pill (liquidglass12 user
    // verdict on 8: shadow blob lagged behind the drag).
    [CATransaction commit];
}


#pragma mark - v2.4 private liquid lens probe (scroll-collapse only)

// Private _UILiquidLensView (iOS 26 tab-bar lens) probe +
// lift-only integration for the scroll-collapse expanded
// tab bar. Selector names/signatures were cross-checked
// against public references (Telegram iOS LiquidLens,
// jyuuroku16/LiquidLensDemo MIT); no third-party code is
// copied. Every private call is gated on the class
// existing AND the runtime type encoding matching the
// expected argument types, wrapped in @try/@catch. Any
// mismatch/exception disables the lens for the process
// and the v2.3 hand-drawn pill runs exactly as before.
// Rest state never shows the lens (frost highlight is
// untouched); quick taps never lift (existing 0.15s hold /
// pan-began triggers only), so they cannot flash liquid.

static BOOL CodaLensArgType(Method method, unsigned index,
                            char *outType) {
    if (!method || !outType) return NO;
    char buf[64] = {0};
    method_getArgumentType(method, index, buf, sizeof(buf));
    const char *p = buf;
    while (*p == 'r' || *p == 'n' || *p == 'N' || *p == 'o' ||
           *p == 'O' || *p == 'R' || *p == 'V') p++;
    if (!*p) return NO;
    *outType = *p;
    return YES;
}
static BOOL CodaLensIsBoolType(char t) { return t == 'B' || t == 'c'; }
static BOOL CodaLensIsIntType(char t) {
    return t == 'i' || t == 'q' || t == 'I' || t == 'Q' ||
           t == 's' || t == 'l';
}

/// Validate one candidate selector on the lens class.
/// spec: one char per explicit argument: '@' object,
/// 'B' BOOL, 'i' integer. Logs hit/miss + encoding.
- (BOOL)drawnLensCheckSelector:(NSString *)name
                         class:(Class)cls
                          spec:(NSString *)spec
                      required:(BOOL)required {
    SEL sel = NSSelectorFromString(name);
    Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!method) {
        [self diagLog:@"FG LENS probe sel=%@ hit=0 required=%d",
            name, (int)required];
        return NO;
    }
    const char *enc = method_getTypeEncoding(method);
    unsigned nargs = method_getNumberOfArguments(method);
    BOOL ok = (nargs == spec.length + 2);
    NSMutableString *types = [NSMutableString string];
    for (NSUInteger i = 0; ok && i < spec.length; i++) {
        char t = 0;
        if (!CodaLensArgType(method, (unsigned)(i + 2), &t)) {
            ok = NO; break;
        }
        [types appendFormat:@"%c", t];
        unichar want = [spec characterAtIndex:i];
        if (want == '@') ok = (t == '@');
        else if (want == 'B') ok = CodaLensIsBoolType(t);
        else if (want == 'i') ok = CodaLensIsIntType(t);
    }
    [self diagLog:@"FG LENS probe sel=%@ hit=1 ok=%d nargs=%u "
        "argtypes=%@ enc=%s required=%d",
        name, (int)ok, nargs, types, enc ?: "?", (int)required];
    return ok;
}

- (void)drawnLensProbeIfNeeded {
    if (self.drawnLensProbed) return;
    self.drawnLensProbed = YES;
    Class cls = NSClassFromString(@"_UILiquidLensView");
    NSString *os = [[UIDevice currentDevice] systemVersion];
    [self diagLog:@"FG LENS probe build=v2.4-privatelens os=%@ "
        "class=_UILiquidLensView hit=%d superclass=%@",
        os, (int)(cls != nil),
        cls ? NSStringFromClass([cls superclass]) : @"-"];
    if (!cls) {
        self.drawnLensAvailable = NO;
        self.drawnLensProbeSummary =
            @"class=0 verdict=fallback-handdrawn";
        [self diagLog:@"FG LENS probe %@",
            self.drawnLensProbeSummary];
        return;
    }
    // Own-method inventory (filtered, chunked: the diag log
    // is a 120-line ring, so never one line per method).
    unsigned count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray<NSString *> *interesting =
        [NSMutableArray array];
    NSArray<NSString *> *keys = @[@"lift", @"lens", @"style",
        @"warp", @"punch", @"content", @"glass", @"flex",
        @"resting", @"distort"];
    for (unsigned i = 0; i < count; i++) {
        NSString *name = NSStringFromSelector(
            method_getName(methods[i]));
        NSString *lower = name.lowercaseString;
        for (NSString *key in keys) {
            if ([lower containsString:key]) {
                [interesting addObject:name];
                break;
            }
        }
    }
    if (methods) free(methods);
    [self diagLog:@"FG LENS probe ownMethods=%u interesting=%lu",
        count, (unsigned long)interesting.count];
    for (NSUInteger base = 0; base < interesting.count;
         base += 6) {
        NSUInteger len = MIN((NSUInteger)6,
                             interesting.count - base);
        [self diagLog:@"FG LENS probe methods[%lu]=%@",
            (unsigned long)base,
            [[interesting subarrayWithRange:
                NSMakeRange(base, len)]
                componentsJoinedByString:@","]];
    }
    BOOL okInit = [self drawnLensCheckSelector:
        @"initWithRestingBackground:" class:cls spec:@"@"
        required:YES];
    BOOL okLift = [self drawnLensCheckSelector:
        @"setLifted:animated:alongsideAnimations:completion:"
        class:cls spec:@"BB@@" required:YES];
    BOOL okContent = [self drawnLensCheckSelector:
        @"setLiftedContentView:" class:cls spec:@"@"
        required:YES];
    // Optional configuration; absence is logged, not fatal.
    [self drawnLensCheckSelector:@"setStyle:" class:cls
        spec:@"i" required:NO];
    [self drawnLensCheckSelector:@"setLiftedContentMode:"
        class:cls spec:@"i" required:NO];
    [self drawnLensCheckSelector:@"setWarpsContentBelow:"
        class:cls spec:@"B" required:NO];
    [self drawnLensCheckSelector:@"setLiftedContainerView:"
        class:cls spec:@"@" required:NO];
    [self drawnLensCheckSelector:@"setOverridePunchoutView:"
        class:cls spec:@"@" required:NO];
    [self drawnLensCheckSelector:
        @"updateGlassPlacementIfNeededWithAnimated:"
        class:cls spec:@"B" required:NO];
    [self drawnLensCheckSelector:@"_lifted" class:cls
        spec:@"" required:NO];
    self.drawnLensAvailable = okInit && okLift && okContent;
    self.drawnLensProbeSummary = [NSString stringWithFormat:
        @"class=1 init=%d setLifted=%d liftedContent=%d "
        "verdict=%@", (int)okInit, (int)okLift, (int)okContent,
        self.drawnLensAvailable ? @"lens" :
            @"fallback-handdrawn"];
    [self diagLog:@"FG LENS probe %@",
        self.drawnLensProbeSummary];
}

/// Call an optional validated setter; silently skip when
/// the selector/signature is not the expected shape.
- (void)drawnLensCallIntSetter:(NSString *)name value:(NSInteger)value {
    SEL sel = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(
        [self.drawnLensView class], sel);
    char t = 0;
    if (!method || method_getNumberOfArguments(method) != 3 ||
        !CodaLensArgType(method, 2, &t) || !CodaLensIsIntType(t))
        return;
    IMP imp = [self.drawnLensView methodForSelector:sel];
    if (t == 'q' || t == 'Q' || t == 'l') {
        ((void (*)(id, SEL, NSInteger))imp)(
            self.drawnLensView, sel, value);
    } else {
        ((void (*)(id, SEL, int))imp)(
            self.drawnLensView, sel, (int)value);
    }
}
- (void)drawnLensCallBoolSetter:(NSString *)name value:(BOOL)value {
    SEL sel = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(
        [self.drawnLensView class], sel);
    char t = 0;
    if (!method || method_getNumberOfArguments(method) != 3 ||
        !CodaLensArgType(method, 2, &t) || !CodaLensIsBoolType(t))
        return;
    IMP imp = [self.drawnLensView methodForSelector:sel];
    ((void (*)(id, SEL, BOOL))imp)(self.drawnLensView, sel, value);
}

- (BOOL)drawnLensEnsureCreated {
    if (self.drawnLensView) return YES;
    [self drawnLensProbeIfNeeded];
    if (!self.drawnLensAvailable) return NO;
    @try {
        Class cls = NSClassFromString(@"_UILiquidLensView");
        UIView *resting = [[UIView alloc]
            initWithFrame:CGRectZero];
        resting.backgroundColor = [UIColor clearColor];
        resting.userInteractionEnabled = NO;
        SEL initSel = NSSelectorFromString(
            @"initWithRestingBackground:");
        id alloc = [cls alloc];
        IMP imp = [alloc methodForSelector:initSel];
        id lens = ((id (*)(id, SEL, id))imp)(alloc, initSel,
                                              resting);
        if (!lens || ![lens isKindOfClass:[UIView class]]) {
            [self diagLog:@"FG LENS create failed lens=%@",
                lens ? NSStringFromClass([lens class]) : @"nil"];
            self.drawnLensAvailable = NO;
            return NO;
        }
        self.drawnLensView = lens;
        self.drawnLensView.userInteractionEnabled = NO;
        // Spec: no shadow under the lifted lens.
        self.drawnLensView.layer.shadowOpacity = 0.0;
        self.drawnLensView.layer.shadowRadius = 0.0;
        // Values match the native tab-bar platter config in
        // public references (style 1, liftedContentMode 1,
        // warpsContentBelow YES); each call is signature-
        // gated above and skipped if the shape differs.
        [self drawnLensCallIntSetter:@"setStyle:" value:1];
        [self drawnLensCallIntSetter:@"setLiftedContentMode:"
                               value:1];
        [self drawnLensCallBoolSetter:@"setWarpsContentBelow:"
                                value:YES];
        // Lifted-content copies (below lens, portal source)
        // + idle copies (above lens, hole-punched mask) so
        // only the lens area shows the refracted copy and
        // the rest of the bar keeps crisp icon+label.
        self.drawnLensContent = [[UIView alloc] init];
        self.drawnLensIdle = [[UIView alloc] init];
        for (UIView *container in @[self.drawnLensContent,
                                    self.drawnLensIdle]) {
            container.userInteractionEnabled = NO;
            container.backgroundColor = [UIColor clearColor];
        }
        self.drawnLensContentIcons = [NSMutableArray array];
        self.drawnLensContentLabels = [NSMutableArray array];
        self.drawnLensIdleIcons = [NSMutableArray array];
        self.drawnLensIdleLabels = [NSMutableArray array];
        NSArray<NSString *> *names =
            @[@"推荐", @"探索", @"音乐库"];
        for (NSInteger i = 0; i < 3; i++) {
            for (NSInteger set = 0; set < 2; set++) {
                UIImageView *icon = [[UIImageView alloc] init];
                icon.contentMode =
                    UIViewContentModeScaleAspectFit;
                icon.userInteractionEnabled = NO;
                UILabel *label = [[UILabel alloc] init];
                label.text = names[(NSUInteger)i];
                label.font = [UIFont systemFontOfSize:10.0
                    weight:UIFontWeightSemibold];
                label.textAlignment = NSTextAlignmentCenter;
                label.userInteractionEnabled = NO;
                UIView *container = set == 0 ?
                    self.drawnLensContent : self.drawnLensIdle;
                [container addSubview:icon];
                [container addSubview:label];
                if (set == 0) {
                    [self.drawnLensContentIcons addObject:icon];
                    [self.drawnLensContentLabels addObject:label];
                } else {
                    [self.drawnLensIdleIcons addObject:icon];
                    [self.drawnLensIdleLabels addObject:label];
                }
            }
        }
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.fillRule = kCAFillRuleEvenOdd;
        mask.fillColor = [UIColor whiteColor].CGColor;
        mask.actions = @{@"frame": [NSNull null],
                         @"path": [NSNull null],
                         @"bounds": [NSNull null],
                         @"position": [NSNull null]};
        self.drawnLensIdleMask = mask;
        self.drawnLensIdle.layer.mask = mask;
        [self diagLog:@"FG LENS created class=%@ subviews=%lu",
            NSStringFromClass([self.drawnLensView class]),
            (unsigned long)self.drawnLensView.subviews.count];
        return YES;
    } @catch (NSException *e) {
        [self diagLog:@"FG LENS create exception %@ %@ "
            "verdict=fallback-handdrawn", e.name, e.reason];
        self.drawnLensAvailable = NO;
        self.drawnLensView = nil;
        return NO;
    }
}

- (void)drawnLensLayoutCopies {
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGFloat buttonW = tabW + 4.0;
    self.drawnLensContent.frame = self.drawnTabFrame;
    self.drawnLensIdle.frame = self.drawnTabFrame;
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat centerX =
            [self drawnTabCenterXForIndex:i tabW:tabW];
        UIImage *image = i < (NSInteger)self.drawnTabIcons.count
            ? self.drawnTabIcons[(NSUInteger)i].image : nil;
        CGRect iconFrame = [self drawnIconFrameForIndex:i
            image:image
            center:CGPointMake(centerX, kDrawnTabIconCenterY)];
        CGRect labelFrame = CGRectMake(
            centerX - buttonW / 2.0,
            kDrawnTabLabelCenterY - kDrawnTabLabelHeight / 2.0,
            buttonW, kDrawnTabLabelHeight);
        for (NSInteger set = 0; set < 2; set++) {
            UIImageView *icon = set == 0 ?
                self.drawnLensContentIcons[(NSUInteger)i] :
                self.drawnLensIdleIcons[(NSUInteger)i];
            UILabel *label = set == 0 ?
                self.drawnLensContentLabels[(NSUInteger)i] :
                self.drawnLensIdleLabels[(NSUInteger)i];
            icon.image = image;
            icon.frame = iconFrame;
            icon.transform = CGAffineTransformIdentity;
            label.frame = labelFrame;
            label.transform = CGAffineTransformIdentity;
        }
        (void)tabH;
    }
    [self drawnTabDragApplyTintForNearest:
        self.drawnTabDragNearest];
}

/// Punch the lens rect out of the idle copies (even-odd),
/// glued to the jelly frame. One small layer, no tree scan.
- (void)drawnLensUpdateIdleHole {
    if (!self.drawnLensIdle || !self.drawnLensView) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect bounds = self.drawnLensIdle.bounds;
    CGRect hole = CGRectOffset(self.drawnLensView.frame,
        -CGRectGetMinX(self.drawnTabFrame),
        -CGRectGetMinY(self.drawnTabFrame));
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:bounds];
    [path appendPath:[UIBezierPath
        bezierPathWithRoundedRect:hole
        cornerRadius:hole.size.height / 2.0]];
    self.drawnLensIdleMask.frame = bounds;
    self.drawnLensIdleMask.path = path.CGPath;
    [CATransaction commit];
}

- (void)drawnLensSetLifted:(BOOL)lifted animated:(BOOL)animated
                    source:(NSString *)source {
    if (!self.drawnLensView) return;
    @try {
        SEL sel = NSSelectorFromString(
            @"setLifted:animated:alongsideAnimations:completion:");
        IMP imp = [self.drawnLensView methodForSelector:sel];
        __weak typeof(self) weakSelf = self;
        void (^completion)(void) = ^{
            [weakSelf diagLog:@"FG LENS setLifted=%d done src=%@",
                (int)lifted, source];
        };
        ((void (*)(id, SEL, BOOL, BOOL,
                   void (^)(void), void (^)(void)))imp)(
            self.drawnLensView, sel, lifted, animated,
            nil, completion);
        [self diagLog:@"FG LENS setLifted=%d animated=%d src=%@ "
            "frame=%.0f,%.0f,%.0fx%.0f",
            (int)lifted, (int)animated, source,
            self.drawnLensView.frame.origin.x,
            self.drawnLensView.frame.origin.y,
            self.drawnLensView.frame.size.width,
            self.drawnLensView.frame.size.height];
    } @catch (NSException *e) {
        [self diagLog:@"FG LENS setLifted exception %@ %@ "
            "verdict=fallback-handdrawn", e.name, e.reason];
        self.drawnLensAvailable = NO;
        [self drawnLensCleanupWithReason:@"exception"];
        self.drawnTabHighlight.hidden = NO;
    }
}

/// Try to put the private lens over the lifted pill.
/// Returns NO (hand-drawn pill stays) on any failure.
- (BOOL)drawnLensActivateWithSource:(NSString *)source {
    [self drawnLensProbeIfNeeded];
    [self diagLog:@"FG LENS activate src=%@ %@",
        source, self.drawnLensProbeSummary ?: @"-"];
    if (![self drawnLensEnsureCreated]) return NO;
    @try {
        [self drawnLensLayoutCopies];
        [self.drawnLensContent removeFromSuperview];
        [self.drawnLensView removeFromSuperview];
        [self.drawnLensIdle removeFromSuperview];
        [self.drawnHost addSubview:self.drawnLensContent];
        self.drawnLensView.frame = self.drawnTabHighlight.frame;
        [self.drawnHost addSubview:self.drawnLensView];
        [self.drawnHost addSubview:self.drawnLensIdle];
        SEL contentSel = NSSelectorFromString(
            @"setLiftedContentView:");
        IMP imp = [self.drawnLensView
            methodForSelector:contentSel];
        ((void (*)(id, SEL, id))imp)(self.drawnLensView,
            contentSel, self.drawnLensContent);
        for (NSInteger i = 0; i < 3 &&
             i < (NSInteger)self.drawnTabIcons.count; i++) {
            self.drawnTabIcons[(NSUInteger)i].alpha = 0.0;
            self.drawnTabLabels[(NSUInteger)i].alpha = 0.0;
        }
        self.drawnLensActive = YES;
        [self drawnLensUpdateIdleHole];
        [self drawnLensSetLifted:YES animated:YES source:source];
        return self.drawnLensActive;
    } @catch (NSException *e) {
        [self diagLog:@"FG LENS activate exception %@ %@ "
            "verdict=fallback-handdrawn", e.name, e.reason];
        self.drawnLensAvailable = NO;
        [self drawnLensCleanupWithReason:@"exception"];
        return NO;
    }
}

- (void)drawnLensCleanupWithReason:(NSString *)reason {
    if (!self.drawnLensActive && !self.drawnLensView.superview)
        return;
    self.drawnLensActive = NO;
    [self.drawnLensContent removeFromSuperview];
    [self.drawnLensView removeFromSuperview];
    [self.drawnLensIdle removeFromSuperview];
    for (NSInteger i = 0; i < 3 &&
         i < (NSInteger)self.drawnTabIcons.count; i++) {
        self.drawnTabIcons[(NSUInteger)i].alpha = 1.0;
        self.drawnTabLabels[(NSUInteger)i].alpha = 1.0;
    }
    [self diagLog:@"FG LENS cleanup reason=%@", reason];
}

/// Per-jelly-tick lens follow: frame + glass placement +
/// idle hole + copy magnification. No tree scan/sampling.
- (void)drawnLensFollowJellyWithScale:(CGFloat)scale
                              index:(NSInteger)index {
    if (!self.drawnLensActive) return;
    @try {
        if (index <= 0) {
            self.drawnLensView.frame =
                self.drawnTabHighlight.frame;
            [self drawnLensCallBoolSetter:
                @"updateGlassPlacementIfNeededWithAnimated:"
                value:NO];
            [self drawnLensUpdateIdleHole];
        }
        if (index >= 0 && index < 3) {
            CGAffineTransform t =
                CGAffineTransformMakeScale(scale, scale);
            self.drawnLensContentIcons[(NSUInteger)index]
                .transform = t;
            self.drawnLensContentLabels[(NSUInteger)index]
                .transform = t;
            self.drawnLensIdleIcons[(NSUInteger)index]
                .transform = t;
            self.drawnLensIdleLabels[(NSUInteger)index]
                .transform = t;
        }
    } @catch (NSException *e) {
        [self diagLog:@"FG LENS follow exception %@ %@ "
            "verdict=fallback-handdrawn", e.name, e.reason];
        self.drawnLensAvailable = NO;
        [self drawnLensCleanupWithReason:@"exception"];
        self.drawnTabHighlight.hidden = NO;
    }
}

/// Press: lift the pill into the host overlay as liquid
/// glass with a defined edge and hand its frame
/// to the jelly spring.
/// Idempotent — a fresh press during the settle spring
/// just re-grabs it (lift value carries over, no jump).
- (void)drawnTabDragLiftWithSource:(NSString *)source {
    if (!self.drawnTabHighlight || !self.drawnHost) return;
    self.drawnTabDragGeneration++;
    self.drawnTabDragSettling = NO;
    self.drawnTabJellySettleIndex = -1;
    [self.drawnTabHighlight.layer removeAllAnimations];
    self.drawnTabHighlight.transform = CGAffineTransformIdentity;
    if (!self.drawnTabDragLifted) {
        CGRect hostRect = [self.drawnHost convertRect:
            self.drawnTabHighlight.frame
            fromView:self.drawnTabGlass.contentView];
        [self.drawnTabHighlight removeFromSuperview];
        [self.drawnHost addSubview:self.drawnTabHighlight];
        self.drawnTabHighlight.frame = hostRect;
        // No shadow under the lifted lens (liquidglass12).
        [self drawnTabLiftIconsAbovePill];
        self.drawnTabDragLifted = YES;
        self.drawnTabDragging = YES;
        NSInteger sel = self.tabBarController ?
            self.tabBarController.selectedIndex : 0;
        if (sel < 0 || sel > 2) sel = 0;
        self.drawnTabDragNearest = sel;
        self.drawnTabDragGrabOffset = 0;
        self.drawnTabJellyCenterX = CGRectGetMidX(hostRect);
        self.drawnTabJellyTargetX = self.drawnTabJellyCenterX;
        self.drawnTabJellyVelocity = 0;
        self.drawnTabJellySquash = 0;
        self.drawnTabJellySquashVelocity = 0;
        self.drawnTabJellyLift = 0;
        self.drawnTabJellyLiftVelocity = 0;
    }
    BOOL dark = (self.drawnAppearanceStyle ==
                 UIUserInterfaceStyleDark);
    self.drawnTabHighlight.alpha = 1.0;
    [self diagLog:@"FG DRAWN highlight drag "
        "style=liquid-lens-band noshadow mag=1.08 body=%@ dark=%d src=%@",
        dark ? @"black0.03" : @"white0.04",
        (int)dark, source];
    // liquidglass14: frost OFF INSTANTLY, no crossfade.
    // The frost is a UIVisualEffectView backdrop; animating
    // its alpha (liquidglass7-13, 0.18s) left the backdrop
    // presentation layer rendering a grey capsule at the
    // origin while the lens pill dragged away — user
    // video 2026-12-14 "拖动还是有一块阴影在缓缓移出
    // 来", still present after drop-shadow removal (12)
    // and Custom buttons (13). Hidden + alpha 0 + all
    // animations removed in the same frame as lift, so
    // exactly ONE pill can render during drag. Body and
    // border also switch instantly; only the jelly lift
    // spring animates size/edge-layer opacity.
    [self.drawnTabHighlightFrost.layer removeAllAnimations];
    [self.drawnTabHighlight.contentView.layer
        removeAllAnimations];
    self.drawnTabHighlight.effect = nil;
    self.drawnTabHighlightFrost.hidden = YES;
    self.drawnTabHighlightFrost.alpha = 0.0;
    self.drawnTabHighlight.contentView.backgroundColor =
        CodaHighlightDragBodyColor(dark);
    self.drawnTabHighlight.layer.borderWidth = 1.5;
    self.drawnTabHighlight.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    [self diagLog:@"FG DRAWN highlight lift frost=hidden "
        "alpha=0 sublayers=%lu src=%@",
        (unsigned long)self.drawnTabHighlight.contentView
            .layer.sublayers.count, source];
    // liquidglass15 drag layer enumeration: every
    // highlight sublayer class/frame/opacity/hidden so
    // any remaining grey capsule can be named from log.
    for (CALayer *sub in self.drawnTabHighlight.contentView
             .layer.sublayers) {
        [self diagLog:@"FG DRAWN drag-layer %@ "
            "frame=%.0f,%.0f,%.0fx%.0f opacity=%.2f hidden=%d",
            NSStringFromClass([sub class]),
            sub.frame.origin.x, sub.frame.origin.y,
            sub.frame.size.width, sub.frame.size.height,
            sub.opacity, (int)sub.hidden];
    }
    [self diagLog:@"FG DRAWN drag-host subviews=%lu "
        "highlightFrame=%.0f,%.0f,%.0fx%.0f",
        (unsigned long)self.drawnHost.subviews.count,
        self.drawnTabHighlight.frame.origin.x,
        self.drawnTabHighlight.frame.origin.y,
        self.drawnTabHighlight.frame.size.width,
        self.drawnTabHighlight.frame.size.height];
    // v2.4 privatelens: private lens replaces the hand-drawn
    // pill only while lifted; failure keeps v2.3 exactly.
    BOOL lensOn = [self drawnLensActivateWithSource:source];
    self.drawnTabHighlight.hidden = lensOn;
    [self diagLog:@"FG LENS lift-result lens=%d src=%@",
        (int)lensOn, source];
    [self drawnTabJellyStart];
}
- (void)drawnTabJellyStart {
    if (self.drawnTabJellyLink) return;
    self.drawnTabJellyLastTime = 0;
    CADisplayLink *link = [CADisplayLink
        displayLinkWithTarget:self
                     selector:@selector(drawnTabJellyTick:)];
    [link addToRunLoop:[NSRunLoop mainRunLoop]
               forMode:NSRunLoopCommonModes];
    self.drawnTabJellyLink = link;
}
- (void)drawnTabJellyStop {
    [self.drawnTabJellyLink invalidate];
    self.drawnTabJellyLink = nil;
}
/// Jelly physics tick (v1.31 liquidglass6, user: native
/// pill has 果冻的灵动感). Centre follows the finger on
/// an underdamped spring (slight lag + overshoot, never
/// rigid 1:1, never rubber-band); squash stretches with
/// speed and wobbles on direction change/release; lift
/// 0->1 springs with overshoot for the press bounce and
/// back to 0 on settle. Pill only — icons/labels are
/// separate views and never deform.
- (void)drawnTabJellyTick:(CADisplayLink *)link {
    if (!self.drawnTabDragLifted || !self.drawnTabHighlight) {
        [self drawnTabJellyStop];
        return;
    }
    CFTimeInterval now = link.timestamp;
    CGFloat dt = self.drawnTabJellyLastTime > 0
        ? (CGFloat)(now - self.drawnTabJellyLastTime) : 1.0 / 60.0;
    self.drawnTabJellyLastTime = now;
    dt = MIN(MAX(dt, 0.001), 0.033);
    BOOL settling = self.drawnTabJellySettleIndex >= 0;
    // Sub-step for spring stability at 60Hz.
    for (NSInteger step = 0; step < 2; step++) {
        CGFloat h = dt / 2.0;
        CGFloat omega = settling ? 15.0 : 17.0;
        CGFloat zeta = settling ? 0.62 : 0.74;
        CGFloat accel = omega * omega *
                (self.drawnTabJellyTargetX -
                 self.drawnTabJellyCenterX) -
            2.0 * zeta * omega * self.drawnTabJellyVelocity;
        self.drawnTabJellyVelocity += accel * h;
        self.drawnTabJellyCenterX +=
            self.drawnTabJellyVelocity * h;
        CGFloat liftTarget = settling ? 0.0 : 1.0;
        CGFloat liftAccel = 19.0 * 19.0 *
                (liftTarget - self.drawnTabJellyLift) -
            2.0 * 0.58 * 19.0 * self.drawnTabJellyLiftVelocity;
        self.drawnTabJellyLiftVelocity += liftAccel * h;
        self.drawnTabJellyLift +=
            self.drawnTabJellyLiftVelocity * h;
        CGFloat stretchTarget = settling ? 0.0 :
            MIN(fabs(self.drawnTabJellyVelocity) / 2400.0, 0.065);
        CGFloat squashAccel = 24.0 * 24.0 *
                (stretchTarget - self.drawnTabJellySquash) -
            2.0 * 0.34 * 24.0 *
                self.drawnTabJellySquashVelocity;
        self.drawnTabJellySquashVelocity += squashAccel * h;
        self.drawnTabJellySquash +=
            self.drawnTabJellySquashVelocity * h;
    }
    self.drawnTabJellyLift =
        MIN(MAX(self.drawnTabJellyLift, -0.05), 1.12);
    self.drawnTabJellySquash =
        MIN(MAX(self.drawnTabJellySquash, -0.05), 0.09);
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGSize dragSize = [self drawnTabHighlightDragSize];
    CGFloat lift = self.drawnTabJellyLift;
    CGFloat w = ((tabW - 2.0) +
        (dragSize.width - (tabW - 2.0)) * lift) *
        (1.0 + self.drawnTabJellySquash);
    CGFloat hgt = ((tabH - 8.0) +
        (dragSize.height - (tabH - 8.0)) * lift) /
        (1.0 + self.drawnTabJellySquash * 0.75);
    CGFloat centerY = CGRectGetMidY(self.drawnTabFrame);
    // liquidglass14 single-pill guard: while lifted the
    // rest frost backdrop is hidden every tick, so no
    // second grey capsule can render at the origin.
    if (!self.drawnTabHighlightFrost.hidden)
        self.drawnTabHighlightFrost.hidden = YES;
    self.drawnTabHighlight.frame = CGRectMake(
        self.drawnTabJellyCenterX - w / 2.0,
        centerY - hgt / 2.0, w, hgt);
    self.drawnTabHighlight.layer.cornerRadius = hgt / 2.0;
    [self drawnTabHighlightUpdateEdgeLayers];
    // Lens magnification: icon+label under the pill scale
    // up to 1.08x, easing by distance to pill centre and
    // by lift, so it grows/shrinks smoothly as the pill
    // passes and restores on settle.
    if (self.drawnTabIconsLifted) {
        CGFloat liftC = MIN(MAX(lift, 0.0), 1.0);
        for (NSInteger i = 0; i < 3 &&
             i < (NSInteger)self.drawnTabIcons.count; i++) {
            CGFloat cx = CGRectGetMinX(self.drawnTabFrame) +
                [self drawnTabCenterXForIndex:i tabW:tabW];
            CGFloat d = fabs(self.drawnTabJellyCenterX - cx);
            CGFloat prox = MAX(0.0, 1.0 - d / tabW);
            CGFloat scale = 1.0 + 0.08 * prox * liftC;
            CGAffineTransform t =
                CGAffineTransformMakeScale(scale, scale);
            self.drawnTabIcons[(NSUInteger)i].transform = t;
            self.drawnTabLabels[(NSUInteger)i].transform = t;
            [self drawnLensFollowJellyWithScale:scale index:i];
        }
    } else if (self.drawnLensActive) {
        [self drawnLensFollowJellyWithScale:1.0 index:-1];
    }
    NSInteger nearest = [self drawnTabDragNearestForCenterX:
        self.drawnTabJellyCenterX];
    if (!settling && nearest != self.drawnTabDragNearest) {
        self.drawnTabDragNearest = nearest;
        [self drawnTabDragApplyTintForNearest:nearest];
    }
    if (settling &&
        fabs(self.drawnTabJellyTargetX -
             self.drawnTabJellyCenterX) < 0.6 &&
        fabs(self.drawnTabJellyVelocity) < 10.0 &&
        self.drawnTabJellyLift < 0.03 &&
        fabs(self.drawnTabJellySquash) < 0.004) {
        [self drawnTabJellyFinishSettle];
    }
}
/// Settle finished: reparent behind the buttons with the
/// exact at-rest frost. Generation-guarded so a re-grab
/// mid-settle never gets its pill yanked back.
- (void)drawnTabJellyFinishSettle {
    NSInteger index = self.drawnTabJellySettleIndex;
    if (index < 0 || index > 2) index = 0;
    if (self.drawnTabJellySettleGeneration !=
        self.drawnTabDragGeneration) return;
    [self drawnTabJellyStop];
    [self drawnLensCleanupWithReason:@"settle-finish"];
    self.drawnTabHighlight.hidden = NO;
    BOOL dark = (self.drawnAppearanceStyle ==
                 UIUserInterfaceStyleDark);
    [self.drawnTabHighlight removeFromSuperview];
    [self.drawnTabGlass.contentView
        insertSubview:self.drawnTabHighlight atIndex:0];
    CGFloat tabW = self.drawnTabFrame.size.width / 3.0;
    CGFloat tabH = self.drawnTabFrame.size.height;
    CGFloat centerX =
        [self drawnTabCenterXForIndex:index tabW:tabW];
    self.drawnTabHighlight.frame = CGRectMake(
        centerX - (tabW - 2.0) / 2.0, 4.0,
        tabW - 2.0, tabH - 8.0);
    self.drawnTabHighlight.layer.cornerRadius = 27.0;
    self.drawnTabHighlight.transform =
        CGAffineTransformIdentity;
    self.drawnTabHighlight.alpha = 1.0;
    self.drawnTabHighlight.effect = nil;
    self.drawnTabHighlightFrost.hidden = NO;
    self.drawnTabHighlightFrost.alpha =
        kCodaHighlightRestFrostAlpha;
    self.drawnTabHighlight.contentView.backgroundColor =
        CodaHighlightWashColor(dark);
    self.drawnTabHighlight.layer.borderWidth = 0.5;
    self.drawnTabHighlight.layer.borderColor =
        CodaHighlightRestBorderColor(dark).CGColor;
    self.drawnTabJellyLift = 0;
    [self drawnTabHighlightUpdateEdgeLayers];
    [self drawnTabRestoreIconsIntoButtons];
    [self diagLog:@"FG DRAWN highlight rest "
        "style=thin-blur-055 wash=%@ dark=%d src=settle",
        dark ? @"white0.01" : @"black0.01", (int)dark];
    self.drawnTabJellySettleIndex = -1;
    self.drawnTabDragLifted = NO;
    self.drawnTabDragSettling = NO;
    self.drawnTabDragging = NO;
    [self drawnRefreshTabSelection];
}
/// Release/cancel/tap: jelly-spring the overlay pill to
/// tab i's rest centre, crossfading liquid -> frost as
/// it lands; finish reparents it behind the buttons.
- (void)drawnTabDragSettleToIndex:(NSInteger)index {
    if (!self.drawnTabDragLifted) {
        self.drawnTabDragging = NO;
        [self drawnRefreshTabSelection];
        return;
    }
    if (index < 0 || index > 2) index = 0;
    self.drawnTabDragSettling = YES;
    self.drawnTabDragNearest = index;
    self.drawnTabJellySettleIndex = index;
    self.drawnTabJellySettleGeneration =
        ++self.drawnTabDragGeneration;
    CGRect rest = [self drawnTabHighlightRestRectForIndex:index];
    self.drawnTabJellyTargetX = CGRectGetMidX(rest);
    BOOL dark = (self.drawnAppearanceStyle ==
                 UIUserInterfaceStyleDark);
    // liquidglass14: NO frost crossfade during settle
    // travel either — fading the backdrop in over 0.30s
    // while the spring was still moving rendered a grey
    // capsule slowly emerging behind the lens. Frost
    // stays hidden until drawnTabJellyFinishSettle
    // restores it at the exact rest rect in one frame.
    (void)dark;
    [self.drawnTabHighlightFrost.layer removeAllAnimations];
    self.drawnTabHighlightFrost.hidden = YES;
    self.drawnTabHighlightFrost.alpha = 0.0;
    if (self.drawnLensActive)
        [self drawnLensSetLifted:NO animated:YES
                          source:@"settle"];
    [self drawnTabJellyStart];
}
- (void)drawnTabTouchDown:(UIButton *)sender
                withEvent:(UIEvent *)event {
    // v1.31 liquidglass6: native lifts into liquid glass
    // on press-HOLD （按住）, not only once dragging. Lift
    // after 0.15s still down; a quick tap releases first
    // and never flashes liquid. Pan Began lifts at once.
    if (![self drawnTabDragAllowed] ||
        self.drawnTabDragLifted) return;
    // liquidglass18: remember finger x so the hold-lift
    // frame lands directly under the finger, even when
    // pressing a tab other than the selected one.
    UITouch *touch = event.allTouches.anyObject;
    self.drawnTabPressFingerX = touch
        ? [touch locationInView:self.drawnHost].x
        : CGRectGetMidX([self.drawnHost convertRect:sender.frame
                                           fromView:sender.superview]);
    NSInteger token = ++self.drawnTabPressToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.15 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf ||
            token != strongSelf.drawnTabPressToken ||
            strongSelf.drawnTabDragLifted ||
            ![strongSelf drawnTabDragAllowed]) return;
        [strongSelf drawnTabDragLiftWithSource:@"hold"];
        strongSelf.drawnTabJellyTargetX =
            [strongSelf drawnTabDragClampedCenterX:
                strongSelf.drawnTabPressFingerX];
        NSInteger nearest = [strongSelf
            drawnTabDragNearestForCenterX:
                strongSelf.drawnTabJellyTargetX];
        strongSelf.drawnTabDragNearest = nearest;
        [strongSelf drawnTabDragApplyTintForNearest:nearest];
        [strongSelf diagLog:@"FG DRAWN tab-hold finger=%.0f "
            "target=%.0f nearest=%ld",
            strongSelf.drawnTabPressFingerX,
            strongSelf.drawnTabJellyTargetX, (long)nearest];
    });
}
- (void)drawnTabTouchCancelled:(UIButton *)sender {
    self.drawnTabPressToken++;
    // The pan owns the pill once it has begun (it cancels
    // the button touch); only settle here for a press that
    // ended without ever becoming a drag.
    UIGestureRecognizerState panState = self.drawnTabDragPan.state;
    if (panState == UIGestureRecognizerStateBegan ||
        panState == UIGestureRecognizerStateChanged) return;
    if (!self.drawnTabDragLifted || self.drawnTabDragSettling)
        return;
    NSInteger sel = self.tabBarController ?
        self.tabBarController.selectedIndex : 0;
    [self drawnTabDragSettleToIndex:sel];
    [self drawnRefreshTabSelection];
}
- (void)drawnTabDragPan:(UIPanGestureRecognizer *)pan {
    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            if (![self drawnTabDragAllowed]) return;
            self.drawnTabPressToken++;
            if (!self.drawnTabDragLifted)
                [self drawnTabDragLiftWithSource:@"drag"];
            CGPoint loc = [pan locationInView:self.drawnHost];
            // liquidglass18 (user): transparent frame sits
            // DIRECTLY at the finger, not anchored to the
            // original selected tab. No grab offset; jelly
            // centre targets finger x (clamped to first/
            // last item centres).
            self.drawnTabDragGrabOffset = 0;
            self.drawnTabJellyTargetX =
                [self drawnTabDragClampedCenterX:loc.x];
            [self diagLog:@"FG DRAWN tab-drag begin sel=%ld nearest=%ld",
                (long)self.tabBarController.selectedIndex,
                (long)self.drawnTabDragNearest];
            // fall through to set the jelly target this frame
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.drawnTabDragLifted ||
                self.drawnTabDragSettling) return;
            CGPoint loc = [pan locationInView:self.drawnHost];
            // Jelly target only; the spring tick owns the
            // frame, squash and live red tint.
            self.drawnTabJellyTargetX =
                [self drawnTabDragClampedCenterX:loc.x];
            break;
        }
        case UIGestureRecognizerStateEnded: {
            if (!self.drawnTabDragLifted) return;
            // Project the jelly centre a touch so a fast
            // flick selects where the pill is heading.
            CGFloat projected = [self drawnTabDragClampedCenterX:
                self.drawnTabJellyCenterX +
                self.drawnTabJellyVelocity * 0.12];
            NSInteger nearest =
                [self drawnTabDragNearestForCenterX:projected];
            [self diagLog:@"FG DRAWN tab-drag end sel=%ld nearest=%ld",
                (long)self.tabBarController.selectedIndex,
                (long)nearest];
            // Select through the exact tap path (switch, or
            // reselect-to-top); settling flag stops the tap
            // handler settling twice. Then spring home.
            self.drawnTabDragSettling = YES;
            [self drawnTabButtonTapped:
                self.drawnTabButtons[(NSUInteger)nearest]];
            [self drawnTabDragSettleToIndex:nearest];
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            if (!self.drawnTabDragLifted) return;
            [self diagLog:@"FG DRAWN tab-drag cancel sel=%ld",
                (long)self.tabBarController.selectedIndex];
            NSInteger sel = self.tabBarController ?
                self.tabBarController.selectedIndex : 0;
            [self drawnTabDragSettleToIndex:sel];
            [self drawnRefreshTabSelection];
            break;
        }
        default:
            break;
    }
}

/// Drawn tab button: switch tab (property assignment, same
/// mechanism as the Safari side buttons), show expanded, and
/// re-anchor on the new tab. Reselect returns the page to
/// the top like native (user report 2026-12-14: expanded,
/// tapping the selected tab did nothing): pop to root when
/// a navigation stack is actually pushed, otherwise scroll
/// the current tab's main scroll view to its top (animated,
/// top = -adjustedContentInset.top). Momentum-only
/// suppression (same as capsule tap) keeps the new tab's
/// restored offset, the animated scroll-to-top, or any
/// inertia already in motion from instantly re-collapsing
/// it; an actively sliding finger may still collapse it.
- (void)drawnTabButtonTapped:(UIButton *)sender {
    self.drawnTabPressToken++;
    if (![self drawnActionsAllowed]) return;
    NSInteger index = sender.tag - 2000;
    // v1.31: a quick tap lifted the pill on touch-down; spring
    // it to the tapped tab's rest rect (the pan-ended path
    // pre-sets settling and settles itself). Without a lift,
    // drawnRefreshTabSelection slides the pill as in v1.30.
    if (self.drawnTabDragLifted && !self.drawnTabDragSettling) {
        [self drawnTabDragSettleToIndex:index];
    }
    UITabBarController *tabs = self.tabBarController;
    if (index < 0 || index >= 3) return;
    NSArray<NSString *> *names = @[@"推荐", @"探索", @"音乐库"];
    [self diagLog:@"FG DRAWN tab-switch %ld->%ld %@",
        (long)tabs.selectedIndex, (long)index, names[(NSUInteger)index]];
    if (tabs.selectedIndex == index) {
        UIViewController *vc = tabs.selectedViewController;
        UINavigationController *nav =
            [vc isKindOfClass:[UINavigationController class]]
                ? (UINavigationController *)vc
                : vc.navigationController;
        if (nav && nav.viewControllers.count > 1) {
            // Pushed stack: native re-tap pops to root first.
            // The tick's navigation-identity change re-anchors
            // and preserves the (expanded) state.
            [self diagLog:@"FG DRAWN reselect pop-to-root sel=%ld depth=%ld",
                (long)index, (long)nav.viewControllers.count];
            [nav popToRootViewControllerAnimated:YES];
            [self drawnRefreshTabSelection];
            [self drawnSetCollapsed:NO animated:YES
                            trigger:@"reselect"
                             offset:self.drawnLastOffset];
            return;
        }
        UIScrollView *scroll = [self mainScrollViewForSelectedTab];
        if (!scroll) {
            [self diagLog:@"FG DRAWN reselect-top no-scroll sel=%ld",
                (long)index];
            [self drawnSetCollapsed:NO animated:YES
                            trigger:@"reselect-top"
                             offset:self.drawnLastOffset];
            return;
        }
        CGFloat topOffset = -scroll.adjustedContentInset.top;
        CGFloat fromOffset = scroll.contentOffset.y;
        if (index == 1 && self.exploreTopSearchEnabled &&
            fromOffset <= topOffset + 1) {
            // v1.35 test: already at Explore top — pop search.
            [self diagLog:@"FG DRAWN reselect-top at-top search=1 offY=%.0f",
                fromOffset];
            [self focusExploreSearchField:@"drawn-tab"];
            return;
        }
        self.drawnLastSelected = index;
        self.drawnScrollView = scroll;
        self.drawnAnchorOffset = topOffset;
        self.drawnLastOffset = fromOffset;
        [self drawnRefreshTabSelection];
        // Suppression armed at the starting offset: the
        // animated scroll up (finger off) must not collapse
        // the bar on the way (the normal anchor rule would,
        // measured from the top anchor); a finger grab +
        // drag down still collapses from the catch point.
        [self drawnArmCollapseSuppressionWithTrigger:@"reselect-top"
                                              scroll:scroll
                                              offset:fromOffset];
        [self drawnSetCollapsed:NO animated:YES
                        trigger:@"reselect-top" offset:fromOffset];
        [scroll setContentOffset:CGPointMake(scroll.contentOffset.x,
                                              topOffset)
                        animated:YES];
        [self diagLog:@"FG DRAWN reselect-top sel=%ld %@ fromOffY=%.0f topOffY=%.0f insetTop=%.0f",
            (long)index, names[(NSUInteger)index], fromOffset,
            topOffset, scroll.adjustedContentInset.top];
        return;
    }
    tabs.selectedIndex = index;
    self.drawnLastSelected = index;
    self.drawnScrollView = nil;
    CGFloat offset = 0;
    UIScrollView *scroll = nil;
    [self drawnResolveScrollView:&scroll offset:&offset
                    forceCommit:YES changed:NULL stable:NULL];
    self.drawnAnchorOffset = offset;
    self.drawnLastOffset = offset;
    [self drawnRefreshTabSelection];
    [self drawnArmCollapseSuppressionWithTrigger:@"tab-switch"
                                          scroll:scroll offset:offset];
    [self drawnSetCollapsed:NO animated:YES
                    trigger:@"tab-switch" offset:offset];
}

/// Metadata sync for both drawn players. Same source
/// (MPNowPlayingInfoCenter), same stale-rate guard, same
/// optimistic grace, same swipe slide (on the visible player)
/// as refreshNowPlaying. Called on entry, every heartbeat, and
/// after actions.
- (void)refreshDrawnNowPlaying {
    if (!self.drawnHost) return;
    NSDictionary *info = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    // v1.33 test (lyrics toggle): resolved song text (toggle
    // OFF) or raw Now Playing text (toggle ON) — see
    // resolveBarMetadataFromInfo:.
    NSString *title = nil;
    NSString *artist = nil;
    NSString *album = nil;
    [self resolveBarMetadataFromInfo:info title:&title artist:&artist album:&album];
    if (title.length == 0) title = @"未在播放";
    NSString *subtitle = [self barSubtitleForDisplayTitle:title artist:artist album:album];
    // v1.33 test (lyrics smooth): same song-identity rule as the
    // Safari capsule — lyric lines swap only the title text, no
    // crossfade/slide/spinner, subtitle marquee uninterrupted.
    NSString *songTitle = nil;
    NSString *songIdentity = [self barSongIdentityForInfo:info
                                             displayTitle:title
                                                   artist:artist
                                                    album:album
                                                songTitle:&songTitle];
    BOOL trackChanged = songIdentity.length > 0 &&
        self.lastBarSongIdentity.length > 0 &&
        ![songIdentity isEqualToString:self.lastBarSongIdentity];
    if (songIdentity.length > 0) self.lastBarSongIdentity = songIdentity;
    [self noteBarDisplayTitle:title songIdentity:songIdentity];
    BOOL slide = NO;
    BOOL slideLeft = self.slideNext;
    if (self.slidePending) {
        if (trackChanged) {
            slide = YES;
            self.slidePending = NO;
            self.slidePendingSince = nil;
        } else {
            NSTimeInterval waited = self.slidePendingSince ?
                [[NSDate date] timeIntervalSinceDate:self.slidePendingSince] : 0;
            if (waited > kSlidePendingTimeout) {
                self.slidePending = NO;
                self.slidePendingSince = nil;
                [self diagLog:@"FG DRAWN slide timeout (no new title in %.1fs)", waited];
            }
        }
    }
    self.lastTrackTitle = songTitle.length > 0 ? songTitle : title;

    void (^applyText)(void) = ^{
        self.drawnExpandedTitle.text = title;
        self.drawnExpandedSubtitle.text = subtitle;
        self.drawnPillTitle.text = title;
        self.drawnPillSubtitle.text = subtitle;
    };

    UIView *visibleContent = self.drawnCollapsed ? self.drawnPillContent
                                                  : self.drawnExpandedContent;
    if (slide && visibleContent) {
        UIView *snap = [visibleContent snapshotViewAfterScreenUpdates:NO];
        if (snap) {
            snap.frame = visibleContent.frame;
            [visibleContent.superview addSubview:snap];
            applyText();
            CGFloat w = visibleContent.bounds.size.width;
            CGFloat dir = slideLeft ? 1.0 : -1.0;
            visibleContent.transform = CGAffineTransformMakeTranslation(dir * w, 0);
            visibleContent.alpha = 0;
            [UIView animateWithDuration:0.3 delay:0
                                options:UIViewAnimationOptionCurveEaseInOut
                             animations:^{
                snap.transform = CGAffineTransformMakeTranslation(-dir * w, 0);
                snap.alpha = 0;
                visibleContent.transform = CGAffineTransformIdentity;
                visibleContent.alpha = 1;
            } completion:^(BOOL finished) {
                [snap removeFromSuperview];
            }];
        } else {
            applyText();
        }
    } else if (trackChanged && visibleContent) {
        applyText();
        visibleContent.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{
            visibleContent.alpha = 1;
        }];
    } else {
        applyText();
    }

    // v1.33 test (lyrics smooth): covers are per-song (see the
    // Safari capsule) — set once per song per surface, so lyric
    // lines do not flicker the artwork.
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (![songIdentity isEqualToString:self.lastDrawnCoverIdentity ?: @""] ||
        (artwork && !self.drawnExpandedCover.image)) {
        UIImage *image = artwork ? [artwork imageWithSize:CGSizeMake(60, 60)] : nil;
        if (image || !artwork) {
            self.drawnExpandedCover.image = image;
            self.drawnPillCover.image = image;
            self.lastDrawnCoverIdentity = songIdentity;
        }
    }

    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    BOOL ratePlaying = rate && [rate doubleValue] > 0.0;
    NSString *rawTitle = ((NSString *)info[MPMediaItemPropertyTitle]).length > 0
        ? (songTitle.length > 0 ? songTitle : title) : nil;
    BOOL hasRealTitle = rawTitle.length > 0;
    // v1.33: rate is only trusted after a real-playback write
    // (elapsed advancing in writes); Coda's restore write says
    // rate 1.0 for a paused track, and read-side elapsed is
    // extrapolated from that rate, so neither proves playback.
    BOOL playing = ratePlaying && hasRealTitle &&
        self.seenRealPlaybackWrite;
    // v1.33 test (lyrics smooth): spinner identity is the song,
    // so a lyric line never re-enters loading.
    NSString *identity = rawTitle.length > 0 ? songIdentity : nil;
    [self notePlaybackSyncRatePlaying:ratePlaying
                              playing:playing
                              elapsed:info[MPNowPlayingInfoPropertyElapsedPlaybackTime]
                         titleChanged:trackChanged
                             identity:identity];
}


#pragma mark - Notifications

- (void)defaultsDidChange:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self defaultsDidChange:note]; });
        return;
    }
    // v2.2: NSUserDefaultsDidChangeNotification
    // fires for EVERY defaults write, including the widget
    // bridge publishing playback info into the shared suite
    // ~2x/sec while playing. Sampled stacks proved each fire
    // ran applyCurrentStyle -> applySafariStyle -> full-tree
    // locateAccessory sweeps (~50ms, hitch50 twice a second
    // while scrolling). Snapshot only the plugin's own
    // settings (standard defaults + widget suite settings);
    // unrelated bridge/host writes leave the snapshot
    // unchanged and return immediately. A real settings
    // change still applies exactly as before. The suite
    // defaults object is cached once and read raw (no
    // registerDefaults per fire), so the check itself stays
    // cheap. First fire has no snapshot and applies once.
    static NSDictionary *lastSettingsSnapshot = nil;
    static NSUserDefaults *widgetSuiteDefaults = nil;
    if (!widgetSuiteDefaults) {
        widgetSuiteDefaults =
            [[NSUserDefaults alloc] initWithSuiteName:CodaWidgetGroupID()];
    }
    NSUserDefaults *std = [NSUserDefaults standardUserDefaults];
    NSDictionary *snapshot = @{
        kStyleDefaultsKey: [std objectForKey:kStyleDefaultsKey] ?: [NSNull null],
        kDiagLogEnabledDefaultsKey: [std objectForKey:kDiagLogEnabledDefaultsKey] ?: [NSNull null],
        kBarLyricsEnabledDefaultsKey: [std objectForKey:kBarLyricsEnabledDefaultsKey] ?: [NSNull null],
        kAutoPlayModeDefaultsKey: [std objectForKey:kAutoPlayModeDefaultsKey] ?: [NSNull null],
        kAutoPlayOnLaunchDefaultsKey: [std objectForKey:kAutoPlayOnLaunchDefaultsKey] ?: [NSNull null],
        kExploreTopSearchDefaultsKey: [std objectForKey:kExploreTopSearchDefaultsKey] ?: [NSNull null],
        @"widgetBackgroundMode": [widgetSuiteDefaults objectForKey:@"widgetBackgroundMode"] ?: [NSNull null],
        @"widgetSpinMode": [widgetSuiteDefaults objectForKey:@"widgetSpinMode"] ?: [NSNull null],
        @"widgetLyricsEnabled": [widgetSuiteDefaults objectForKey:@"widgetLyricsEnabled"] ?: [NSNull null],
        @"widgetLogEnabled": [widgetSuiteDefaults objectForKey:@"widgetLogEnabled"] ?: [NSNull null],
    };
    if (lastSettingsSnapshot &&
        [snapshot isEqualToDictionary:lastSettingsSnapshot]) {
        return;
    }
    lastSettingsSnapshot = snapshot;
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
    // Page change (push/pop/tab): refresh bar colour
    // detection immediately, not after freeze+sustain.
    // A modal appearing itself is skipped by the
    // manager's modal guard in each burst phase.
    if (self.presentingViewController == nil) {
        [[CodaTweakManager sharedManager]
            appearancePageChangeRefresh:@"will-appear"];
    }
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
        [[CodaTweakManager sharedManager]
            cancelDismissalShrinkForInteraction:@"tab-switch"];
        [[CodaTweakManager sharedManager]
            appearancePageChangeRefresh:@"tab-switch"];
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

/// v1.33 test (lyrics toggle): observe every Now Playing write
/// so the true song metadata is cached at track start, before
/// 0.1.8's lock-screen lyric lines overwrite title/artist.
/// Observation only — the info dict is passed through untouched,
/// so the lock screen keeps showing lyrics either way.
@interface MPNowPlayingInfoCenter (CodaTweakLyrics)
- (void)codaTweak_setNowPlayingInfo:(NSDictionary *)info;
@end

// v2.2: coalesced Now Playing forwarding reverted.
// Sampling proved the scroll hitch was defaultsDidChange sweeping
// the accessory tree (round8 snapshot gate), not the system
// setter (origNowPlaying ~0), so every write forwards as before
// and lock-screen progress/lyrics carry no low-frequency risk.
@implementation MPNowPlayingInfoCenter (CodaTweakLyrics)
- (void)codaTweak_setNowPlayingInfo:(NSDictionary *)info {
    [[CodaTweakManager sharedManager] noteNowPlayingInfoWrite:info];
    // After the exchange this selector holds the ORIGINAL setter.
    [self codaTweak_setNowPlayingInfo:info];
}
@end

static void CodaInstallNowPlayingInfoSwizzle(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [MPNowPlayingInfoCenter class];
        Method orig = class_getInstanceMethod(cls, @selector(setNowPlayingInfo:));
        Method replacement = class_getInstanceMethod(cls, @selector(codaTweak_setNowPlayingInfo:));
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
        // v1.33 test (lyrics toggle): hook Now Playing writes
        // now, synchronously at load, so the first track-start
        // write is seen and cached.
        CodaInstallNowPlayingInfoSwizzle();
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
            if (manager.diagLogEnabled) { [manager traceStart]; }
            [manager startInstallRetryTimer];
            [manager installIfNeeded];
            // Test (autoplay mode): launch entry auto-play
            // for 首次进入 / 每次打开, once per launch.
            [manager scheduleAutoPlayForEntry:@"launch"];
            // Poll for the Settings page so its nav bar gets the
            // "x插件" entry button (v3) — backup to the swizzle.
            [manager startSettingsEntryTimer];
        });
    }
}
