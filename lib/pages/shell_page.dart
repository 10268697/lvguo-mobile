import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/native_bridge.dart';
import '../core/theme.dart';
import '../core/update_service.dart';
import '../widgets/glass.dart';
import '../widgets/modern_icons.dart';
import 'browse_page.dart';
import 'feed_page.dart';
import 'home_page.dart';
import 'me_page.dart';
import 'rank_page.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> with WidgetsBindingObserver {
  int _index = 0;
  final Set<int> _visited = {0};
  final ValueNotifier<Brightness> _barBrightness = ValueNotifier(Brightness.light);
  DateTime? _lastBackPressAt;

  // 系统导航模式：0 三键 / 1 双键 / 2 手势 / -1 未知。
  // 手势模式下部分 ROM 仍会上报导航栏高度，仅靠 inset 数值会让底部条白白抬起 48dp。
  int _navMode = -1;
  double _lastBottomPadding = -1;

  Future<void> _refreshNavMode() async {
    final mode = await NativeBridge.getNavigationMode();
    if (!mounted || mode == _navMode) return;
    setState(() => _navMode = mode);
  }

  void _handleRootBack() {
    if (_index != 0) {
      _switchTab(0);
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressAt == null || now.difference(_lastBackPressAt!) > const Duration(seconds: 2)) {
      _lastBackPressAt = now;
      HapticFeedback.lightImpact();
      showLvguoToast(
        context,
        '再按一次退出绿果',
        margin: EdgeInsets.fromLTRB(56, 0, 56, 92 + MediaQuery.paddingOf(context).bottom),
      );
      return;
    }
    SystemNavigator.pop();
  }

  static const _tabs = [
    (ModernIconType.navHome, '首页'),
    (ModernIconType.navFeed, '刷剧'),
    (ModernIconType.navRank, '榜单'),
    (ModernIconType.navBrowse, '分类'),
    (ModernIconType.navMe, '我的'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppState.instance.addListener(_onAppStateChanged);
    _refreshNavMode();
    _scheduleBackgroundPreload();
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) UpdateService.instance.checkOnLaunch(context);
    });
  }

  /// 首页首屏之后走独立后台通道预载：搜索热词、榜单首榜、分类筛选与首屏、我的、刷剧全量预热，绝不阻塞前台点击
  Future<void> _scheduleBackgroundPreload() async {
    await Future.delayed(const Duration(milliseconds: 120));
    if (!mounted || !LvguoCore.instance.isInitialized) return;
    // 1. 优先并行预载搜索热榜 + 榜单/分类配置 + 榜单默认首榜（推荐榜/热播榜/新剧榜）
    dynamic catOptRes;
    try {
      final catOptFuture = LvguoCore.instance
          .call('category.options', {'type': 'all'}, false, true)
          .catchError((_) => null);
      await Future.wait([
        LvguoCore.instance.call('rank', {'board': 'ranklist_hot_search_sc', 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
        LvguoCore.instance.call('rank', {'board': 'ranklist_hot_play_sc', 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
        catOptFuture,
        LvguoCore.instance.call('category.list', {'type': 'all', 'board': 'ranklist_hot_sc', 'selected': <String, String>{}, 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
        LvguoCore.instance.call('category.list', {'type': 'all', 'board': 'ranklist_hot_play_sc', 'selected': <String, String>{}, 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
        LvguoCore.instance.call('category.list', {'type': 'all', 'board': 'ranklist_new_rank_sc', 'selected': <String, String>{}, 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
      ]);
      catOptRes = await catOptFuture;
    } catch (_) {}

    if (!mounted) return;
    // 若分类页默认选中的 board 与 ranklist_hot_sc 不同，也一并后台预载其首屏
    String browseDefaultBoard = '';
    if (catOptRes is Map && catOptRes['boards'] is List) {
      for (final raw in (catOptRes['boards'] as List).whereType<Map>()) {
        final groups = raw['groups'] ?? raw['filters'] ?? raw['dimensions'];
        if (groups is List && groups.isNotEmpty) {
          browseDefaultBoard = (raw['id'] ?? '').toString();
          break;
        }
      }
    }

    // 2. 并行预载刷剧首屏 + 分类默认板 + 我的数据
    try {
      final feedFuture = LvguoCore.instance
          .call('foryou', {'channel': '16', 'offset': 0, 'cell': '', 'session': ''}, false, true)
          .catchError((_) => null);

      await Future.wait([
        feedFuture,
        if (browseDefaultBoard.isNotEmpty &&
            browseDefaultBoard != 'ranklist_hot_sc' &&
            browseDefaultBoard != 'ranklist_hot_play_sc' &&
            browseDefaultBoard != 'ranklist_new_rank_sc')
          LvguoCore.instance.call('category.list', {'type': 'all', 'board': browseDefaultBoard, 'selected': <String, String>{}, 'offset': 0, 'session': ''}, false, true).catchError((_) => null),
        LvguoCore.instance.call('history.list', {'limit': 60}, false, true).catchError((_) => null),
        if (AppState.instance.loggedIn) ...[
          LvguoCore.instance.call('favorites.list', {}, false, true).catchError((_) => null),
          LvguoCore.instance.call('reservations.list', {'online': true}, false, true).catchError((_) => null),
          LvguoCore.instance.call('reservations.list', {'online': false}, false, true).catchError((_) => null),
        ],
      ]);

      // 3. 进一步预热「刷剧」前 2 条的封面图 + 详情 + 首集播放地址，并静默挂载 FeedPage 预缓冲首视频首帧
      final feedRes = await feedFuture;
      if (mounted && feedRes is Map) {
        final rawMap = Map<String, dynamic>.from(feedRes);
        final page = rawMap['page'];
        final rawList = (rawMap['items'] is List)
            ? rawMap['items']
            : (page is Map && page['items'] is List ? page['items'] : null);
        if (rawList is List && rawList.isNotEmpty) {
          final items = rawList.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).take(2).toList();
          final q = AppState.instance.preferredQuality;
          for (final it in items) {
            if (!mounted) break;
            final cover = pickCover(it);
            if (cover.isNotEmpty) {
              precacheImage(CachedNetworkImageProvider(cover), context).catchError((_) {});
            }
            final sid = pickId(it);
            String vid = (it['vid'] ?? it['firstVid'] ?? it['itemId'] ?? '').toString();
            if (vid.isEmpty && sid.isNotEmpty) {
              final d = await LvguoCore.instance.call('detail', {'id': sid, 'lite': true}, false, true).catchError((_) => null);
              if (d is Map) {
                final detailMap = (d['detail'] is Map) ? Map<String, dynamic>.from(d['detail'] as Map) : Map<String, dynamic>.from(d);
                final eps = detailMap['episodes'];
                if (eps is List && eps.isNotEmpty && eps.first is Map) {
                  vid = (eps.first['vid'] ?? eps.first['itemId'] ?? eps.first['id'] ?? '').toString();
                }
              }
            }
            if (vid.isNotEmpty) {
              LvguoCore.instance.call('play', {'vid': vid, 'q': q}, false, true).catchError((_) => null);
            }
          }
          // 静默预挂载 FeedPage（isActive=false），让首条视频解码器在后台预先就绪，切过去瞬间出画面
          if (mounted && !_visited.contains(1)) {
            setState(() => _visited.add(1));
          }
        }
      }
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBarBrightness();
    // 用户在系统设置里切换导航方式后，inset 会变，此时重新读一次导航模式
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    if ((bottom - _lastBottomPadding).abs() > 1) {
      _lastBottomPadding = bottom;
      _refreshNavMode();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppState.instance.removeListener(_onAppStateChanged);
    _barBrightness.dispose();
    super.dispose();
  }

  /// 系统里切换导航方式（三键 ↔ 手势）、旋转、折叠屏展开都会改变 insets。
  /// 部分 ROM 不一定会让 MediaQuery 及时重建，这里强制重排并重读导航模式。
  @override
  void didChangeMetrics() {
    if (!mounted) return;
    setState(() {});
    _refreshNavMode();
  }

  /// 设置页改「底部适配」后立刻按新值重排，不用重启
  void _onAppStateChanged() {
    if (mounted) setState(() {});
  }

  void _syncBarBrightness() {
    final c = LvguoColors.of(context);
    final next = (_index == 1 || c.isDark) ? Brightness.dark : Brightness.light;
    if (_barBrightness.value != next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _barBrightness.value != next) {
          _barBrightness.value = next;
        }
      });
    }
  }

  void _switchTab(int idx) {
    if (idx >= 0 && idx < _tabs.length && idx != _index) {
      final c = LvguoColors.of(context);
      final next = (idx == 1 || c.isDark) ? Brightness.dark : Brightness.light;
      setState(() {
        _index = idx;
        _visited.add(idx);
      });
      if (_barBrightness.value != next) {
        _barBrightness.value = next;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isTab = Responsive.isTablet(context);
    final isFeedDark = _index == 1;
    final darkBar = isFeedDark || c.isDark;

    // 懒加载 + 丝滑淡入微缩放切换动画：保留各 Tab 滚动状态的同时，切换页面不再生硬跳切
    final pages = <Widget>[
      HomePage(onSwitchTab: _switchTab),
      _visited.contains(1) ? FeedPage(isActive: _index == 1) : const SizedBox.shrink(),
      _visited.contains(2) ? const RankPage() : const SizedBox.shrink(),
      _visited.contains(3) ? const BrowsePage() : const SizedBox.shrink(),
      _visited.contains(4) ? const MePage() : const SizedBox.shrink(),
    ];

    final body = Stack(
      fit: StackFit.expand,
      children: List.generate(pages.length, (i) {
        final active = i == _index;
        return IgnorePointer(
          ignoring: !active,
          child: AnimatedOpacity(
            opacity: active ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: AnimatedScale(
              scale: active ? 1.0 : 0.975,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: TickerMode(
                enabled: active,
                child: pages[i],
              ),
            ),
          ),
        );
      }),
    );

    if (isTab) {
      // Android 平板大屏布局：紧凑 iOS 27 液态玻璃侧边栏
      return Scaffold(
        backgroundColor: isFeedDark ? Colors.black : c.bg,
        body: Stack(
          children: [
            Row(
              children: [
                const SizedBox(width: 74),
                Expanded(child: body),
              ],
            ),
            Positioned(
              left: 8,
              top: 10 + MediaQuery.paddingOf(context).top,
              bottom: 10 + MediaQuery.paddingOf(context).bottom,
              width: 58,
              child: LiquidGlass(
                borderRadius: BorderRadius.circular(22),
                darkOverride: isFeedDark,
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 5),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: Image.asset('assets/images/logo.png', width: 28, height: 28),
                    ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: Column(
                        children: List.generate(_tabs.length, (i) {
                          final on = i == _index;
                          final t = _tabs[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _switchTab(i),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  color: on
                                      ? (darkBar
                                          ? Colors.white.withValues(alpha: 0.14)
                                          : c.accent.withValues(alpha: 0.13))
                                      : Colors.transparent,
                                ),
                                child: Column(
                                  children: [
                                    ModernIcon(
                                      t.$1,
                                      size: 20,
                                      active: on,
                                      color: on
                                          ? (isFeedDark ? const Color(0xFFA6E86A) : c.accentText)
                                          : (isFeedDark ? Colors.white70 : c.t2),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      t.$2,
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                        color: on
                                            ? (isFeedDark ? const Color(0xFFA6E86A) : c.accentText)
                                            : (isFeedDark ? Colors.white70 : c.t2),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 手机端：Impeller 真机启用 liquid_glass_widgets 原生 GlassQuality.premium（光学折射 + 镜面高光 + 果冻指示器）
    final activeColor = isFeedDark ? const Color(0xFFA6E86A) : c.accentText;
    final inactiveColor = darkBar ? Colors.white.withValues(alpha: 0.78) : c.t2;
    // 系统底部安全区判定。
    // 实测 K90 Max 三组读数（上报安全区 / 系统手势区 / navigation_mode）：
    //   全面屏 0 / 0 / 2    全面屏+手势条 18 / 20 / 2    导航按键 43 / 47 / 0
    // 关键：导航按键模式下手势区也有值（47），所以「手势区有高度就算手势」会把三键机
    // 误判成手势机、导致底部条贴底压住导航键。这台机器 navigation_mode 是可靠的
    // （2=手势，0=导航键），以它为主判据；拿不到模式时才退回安全区数值。
    final rawBottomInset = MediaQuery.viewPaddingOf(context).bottom;
    // 手动指定优先（-1 自动）：个别 ROM 自动识别不准时由用户定，设置会持久化
    final int manual = AppState.instance.navAdaptMode;
    final bool gestureNav;
    if (manual == 1) {
      gestureNav = true;
    } else if (manual == 0) {
      gestureNav = false;
    } else if (_navMode == 2) {
      gestureNav = true;
    } else if (_navMode == 0 || _navMode == 1) {
      gestureNav = false;
    } else {
      // 读不到导航模式：手势区的 inset 一般不超过 32dp，导航栏至少 40dp
      gestureNav = rawBottomInset < 40;
    }
    final double systemBottomInset = gestureNav ? 0 : rawBottomInset;
    // 导航栏区的底色：与 Scaffold 背景一致，保证铺底和页面是同一个色。
    final barBase = isFeedDark ? Colors.black : c.bg;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: darkBar ? Brightness.light : Brightness.dark,
      statusBarBrightness: darkBar ? Brightness.dark : Brightness.light,
      // Android 15 起 targetSdk ≥ 35 由系统强制 edge-to-edge，setNavigationBarColor 会被忽略；
      // 导航区铺底改由下面 Stack 里的渐变遮罩负责，这里保留同色只对旧系统生效。
      systemNavigationBarColor: systemBottomInset > 0 ? barBase : Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      // 关掉 Android 10+ 三键导航默认给导航栏加的半透明遮罩，
      // 否则导航区会比页面底色更灰，出现割裂的第二层灰。
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarIconBrightness: darkBar ? Brightness.light : Brightness.dark,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleRootBack();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor: isFeedDark ? Colors.black : c.bg,
        extendBody: true,
        body: Stack(
          children: [
            body,
            // 导航栏区铺底 + 胶囊下沿过渡。
            // ① 导航键所在的那一条用纯页面底色铺满：内容滚到这里就停住，不再露出被切断的半行字，
            //    同时替代在 Android 15+ 已被系统忽略的 setNavigationBarColor；
            // ② 胶囊底边往上 16dp 做一道「底色 → 透明」的淡出，只在胶囊左右的窄条里可见，
            //    避免玻璃条与下方色块之间出现生硬的水平切边。
            if (systemBottomInset > 0) ...[
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: systemBottomInset,
                child: IgnorePointer(child: ColoredBox(color: barBase)),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: systemBottomInset,
                height: 16,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [barBase, barBase.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            Positioned(
              left: 0,
              right: 0,
              bottom: systemBottomInset,
              child: RepaintBoundary(
                child: lgw.GlassTabBar.bottom(
                  tabs: List.generate(_tabs.length, (i) {
                    final t = _tabs[i];
                    return lgw.GlassTab(
                      label: t.$2,
                      icon: ModernIcon(t.$1, size: 22, active: false, color: inactiveColor),
                      activeIcon: ModernIcon(t.$1, size: 22, active: true, color: activeColor),
                    );
                  }),
                  selectedIndex: _index,
                  onTabSelected: _switchTab,
                  quality: lgw.GlassQuality.premium,
                  backgroundQuality: lgw.GlassQuality.premium,
                  platformViewBackdrop: isFeedDark,
                  enableBlend: true,
                  showIndicator: true,
                  indicatorColor: darkBar
                      ? Colors.white.withValues(alpha: 0.26)
                      : c.accent.withValues(alpha: 0.18),
                  indicatorSettings: lgw.LiquidGlassSettings(
                    thickness: 26,
                    blur: 6,
                    glassColor: darkBar
                        ? Colors.white.withValues(alpha: 0.20)
                        : c.accent.withValues(alpha: 0.14),
                    lightIntensity: 1.35,
                    ambientStrength: 0.55,
                  ),
                  barHeight: 62,
                  horizontalPadding: 12,
                  verticalPadding: 8,
                  iconLabelSpacing: 3,
                  labelFontSize: 11,
                  selectedIconColor: activeColor,
                  unselectedIconColor: inactiveColor,
                  selectedLabelColor: activeColor,
                  unselectedLabelColor: inactiveColor,
                  brightnessOverride: _barBrightness,
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
