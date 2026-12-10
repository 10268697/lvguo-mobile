import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import '../widgets/modern_icons.dart';
import 'detail_page.dart';
import 'downloads_page.dart';
import 'login_page.dart';
import 'player_page.dart';
import 'settings_page.dart';

class MePage extends StatefulWidget {
  const MePage({super.key});

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  int _tab = 0; // 0: 观看历史, 1: 我的追剧, 2: 我的预约
  late final PageController _pageCtrl;
  final ScrollController _outerScroll = ScrollController();
  bool _showBackTop = false;
  bool _headerScrolled = false;
  bool _tabPinned = false;
  List<Map<String, dynamic>> _history = [];
  List<Map<String, dynamic>> _favorites = [];
  List<Map<String, dynamic>> _resvOnline = [];
  List<Map<String, dynamic>> _resvUpcoming = [];
  bool _loading = true;
  int _lastSeq = -1;

  @override
  void initState() {
    super.initState();
    _pageCtrl = PageController(initialPage: _tab);
    _outerScroll.addListener(_onOuterScroll);
    final s = AppState.instance;
    _lastSeq = s.authSeq + s.historySeq + s.favSeq + s.resvSeq;
    _hydrateFromCache();
    AppState.instance.addListener(_onStateChanged);
    _loadAll(silent: !_loading);
  }

  void _onOuterScroll() {
    if (!_outerScroll.hasClients) return;
    final pos = _outerScroll.position;
    final scrolled = pos.pixels > 6;
    final pinned = pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 2;
    if ((scrolled != _headerScrolled || pinned != _tabPinned) && mounted) {
      setState(() {
        _headerScrolled = scrolled;
        _tabPinned = pinned;
      });
    }
  }

  void _hydrateFromCache() {
    final histRaw = LvguoCore.instance.peekCache('history.list', {'limit': 60});
    final favRaw = LvguoCore.instance.peekCache('favorites.list', {});
    final resOnRaw = LvguoCore.instance.peekCache('reservations.list', {'online': true});
    final resUpRaw = LvguoCore.instance.peekCache('reservations.list', {'online': false});
    List<Map<String, dynamic>> parse(dynamic d) {
      if (d is Map && d['items'] is List) {
        return (d['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return [];
    }
    if (histRaw != null || favRaw != null) {
      _history = parse(histRaw);
      _favorites = parse(favRaw);
      _resvOnline = parse(resOnRaw);
      _resvUpcoming = parse(resUpRaw);
      _loading = false;
    }
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onStateChanged);
    _outerScroll.removeListener(_onOuterScroll);
    _pageCtrl.dispose();
    _outerScroll.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    final s = AppState.instance;
    final seq = s.authSeq + s.historySeq + s.favSeq + s.resvSeq;
    if (seq != _lastSeq) {
      _lastSeq = seq;
      _loadAll(silent: true, forceRefresh: true);
    }
  }

  Future<void> _loadAll({bool silent = false, bool forceRefresh = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final hist = await LvguoCore.instance.historyList(noCache: forceRefresh);
      List<Map<String, dynamic>> favs = [];
      List<Map<String, dynamic>> rOn = [];
      List<Map<String, dynamic>> rUp = [];
      if (AppState.instance.loggedIn) {
        final results = await Future.wait([
          LvguoCore.instance.favoritesList(noCache: forceRefresh).catchError((_) => <Map<String, dynamic>>[]),
          LvguoCore.instance.reservationsList(noCache: forceRefresh).catchError(
            (_) => {'online': <Map<String, dynamic>>[], 'upcoming': <Map<String, dynamic>>[]},
          ),
        ]);
        favs = results[0] as List<Map<String, dynamic>>;
        final rm = results[1] as Map<String, List<Map<String, dynamic>>>;
        rOn = rm['online'] ?? [];
        rUp = rm['upcoming'] ?? [];
      }
      if (!mounted) return;
      setState(() {
        _history = hist;
        _favorites = favs;
        _resvOnline = rOn;
        _resvUpcoming = rUp;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteHistoryItem(Map<String, dynamic> it) async {
    final id = pickId(it);
    if (id.isEmpty) return;
    // 乐观删除：先立刻从列表和本地缓存移除，后台静默同步删除请求（做到秒删）
    setState(() {
      _history = _history.where((e) => pickId(e) != id).toList();
    });
    LvguoCore.instance.removeHistoryFromCache(id);
    final s = AppState.instance;
    _lastSeq = s.authSeq + (s.historySeq + 1) + s.favSeq + s.resvSeq;
    s.markDirty(history: true);
    LvguoCore.instance.historyDelete(id).catchError((_) {});
  }

  Future<void> _confirmLogout() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      title: '退出登录',
      content: '确定要退出当前账号吗？',
      confirmText: '退出登录',
      destructive: true,
    );
    if (ok == true) {
      await AppState.instance.logout();
      if (!mounted) return;
      await _loadAll(silent: true, forceRefresh: true);
      if (mounted) {
        showLvguoToast(context, '已退出登录');
      }
    }
  }

  void _selectTab(int idx) {
    if (idx == _tab) return;
    setState(() => _tab = idx);
    if (_pageCtrl.hasClients) {
      _pageCtrl.animateToPage(
        idx,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 6) return '夜深了';
    if (h < 11) return '早上好';
    if (h < 14) return '中午好';
    if (h < 18) return '下午好';
    return '晚上好';
  }

  void _scrollToTop() {
    if (_outerScroll.hasClients) {
      _outerScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final pad = Responsive.isTablet(context) ? 20.0 : 14.0;
    final cols = Responsive.isTablet(context) ? Responsive.posterColumns(context) : 3;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomInset = Responsive.isTablet(context) ? 28.0 : (108.0 + MediaQuery.paddingOf(context).bottom);
    final fabBottom = Responsive.isTablet(context) ? 26.0 : (102.0 + MediaQuery.paddingOf(context).bottom);

    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        final nickname = (s.profile['nickname'] ?? s.profile['name'] ?? '未登录').toString();
        final avatar = (s.profile['avatar'] ?? s.profile['avatarUrl'] ?? '').toString();
        final uid = (s.profile['uid'] ?? s.profile['userId'] ?? s.profile['id'] ?? '').toString();

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: LiquidBackground(
            child: Stack(
              children: [
                NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n.metrics.axis == Axis.vertical) {
                      final show = n.metrics.pixels > 420;
                      if (show != _showBackTop && mounted) {
                        setState(() => _showBackTop = show);
                      }
                    }
                    return false;
                  },
                  child: NestedScrollView(
                    controller: _outerScroll,
                    physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                    headerSliverBuilder: (context, innerBoxIsScrolled) {
                      final tabElevated = innerBoxIsScrolled || _tabPinned;
                      return [
                      // 0. 顶部状态栏占位（仅在头部滚动且吸顶 Tab 尚未接管时启用原生 ProgressiveBlur）
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _MeStickyTabDelegate(
                          height: topPad,
                          child: _headerScrolled && !tabElevated
                              ? IgnorePointer(
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Positioned(
                                        top: 0,
                                        left: 0,
                                        right: 0,
                                        bottom: -18,
                                        child: const lgw.ProgressiveBlur(
                                          maxSigma: 18,
                                          falloff: 1.2,
                                          direction: lgw.ProgressiveBlurDirection.topToBottom,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),

                      // 1. 开放式无卡片个人头部（顶部问候语 + 液态玻璃圆形功能键，下方横向头像与账号信息）
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(pad + 2, 10, pad + 2, 12),
                          child: _buildOpenProfileHeader(
                            c: c,
                            s: s,
                            nickname: nickname,
                            avatar: avatar,
                            uid: uid,
                          ),
                        ),
                      ),

                      // 2. 吸顶三栏切换条（静止时完全透明无模糊，吸顶滚动或切换 Tab 保持吸顶时始终由原生 ProgressiveBlur 贯通状态栏平滑消融）
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _MeStickyTabDelegate(
                          height: 44,
                          child: _buildStickyTabBar(c, pad, topPad, tabElevated),
                        ),
                      ),
                    ];
                    },
                    body: _loading
                        ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                        : PageView(
                            controller: _pageCtrl,
                            onPageChanged: (idx) {
                              if (idx != _tab) setState(() => _tab = idx);
                            },
                            children: [
                              _buildTabGrid(c, 0, pad, cols, bottomInset),
                              _buildTabGrid(c, 1, pad, cols, bottomInset),
                              _buildTabGrid(c, 2, pad, cols, bottomInset),
                            ],
                          ),
                  ),
                ),

                // 右下角悬浮返回顶部
                Positioned(
                  right: 16,
                  bottom: fabBottom,
                  child: IgnorePointer(
                    ignoring: !_showBackTop,
                    child: AnimatedOpacity(
                      opacity: _showBackTop ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: AnimatedScale(
                        scale: _showBackTop ? 1.0 : 0.82,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: lgw.GlassButton(
                          icon: Icon(Icons.arrow_upward_rounded, size: 20, color: c.t1),
                          onTap: _scrollToTop,
                          width: 42,
                          height: 42,
                          useOwnLayer: true,
                          quality: lgw.GlassQuality.premium,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _glassIconBtn({required Widget icon, required VoidCallback onTap}) {
    return lgw.GlassButton.custom(
      onTap: onTap,
      width: 36,
      height: 36,
      shape: const lgw.LiquidOval(),
      useOwnLayer: true,
      quality: lgw.GlassQuality.premium,
      child: Center(child: icon),
    );
  }

  Widget _buildOpenProfileHeader({
    required LvguoColors c,
    required AppState s,
    required String nickname,
    required String avatar,
    required String uid,
  }) {
    final resvCount = _resvOnline.length + _resvUpcoming.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 顶部栏：左侧采用其他页面一致的标题样式显示问候语 + 右侧与首页搜索一致的液态玻璃圆形按钮
        Row(
          children: [
            Text(
              _greeting(),
              style: TextStyle(
                color: c.t1,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const Spacer(),
            _glassIconBtn(
              icon: ModernIcon(ModernIconType.download, size: 17, color: c.t1),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DownloadsPage()),
              ).then((_) => _loadAll(silent: true, forceRefresh: true)),
            ),
            const SizedBox(width: 8),
            _glassIconBtn(
              icon: ModernIcon(ModernIconType.settings, size: 17, color: c.t1),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // 无卡片横向个人区：左头像（点击已登录头像触发二次确认退出） + 中昵称/ID + 右侧轻量化三项数据
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (s.loggedIn) {
                  _confirmLogout();
                } else {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
                }
              },
              child: Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: s.loggedIn
                        ? c.accent.withValues(alpha: 0.55)
                        : c.t3.withValues(alpha: 0.35),
                    width: 1.6,
                  ),
                ),
                child: CircleAvatar(
                  radius: 29,
                  backgroundColor: c.accentSoft,
                  backgroundImage: avatar.isNotEmpty ? CachedNetworkImageProvider(avatar) : null,
                  child: avatar.isEmpty
                      ? Icon(Icons.person_rounded, color: c.accent, size: 28)
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: () {
                      if (!s.loggedIn) {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
                      }
                    },
                    child: Text(
                      s.loggedIn ? nickname : '点击登录',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.t1,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  if (s.loggedIn && uid.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: uid));
                        showLvguoToast(context, '已复制 ID：$uid', duration: const Duration(seconds: 1));
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'ID $uid',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.t2,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(width: 3),
                          Icon(CupertinoIcons.doc_on_doc, size: 11, color: c.t3),
                        ],
                      ),
                    )
                  else if (!s.loggedIn)
                    GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const LoginPage()),
                      ),
                      child: Text(
                        '立即登录 ›',
                        style: TextStyle(
                          color: c.accentText,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _buildActiveTabStat(c, s, resvCount),
          ],
        ),
      ],
    );
  }

  String _formatCount(int n) {
    if (n < 10000) return '$n';
    if (n >= 100000000) {
      final v = (n / 100000000).toStringAsFixed(1);
      return '${v.endsWith('.0') ? v.substring(0, v.length - 2) : v}亿';
    }
    if (n >= 100000) {
      return '${(n / 10000).floor()}万';
    }
    final v = (n / 10000).toStringAsFixed(1);
    return '${v.endsWith('.0') ? v.substring(0, v.length - 2) : v}万';
  }

  Widget _buildActiveTabStat(LvguoColors c, AppState s, int resvCount) {
    final String value;
    final String label;
    if (_tab == 0) {
      value = _formatCount(_history.length);
      label = '条历史';
    } else if (_tab == 1) {
      value = s.loggedIn ? _formatCount(_favorites.length) : '—';
      label = '部追剧';
    } else {
      value = s.loggedIn ? _formatCount(resvCount) : '—';
      label = '部预约';
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.16),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: Column(
        key: ValueKey('me_stat_${_tab}_$value'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            value,
            style: TextStyle(
              color: c.t1,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.05,
              letterSpacing: -0.3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              color: c.t2,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStickyTabBar(LvguoColors c, double pad, double topPad, bool elevated) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (elevated)
          Positioned(
            top: -topPad,
            left: 0,
            right: 0,
            bottom: -18,
            child: IgnorePointer(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const lgw.ProgressiveBlur(
                    maxSigma: 20,
                    falloff: 1.2,
                    direction: lgw.ProgressiveBlurDirection.topToBottom,
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          c.bg.withValues(alpha: c.isDark ? 0.78 : 0.82),
                          c.bg.withValues(alpha: c.isDark ? 0.44 : 0.48),
                          c.bg.withValues(alpha: 0.0),
                        ],
                        stops: const [0.0, 0.58, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad + 2, 8, pad + 2, 6),
            child: Row(
              children: [
                _tabItem(c, 0, '观看历史', elevated),
                const SizedBox(width: 24),
                _tabItem(c, 1, '我的追剧', elevated),
                const SizedBox(width: 24),
                _tabItem(c, 2, '我的预约', elevated),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tabItem(LvguoColors c, int idx, String title, bool elevated) {
    final on = _tab == idx;
    final halo = elevated
        ? [
            Shadow(
              color: c.bg.withValues(alpha: c.isDark ? 0.55 : 0.78),
              blurRadius: 7,
            ),
          ]
        : null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectTab(idx),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: on ? c.t1 : (elevated ? c.t1.withValues(alpha: 0.68) : c.t2),
              fontSize: 14.5,
              fontWeight: on ? FontWeight.w800 : (elevated ? FontWeight.w600 : FontWeight.w500),
              shadows: halo,
            ),
          ),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: on ? 20 : 0,
            height: 2.5,
            decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(2)),
          ),
        ],
      ),
    );
  }

  Widget _buildTabGrid(LvguoColors c, int tabIdx, double pad, int cols, double bottomInset) {
    List<Map<String, dynamic>> items;
    if (tabIdx == 0) {
      items = _history;
    } else if (tabIdx == 1) {
      if (!AppState.instance.loggedIn) {
        return EmptyState(
          icon: CupertinoIcons.heart,
          title: '登录后查看我的追剧',
          actionText: '去登录',
          onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage())),
        );
      }
      items = _favorites;
    } else {
      if (!AppState.instance.loggedIn) {
        return EmptyState(
          icon: CupertinoIcons.bell,
          title: '登录后查看我的预约',
          actionText: '去登录',
          onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage())),
        );
      }
      items = [..._resvOnline, ..._resvUpcoming];
    }

    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () async {
          await AppState.instance.refreshMe();
          await _loadAll(forceRefresh: true);
        },
        child: ListView(
          key: PageStorageKey('me_empty_$tabIdx'),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 360,
              child: EmptyState(
                icon: tabIdx == 0 ? Icons.history_rounded : Icons.inbox_outlined,
                title: tabIdx == 0 ? '暂无观看历史' : (tabIdx == 1 ? '暂无追剧记录' : '暂无预约剧集'),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        await AppState.instance.refreshMe();
        await _loadAll(forceRefresh: true);
      },
      child: GridView.builder(
        key: PageStorageKey('me_grid_$tabIdx'),
        padding: EdgeInsets.fromLTRB(pad, 10, pad, bottomInset),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 14,
          crossAxisSpacing: 10,
          childAspectRatio: 0.56,
        ),
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final it = items[i];
          return PosterCard(
            item: it,
            onTap: () {
              final id = pickId(it);
              if (tabIdx == 2) {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => DetailPage(seriesId: id, preview: it)),
                );
              } else {
                final ep =
                    int.tryParse((it['episodeIndex'] ?? it['lastEpisode'] ?? it['index'] ?? '1').toString()) ?? 1;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PlayerPage(
                      seriesId: id,
                      initialEpisodeIndex: ep > 0 ? ep - 1 : 0,
                      titleHint: pickTitle(it),
                      preview: it,
                    ),
                  ),
                );
              }
            },
            onLongPress: tabIdx == 0
                ? () async {
                    final del = await showGlassDialog<bool>(
                      context: context,
                      title: '删除观看记录',
                      content: '确定删除《${pickTitle(it)}》的观看历史吗？',
                      confirmText: '删除',
                      destructive: true,
                    );
                    if (del == true) _deleteHistoryItem(it);
                  }
                : null,
          );
        },
      ),
    );
  }
}

class _MeStickyTabDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const _MeStickyTabDelegate({
    required this.height,
    required this.child,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return SizedBox(height: height, child: child);
  }

  @override
  bool shouldRebuild(covariant _MeStickyTabDelegate oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}
