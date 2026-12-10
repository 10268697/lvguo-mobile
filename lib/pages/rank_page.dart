import 'package:flutter/material.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'player_page.dart';

class _BoardInfo {
  final String id;
  final String label;
  const _BoardInfo(this.id, this.label);
}

class _BoardState {
  final List<Map<String, dynamic>> items = [];
  bool loaded = false;
  bool loading = false;
  bool loadingMore = false;
  bool hasMore = true;
  int offset = 0;
  String session = '';
  final ScrollController scroll = ScrollController();

  void dispose() => scroll.dispose();
}

class RankPage extends StatefulWidget {
  const RankPage({super.key});

  @override
  State<RankPage> createState() => _RankPageState();
}

class _RankPageState extends State<RankPage> {
  static const _boardNameMap = {
    'ranklist_hot_sc': '推荐榜',
    'ranklist_hot_play_sc': '热播榜',
    'ranklist_prestige': '口碑榜',
    'ranklist_new_rank_sc': '新剧榜',
    'ranklist_subscribe': '预约榜',
    'ranklist_complete_sc': '完结榜',
    'ranklist_collect_sc': '必看榜',
    'ranklist_hot_search_sc': '热搜榜',
  };

  static const List<_BoardInfo> _fallbackBoards = [
    _BoardInfo('ranklist_hot_sc', '推荐榜'),
    _BoardInfo('ranklist_hot_play_sc', '热播榜'),
    _BoardInfo('ranklist_new_rank_sc', '新剧榜'),
    _BoardInfo('ranklist_prestige', '口碑榜'),
    _BoardInfo('ranklist_complete_sc', '完结榜'),
    _BoardInfo('ranklist_collect_sc', '必看榜'),
    _BoardInfo('ranklist_hot_search_sc', '热搜榜'),
  ];

  List<_BoardInfo> _boards = List.of(_fallbackBoards);
  final Map<String, _BoardState> _states = {};
  final Map<String, GlobalKey> _tabKeys = {};
  int _boardIdx = 0;
  late final PageController _pageCtrl;
  final ScrollController _tabScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
    _pageCtrl = PageController(initialPage: _boardIdx);
    _initBoards();
  }

  void _hydrateFromCache() {
    final opt = LvguoCore.instance.peekCache('category.options', {'type': 'all'});
    if (opt is Map && opt['boards'] is List) {
      final merged = <_BoardInfo>[];
      final seen = <String>{};
      for (final b in (opt['boards'] as List).whereType<Map>()) {
        final m = Map<String, dynamic>.from(b);
        final id = (m['id'] ?? '').toString().trim();
        if (id.isEmpty || !seen.add(id)) continue;
        merged.add(_BoardInfo(id, _boardLabel(m)));
      }
      if (merged.isNotEmpty) {
        _boards = merged;
        final idx = merged.indexWhere((b) => b.id == 'ranklist_hot_sc');
        _boardIdx = idx >= 0 ? idx : 0;
      }
    }
    for (final b in _boards) {
      final cached = LvguoCore.instance.peekCache('category.list', {
        'type': 'all',
        'board': b.id,
        'selected': <String, String>{},
        'offset': 0,
        'session': '',
      });
      if (cached is Map && cached['items'] is List) {
        final list = (cached['items'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (list.isNotEmpty) {
          final st = _stateFor(b.id);
          st.items
            ..clear()
            ..addAll(list);
          st.loaded = true;
          st.hasMore = pickHasMore(Map<String, dynamic>.from(cached)) && list.isNotEmpty;
          st.offset = pickNextOffset(Map<String, dynamic>.from(cached), list.length);
          st.session = (cached['session'] ?? '').toString();
        }
      }
    }
  }

  void _scrollTabToActive() {
    if (_boardIdx < 0 || _boardIdx >= _boards.length) return;
    final key = _tabKeys[_boards[_boardIdx].id];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _preloadAdjacentBoard(int idx) {
    final nextIdx = idx + 1;
    if (nextIdx >= 0 && nextIdx < _boards.length) {
      final nextId = _boards[nextIdx].id;
      final st = _stateFor(nextId);
      if (!st.loaded && !st.loading) {
        _loadBoard(nextId, reset: true);
      }
    }
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    _tabScroll.dispose();
    for (final st in _states.values) {
      st.dispose();
    }
    super.dispose();
  }

  String _boardLabel(Map<String, dynamic> b) {
    final id = (b['id'] ?? '').toString();
    final raw = (b['label'] ?? b['name'] ?? b['title'] ?? '').toString().trim();
    if (raw.isNotEmpty && !raw.startsWith('ranklist_')) return raw;
    return _boardNameMap[id] ?? (raw.isNotEmpty ? raw : id);
  }

  _BoardState _stateFor(String boardId) {
    return _states.putIfAbsent(boardId, () {
      final st = _BoardState();
      st.scroll.addListener(() => _onScroll(boardId));
      return st;
    });
  }

  Future<void> _initBoards() async {
    // 若首榜尚未由缓存填充，立即加载（命中后台预载缓存，零多余网络请求）
    final firstId = _boards[_boardIdx].id;
    final firstSt = _stateFor(firstId);
    if (!firstSt.loaded && !firstSt.loading) {
      _loadBoard(firstId, reset: true);
    } else {
      _preloadAdjacentBoard(_boardIdx);
    }
    _scrollTabToActive();
    try {
      final opt = await LvguoCore.instance.categoryOptions(type: 'all');
      final raw = (opt['boards'] is List)
          ? (opt['boards'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (raw.isNotEmpty && mounted) {
        final merged = <_BoardInfo>[];
        final seen = <String>{};
        for (final b in raw) {
          final id = (b['id'] ?? '').toString().trim();
          if (id.isEmpty || !seen.add(id)) continue;
          merged.add(_BoardInfo(id, _boardLabel(b)));
        }
        if (merged.isNotEmpty) {
          // 默认优先落在「推荐榜」(ranklist_hot_sc)
          final preferredId = _boardIdx == 0 ? 'ranklist_hot_sc' : _boards[_boardIdx].id;
          final nextIdx = merged.indexWhere((b) => b.id == preferredId);
          setState(() {
            _boards = merged;
            _boardIdx = nextIdx >= 0 ? nextIdx : 0;
          });
          if (_pageCtrl.hasClients && _boardIdx != _pageCtrl.page?.round()) {
            _pageCtrl.jumpToPage(_boardIdx);
          }
          _scrollTabToActive();
          final activeId = _boards[_boardIdx].id;
          final st = _stateFor(activeId);
          if (!st.loaded && !st.loading) {
            _loadBoard(activeId, reset: true);
          }
          _preloadAdjacentBoard(_boardIdx);
        }
      }
    } catch (_) {}
  }

  void _onScroll(String boardId) {
    final st = _states[boardId];
    if (st == null || !st.scroll.hasClients) return;
    if (st.scroll.position.pixels >= st.scroll.position.maxScrollExtent - 420) {
      if (!st.loading && !st.loadingMore && st.hasMore) {
        _loadBoard(boardId, reset: false);
      }
    }
  }

  Future<void> _loadBoard(String boardId, {bool reset = false, bool forceRefresh = false}) async {
    final st = _stateFor(boardId);
    if (reset) {
      setState(() {
        st.loading = st.items.isEmpty;
        st.offset = 0;
        st.session = '';
        st.hasMore = true;
      });
    } else {
      setState(() => st.loadingMore = true);
    }
    try {
      final res = await LvguoCore.instance.categoryList(
        type: 'all',
        board: boardId,
        offset: reset ? 0 : st.offset,
        session: reset ? '' : st.session,
        noCache: forceRefresh,
      );
      final list = (res['items'] is List)
          ? (res['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        if (reset) st.items.clear();
        st.items.addAll(list);
        st.loaded = true;
        st.hasMore = pickHasMore(res) && list.isNotEmpty;
        st.offset = pickNextOffset(res, st.items.length);
        st.session = (res['session'] ?? st.session).toString();
        st.loading = false;
        st.loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          st.loaded = true;
          st.loading = false;
          st.loadingMore = false;
        });
      }
    }
  }

  void _selectBoard(int i) {
    if (i < 0 || i >= _boards.length || _boardIdx == i) return;
    setState(() => _boardIdx = i);
    _scrollTabToActive();
    if (_pageCtrl.hasClients) {
      _pageCtrl.animateToPage(
        i,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    final id = _boards[i].id;
    final st = _stateFor(id);
    if (!st.loaded && !st.loading) {
      _loadBoard(id, reset: true);
    }
    _preloadAdjacentBoard(i);
  }

  void _openPlayer(Map<String, dynamic> it) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          seriesId: pickId(it),
          titleHint: pickTitle(it),
          preview: it,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final pad = Responsive.isTablet(context) ? 20.0 : 14.0;
    final cols = Responsive.isTablet(context) ? Responsive.posterColumns(context) : 3;
    final topPad = MediaQuery.paddingOf(context).top;
    final topInset = topPad + 98.0;
    final bottomInset = Responsive.isTablet(context) ? 28.0 : (104.0 + MediaQuery.paddingOf(context).bottom);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LiquidBackground(
        child: Stack(
          children: [
            PageView.builder(
              controller: _pageCtrl,
              itemCount: _boards.length,
              onPageChanged: (i) {
                setState(() => _boardIdx = i);
                _scrollTabToActive();
                final id = _boards[i].id;
                final st = _stateFor(id);
                if (!st.loaded && !st.loading) {
                  _loadBoard(id, reset: true);
                }
                _preloadAdjacentBoard(i);
              },
              itemBuilder: (_, bIdx) {
                final board = _boards[bIdx];
                final st = _stateFor(board.id);
                if (st.loading && st.items.isEmpty) {
                  return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                }
                if (st.items.isEmpty) {
                  return EmptyState(
                    icon: Icons.bar_chart_rounded,
                    title: '暂无${board.label}数据',
                    actionText: '刷新',
                    onAction: () => _loadBoard(board.id, reset: true, forceRefresh: true),
                  );
                }

                return RefreshIndicator(
                  edgeOffset: topInset,
                  onRefresh: () => _loadBoard(board.id, reset: true, forceRefresh: true),
                  child: GridView.builder(
                    controller: st.scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(pad, topInset, pad, bottomInset),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.56,
                    ),
                    itemCount: st.items.length + (st.loadingMore ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i == st.items.length) {
                        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                      }
                      final it = st.items[i];
                      return PosterCard(
                        item: it,
                        rankIndex: i < 30 ? i : null,
                        onTap: () => _openPlayer(it),
                      );
                    },
                  ),
                );
              },
            ),
            // 顶部渐进毛玻璃栏：高对比度标题 + 明确胶囊选中态横向 Tab 切换条
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: TopProgressiveHeader(
                fadeTail: 22,
                maxSigma: 28,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 8, pad, 6),
                      child: Text(
                        '榜单',
                        style: TextStyle(
                          color: c.t1,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 38,
                      child: ListView.separated(
                        controller: _tabScroll,
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.fromLTRB(pad, 2, pad, 6),
                        itemCount: _boards.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final on = i == _boardIdx;
                          final tabKey = _tabKeys.putIfAbsent(_boards[i].id, GlobalKey.new);
                          return GestureDetector(
                            key: tabKey,
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _selectBoard(i),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              padding: const EdgeInsets.symmetric(horizontal: 13),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: on
                                    ? c.accent
                                    : (c.isDark
                                        ? Colors.white.withValues(alpha: 0.14)
                                        : Colors.white.withValues(alpha: 0.80)),
                                border: on
                                    ? null
                                    : Border.all(
                                        color: c.isDark
                                            ? Colors.white.withValues(alpha: 0.14)
                                            : Colors.black.withValues(alpha: 0.06),
                                        width: 0.6,
                                      ),
                                borderRadius: BorderRadius.circular(15),
                              ),
                              child: Text(
                                _boards[i].label,
                                style: TextStyle(
                                  color: on ? c.accentInk : c.t1.withValues(alpha: 0.88),
                                  fontSize: 13,
                                  fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                                  shadows: const [],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            ScrollToTopButton(
              controller: _stateFor(_boards[_boardIdx].id).scroll,
              bottom: Responsive.isTablet(context) ? 26.0 : (102.0 + MediaQuery.paddingOf(context).bottom),
            ),
          ],
        ),
      ),
    );
  }
}
