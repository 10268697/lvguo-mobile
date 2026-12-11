import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/nav.dart';
import '../core/theme.dart';
import '../widgets/comment_sheet.dart';
import '../widgets/danmaku_layer.dart';
import '../widgets/glass.dart';
import 'creator_page.dart';
import 'detail_page.dart';
import 'login_page.dart';
import 'player_page.dart';

class FeedPage extends StatefulWidget {
  final bool isActive;
  const FeedPage({super.key, required this.isActive});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> with RouteAware {
  static const _channels = [
    ('hot', '热播'),
    ('new', '新剧'),
    ('16', '推荐'),
  ];

  int _channelIdx = 2;
  final List<Map<String, dynamic>> _items = [];
  final PageController _pageCtrl = PageController();
  final Map<int, VideoPlayerController> _controllers = {};
  final Map<int, Future<void>> _preparingFutures = {};
  final Map<int, String> _errors = {};
  final Map<String, Map<String, dynamic>> _detailCache = {};
  final Set<String> _loadingDetails = {};
  final Map<int, int> _slideEpIndex = {}; // 每个滑页当前播放的集索引（0-based）
  final Map<int, int> _sessionEpAdvanced = {}; // 每个滑页本次刷剧已完整看完并切到下一集的次数（>=1 才写入历史）
  final Set<int> _advancingSlides = {};
  VideoPlayerController? _nextEpCtrl; // 当前剧「下一集」预缓冲好的播放器控制器，播完秒切零卡顿
  int _nextEpSlideIdx = -1;
  int _nextEpIdx = -1;
  String _nextEpVid = '';
  bool _preparingNextEp = false;
  int _current = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _cleanMode = false;
  int _fitMode = 1; // 0: 适应, 1: 铺满, 2: 拉伸
  bool _scrubbing = false;
  double _scrubStartX = 0;
  Duration _scrubStartPos = Duration.zero;
  Duration _scrubTarget = Duration.zero;
  int _offset = 0;
  String _cell = '';
  String _session = '';
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _isPlaying = false;

  /// 是否有别的路由（详情页 / 播放页 / 登录页…）压在本页之上。
  /// 被压住期间一律停掉所有播放器，并禁止任何自动连播把声音重新拉起来。
  bool _routeCovered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      lvguoRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    // 详情页 / 播放页等被压栈：立刻交还音频
    _coveredByRoute(true);
  }

  @override
  void didPopNext() {
    // 回到追剧页栈顶：按当前 tab 是否激活决定是否续播
    _coveredByRoute(false);
    if (!widget.isActive) return;
    final ctrl = _controllers[_current];
    if (ctrl != null && ctrl.value.isInitialized) {
      ctrl.removeListener(_onTick);
      ctrl.addListener(_onTick);
      ctrl.play();
      if (mounted) {
        setState(() {
          _isPlaying = true;
          _dur = ctrl.value.duration;
          _pos = ctrl.value.position;
        });
      }
    } else if (_items.isNotEmpty) {
      _activate(_current);
    }
  }

  void _coveredByRoute(bool covered) {
    _routeCovered = covered;
    if (!covered) return;
    for (final c in _controllers.values) {
      if (c.value.isPlaying) c.pause();
    }
    _nextEpCtrl?.pause();
    if (mounted && _isPlaying) {
      setState(() => _isPlaying = false);
    }
  }

  /// 被其他路由压住或当前 tab 不活跃时，禁止任何自动播放。
  bool get _canAutoPlay => mounted && widget.isActive && !_routeCovered;

  @override
  void initState() {
    super.initState();
    if (_hydrateFromCache()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _items.isEmpty) return;
        if (widget.isActive) {
          _activate(0);
        } else {
          // 后台静默预挂载：提前完成首条视频解码器初始化（暂停态），切到刷剧秒出画面
          _prepare(0, autoPlay: false);
          _loadSlideDetail(pickId(_items[0]));
        }
      });
    } else {
      _loadFeed(reset: true, useCache: true);
    }
  }

  bool _hydrateFromCache() {
    final raw = LvguoCore.instance.peekCache('foryou', {
      'channel': '16',
      'offset': 0,
      'cell': '',
      'session': '',
    });
    if (raw is! Map) return false;
    final res = Map<String, dynamic>.from(raw);
    final list = _extractItems(res);
    if (list.isEmpty) return false;
    final pageObj = res['page'] is Map ? Map<String, dynamic>.from(res['page'] as Map) : res;
    _items
      ..clear()
      ..addAll(list);
    _offset = pickNextOffset(pageObj, list.length);
    _cell = (res['cell'] ?? '').toString();
    _session = (res['session'] ?? pageObj['session'] ?? '').toString();
    _loading = false;
    return true;
  }

  @override
  void didUpdateWidget(covariant FeedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive) {
        if (_items.isEmpty && !_loading) {
          _loadFeed(reset: true, useCache: true);
        } else if (_items.isNotEmpty) {
          final ctrl = _controllers[_current];
          if (ctrl != null && ctrl.value.isInitialized) {
            ctrl.removeListener(_onTick);
            ctrl.addListener(_onTick);
            // 被其他路由压住时（例如正在详情页/播放页）绝不偷偷起播
            if (!_routeCovered) {
              ctrl.play();
              setState(() {
                _isPlaying = true;
                _dur = ctrl.value.duration;
                _pos = ctrl.value.position;
              });
            }
            if (_current + 1 < _items.length) {
              _prepare(_current + 1, autoPlay: false);
              _loadSlideDetail(pickId(_items[_current + 1]));
            }
          } else {
            _activate(_current);
          }
        }
      } else {
        _reportFeedHistory(_current);
        for (final c in _controllers.values) {
          c.pause();
        }
      }
    }
  }

  @override
  void dispose() {
    lvguoRouteObserver.unsubscribe(this);
    _disposeNextEpCtrl();
    for (final c in _controllers.values) {
      c.removeListener(_onTick);
      c.dispose();
    }
    _pageCtrl.dispose();
    super.dispose();
  }

  void _disposeNextEpCtrl() {
    final c = _nextEpCtrl;
    _nextEpCtrl = null;
    _nextEpSlideIdx = -1;
    _nextEpIdx = -1;
    _nextEpVid = '';
    if (c != null) {
      c.dispose();
    }
  }

  List<Map<String, dynamic>> _extractItems(Map<String, dynamic> res) {
    final page = res['page'];
    final rawList = (res['items'] is List)
        ? res['items']
        : (page is Map && page['items'] is List ? page['items'] : null);
    if (rawList is List) {
      return rawList.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  Future<void> _loadFeed({bool reset = false, bool useCache = false}) async {
    if (!reset && _loadingMore) return;
    if (reset) {
      _disposeNextEpCtrl();
      for (final c in _controllers.values) {
        c.removeListener(_onTick);
        c.dispose();
      }
      _controllers.clear();
      _preparingFutures.clear();
      _errors.clear();
      _slideEpIndex.clear();
      _sessionEpAdvanced.clear();
      _advancingSlides.clear();
      setState(() {
        _loading = true;
        _offset = 0;
        _cell = '';
        _session = '';
        _current = 0;
        _pos = Duration.zero;
        _dur = Duration.zero;
        _isPlaying = false;
      });
    } else {
      _loadingMore = true;
    }

    try {
      Map<String, dynamic> res;
      final ch = _channels[_channelIdx].$1;
      if (ch == 'hot') {
        res = await LvguoCore.instance.rank(
          board: 'ranklist_hot_sc',
          offset: _offset,
          session: _session,
          noCache: reset && !useCache,
        );
      } else if (ch == 'new') {
        res = await LvguoCore.instance.rank(
          board: 'ranklist_new_rank_sc',
          offset: _offset,
          session: _session,
          noCache: reset && !useCache,
        );
      } else {
        res = await LvguoCore.instance.foryou(
          channel: '16',
          offset: _offset,
          cell: _cell,
          session: _session,
          noCache: reset && !useCache,
        );
      }

      var list = _extractItems(res);
      if (list.isEmpty && reset && ch == '16') {
        res = await LvguoCore.instance.rank(board: 'ranklist_hot_sc', offset: 0, noCache: true);
        list = _extractItems(res);
      }

      final pageObj = res['page'] is Map ? Map<String, dynamic>.from(res['page'] as Map) : res;
      final nextOff = pickNextOffset(pageObj, _items.length + list.length);

      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(list);
        _offset = nextOff;
        _cell = (res['cell'] ?? _cell).toString();
        _session = (res['session'] ?? pageObj['session'] ?? _session).toString();
        _loading = false;
      });
      if (reset && _pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(0);
      }
      if (_items.isNotEmpty && reset) {
        if (widget.isActive) {
          _activate(0);
        } else {
          _prepare(0, autoPlay: false);
          _loadSlideDetail(pickId(_items[0]));
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> _activate(int idx) async {
    if (idx < 0 || idx >= _items.length) return;
    _current = idx;
    for (final e in _controllers.entries.toList()) {
      if (e.key != idx) {
        e.value.removeListener(_onTick);
        e.value.pause();
      }
      if ((e.key - idx).abs() > 2) {
        e.value.dispose();
        _controllers.remove(e.key);
      }
    }
    await _prepare(idx, autoPlay: widget.isActive);
    _loadSlideDetail(pickId(_items[idx]));
    if (idx + 1 < _items.length) {
      _prepare(idx + 1, autoPlay: false);
      _loadSlideDetail(pickId(_items[idx + 1]));
    }
    if (idx + 2 < _items.length) {
      _prepare(idx + 2, autoPlay: false);
    }
    if (widget.isActive && _current == idx) {
      _preloadNextEpisode(idx);
    }
    if (idx >= _items.length - 3) _loadFeed(reset: false);
  }

  /// 后台预载当前剧的「下一集」播放地址与已初始化解码器，播完当前集时直接无缝接管播放
  Future<void> _preloadNextEpisode(int idx) async {
    if (_preparingNextEp || !mounted || idx != _current || idx < 0 || idx >= _items.length) return;
    final nextEpIdx = _currentEpIndexFor(idx) + 1;
    if (_nextEpCtrl != null && _nextEpSlideIdx == idx && _nextEpIdx == nextEpIdx) return;

    _preparingNextEp = true;
    try {
      final item = _items[idx];
      final sid = pickId(item);
      if (sid.isEmpty) return;

      Map<String, dynamic>? detail = _detailCache[sid];
      if (detail == null || detail['episodes'] is! List || (detail['episodes'] as List).isEmpty) {
        final d = await LvguoCore.instance.detail(sid, lite: true);
        if (d.isNotEmpty) {
          detail = d;
          _detailCache[sid] = d;
        }
      }
      if (!mounted || idx != _current) return;

      final eps = (detail?['episodes'] is List)
          ? (detail!['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (eps.isEmpty || nextEpIdx >= eps.length) return;

      final nextEp = eps[nextEpIdx];
      final nextVid = (nextEp['vid'] ?? nextEp['itemId'] ?? nextEp['id'] ?? '').toString();
      if (nextVid.isEmpty) return;

      final playInfo = await LvguoCore.instance.play(nextVid, q: AppState.instance.preferredQuality);
      if (!mounted || idx != _current || _currentEpIndexFor(idx) + 1 != nextEpIdx) return;

      final localPath = (playInfo['localFile'] ?? '').toString();
      final url = (playInfo['playUrl'] ?? '').toString();
      final VideoPlayerController ctrl;
      if (localPath.isNotEmpty && File(localPath).existsSync()) {
        ctrl = VideoPlayerController.file(File(localPath));
      } else if (url.isNotEmpty) {
        ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      } else {
        return;
      }

      await ctrl.initialize();
      await ctrl.setLooping(false);
      if (!mounted || idx != _current || _currentEpIndexFor(idx) + 1 != nextEpIdx) {
        await ctrl.dispose();
        return;
      }
      _disposeNextEpCtrl();
      _nextEpCtrl = ctrl;
      _nextEpSlideIdx = idx;
      _nextEpIdx = nextEpIdx;
      _nextEpVid = nextVid;
    } catch (_) {
    } finally {
      _preparingNextEp = false;
    }
  }

  Future<void> _loadSlideDetail(String id) async {
    if (id.isEmpty || _detailCache.containsKey(id) || _loadingDetails.contains(id)) return;
    _loadingDetails.add(id);
    try {
      final d = await LvguoCore.instance.detail(id, lite: true);
      if (mounted && d.isNotEmpty) {
        setState(() => _detailCache[id] = d);
      }
    } catch (_) {
    } finally {
      _loadingDetails.remove(id);
    }
  }

  Map<String, String>? _pickCreator(Map<String, dynamic> it) {
    final id = pickId(it);
    final detail = _detailCache[id];
    final cast = detail?['cast'] ?? it['cast'];
    if (cast is List && cast.isNotEmpty && cast.first is Map) {
      final m = Map<String, dynamic>.from(cast.first as Map);
      final name = (m['name'] ?? '').toString().trim();
      if (name.isNotEmpty) {
        return {
          'id': (m['id'] ?? '').toString(),
          'name': name,
          'role': (m['role'] ?? '').toString(),
          'avatar': (m['avatar'] ?? '').toString(),
          'encryptedId': (m['encryptedId'] ?? '').toString(),
          'kind': 'actor',
        };
      }
    }
    final author = (detail?['author'] ?? it['author'] ?? it['creator'] ?? '').toString().trim();
    final authorId = (detail?['authorId'] ?? it['authorId'] ?? '').toString().trim();
    final avatar = (detail?['authorAvatar'] ?? it['authorAvatar'] ?? '').toString().trim();
    if (author.isNotEmpty) {
      return {
        'id': authorId,
        'name': author,
        'role': '作者',
        'avatar': avatar,
        'encryptedId': '',
        'kind': 'author',
      };
    }
    return null;
  }

  void _openDetail(Map<String, dynamic> it) {
    final id = pickId(it);
    if (id.isEmpty) return;
    _pauseAllForRoute();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DetailPage(seriesId: id, preview: it),
      ),
    ).then((_) {
      if (mounted && widget.isActive && !_routeCovered) _controllers[_current]?.play();
    });
  }

  void _openCreatorOrDetail(Map<String, dynamic> it) {
    final creator = _pickCreator(it);
    if (creator == null) {
      _openDetail(it);
      return;
    }
    _pauseAllForRoute();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreatorPage(
          id: creator['id'] ?? '',
          name: creator['name'] ?? '',
          role: creator['role'] ?? '',
          avatar: creator['avatar'] ?? '',
          encryptedId: creator['encryptedId'] ?? '',
          kind: creator['kind'] ?? '',
        ),
      ),
    ).then((_) {
      if (mounted && widget.isActive && !_routeCovered) _controllers[_current]?.play();
    });
  }

  /// push 新路由前先彻底停掉追剧页所有播放器，避免转场动画期间两路声音叠加。
  void _pauseAllForRoute() {
    for (final c in _controllers.values) {
      if (c.value.isPlaying) c.pause();
    }
    _nextEpCtrl?.pause();
    if (mounted && _isPlaying) setState(() => _isPlaying = false);
  }

  Future<void> _prepare(int idx, {required bool autoPlay}) async {
    if (idx < 0 || idx >= _items.length) return;
    if (_preparingFutures.containsKey(idx)) {
      await _preparingFutures[idx];
    }
    if (_controllers.containsKey(idx)) {
      final ctrl = _controllers[idx]!;
      if (autoPlay && _current == idx && _canAutoPlay) {
        ctrl.removeListener(_onTick);
        ctrl.addListener(_onTick);
        await ctrl.play();
        if (mounted) {
          setState(() {
            _isPlaying = true;
            _dur = ctrl.value.duration;
            _pos = ctrl.value.position;
          });
        }
      }
      return;
    }

    final future = _doPrepare(idx, autoPlay: autoPlay);
    _preparingFutures[idx] = future;
    try {
      await future;
    } finally {
      _preparingFutures.remove(idx);
    }
  }

  int _currentEpIndexFor(int idx) {
    if (_slideEpIndex.containsKey(idx)) return _slideEpIndex[idx]!;
    if (idx < 0 || idx >= _items.length) return 0;
    final it = _items[idx];
    final raw = int.tryParse((it['episodeIndex'] ?? it['index'] ?? '1').toString()) ?? 1;
    final v = raw > 0 ? raw - 1 : 0;
    _slideEpIndex[idx] = v;
    return v;
  }

  void _reportFeedHistory(int idx) {
    // 只看了一集（本次刷剧尚未跨集）不写入历史记录
    if ((_sessionEpAdvanced[idx] ?? 0) < 1) return;
    if (idx < 0 || idx >= _items.length) return;
    final item = _items[idx];
    final sid = pickId(item);
    final vid = (item['vid'] ?? item['firstVid'] ?? item['itemId'] ?? '').toString();
    if (sid.isEmpty || vid.isEmpty) return;
    final epIdx = _currentEpIndexFor(idx);
    final detail = _detailCache[sid];
    final detailEps = detail?['episodes'] is List ? (detail!['episodes'] as List).length : 0;
    final epCount = detailEps > 0 ? detailEps : pickEpisodeCount(item);
    final posMs = (idx == _current ? _pos.inMilliseconds : 0);
    LvguoCore.instance
        .progressReport(
          seriesId: sid,
          vid: vid,
          index: epIdx + 1,
          positionMs: posMs,
          title: pickTitle(item),
          cover: pickCover(item),
          episodeCount: epCount,
        )
        .catchError((_) {});
    AppState.instance.markDirty(history: true);
  }

  Future<void> _advanceEpisode(int idx) async {
    if (_advancingSlides.contains(idx) || idx < 0 || idx >= _items.length) return;
    // 页面被其他路由压住 / tab 不活跃时不允许自动连播把声音重新拉起来
    if (_routeCovered || !widget.isActive) return;
    _advancingSlides.add(idx);
    try {
      final item = _items[idx];
      final sid = pickId(item);
      if (sid.isEmpty) return;

      Map<String, dynamic>? detail = _detailCache[sid];
      if (detail == null || detail['episodes'] is! List || (detail['episodes'] as List).isEmpty) {
        final d = await LvguoCore.instance.detail(sid, lite: true);
        if (d.isNotEmpty) {
          detail = d;
          _detailCache[sid] = d;
        }
      }

      final eps = (detail?['episodes'] is List)
          ? (detail!['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];

      final curEpIdx = _currentEpIndexFor(idx);
      final nextEpIdx = curEpIdx + 1;

      if (eps.isEmpty || nextEpIdx >= eps.length) {
        // 已是最后一集，回到开头循环
        final ctrl = _controllers[idx];
        if (ctrl != null && ctrl.value.isInitialized && mounted && _current == idx && widget.isActive) {
          await ctrl.seekTo(Duration.zero);
          await ctrl.play();
        }
        return;
      }

      final nextEp = eps[nextEpIdx];
      final nextVid = (nextEp['vid'] ?? nextEp['itemId'] ?? nextEp['id'] ?? '').toString();
      if (nextVid.isEmpty) return;

      // 优先无缝接管已预载好的「下一集」控制器，零等待秒播
      VideoPlayerController? preloaded;
      if (_nextEpCtrl != null &&
          _nextEpSlideIdx == idx &&
          _nextEpIdx == nextEpIdx &&
          _nextEpVid == nextVid &&
          _nextEpCtrl!.value.isInitialized) {
        preloaded = _nextEpCtrl;
        _nextEpCtrl = null;
        _nextEpSlideIdx = -1;
        _nextEpIdx = -1;
        _nextEpVid = '';
      } else {
        _disposeNextEpCtrl();
      }

      // 切到同剧下一集：先销毁旧控制器，更新集索引与本次刷剧跨集计数
      final oldCtrl = _controllers.remove(idx);
      if (oldCtrl != null) {
        oldCtrl.removeListener(_onTick);
        await oldCtrl.pause();
        await oldCtrl.dispose();
      }
      if (!mounted) {
        await preloaded?.dispose();
        return;
      }

      item['vid'] = nextVid;
      item['episodeCount'] = eps.length;
      _slideEpIndex[idx] = nextEpIdx;
      _sessionEpAdvanced[idx] = (_sessionEpAdvanced[idx] ?? 0) + 1;

      // 本次刷剧已超过 1 集（进入下一集），上报历史记录
      _reportFeedHistory(idx);

      if (preloaded != null) {
        _controllers[idx] = preloaded;
        if (widget.isActive && _current == idx) {
          preloaded.removeListener(_onTick);
          preloaded.addListener(_onTick);
          await preloaded.play();
        }
        if (mounted && _current == idx) {
          setState(() {
            _pos = preloaded!.value.position;
            _dur = preloaded.value.duration;
            _isPlaying = preloaded.value.isPlaying;
          });
        }
        // 立刻继续预载下下集，保证连续追更一路丝滑
        _preloadNextEpisode(idx);
      } else {
        setState(() {
          if (_current == idx) {
            _pos = Duration.zero;
            _dur = Duration.zero;
            _isPlaying = false;
          }
        });
        await _prepare(idx, autoPlay: widget.isActive && _current == idx);
        _preloadNextEpisode(idx);
      }
    } catch (_) {
    } finally {
      _advancingSlides.remove(idx);
    }
  }

  Future<void> _doPrepare(int idx, {required bool autoPlay}) async {
    _errors.remove(idx);
    try {
      final item = _items[idx];
      final sid = pickId(item);
      final epIdx = _currentEpIndexFor(idx);
      String vid = (item['vid'] ?? item['firstVid'] ?? item['itemId'] ?? '').toString();
      if (vid.isEmpty && sid.isNotEmpty) {
        final d = await LvguoCore.instance.detail(sid, lite: true);
        if (d.isNotEmpty) _detailCache[sid] = d;
        final eps = d['episodes'];
        if (eps is List && eps.isNotEmpty) {
          final safeIdx = epIdx.clamp(0, eps.length - 1);
          final ep = eps[safeIdx];
          if (ep is Map) {
            vid = (ep['vid'] ?? ep['itemId'] ?? ep['id'] ?? '').toString();
            item['vid'] = vid;
            item['episodeCount'] = eps.length;
            _slideEpIndex[idx] = safeIdx;
          }
        }
      }
      if (vid.isEmpty) {
        if (mounted) setState(() => _errors[idx] = '暂无可播放片源');
        return;
      }

      final playInfo = await LvguoCore.instance.play(vid, q: AppState.instance.preferredQuality);
      final localPath = (playInfo['localFile'] ?? '').toString();
      final url = (playInfo['playUrl'] ?? '').toString();

      final VideoPlayerController ctrl;
      if (localPath.isNotEmpty && File(localPath).existsSync()) {
        ctrl = VideoPlayerController.file(File(localPath));
      } else if (url.isNotEmpty) {
        ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      } else {
        if (mounted) setState(() => _errors[idx] = '播放地址获取失败');
        return;
      }

      await ctrl.initialize();
      await ctrl.setLooping(false);
      if (!mounted || (_current - idx).abs() > 2) {
        await ctrl.dispose();
        return;
      }
      _controllers[idx] = ctrl;
      if ((autoPlay || _current == idx) && _current == idx && _canAutoPlay) {
        ctrl.removeListener(_onTick);
        ctrl.addListener(_onTick);
        await ctrl.play();
      }
      if (mounted && _current == idx) {
        setState(() {
          _isPlaying = ctrl.value.isPlaying;
          _dur = ctrl.value.duration;
          _pos = ctrl.value.position;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errors[idx] = '视频加载失败，点击重试');
      }
    }
  }

  void _onTick() {
    final ctrl = _controllers[_current];
    if (ctrl == null || !mounted || _scrubbing || _routeCovered || !widget.isActive) return;
    final v = ctrl.value;
    if (v.isInitialized &&
        v.duration > const Duration(milliseconds: 500) &&
        v.position >= v.duration - const Duration(milliseconds: 220) &&
        !_advancingSlides.contains(_current)) {
      _advanceEpisode(_current);
      return;
    }
    if ((v.position - _pos).abs().inMilliseconds >= 250 || v.isPlaying != _isPlaying) {
      setState(() {
        _pos = v.position;
        _dur = v.duration;
        _isPlaying = v.isPlaying;
      });
    }
  }

  void _togglePlay() {
    final ctrl = _controllers[_current];
    if (ctrl == null) {
      _prepare(_current, autoPlay: true);
      return;
    }
    if (ctrl.value.isPlaying) {
      ctrl.pause();
    } else {
      ctrl.play();
    }
    setState(() => _isPlaying = ctrl.value.isPlaying);
  }

  Future<void> _toggleFav(Map<String, dynamic> it) async {
    if (!AppState.instance.loggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    final id = pickId(it);
    if (id.isEmpty) return;
    final next = !(it['_fav'] == true);
    setState(() => it['_fav'] = next);
    try {
      await LvguoCore.instance.favoriteSet(id, next);
      AppState.instance.markDirty(fav: true);
    } catch (_) {
      if (mounted) setState(() => it['_fav'] = !next);
    }
  }

  void _openFullPlayer(Map<String, dynamic> it) {
    final id = pickId(it);
    if (id.isEmpty) return;
    final slideIdx = _current;
    final epIdx = _currentEpIndexFor(slideIdx);

    // 将当前正在播放的控制器（含实时进度）与已预载的下一集控制器直接交接给 PlayerPage，实现 0ms 秒播续播与秒切下一集
    VideoPlayerController? handoffCtrl;
    Duration? handoffPos;
    final curCtrl = _controllers[slideIdx];
    if (curCtrl != null && curCtrl.value.isInitialized) {
      curCtrl.removeListener(_onTick);
      _controllers.remove(slideIdx);
      handoffCtrl = curCtrl;
      handoffPos = curCtrl.value.position;
    } else {
      curCtrl?.pause();
    }

    VideoPlayerController? handoffNext;
    if (_nextEpCtrl != null &&
        _nextEpSlideIdx == slideIdx &&
        _nextEpIdx == epIdx + 1 &&
        _nextEpCtrl!.value.isInitialized) {
      handoffNext = _nextEpCtrl;
      _nextEpCtrl = null;
      _nextEpSlideIdx = -1;
      _nextEpIdx = -1;
      _nextEpVid = '';
    }

    final cachedDetail = _detailCache[id];
    final cachedEps = (cachedDetail?['episodes'] is List)
        ? (cachedDetail!['episodes'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : null;

    // 交接后追剧页剩下的其余滑页播放器一律停掉：全屏播放页暂停时不允许它们出声
    for (final e in _controllers.entries) {
      if (e.key != slideIdx && e.value.value.isPlaying) {
        e.value.pause();
      }
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          seriesId: id,
          initialEpisodeIndex: epIdx,
          initialVid: it['vid']?.toString(),
          titleHint: pickTitle(it),
          preview: cachedDetail ?? it,
          initialController: handoffCtrl,
          initialNextController: handoffNext,
          initialPosition: handoffPos,
          initialEpisodes: cachedEps,
        ),
      ),
    ).then((_) {
      if (!mounted || !widget.isActive || _routeCovered) return;
      if (_controllers[_current] != null) {
        _controllers[_current]!.play();
      } else {
        _activate(_current);
      }
    });
  }

  void _showMoreSheet(Map<String, dynamic> it) {
    const c = LvguoColors.dark;
    showGlassSheet(
      context: context,
      isScrollControlled: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => LiquidSheet(
          darkOverride: true,
          padding: EdgeInsets.fromLTRB(16, 14, 16, 18 + MediaQuery.paddingOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _moreItem(c, Icons.subtitles_outlined, '弹幕设置', () {
                    Navigator.pop(ctx);
                    showDanmakuSettingsSheet(context, darkOverride: true);
                  }),
                  _moreItem(c, CupertinoIcons.viewfinder, '清屏模式', () {
                    Navigator.pop(ctx);
                    setState(() => _cleanMode = true);
                  }),
                  _moreItem(c, CupertinoIcons.info_circle, '短剧详情', () {
                    Navigator.pop(ctx);
                    _openDetail(it);
                  }),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                '画面比例',
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: const [(0, '适应'), (1, '铺满'), (2, '拉伸')].map((m) {
                  final on = _fitMode == m.$1;
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: m.$1 == 2 ? 0 : 8),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          setState(() => _fitMode = m.$1);
                          setS(() {});
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: on ? c.accent : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            m.$2,
                            style: TextStyle(
                              color: on ? c.accentInk : Colors.white,
                              fontSize: 12.5,
                              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moreItem(LvguoColors c, IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: c.fill2, shape: BoxShape.circle),
            child: Icon(icon, color: c.t1, size: 20),
          ),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(color: c.t1, fontSize: 11.5, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTab = Responsive.isTablet(context);
    final topPad = MediaQuery.paddingOf(context).top;
    // 手机端为底部悬浮液态玻璃胶囊（54dp + 10dp 底部间距 + 8dp 呼吸留白）留出完整空间，避免遮挡字幕
    final dockPad = isTab ? 0.0 : (84.0 + MediaQuery.paddingOf(context).bottom);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (_loading)
            const Center(child: CircularProgressIndicator(color: Color(0xFFA6E86A), strokeWidth: 2.5))
          else if (_items.isEmpty)
            Center(
              child: FilledButton(
                onPressed: () => _loadFeed(reset: true),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFA6E86A),
                  foregroundColor: Colors.black,
                ),
                child: const Text('重新加载刷剧流'),
              ),
            )
          else
            PageView.builder(
              controller: _pageCtrl,
              scrollDirection: Axis.vertical,
              itemCount: _items.length,
              onPageChanged: (i) {
                _reportFeedHistory(_current);
                _disposeNextEpCtrl();
                setState(() {
                  _current = i;
                  _pos = Duration.zero;
                  _dur = Duration.zero;
                  _scrubbing = false;
                });
                _activate(i);
              },
              itemBuilder: (ctx, i) => _buildSlide(i, isTab, dockPad),
            ),

          // 对齐红果/抖音官方顶部：居中简洁文字标签 + 右上角轻巧搜索图标（零厚重圆圈）
          if (!_cleanMode)
            Positioned(
              left: 16,
              right: 12,
              top: topPad + 8,
              child: SizedBox(
                height: 36,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(_channels.length, (i) {
                        final on = i == _channelIdx;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () async {
                            if (i == _channelIdx) {
                              final ok = await showGlassDialog<bool>(
                                context: context,
                                title: '刷新当前频道',
                                content: '确定重新加载「${_channels[i].$2}」内容吗？',
                                confirmText: '刷新',
                                darkOverride: true,
                                icon: Icons.refresh_rounded,
                              );
                              if (ok == true && mounted) {
                                _loadFeed(reset: true, useCache: false);
                              }
                              return;
                            }
                            setState(() => _channelIdx = i);
                            _loadFeed(reset: true, useCache: false);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _channels[i].$2,
                                  style: TextStyle(
                                    color: on ? Colors.white : Colors.white.withValues(alpha: 0.65),
                                    fontSize: on ? 15.5 : 14.5,
                                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                                    shadows: const [Shadow(color: Colors.black54, blurRadius: 8)],
                                  ),
                                ),
                                const SizedBox(height: 3),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: on ? 16 : 0,
                                  height: 2.5,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),

          if (_cleanMode)
            Positioned(
              right: 14,
              bottom: dockPad + 14,
              child: GestureDetector(
                onTap: () => setState(() => _cleanMode = false),
                child: LiquidGlass(
                  borderRadius: BorderRadius.circular(18),
                  darkOverride: true,
                  blur: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: const Text('退出清屏', style: TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSlide(int i, bool isTab, double dockPad) {
    final it = _items[i];
    final sid = pickId(it);
    final detail = _detailCache[sid];
    final ctrl = _controllers[i];
    final cover = pickCover(it);
    final title = pickTitle(it);
    final rawEp = pickEpisodeCount(it);
    final detailEps = detail?['episodes'] is List ? (detail!['episodes'] as List).length : 0;
    final epCount = rawEp > 0 ? rawEp : detailEps;
    final desc = (it['desc'] ?? it['intro'] ?? it['abstract'] ?? detail?['intro'] ?? '').toString();
    final creator = _pickCreator(it);
    final creatorAvatar = (creator?['avatar'] ?? '').toString();
    final err = _errors[i];
    final ready = ctrl != null && ctrl.value.isInitialized;
    final epIdx = _currentEpIndexFor(i);

    final videoStage = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_cleanMode) {
          setState(() => _cleanMode = false);
        } else {
          _togglePlay();
        }
      },
      onHorizontalDragStart: (d) {
        if (i != _current || ctrl == null || !ctrl.value.isInitialized) return;
        if (ctrl.value.duration <= Duration.zero) return;
        setState(() {
          _scrubbing = true;
          _scrubStartX = d.globalPosition.dx;
          _scrubStartPos = ctrl.value.position;
          _scrubTarget = ctrl.value.position;
        });
      },
      onHorizontalDragUpdate: (d) {
        if (!_scrubbing || i != _current || ctrl == null || !ctrl.value.isInitialized) return;
        final totalMs = ctrl.value.duration.inMilliseconds;
        if (totalMs <= 0) return;
        final w = MediaQuery.sizeOf(context).width.clamp(240.0, 900.0);
        final spanMs = totalMs < 90000 ? totalMs.toDouble() : 90000.0;
        final dx = d.globalPosition.dx - _scrubStartX;
        final targetMs = (_scrubStartPos.inMilliseconds + (dx / w) * spanMs)
            .round()
            .clamp(0, totalMs);
        setState(() => _scrubTarget = Duration(milliseconds: targetMs));
      },
      onHorizontalDragEnd: (_) async {
        if (!_scrubbing) return;
        final target = _scrubTarget;
        setState(() {
          _scrubbing = false;
          _pos = target;
        });
        if (ctrl != null && ctrl.value.isInitialized) {
          await ctrl.seekTo(target);
        }
      },
      onHorizontalDragCancel: () {
        if (_scrubbing) setState(() => _scrubbing = false);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty) ...[
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
              ),
            ),
            ColoredBox(color: Colors.black.withValues(alpha: 0.42)),
          ],
          if (ready)
            FittedBox(
              fit: _fitMode == 0
                  ? BoxFit.contain
                  : (_fitMode == 2 ? BoxFit.fill : BoxFit.cover),
              child: SizedBox(
                width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 1080,
                height: ctrl.value.size.height > 0 ? ctrl.value.size.height : 1920,
                child: VideoPlayer(ctrl),
              ),
            )
          else if (err != null)
            Center(
              child: Text(err, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            )
          else
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(color: Color(0xFFA6E86A), strokeWidth: 2.4),
              ),
            ),
          if (ready && !_isPlaying && i == _current && !_scrubbing)
            Center(
              child: Icon(
                Icons.play_arrow_rounded,
                color: Colors.white.withValues(alpha: 0.85),
                size: 56,
                shadows: const [Shadow(color: Colors.black45, blurRadius: 16)],
              ),
            ),
          if (_scrubbing && i == _current)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.7),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      fmtDuration(_scrubTarget),
                      style: const TextStyle(
                        color: Color(0xFFA6E86A),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      ' / ${fmtDuration(_dur)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.78),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.32),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.72),
                  ],
                  stops: const [0.0, 0.16, 0.64, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        if (cover.isNotEmpty)
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 38, sigmaY: 38),
            child: Opacity(
              opacity: isTab ? 0.45 : 0.36,
              child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
            ),
          ),
        if (isTab)
          Center(
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: ClipRRect(borderRadius: BorderRadius.circular(20), child: videoStage),
            ),
          )
        else
          Positioned.fill(
            child: ClipRect(child: videoStage),
          ),

        // 右侧轻量交互栏
        if (!_cleanMode)
          Positioned(
            right: 10,
            bottom: dockPad + 22,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (creator != null) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openCreatorOrDetail(it),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.8),
                        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
                      ),
                      child: ClipOval(
                        child: creatorAvatar.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: creatorAvatar,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) => const ColoredBox(
                                  color: Color(0xFF2C2C2E),
                                  child: Icon(CupertinoIcons.person_fill, color: Colors.white70, size: 20),
                                ),
                              )
                            : const ColoredBox(
                                color: Color(0xFF2C2C2E),
                                child: Icon(CupertinoIcons.person_fill, color: Colors.white70, size: 20),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                _cleanRailBtn(
                  icon: it['_fav'] == true ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                  label: it['_fav'] == true ? '已追' : '追剧',
                  color: it['_fav'] == true ? const Color(0xFFFF4D6A) : Colors.white,
                  onTap: () => _toggleFav(it),
                ),
                const SizedBox(height: 15),
                _cleanRailBtn(
                  icon: CupertinoIcons.chat_bubble_text_fill,
                  label: '评论',
                  onTap: () => showCommentSheet(
                    context,
                    seriesId: sid,
                    vid: it['vid']?.toString() ?? '',
                    darkOverride: true,
                  ),
                ),
                const SizedBox(height: 15),
                _cleanRailBtn(
                  icon: CupertinoIcons.ellipsis,
                  label: '更多',
                  onTap: () => _showMoreSheet(it),
                ),
              ],
            ),
          ),

        // 左下剧集信息 + 轻量「看完整版 · 全X集」小胶囊（去掉厚重通栏黑条，画面直接延展至悬浮玻璃底栏）
        if (!_cleanMode)
          Positioned(
            left: 14,
            right: 74,
            bottom: dockPad + 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openDetail(it),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        CupertinoIcons.chevron_right,
                        color: Colors.white70,
                        size: 14,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                      ),
                    ],
                  ),
                ),
                if (desc.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.82),
                      fontSize: 12,
                      height: 1.38,
                      shadows: const [Shadow(color: Colors.black45, blurRadius: 6)],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openFullPlayer(it),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.28),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          CupertinoIcons.play_fill,
                          color: Color(0xFFA6E86A),
                          size: 13.5,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            epCount > 0
                                ? '看完整版 · 第${epIdx + 1}集 / 全$epCount集'
                                : '看完整版 · 第${epIdx + 1}集',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          CupertinoIcons.chevron_right,
                          color: Colors.white70,
                          size: 14,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

        // 极简播放进度条（左右滑动拖拽时自动加粗并同步显示目标进度）
        if (!_cleanMode)
          Positioned(
            left: 16,
            right: 16,
            bottom: dockPad - 2,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: (_scrubbing && i == _current) ? 3.8 : 2.0,
                child: LinearProgressIndicator(
                  minHeight: (_scrubbing && i == _current) ? 3.8 : 2.0,
                  value: (i == _current && _dur.inMilliseconds > 0)
                      ? (((_scrubbing ? _scrubTarget : _pos).inMilliseconds) / _dur.inMilliseconds).clamp(0.0, 1.0)
                      : 0.0,
                  backgroundColor: Colors.white.withValues(alpha: 0.20),
                  valueColor: const AlwaysStoppedAnimation(Color(0xFFA6E86A)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _cleanRailBtn({
    required IconData icon,
    required String label,
    Color color = Colors.white,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: color,
              size: 23,
              shadows: const [Shadow(color: Colors.black54, blurRadius: 10)],
            ),
            const SizedBox(height: 2.5),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
