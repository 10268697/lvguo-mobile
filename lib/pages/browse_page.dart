import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'player_page.dart';

class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key});

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  List<Map<String, dynamic>> _types = [];
  String _typeId = 'all';
  String _boardId = '';
  List<Map<String, dynamic>> _groups = [];
  final Map<String, String> _selected = {};
  final List<Map<String, dynamic>> _items = [];

  bool _loadingOpts = true;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _offset = 0;
  String _session = '';
  int _reqSeq = 0;
  int _topUpCount = 0;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final hydrated = _hydrateFromCache();
    if (!hydrated) {
      _loadOptions(type: _typeId);
    }
  }

  bool _hydrateFromCache() {
    final opt = LvguoCore.instance.peekCache('category.options', {'type': _typeId});
    if (opt is! Map) return false;
    final types = (opt['types'] is List)
        ? (opt['types'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    final boards = (opt['boards'] is List)
        ? (opt['boards'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    Map<String, dynamic>? picked;
    for (final b in boards) {
      if (_extractGroups(b).isNotEmpty) {
        picked = b;
        break;
      }
    }
    picked ??= boards.isNotEmpty ? boards.first : null;
    if (types.isNotEmpty) _types = types;
    _boardId = (picked?['id'] ?? 'ranklist_hot_sc').toString();
    _groups = picked != null ? _extractGroups(picked) : [];
    _loadingOpts = false;

    final cached = LvguoCore.instance.peekCache('category.list', {
      'type': _typeId,
      'board': _boardId,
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
        _items
          ..clear()
          ..addAll(list);
        _hasMore = pickHasMore(Map<String, dynamic>.from(cached)) && list.isNotEmpty;
        _offset = pickNextOffset(Map<String, dynamic>.from(cached), list.length);
        _session = (cached['session'] ?? '').toString();
        _loading = false;
        return true;
      }
    }
    // 筛选选项已有缓存，仅拉取首屏列表（命中预载缓存）
    _loadList(reset: true);
    return true;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 420) {
      if (!_loading && !_loadingMore && _hasMore) {
        _loadList(reset: false);
      }
    }
  }

  List<Map<String, dynamic>> _extractGroups(Map<String, dynamic> board) {
    final raw = board['groups'] ?? board['filters'] ?? board['dimensions'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((g) {
            final opts = g['options'] ?? g['items'];
            return opts is List && opts.isNotEmpty;
          })
          .toList();
    }
    return [];
  }

  String _shortRowTitle(String raw, int fallbackIdx) {
    final clean = raw.trim().replaceAll(RegExp(r'[:：]'), '');
    if (clean.length >= 2) return clean.substring(0, 2);
    if (clean.isNotEmpty) return clean;
    const defaults = ['题材', '频道', '状态', '排序', '地区'];
    return defaults[fallbackIdx % defaults.length];
  }

  Future<void> _loadOptions({required String type}) async {
    setState(() {
      _typeId = type;
      _loadingOpts = true;
      _selected.clear();
    });
    try {
      final opt = await LvguoCore.instance.categoryOptions(type: type);
      final types = (opt['types'] is List)
          ? (opt['types'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final boards = (opt['boards'] is List)
          ? (opt['boards'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];

      Map<String, dynamic>? picked;
      for (final b in boards) {
        if (_extractGroups(b).isNotEmpty) {
          picked = b;
          break;
        }
      }
      picked ??= boards.isNotEmpty ? boards.first : null;

      if (!mounted) return;
      setState(() {
        if (types.isNotEmpty) _types = types;
        _boardId = (picked?['id'] ?? 'ranklist_hot_sc').toString();
        _groups = picked != null ? _extractGroups(picked) : [];
        _loadingOpts = false;
      });
      await _loadList(reset: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingOpts = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadList({bool reset = false, bool forceRefresh = false, bool showLoading = false}) async {
    final seq = ++_reqSeq;
    if (reset) {
      _topUpCount = 0;
      setState(() {
        _loading = _items.isEmpty || forceRefresh || showLoading;
        _offset = 0;
        _session = '';
        _hasMore = true;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final res = await LvguoCore.instance.categoryList(
        type: _typeId,
        board: _boardId,
        selected: Map<String, String>.from(_selected),
        offset: reset ? 0 : _offset,
        session: reset ? '' : _session,
        noCache: forceRefresh,
        // 首屏走 init 默认的 1 轮（先出结果）；续拉/翻页单次覆盖为 4 轮，一次补更多条目
        maxRounds: reset ? null : 4,
      );
      if (!mounted || seq != _reqSeq) return;
      final list = (res['items'] is List)
          ? (res['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      setState(() {
        if (reset) _items.clear();
        _items.addAll(list);
        _hasMore = pickHasMore(res) && list.isNotEmpty;
        _offset = pickNextOffset(res, _items.length);
        _session = (res['session'] ?? _session).toString();
        _loading = false;
        _loadingMore = false;
      });
      // 首轮先出、后台续拉补齐：core 首屏只跑 1 轮上游请求，结果不足一屏且有更多时
      // 静默续拉（core 对续拉请求仍按多轮凑齐返回）。用户中途改筛选会因 _reqSeq 递增自动丢弃。
      if (_items.length < 12 && _hasMore && _topUpCount < 3 && seq == _reqSeq) {
        _topUpCount++;
        _loadList(reset: false);
      }
    } catch (_) {
      if (mounted && seq == _reqSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  /// TV/PC 风格纯文字筛选行：左侧固定两字标题 + 默认「全部」起头 + 选中文字高亮（无气泡）
  Widget _buildFilterRow({
    required LvguoColors c,
    required double pad,
    required String rowTitle,
    required List<({String id, String label})> options,
    required String activeId,
    required bool prependAll,
    required ValueChanged<({String id, bool isAll})> onSelect,
  }) {
    final normalized = <({String id, String label, bool isAll})>[];
    final hasAllFirst = options.isNotEmpty &&
        (options.first.label.trim() == '全部' || options.first.id == 'all' || options.first.id.isEmpty);
    if (prependAll && !hasAllFirst) {
      normalized.add((id: '', label: '全部', isAll: true));
    }
    for (int i = 0; i < options.length; i++) {
      final o = options[i];
      final isAll = (i == 0 && hasAllFirst);
      normalized.add((id: o.id, label: isAll ? '全部' : o.label, isAll: isAll));
    }

    return SizedBox(
      height: 30,
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.only(left: pad, right: 8),
            child: SizedBox(
              width: 30,
              child: Text(
                rowTitle,
                maxLines: 1,
                style: TextStyle(
                  color: c.t3,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Container(
            width: 0.7,
            height: 12,
            color: c.sep.withValues(alpha: 0.7),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(10, 0, pad, 0),
              itemCount: normalized.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (_, i) {
                final o = normalized[i];
                final on = o.isAll
                    ? (activeId.isEmpty || activeId == o.id)
                    : (activeId == o.id);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect((id: o.id, isAll: o.isAll)),
                  child: Center(
                    child: Text(
                      o.label,
                      style: TextStyle(
                        color: on ? c.accentText : c.t2,
                        fontSize: 13,
                        fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final pad = Responsive.isTablet(context) ? 20.0 : 14.0;
    final cols = Responsive.isTablet(context) ? Responsive.posterColumns(context) : 3;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomInset = Responsive.isTablet(context) ? 28.0 : (104.0 + MediaQuery.paddingOf(context).bottom);

    final visibleGroups = _loadingOpts ? const <Map<String, dynamic>>[] : _groups;
    final fabBottom = Responsive.isTablet(context) ? 26.0 : (102.0 + MediaQuery.paddingOf(context).bottom);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LiquidBackground(
        child: Stack(
          children: [
            RefreshIndicator(
              edgeOffset: topPad + 8,
              onRefresh: () => _loadList(reset: true),
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  // 「分类」标题 + 筛选行一起随列表自然滚动收起，不再固定占位
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(top: topPad + 10, bottom: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
                            child: SizedBox(
                              height: 30,
                              child: Row(
                                children: [
                                  Text(
                                    '分类',
                                    style: TextStyle(
                                      color: c.t1,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (_selected.isNotEmpty)
                                    GestureDetector(
                                      onTap: () {
                                        setState(() => _selected.clear());
                                        _loadList(reset: true, showLoading: true);
                                      },
                                      child: Text(
                                        '重置 (${_selected.length})',
                                        style: TextStyle(
                                          color: c.accentText,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          for (int gi = 0; gi < visibleGroups.length; gi++) ...[
                            Builder(
                              builder: (_) {
                                final g = visibleGroups[gi];
                                final gKey = (g['key'] ?? g['id'] ?? g['name'] ?? '').toString();
                                final rawTitle = (g['name'] ?? g['title'] ?? '').toString();
                                final rawOpts = (g['options'] ?? g['items'] ?? []) as List;
                                final opts = rawOpts.map((o) {
                                  final id = (o is Map ? (o['id'] ?? o['value'] ?? o['name'] ?? '') : o).toString();
                                  final label = (o is Map ? (o['name'] ?? o['label'] ?? id) : o).toString();
                                  return (id: id, label: label);
                                }).toList();
                                return _buildFilterRow(
                                  c: c,
                                  pad: pad,
                                  rowTitle: _shortRowTitle(rawTitle, gi),
                                  options: opts,
                                  activeId: _selected[gKey] ?? '',
                                  prependAll: true,
                                  onSelect: (sel) {
                                    setState(() {
                                      if (sel.isAll) {
                                        _selected.remove(gKey);
                                      } else {
                                        _selected[gKey] = sel.id;
                                      }
                                    });
                                    _loadList(reset: true, showLoading: true);
                                  },
                                );
                              },
                            ),
                            const SizedBox(height: 4),
                          ],
                        ],
                      ),
                    ),
                  ),

                  if (_loading)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.56,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, __) => _buildSkeletonCard(c),
                          childCount: cols * 3,
                        ),
                      ),
                    )
                  else if (_items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.category_outlined,
                        title: '暂无符合条件的剧集',
                        actionText: '重置筛选',
                        onAction: () {
                          setState(() => _selected.clear());
                          _loadList(reset: true, showLoading: true);
                        },
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.56,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, i) {
                            if (i == _items.length) {
                              return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                            }
                            final it = _items[i];
                            return PosterCard(
                              item: it,
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PlayerPage(
                                    seriesId: pickId(it),
                                    titleHint: pickTitle(it),
                                    preview: it,
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: _items.length + (_loadingMore ? 1 : 0),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // 仅在列表向下滚动时于状态栏区域使用原生 ProgressiveBlur，按滚动距离驱动 maxSigma 平滑显隐
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topPad + 36,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _scroll,
                  builder: (_, __) {
                    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                    final t = (offset / 32.0).clamp(0.0, 1.0);
                    if (t <= 0.01) return const SizedBox.shrink();
                    return lgw.ProgressiveBlur(
                      maxSigma: 18 * t,
                      falloff: 1.2,
                      direction: lgw.ProgressiveBlurDirection.topToBottom,
                    );
                  },
                ),
              ),
            ),

            ScrollToTopButton(controller: _scroll, bottom: fabBottom),
          ],
        ),
      ),
    );
  }

  Widget _buildSkeletonCard(LvguoColors c) {
    final base = c.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Container(
          height: 12,
          width: double.infinity,
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        const SizedBox(height: 5),
        FractionallySizedBox(
          widthFactor: 0.62,
          child: Container(
            height: 10,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
      ],
    );
  }
}
