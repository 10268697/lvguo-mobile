import 'dart:async';
import 'dart:math';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'detail_page.dart';
import 'player_page.dart';

class SearchPage extends StatefulWidget {
  final String? initialQuery;
  const SearchPage({super.key, this.initialQuery});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with SingleTickerProviderStateMixin {
  static const _guessBoards = [
    'ranklist_hot_play_sc',
    'ranklist_hot_sc',
    'ranklist_new_rank_sc',
    'ranklist_prestige',
    'ranklist_complete_sc',
  ];

  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  late final AnimationController _skCtrl;

  List<String> _history = [];
  List<Map<String, dynamic>> _hotList = [];
  List<Map<String, dynamic>> _guessList = [];
  final List<Map<String, dynamic>> _guessPool = [];
  int _guessBoardIdx = 0;
  int _guessCursor = 0;
  bool _shufflingGuess = false;
  List<String> _suggestions = [];
  List<Map<String, dynamic>> _results = [];

  bool _searching = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _hasSearched = false;
  int _page = 1;
  String _currentQuery = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _skCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    )..repeat(reverse: true);
    _scroll.addListener(_onScroll);
    _hydrateDiscoveryFromCache();
    _loadHistory();
    _loadDiscovery();
    final initQ = widget.initialQuery?.trim() ?? '';
    if (initQ.isNotEmpty) {
      _ctrl.text = initQ;
      WidgetsBinding.instance.addPostFrameCallback((_) => _submit(initQ));
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    }
  }

  void _hydrateDiscoveryFromCache() {
    final hotCached = LvguoCore.instance.peekCache('rank', {
      'board': 'ranklist_hot_search_sc',
      'offset': 0,
      'session': '',
    });
    final guessCached = LvguoCore.instance.peekCache('rank', {
      'board': 'ranklist_hot_play_sc',
      'offset': 0,
      'session': '',
    });
    if (hotCached is Map && hotCached['items'] is List) {
      _hotList = (hotCached['items'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .take(10)
          .toList();
    }
    if (guessCached is Map && guessCached['items'] is List) {
      final list = (guessCached['items'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _guessPool
        ..clear()
        ..addAll(list);
      _guessList = list.take(12).toList();
      _guessCursor = _guessList.length;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _skCtrl.dispose();
    _scroll.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 360) {
      if (_hasSearched && !_searching && !_loadingMore && _hasMore) {
        _loadMoreResults();
      }
    }
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('lvguo.searchHistory') ?? [];
    if (mounted) setState(() => _history = list);
  }

  Future<void> _clearHistory() async {
    setState(() => _history = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('lvguo.searchHistory');
  }

  Future<void> _loadDiscovery() async {
    try {
      final results = await Future.wait([
        LvguoCore.instance.rank(board: 'ranklist_hot_search_sc', offset: 0).catchError((_) => <String, dynamic>{}),
        LvguoCore.instance.rank(board: 'ranklist_hot_play_sc', offset: 0).catchError((_) => <String, dynamic>{}),
      ]);
      final hotRaw = results[0]['items'];
      final guessRaw = results[1]['items'];
      final hot = hotRaw is List
          ? hotRaw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).take(10).toList()
          : <Map<String, dynamic>>[];
      final guessAll = guessRaw is List
          ? guessRaw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          if (hot.isNotEmpty) _hotList = hot;
          if (guessAll.isNotEmpty && _guessPool.isEmpty) {
            _guessPool.addAll(guessAll);
            _guessList = guessAll.take(12).toList();
            _guessCursor = _guessList.length;
          } else if (guessAll.isNotEmpty && _guessList.isEmpty) {
            _guessList = guessAll.take(12).toList();
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _shuffleGuess() async {
    if (_shufflingGuess) return;
    HapticFeedback.selectionClick();
    setState(() => _shufflingGuess = true);
    try {
      // 1. 先检查本地候选池里是否还有未展示的下一批
      if (_guessPool.length - _guessCursor >= 9) {
        final next = _guessPool.skip(_guessCursor).take(12).toList();
        _guessCursor += next.length;
        if (mounted) {
          setState(() {
            _guessList = next;
            _shufflingGuess = false;
          });
        }
        return;
      }

      // 2. 轮换拉取下一个榜单并去重合并进候选池，保证每次「换一批」都能看到全新剧集
      _guessBoardIdx = (_guessBoardIdx + 1) % _guessBoards.length;
      final board = _guessBoards[_guessBoardIdx];
      final res = await LvguoCore.instance
          .rank(board: board, offset: 0, noCache: false)
          .catchError((_) => <String, dynamic>{});
      final raw = res['items'];
      final fetched = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];

      final currentIds = _guessList.map(pickId).toSet();
      final seenPool = _guessPool.map(pickId).toSet();
      for (final it in fetched) {
        final id = pickId(it);
        if (id.isNotEmpty && seenPool.add(id)) {
          _guessPool.add(it);
        }
      }

      List<Map<String, dynamic>> candidates = fetched.where((e) => !currentIds.contains(pickId(e))).toList();
      if (candidates.length < 6) {
        candidates = _guessPool.where((e) => !currentIds.contains(pickId(e))).toList();
      }
      if (candidates.isEmpty) {
        candidates = List<Map<String, dynamic>>.from(_guessPool);
      }
      candidates.shuffle(Random());
      final picked = candidates.take(12).toList();
      if (mounted) {
        setState(() {
          if (picked.isNotEmpty) _guessList = picked;
          _shufflingGuess = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _shufflingGuess = false);
    }
  }

  Future<void> _saveHistory(String q) async {
    final next = [q, ..._history.where((e) => e != q)].take(12).toList();
    setState(() => _history = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('lvguo.searchHistory', next);
  }

  void _onChanged(String val) {
    setState(() {});
    _debounce?.cancel();
    final q = val.trim();
    if (q.isEmpty) {
      setState(() {
        _suggestions = [];
        _hasSearched = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 240), () async {
      try {
        final s = await LvguoCore.instance.suggest(q);
        if (mounted && _ctrl.text.trim() == q && !_hasSearched) {
          setState(() => _suggestions = s.take(10).toList());
        }
      } catch (_) {}
    });
  }

  Future<void> _submit(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    _focus.unfocus();
    _ctrl.text = q;
    setState(() {
      _currentQuery = q;
      _page = 1;
      _searching = true;
      _hasSearched = true;
      _suggestions = [];
    });

    if (q.contains('http://') || q.contains('https://') || q.contains('红果')) {
      try {
        final resolved = await LvguoCore.instance.shareResolve(q);
        final bookId = (resolved['bookId'] ?? resolved['seriesId'] ?? '').toString();
        if (bookId.isNotEmpty && mounted) {
          setState(() => _searching = false);
          final itemId = (resolved['itemId'] ?? resolved['vid'] ?? '').toString();
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PlayerPage(
                seriesId: bookId,
                initialVid: itemId.isNotEmpty ? itemId : null,
              ),
            ),
          );
          return;
        }
      } catch (_) {}
    }

    await _saveHistory(q);
    try {
      final res = await LvguoCore.instance.search(q, page: 1);
      final items = (res['items'] is List)
          ? (res['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _results = items;
          _hasMore = pickHasMore(res) && items.isNotEmpty;
          _searching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _searching = false);
        showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _loadMoreResults() async {
    setState(() => _loadingMore = true);
    try {
      final nextPage = _page + 1;
      final res = await LvguoCore.instance.search(_currentQuery, page: nextPage);
      final items = (res['items'] is List)
          ? (res['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _page = nextPage;
          _results.addAll(items);
          _hasMore = pickHasMore(res) && items.isNotEmpty;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _openPlay(Map<String, dynamic> it) {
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

  void _openDetail(Map<String, dynamic> it) {
    final id = pickId(it);
    if (id.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DetailPage(seriesId: id, preview: it),
      ),
    );
  }

  Widget _buildHighlightedText(
    String text,
    String query, {
    required TextStyle baseStyle,
    required Color highlightColor,
    int maxLines = 1,
  }) {
    final q = query.trim();
    if (q.isEmpty) {
      return Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: baseStyle);
    }
    final lowerText = text.toLowerCase();
    final lowerQ = q.toLowerCase();
    final spans = <TextSpan>[];
    int start = 0;
    while (true) {
      final idx = lowerText.indexOf(lowerQ, start);
      if (idx < 0) {
        if (start < text.length) {
          spans.add(TextSpan(text: text.substring(start), style: baseStyle));
        }
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx), style: baseStyle));
      }
      spans.add(
        TextSpan(
          text: text.substring(idx, idx + q.length),
          style: baseStyle.copyWith(color: highlightColor, fontWeight: FontWeight.w800),
        ),
      );
      start = idx + q.length;
    }
    return RichText(
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(children: spans),
    );
  }

  Widget _skBox(LvguoColors c, {double? width, required double height, double radius = 8}) {
    return AnimatedBuilder(
      animation: _skCtrl,
      builder: (_, __) {
        final t = _skCtrl.value;
        final col = c.isDark
            ? Colors.white.withValues(alpha: 0.08 + 0.06 * t)
            : Colors.black.withValues(alpha: 0.06 + 0.05 * t);
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(radius)),
        );
      },
    );
  }

  Widget _buildSearchingSkeleton(LvguoColors c, double pad, double topInset, double botPad) {
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(pad, topInset + 6, pad, 28 + botPad),
      itemCount: 5,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, __) => Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: c.isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.84),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: c.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.04),
            width: 0.7,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _skBox(c, width: 84, height: 114, radius: 10),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 2),
                  _skBox(c, width: 170, height: 16, radius: 6),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      _skBox(c, width: 52, height: 18, radius: 6),
                      const SizedBox(width: 6),
                      _skBox(c, width: 46, height: 18, radius: 6),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _skBox(c, width: double.infinity, height: 12, radius: 5),
                  const SizedBox(height: 6),
                  _skBox(c, width: 140, height: 12, radius: 5),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultCard(LvguoColors c, Map<String, dynamic> it) {
    final title = pickTitle(it);
    final cover = pickCover(it);
    final epCount = pickEpisodeCount(it);
    final desc = (it['intro'] ?? it['desc'] ?? it['abstract'] ?? it['description'] ?? '').toString().trim();
    final catRaw = (it['category'] ?? it['tag'] ?? it['tags'] ?? '').toString();
    final tags = catRaw
        .split(RegExp(r'[,，/|\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(2)
        .toList();
    final heat = (it['heat'] ?? it['plays'] ?? it['playCount'] ?? '').toString().trim();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openPlay(it),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: c.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: c.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.05),
            width: 0.7,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: c.isDark ? 0.16 : 0.04),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 86,
                height: 116,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: c.fill),
                    if (cover.isNotEmpty)
                      CachedNetworkImage(
                        imageUrl: cover,
                        memCacheWidth: 260,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Icon(Icons.movie_outlined, color: c.t3, size: 22),
                      ),
                    if (epCount > 0)
                      Positioned(
                        left: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '$epCount集',
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 116,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHighlightedText(
                      title,
                      _currentQuery,
                      maxLines: 1,
                      highlightColor: c.accentText,
                      baseStyle: TextStyle(
                        color: c.t1,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        ...tags.map(
                          (t) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: c.isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(t, style: TextStyle(color: c.t2, fontSize: 10.5, fontWeight: FontWeight.w500)),
                          ),
                        ),
                        if (heat.isNotEmpty && heat != '0')
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF6B3D).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '🔥 $heat',
                              style: const TextStyle(
                                color: Color(0xFFFF6B3D),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        desc,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.t2, fontSize: 12, height: 1.38),
                      ),
                    ],
                    const Spacer(),
                    Row(
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _openDetail(it),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                            decoration: BoxDecoration(
                              color: c.isDark
                                  ? Colors.white.withValues(alpha: 0.09)
                                  : Colors.black.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '详情',
                              style: TextStyle(color: c.t2, fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _openPlay(it),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
                            decoration: BoxDecoration(
                              color: c.accent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(CupertinoIcons.play_fill, size: 10.5, color: c.accentInk),
                                const SizedBox(width: 4),
                                Text(
                                  '立即播放',
                                  style: TextStyle(color: c.accentInk, fontSize: 11.5, fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionsView(LvguoColors c, double pad, double topInset, double botPad) {
    final typed = _ctrl.text.trim();
    return ListView(
      padding: EdgeInsets.fromLTRB(pad, topInset + 4, pad, 28 + botPad),
      children: [
        Container(
          decoration: BoxDecoration(
            color: c.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: c.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.05),
              width: 0.7,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: c.isDark ? 0.18 : 0.04),
                blurRadius: 18,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (typed.isNotEmpty) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _submit(typed),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: c.accent.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(CupertinoIcons.search, color: c.accentText, size: 13),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '搜索「$typed」',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.accentText, fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Icon(CupertinoIcons.chevron_right, color: c.t3, size: 14),
                      ],
                    ),
                  ),
                ),
                Divider(height: 0.6, thickness: 0.6, indent: 48, endIndent: 14, color: c.sep.withValues(alpha: 0.45)),
              ],
              ...List.generate(_suggestions.length, (i) {
                final word = _suggestions[i];
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _submit(word),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12.5, 6, 12.5),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: Icon(CupertinoIcons.search, color: c.t3, size: 15),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildHighlightedText(
                                      word,
                                      typed,
                                      highlightColor: c.accentText,
                                      baseStyle: TextStyle(
                                        color: c.t1,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _ctrl.value = TextEditingValue(
                              text: word,
                              selection: TextSelection.collapsed(offset: word.length),
                            );
                            _onChanged(word);
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 12, 14, 12),
                            child: Icon(CupertinoIcons.arrow_up_left, color: c.t3, size: 15),
                          ),
                        ),
                      ],
                    ),
                    if (i < _suggestions.length - 1)
                      Divider(
                        height: 0.6,
                        thickness: 0.6,
                        indent: 48,
                        endIndent: 14,
                        color: c.sep.withValues(alpha: 0.40),
                      ),
                  ],
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isTab = Responsive.isTablet(context);
    final cols = isTab ? Responsive.posterColumns(context) : 3;
    final pad = isTab ? 20.0 : 14.0;
    final topPad = MediaQuery.paddingOf(context).top;
    final topInset = topPad + 64.0;
    final botPad = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LiquidBackground(
        child: Stack(
          children: [
            _searching
                ? _buildSearchingSkeleton(c, pad, topInset, botPad)
                : _hasSearched
                    ? _results.isEmpty
                        ? const EmptyState(
                            icon: CupertinoIcons.search,
                            title: '未找到相关剧集',
                            subtitle: '换个关键词试试',
                          )
                        : ListView.separated(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(pad, topInset + 2, pad, 28 + botPad),
                            itemCount: _results.length + 1 + (_loadingMore ? 1 : 0),
                            separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 10 : 11),
                            itemBuilder: (_, i) {
                              if (i == 0) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 2),
                                  child: Text(
                                    '共找到 ${_results.length}${_hasMore ? '+' : ''} 部与「$_currentQuery」相关的短剧',
                                    style: TextStyle(color: c.t3, fontSize: 12, fontWeight: FontWeight.w500),
                                  ),
                                );
                              }
                              final idx = i - 1;
                              if (idx == _results.length) {
                                return const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 16),
                                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                                );
                              }
                              return _buildResultCard(c, _results[idx]);
                            },
                          )
                    : _suggestions.isNotEmpty
                        ? _buildSuggestionsView(c, pad, topInset, botPad)
                        : CustomScrollView(
                            slivers: [
                              SliverToBoxAdapter(child: SizedBox(height: topInset)),
                              // 1. 我的搜索历史
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(pad, 0, pad, 18),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            '搜索历史',
                                            style: TextStyle(color: c.t1, fontSize: 15, fontWeight: FontWeight.w800),
                                          ),
                                          const Spacer(),
                                          if (_history.isNotEmpty)
                                            GestureDetector(
                                              onTap: _clearHistory,
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(CupertinoIcons.trash, size: 13, color: c.t3),
                                                    const SizedBox(width: 3),
                                                    Text('清空', style: TextStyle(color: c.t3, fontSize: 12)),
                                                  ],
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      if (_history.isEmpty)
                                        Text('暂无搜索记录', style: TextStyle(color: c.t3, fontSize: 12.5))
                                      else
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: _history
                                              .map(
                                                (q) => GestureDetector(
                                                  onTap: () => _submit(q),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                                    decoration: BoxDecoration(
                                                      color: c.fill2,
                                                      borderRadius: BorderRadius.circular(16),
                                                    ),
                                                    child: Text(
                                                      q,
                                                      style: TextStyle(
                                                        color: c.t1,
                                                        fontSize: 12.5,
                                                        fontWeight: FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                        ),
                                    ],
                                  ),
                                ),
                              ),

                              // 2. 热搜词（2 列紧凑热词）
                              if (_hotList.isNotEmpty)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 20),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                              Icons.local_fire_department_rounded,
                                              size: 17,
                                              color: Color(0xFFFF6B3D),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '热搜词',
                                              style: TextStyle(
                                                color: c.t1,
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        GridView.builder(
                                          padding: EdgeInsets.zero,
                                          shrinkWrap: true,
                                          physics: const NeverScrollableScrollPhysics(),
                                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisSpacing: 8,
                                            crossAxisSpacing: 12,
                                            childAspectRatio: 4.8,
                                          ),
                                          itemCount: _hotList.length,
                                          itemBuilder: (_, i) {
                                            final title = pickTitle(_hotList[i]);
                                            final rankColor = switch (i) {
                                              0 => const Color(0xFFFF4D4F),
                                              1 => const Color(0xFFFF7A3D),
                                              2 => const Color(0xFFF5A623),
                                              _ => c.t3,
                                            };
                                            return GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () => _submit(title),
                                              child: Row(
                                                children: [
                                                  SizedBox(
                                                    width: 20,
                                                    child: Text(
                                                      '${i + 1}',
                                                      style: TextStyle(
                                                        color: rankColor,
                                                        fontSize: 14,
                                                        fontWeight: i < 3 ? FontWeight.w900 : FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                  Expanded(
                                                    child: Text(
                                                      title,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: c.t1,
                                                        fontSize: 13.5,
                                                        fontWeight: i < 3 ? FontWeight.w700 : FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                  if (i < 2)
                                                    Container(
                                                      margin: const EdgeInsets.only(left: 4),
                                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: i == 0
                                                            ? const Color(0xFFFF4D4F).withValues(alpha: 0.14)
                                                            : const Color(0xFFFF8A3D).withValues(alpha: 0.14),
                                                        borderRadius: BorderRadius.circular(4),
                                                      ),
                                                      child: Text(
                                                        i == 0 ? '爆' : '热',
                                                        style: TextStyle(
                                                          color: i == 0
                                                              ? const Color(0xFFFF4D4F)
                                                              : const Color(0xFFFF7A3D),
                                                          fontSize: 9.5,
                                                          fontWeight: FontWeight.w800,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ),

                              // 3. 猜你喜欢（3 列精选海报推荐）
                              if (_guessList.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
                                    child: Row(
                                      children: [
                                        Text(
                                          '猜你喜欢',
                                          style: TextStyle(
                                            color: c.t1,
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const Spacer(),
                                        GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: _shuffleGuess,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                AnimatedRotation(
                                                  turns: _shufflingGuess ? 1.0 : 0.0,
                                                  duration: const Duration(milliseconds: 350),
                                                  child: Icon(CupertinoIcons.refresh, size: 13.5, color: c.t2),
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  _shufflingGuess ? '切换中' : '换一批',
                                                  style: TextStyle(color: c.t2, fontSize: 12.5, fontWeight: FontWeight.w500),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(pad, 0, pad, 32 + botPad),
                                  sliver: SliverGrid(
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: cols,
                                      mainAxisSpacing: 14,
                                      crossAxisSpacing: 10,
                                      childAspectRatio: 0.56,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (_, i) => PosterCard(
                                        item: _guessList[i],
                                        onTap: () => _openPlay(_guessList[i]),
                                      ),
                                      childCount: _guessList.length,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),

            // 顶部紧凑渐进毛玻璃搜索栏
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: TopProgressiveHeader(
                fadeTail: 12,
                maxSigma: 18,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
                  child: Row(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.pop(context),
                        child: LiquidGlass(
                          borderRadius: BorderRadius.circular(19),
                          child: SizedBox(
                            width: 38,
                            height: 38,
                            child: Icon(CupertinoIcons.chevron_back, color: c.t1, size: 19),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: LiquidGlass(
                          borderRadius: BorderRadius.circular(20),
                          padding: const EdgeInsets.only(left: 12, right: 6),
                          child: SizedBox(
                            height: 40,
                            child: Row(
                              children: [
                                Icon(CupertinoIcons.search, color: c.t2, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _ctrl,
                                    focusNode: _focus,
                                    textInputAction: TextInputAction.search,
                                    onChanged: _onChanged,
                                    onSubmitted: _submit,
                                    style: TextStyle(color: c.t1, fontSize: 14),
                                    decoration: InputDecoration(
                                      hintText: '搜索短剧、主演或粘贴分享链接',
                                      hintStyle: TextStyle(color: c.t3, fontSize: 13.5),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                if (_ctrl.text.isNotEmpty)
                                  GestureDetector(
                                    onTap: () {
                                      _ctrl.clear();
                                      _onChanged('');
                                      _focus.requestFocus();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Icon(CupertinoIcons.clear_circled_solid, color: c.t3, size: 17),
                                    ),
                                  ),
                                GestureDetector(
                                  onTap: () => _submit(_ctrl.text),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: c.accent,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Text(
                                      '搜索',
                                      style: TextStyle(
                                        color: c.accentInk,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            ScrollToTopButton(
              controller: _scroll,
              bottom: 24.0 + MediaQuery.paddingOf(context).bottom,
            ),
          ],
        ),
      ),
    );
  }
}
