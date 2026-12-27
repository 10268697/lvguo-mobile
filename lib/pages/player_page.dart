import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../core/app_state.dart';
import '../core/codec_probe.dart';
import '../core/emoji.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/comment_sheet.dart';
import '../widgets/danmaku_layer.dart';
import '../widgets/glass.dart';
import '../widgets/modern_icons.dart';
import 'creator_page.dart';
import 'detail_page.dart';
import 'downloads_page.dart';
import 'login_page.dart';
import 'settings_page.dart';

class PlayerPage extends StatefulWidget {
  final String seriesId;
  final int initialEpisodeIndex;
  final String? initialVid;
  final String titleHint;
  final Map<String, dynamic>? preview;
  final VideoPlayerController? initialController;
  final VideoPlayerController? initialNextController;
  final Duration? initialPosition;
  final List<Map<String, dynamic>>? initialEpisodes;

  const PlayerPage({
    super.key,
    required this.seriesId,
    this.initialEpisodeIndex = 0,
    this.initialVid,
    this.titleHint = '',
    this.preview,
    this.initialController,
    this.initialNextController,
    this.initialPosition,
    this.initialEpisodes,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  static const _native = MethodChannel('lvguo_mobile/native');

  Map<String, dynamic> _detail = {};
  List<Map<String, dynamic>> _episodes = [];
  late String _seriesId;
  List<Map<String, dynamic>> _seasons = [];
  late PageController _pageCtrl;
  int _current = 0;
  bool _loading = true;
  bool _autoAdvancing = false;
  bool _favorited = false;
  bool _cleanMode = false;
  bool _isFullscreen = false;
  bool _inPip = false;
  bool _enteringPip = false;
  bool _wasPlayingBeforePip = false;
  bool _appliedInitialSeek = false;
  int _fitMode = 1; // 0: 适应, 1: 铺满, 2: 拉伸（默认铺满，见 _buildVideoSurface）
  bool _showFsHud = true;
  DateTime _lastMediaSync = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _hudTimer;
  Timer? _progressTimer;
  Timer? _careTimer;
  int _lastSleepSeq = 0;
  DateTime _watchStartedAt = DateTime.now();
  int _lastChimeBucket = -1;

  // 三容器播放器缓存（current - 1, current, current + 1, current + 2）
  final Map<int, VideoPlayerController> _controllers = {};
  final Map<int, Future<void>> _preparingFutures = {};
  final Map<int, List<DanmakuItem>> _danmakuMap = {};
  final Map<int, bool> _isOfflineMap = {};
  /// 每集播放初始化失败原因：以前 catch (_) {} 全吞掉，失败就永远转圈。
  /// 现在按集记录并展示在画面上，方便定位鸿蒙等兼容层的解码/网络问题。
  final Map<int, String> _episodeErrors = {};

  bool _isPlaying = false;
  bool _dragging = false;
  double _dragValue = 0;
  bool _gestureSeeking = false;
  Duration _gestureSeekPos = Duration.zero;
  Duration _gestureSeekStartPos = Duration.zero;
  double _gestureDragDx = 0;
  bool _longPressBoost = false;
  double _speedBeforeBoost = 1.0;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _isTabletDevice = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seriesId = widget.seriesId;
    if (widget.preview != null) {
      _detail = Map<String, dynamic>.from(widget.preview!);
    }
    _current = widget.initialEpisodeIndex.clamp(0, 9999);
    _pageCtrl = PageController(initialPage: _current);
    // 接收来自刷剧页的已初始化播放器与下一集预载，实现 0ms 秒播续播与秒切下一集
    if (widget.initialEpisodes != null && widget.initialEpisodes!.isNotEmpty) {
      _episodes = widget.initialEpisodes!.map((e) => Map<String, dynamic>.from(e)).toList();
      _current = _current.clamp(0, _episodes.length - 1);
      _loading = false;
    }
    if (widget.initialController != null && widget.initialController!.value.isInitialized) {
      final ctrl = widget.initialController!;
      if (_episodes.isEmpty) {
        _episodes = List.generate(
          _current + 1,
          (i) => {'vid': i == _current ? (widget.initialVid ?? '') : ''},
        );
        _loading = false;
      }
      _controllers[_current] = ctrl;
      _pos = widget.initialPosition ?? ctrl.value.position;
      _dur = ctrl.value.duration;
      _appliedInitialSeek = true;
      ctrl.removeListener(_onActiveTick);
      ctrl.addListener(_onActiveTick);
      ctrl.setPlaybackSpeed(AppState.instance.playbackSpeed);
      if (widget.initialPosition != null &&
          (ctrl.value.position - widget.initialPosition!).abs().inMilliseconds > 500) {
        ctrl.seekTo(widget.initialPosition!);
      }
      ctrl.play();
      _isPlaying = true;
    }
    if (widget.initialNextController != null && widget.initialNextController!.value.isInitialized) {
      _controllers[_current + 1] = widget.initialNextController!;
    }
    _lastSleepSeq = AppState.instance.sleepTriggeredSeq;
    _watchStartedAt = DateTime.now();
    AppState.instance.addListener(_onAppStateChanged);
    _careTimer = Timer.periodic(const Duration(seconds: 30), (_) => _checkWatchCareAndChime());
    if (!AppState.instance.keepSpeed && (AppState.instance.playbackSpeed - 1.0).abs() > 0.01) {
      AppState.instance.setPlaybackSpeed(1.0);
    }
    WakelockPlus.enable();
    _native.setMethodCallHandler(_handleNativeCall);
    _loadDetail();
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (!mounted) return null;
    if (call.method == 'onPipChanged') {
      final entering = call.arguments == true;
      _enteringPip = false;
      setState(() => _inPip = entering);
      if (entering && _wasPlayingBeforePip) {
        final ctrl = _controllers[_current];
        if (ctrl != null && ctrl.value.isInitialized && !ctrl.value.isPlaying) {
          ctrl.play();
          setState(() => _isPlaying = true);
          _syncMediaSession(force: true);
        }
      }
      return true;
    }
    if (call.method == 'onMediaAction' && call.arguments is Map) {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      final action = (args['action'] ?? '').toString();
      final ctrl = _controllers[_current];
      if (action == 'play') {
        ctrl?.play();
        setState(() => _isPlaying = true);
        _syncMediaSession(force: true);
      } else if (action == 'pause') {
        ctrl?.pause();
        setState(() => _isPlaying = false);
        _syncMediaSession(force: true);
      } else if (action == 'next' && _current + 1 < _episodes.length) {
        if (_isFullscreen || _inPip) {
          _activateEpisode(_current + 1);
        } else if (_pageCtrl.hasClients) {
          _pageCtrl.jumpToPage(_current + 1);
        }
      } else if (action == 'prev' && _current > 0) {
        if (_isFullscreen || _inPip) {
          _activateEpisode(_current - 1);
        } else if (_pageCtrl.hasClients) {
          _pageCtrl.jumpToPage(_current - 1);
        }
      } else if (action == 'seek') {
        final ms = (args['positionMs'] is num) ? (args['positionMs'] as num).toInt() : 0;
        ctrl?.seekTo(Duration(milliseconds: ms.clamp(0, _dur.inMilliseconds)));
      }
      return true;
    }
    return null;
  }

  Future<void> _enterPip() async {
    final ctrl = _controllers[_current];
    final sz = (ctrl != null && ctrl.value.isInitialized) ? ctrl.value.size : const Size(16, 9);
    final w = sz.width > 0 ? sz.width.round() : 16;
    final h = sz.height > 0 ? sz.height.round() : 9;
    _wasPlayingBeforePip = _isPlaying || (ctrl != null && ctrl.value.isInitialized && ctrl.value.isPlaying);
    _enteringPip = true;
    Timer(const Duration(milliseconds: 1500), () {
      _enteringPip = false;
    });
    try {
      final ok = await _native.invokeMethod<bool>('enterPip', {'width': w, 'height': h});
      if (ok != true) {
        _enteringPip = false;
        if (mounted) {
          showLvguoToast(context, '当前设备或系统暂不支持画中画');
        }
      }
    } catch (_) {
      _enteringPip = false;
    }
  }

  void _syncMediaSession({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastMediaSync).inMilliseconds < 1800) return;
    _lastMediaSync = now;
    final title = pickTitle(_detail).isNotEmpty ? pickTitle(_detail) : widget.titleHint;
    _native.invokeMethod('updateMediaSession', {
      'title': title.isNotEmpty ? title : '绿果短剧',
      'subtitle': '第 ${_current + 1} 集${_episodes.isNotEmpty ? ' · 共 ${_episodes.length} 集' : ''}',
      'isPlaying': _isPlaying,
      'positionMs': _pos.inMilliseconds,
      'durationMs': _dur.inMilliseconds,
    }).catchError((_) {});
  }

  void _onAppStateChanged() {
    if (!mounted) return;
    if (AppState.instance.sleepTriggeredSeq != _lastSleepSeq) {
      _lastSleepSeq = AppState.instance.sleepTriggeredSeq;
      _controllers[_current]?.pause();
      setState(() => _isPlaying = false);
      showLvguoToast(context, '睡眠定时已到，已暂停播放', duration: const Duration(seconds: 3));
    }
  }

  void _checkWatchCareAndChime() {
    if (!mounted || !_isPlaying) return;
    final s = AppState.instance;
    if (s.isInRestWindow) {
      _controllers[_current]?.pause();
      setState(() => _isPlaying = false);
      showLvguoToast(context, '已进入设定的休息时段，早点休息吧', duration: const Duration(seconds: 4));
      return;
    }
    if (s.watchCareRemind) {
      final mins = DateTime.now().difference(_watchStartedAt).inMinutes;
      if (mins >= 60) {
        _watchStartedAt = DateTime.now();
        showLvguoToast(context, '已连续观看 1 小时，起来活动一下保护视力吧', duration: const Duration(seconds: 4));
      }
    }
    if (s.clockChimeMinutes > 0) {
      final now = DateTime.now();
      final totalMin = now.hour * 60 + now.minute;
      final bucket = totalMin ~/ s.clockChimeMinutes;
      if (_lastChimeBucket == -1) {
        _lastChimeBucket = bucket;
      } else if (bucket != _lastChimeBucket && (now.minute % s.clockChimeMinutes == 0)) {
        _lastChimeBucket = bucket;
        showLvguoToast(
          context,
          '整点报时 · 现在是 ${AppState.formatMinute(totalMin)}',
          duration: const Duration(seconds: 3),
        );
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    _isTabletDevice = size.shortestSide >= 600;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_inPip || _enteringPip) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      final ctrl = _controllers[_current];
      if (ctrl != null && ctrl.value.isPlaying) {
        ctrl.pause();
        if (mounted) setState(() => _isPlaying = false);
        _syncMediaSession(force: true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppState.instance.removeListener(_onAppStateChanged);
    _native.setMethodCallHandler(null);
    _native.invokeMethod('clearMediaSession').catchError((_) {});
    _careTimer?.cancel();
    _hudTimer?.cancel();
    _progressTimer?.cancel();
    _reportProgress();
    _exitFullscreenSystem();
    WakelockPlus.disable();
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetail({bool switchSeason = false}) async {
    try {
      final results = await Future.wait([
        LvguoCore.instance.detail(_seriesId),
        LvguoCore.instance.seasons(_seriesId, quick: true).catchError((_) => <String, dynamic>{}),
      ]);
      final d = results[0];
      final sRes = results[1];
      final eps = (d['episodes'] is List)
          ? (d['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final sList = (sRes['seasons'] is List)
          ? (sRes['seasons'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : (sRes['items'] is List
              ? (sRes['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : <Map<String, dynamic>>[]);
      int start = switchSeason ? 0 : _current;
      if (!switchSeason &&
          widget.initialController == null &&
          widget.initialVid != null &&
          widget.initialVid!.isNotEmpty) {
        final idx = eps.indexWhere((e) => _epVid(e) == widget.initialVid);
        if (idx >= 0) start = idx;
      }
      if (eps.isNotEmpty) {
        start = start.clamp(0, eps.length - 1);
      } else {
        start = 0;
      }
      if (!mounted) return;
      setState(() {
        _detail = d;
        _episodes = eps;
        if (sList.isNotEmpty) _seasons = sList;
        _current = start;
        _favorited = d['favorited'] == true || d['inFavorites'] == true;
        _loading = false;
        _autoAdvancing = false;
      });
      if (_pageCtrl.hasClients && _pageCtrl.page?.round() != start) {
        _pageCtrl.jumpToPage(start);
      } else if (start != widget.initialEpisodeIndex || switchSeason) {
        _pageCtrl.dispose();
        _pageCtrl = PageController(initialPage: start);
      }
      if (eps.isNotEmpty) {
        await _activateEpisode(start);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _autoAdvancing = false;
        });
        showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _switchToSeason(String nextSeasonId, {String? label}) async {
    if (nextSeasonId.isEmpty || nextSeasonId == _seriesId) return;
    _reportProgress();
    for (final c in _controllers.values) {
      c.removeListener(_onActiveTick);
      c.dispose();
    }
    _controllers.clear();
    _preparingFutures.clear();
    _danmakuMap.clear();
    _isOfflineMap.clear();
    _episodeErrors.clear();
    if (!mounted) return;
    if (label != null && label.isNotEmpty) {
      showLvguoToast(context, '即将连播下一季：$label');
    }
    setState(() {
      _seriesId = nextSeasonId;
      _current = 0;
      _pos = Duration.zero;
      _dur = Duration.zero;
      _loading = true;
    });
    await _loadDetail(switchSeason: true);
  }

  String _epVid(Map<String, dynamic> ep) => (ep['vid'] ?? ep['itemId'] ?? ep['id'] ?? '').toString();

  // 播放页「评论」按钮上显示评论总数。评论列表接口本身就返回 total，
  // 不必去抓别的接口；进入/切换剧集时静默取一次，按「剧集 + 当前集」缓存，
  // 取不到就维持原来的「评论」两个字，不占位也不转圈。
  int _commentTotal = 0;
  final Map<String, int> _commentTotalCache = {};

  String get _currentVid {
    if (_episodes.isEmpty) return '';
    final i = _current.clamp(0, _episodes.length - 1);
    return _epVid(_episodes[i]);
  }

  Future<void> _refreshCommentTotal() async {
    final vid = _currentVid;
    if (vid.isEmpty) return;
    final key = '$_seriesId|$vid';
    final cached = _commentTotalCache[key];
    if (cached != null) {
      if (mounted && cached != _commentTotal) setState(() => _commentTotal = cached);
      return;
    }
    try {
      final res = await LvguoCore.instance.comments(id: _seriesId, vid: vid, offset: 0);
      final raw = res['total'] ?? res['count'];
      if (raw is num && raw > 0) {
        _commentTotalCache[key] = raw.toInt();
        if (mounted) setState(() => _commentTotal = raw.toInt());
      }
    } catch (_) {}
  }

  Future<void> _activateEpisode(int idx) async {
    if (idx < 0 || idx >= _episodes.length) return;
    _reportProgress();
    _current = idx;
    _episodeErrors.remove(idx);
    _refreshCommentTotal();

    // 暂停其他容器，保留 [idx-1, idx, idx+1, idx+2] 释放更远的控制器
    for (final entry in _controllers.entries.toList()) {
      if (entry.key != idx) {
        entry.value.pause();
      }
      if ((entry.key - idx).abs() > 2) {
        entry.value.removeListener(_onActiveTick);
        entry.value.dispose();
        _controllers.remove(entry.key);
      }
    }

    await _prepareEpisode(idx, autoPlay: true);
    _loadDanmaku(idx);

    // 静默预载相邻集数及弹幕
    if (idx + 1 < _episodes.length) {
      _prepareEpisode(idx + 1, autoPlay: false);
      _loadDanmaku(idx + 1);
    }
    if (idx + 2 < _episodes.length) {
      _prepareEpisode(idx + 2, autoPlay: false);
    }
    if (idx - 1 >= 0) {
      _prepareEpisode(idx - 1, autoPlay: false);
    }

    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 8), (_) => _reportProgress());
  }

  Future<void> _prepareEpisode(int idx, {required bool autoPlay}) async {
    if (idx < 0 || idx >= _episodes.length) return;
    if (_preparingFutures.containsKey(idx)) {
      await _preparingFutures[idx];
    }
    if (_controllers.containsKey(idx)) {
      final ctrl = _controllers[idx]!;
      if (autoPlay && _current == idx) {
        ctrl.removeListener(_onActiveTick);
        ctrl.addListener(_onActiveTick);
        await ctrl.setPlaybackSpeed(AppState.instance.playbackSpeed);
        await ctrl.play();
        _onActiveTick();
      }
      return;
    }

    final future = _doPrepareEpisode(idx, autoPlay: autoPlay);
    _preparingFutures[idx] = future;
    try {
      await future;
    } finally {
      _preparingFutures.remove(idx);
    }
  }

  Future<void> _doPrepareEpisode(int idx, {required bool autoPlay}) async {
    VideoPlayerController? tmpCtrl;
    String stage = '准备播放';
    try {
      final ep = _episodes[idx];
      final vid = _epVid(ep);
      if (vid.isEmpty) {
        throw Exception('该集没有有效 vid');
      }

      // 优先检查本地离线缓存文件
      final localPath = await LvguoCore.instance.downloadLocal(vid);
      if (localPath != null && File(localPath).existsSync()) {
        _isOfflineMap[idx] = true;
        tmpCtrl = VideoPlayerController.file(File(localPath));
      } else {
        _isOfflineMap[idx] = false;
        final q = AppState.instance.preferredQuality;
        String url = LvguoCore.instance.buildMediaUrl(vid, quality: q);
        if (url.isEmpty) {
          stage = '获取播放地址';
          final playRes = await LvguoCore.instance
              .play(vid, q: q)
              .timeout(const Duration(seconds: 20));
          url = (playRes['playUrl'] ?? '').toString();
        }
        if (url.isEmpty) {
          throw Exception('core 未返回播放地址');
        }
        stage = '初始化视频解码器';
        tmpCtrl = VideoPlayerController.networkUrl(Uri.parse(url));
      }

      await tmpCtrl.initialize().timeout(const Duration(seconds: 20));
      if (!mounted || (_current - idx).abs() > 2) {
        await tmpCtrl.dispose();
        return;
      }
      final ctrl = tmpCtrl;
      tmpCtrl = null;
      _controllers[idx] = ctrl;
      _episodeErrors.remove(idx);
      if ((autoPlay || _current == idx) && _current == idx) {
        ctrl.removeListener(_onActiveTick);
        ctrl.addListener(_onActiveTick);
        await ctrl.setPlaybackSpeed(AppState.instance.playbackSpeed);
        if (!_appliedInitialSeek &&
            widget.initialPosition != null &&
            widget.initialPosition!.inMilliseconds > 500 &&
            ctrl.value.duration > widget.initialPosition!) {
          _appliedInitialSeek = true;
          await ctrl.seekTo(widget.initialPosition!);
        }
        await ctrl.play();
        _onActiveTick();
      }
      if (mounted) setState(() {});
    } catch (e) {
      // 不再静默吞异常：记录到画面上并打日志，便于真机定位兼容层问题
      if (tmpCtrl != null) {
        try { await tmpCtrl.dispose(); } catch (_) {}
      }
      final msg = '$stage失败：${e.toString().replaceFirst('Exception: ', '')}';
      debugPrint('[lvguo] 第${idx + 1}集 $msg');
      _episodeErrors[idx] = msg;
      if (mounted) setState(() {});
    }
  }

  void _onActiveTick() {
    final ctrl = _controllers[_current];
    if (ctrl == null || !mounted) return;
    final val = ctrl.value;
    final pos = val.position;
    final dur = val.duration;
    final playing = val.isPlaying;

    // 播放结束：先检查「播完本集暂停」睡眠定时，再按「自动连播」设置自动连播下一集/下一季
    if (!_autoAdvancing &&
        dur.inMilliseconds > 1500 &&
        pos.inMilliseconds >= dur.inMilliseconds - 450 &&
        !playing) {
      if (AppState.instance.sleepMode == SleepTimerMode.afterEpisode) {
        AppState.instance.setSleepTimer(SleepTimerMode.off);
        showLvguoToast(context, '本集已播完，已按睡眠定时暂停', duration: const Duration(seconds: 3));
        return;
      }
      if (!AppState.instance.autoPlayNext) return;
      if (_current + 1 < _episodes.length) {
        _autoAdvancing = true;
        if (_isFullscreen) {
          _activateEpisode(_current + 1).whenComplete(() => _autoAdvancing = false);
        } else if (_pageCtrl.hasClients) {
          _pageCtrl
              .animateToPage(
                _current + 1,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() => _autoAdvancing = false);
        } else {
          _autoAdvancing = false;
        }
        return;
      } else if (_seasons.length > 1) {
        final sIdx = _seasons.indexWhere((s) => pickId(s) == _seriesId);
        if (sIdx >= 0 && sIdx + 1 < _seasons.length) {
          final nextSeason = _seasons[sIdx + 1];
          final nextId = pickId(nextSeason);
          if (nextId.isNotEmpty) {
            _autoAdvancing = true;
            _switchToSeason(nextId, label: pickSeasonLabel(nextSeason, sIdx + 1));
            return;
          }
        }
      }
    }

    final playingChanged = playing != _isPlaying;
    setState(() {
      _isPlaying = playing;
      if (!_dragging) {
        _pos = pos;
        _dur = dur;
      }
    });
    _syncMediaSession(force: playingChanged);
  }

  Future<void> _loadDanmaku(int idx) async {
    if (_danmakuMap.containsKey(idx) || idx < 0 || idx >= _episodes.length) return;
    final vid = _epVid(_episodes[idx]);
    if (vid.isEmpty) return;
    try {
      final res = await LvguoCore.instance.danmaku(id: _seriesId, vid: vid, all: true);
      final raw = (res['items'] ?? res['danmaku'] ?? []) as List;
      final parsed = <DanmakuItem>[];
      for (int i = 0; i < raw.length; i++) {
        if (raw[i] is Map) {
          parsed.add(DanmakuItem.fromMap(Map<String, dynamic>.from(raw[i] as Map), i));
        }
      }
      if (mounted) setState(() => _danmakuMap[idx] = parsed);
    } catch (_) {}
  }

  void _reportProgress() {
    if (_episodes.isEmpty || _current < 0 || _current >= _episodes.length) return;
    final ep = _episodes[_current];
    final vid = _epVid(ep);
    if (vid.isEmpty) return;
    LvguoCore.instance
        .progressReport(
          seriesId: _seriesId,
          vid: vid,
          index: _current + 1,
          positionMs: _pos.inMilliseconds,
          title: pickTitle(_detail).isNotEmpty ? pickTitle(_detail) : widget.titleHint,
          cover: pickCover(_detail),
          episodeCount: _episodes.length,
        )
        .catchError((_) {});
    AppState.instance.markDirty(history: true);
  }

  void _togglePlayPause() {
    final ctrl = _controllers[_current];
    if (ctrl == null) return;
    if (ctrl.value.isPlaying) {
      ctrl.pause();
      if (mounted) setState(() => _isPlaying = false);
    } else {
      ctrl.play();
      if (mounted) setState(() => _isPlaying = true);
    }
    _syncMediaSession(force: true);
    if (_isFullscreen) _bumpFsHud();
  }

  Future<void> _toggleFullscreen() async {
    if (_isFullscreen) {
      await _exitFullscreenSystem();
      if (mounted) {
        final oldCtrl = _pageCtrl;
        _pageCtrl = PageController(initialPage: _current);
        setState(() => _isFullscreen = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          oldCtrl.dispose();
        });
      }
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (mounted) {
        setState(() {
          _isFullscreen = true;
          _showFsHud = true;
        });
        _bumpFsHud();
      }
    }
  }

  Future<void> _exitFullscreenSystem() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_isTabletDevice) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  void _bumpFsHud() {
    _hudTimer?.cancel();
    setState(() => _showFsHud = true);
    // 全屏播放 3 秒无操作自动收起控件，只剩视频与弹幕
    _hudTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isFullscreen && _isPlaying) {
        setState(() => _showFsHud = false);
      }
    });
  }

  Future<void> _downloadCurrent() async {
    if (_episodes.isEmpty) return;
    final ep = _episodes[_current];
    final vid = _epVid(ep);
    if (vid.isEmpty) return;
    try {
      await LvguoCore.instance.downloadAdd(
        seriesId: _seriesId,
        seriesTitle: pickTitle(_detail).isNotEmpty ? pickTitle(_detail) : widget.titleHint,
        vid: vid,
        episodeIndex: _current + 1,
        cover: pickCover(_detail),
        definition: AppState.instance.preferredQuality,
      );
      AppState.instance.refreshDownloadSummary();
      if (mounted) {
        showLvguoToast(
          context,
          '第 ${_current + 1} 集已加入离线缓存',
          action: SnackBarAction(
            label: '查看',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadsPage())),
          ),
        );
      }
    } catch (e) {
      if (mounted) showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _showRightSideDrawer(WidgetBuilder builder) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: Colors.black45,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, __) {
        final sz = MediaQuery.sizeOf(ctx);
        final drawerW = (sz.width * 0.42).clamp(288.0, 360.0);
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  width: drawerW,
                  height: sz.height,
                  decoration: BoxDecoration(
                    color: const Color(0xD80F141A),
                    border: Border(
                      left: BorderSide(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
                    ),
                  ),
                  child: SafeArea(
                    left: false,
                    child: builder(ctx),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(curved),
          child: child,
        );
      },
    );
  }

  Widget _buildEpisodeSheetContent(BuildContext ctx, LvguoColors c, {required int cols, required bool isDrawer}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isDrawer) ...[
          Center(
            child: Container(
              width: 34,
              height: 3.5,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.30),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Row(
          children: [
            const Text(
              '选集',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '第 ${_current + 1} 集 · 共 ${_episodes.length} 集',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 12),
              ),
            ),
            if (isDrawer)
              GestureDetector(
                onTap: () => Navigator.pop(ctx),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(CupertinoIcons.xmark, color: Colors.white70, size: 18),
                ),
              ),
          ],
        ),
        if (_seasons.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _seasons.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, si) {
                final s = _seasons[si];
                final sid = pickId(s);
                final on = sid == _seriesId;
                return GestureDetector(
                  onTap: () {
                    if (sid.isNotEmpty && sid != _seriesId) {
                      Navigator.pop(ctx);
                      _switchToSeason(sid, label: pickSeasonLabel(s, si));
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? c.accent : Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Text(
                      pickSeasonLabel(s, si),
                      style: TextStyle(
                        color: on ? c.accentInk : Colors.white,
                        fontSize: 12,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              const aspect = 1.32;
              final tileW = (constraints.maxWidth - (cols - 1) * spacing) / cols;
              final tileH = tileW > 0 ? tileW / aspect : 44.0;
              final rowStride = tileH + spacing;
              final totalRows = (_episodes.length + cols - 1) ~/ cols;
              final contentH = totalRows > 0 ? (totalRows * rowStride - spacing) : 0.0;
              final maxScroll = (contentH - constraints.maxHeight).clamp(0.0, double.infinity);
              final targetRow = _current ~/ cols;
              final initialOffset = (targetRow * rowStride - constraints.maxHeight * 0.30).clamp(0.0, maxScroll);
              final gridCtrl = ScrollController(initialScrollOffset: initialOffset);

              return GridView.builder(
                controller: gridCtrl,
                padding: EdgeInsets.zero,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  childAspectRatio: aspect,
                ),
                itemCount: _episodes.length,
                itemBuilder: (_, i) {
                  final on = i == _current;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Navigator.pop(ctx);
                      if (_isFullscreen) {
                        _activateEpisode(i);
                      } else if (_pageCtrl.hasClients) {
                        _pageCtrl.jumpToPage(i);
                      }
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: on ? c.accent : Colors.white.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(8),
                        border: on
                            ? null
                            : Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.6),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: on ? c.accentInk : Colors.white,
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  void _showEpisodeSheet() {
    const c = LvguoColors.dark;
    final sz = MediaQuery.sizeOf(context);
    final isLand = _isFullscreen || sz.width > sz.height;
    if (isLand) {
      _showRightSideDrawer((ctx) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: _buildEpisodeSheetContent(ctx, c, cols: 4, isDrawer: true),
          ));
      return;
    }
    showGlassSheet(
      context: context,
      barrierColor: Colors.black54,
      isScrollControlled: true,
      builder: (ctx) {
        final sheetH = MediaQuery.sizeOf(ctx).height * 0.62;
        final cols = Responsive.isTablet(ctx) ? 7 : 5;
        return LiquidSheet(
          darkOverride: true,
          height: sheetH,
          padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + MediaQuery.paddingOf(ctx).bottom),
          child: _buildEpisodeSheetContent(ctx, c, cols: cols, isDrawer: false),
        );
      },
    );
  }

  void _openSpeedPicker() {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final c = LvguoColors.of(context);
    showGlassSheet(
      context: context,
      isScrollControlled: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final cur = AppState.instance.playbackSpeed;
          return LiquidSheet(
            darkOverride: true,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 34,
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      '选择播放倍速',
                      style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Text(
                      '当前 ${cur == cur.roundToDouble() ? cur.toStringAsFixed(1) : cur}x',
                      style: TextStyle(color: c.accent, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: speeds.asMap().entries.map((entry) {
                    final i = entry.key;
                    final sp = entry.value;
                    final on = (cur - sp).abs() < 0.01;
                    final label = sp == sp.roundToDouble() ? '${sp.toStringAsFixed(1)}x' : '${sp}x';
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: i == speeds.length - 1 ? 0 : 6),
                        child: GestureDetector(
                          onTap: () async {
                            await AppState.instance.setPlaybackSpeed(sp);
                            await _controllers[_current]?.setPlaybackSpeed(sp);
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: on ? c.accent : Colors.white.withValues(alpha: 0.11),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              label,
                              style: TextStyle(
                                color: on ? c.accentInk : Colors.white,
                                fontSize: 12.5,
                                fontWeight: on ? FontWeight.w800 : FontWeight.w600,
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
          );
        },
      ),
    );
  }

  void _showSendDanmakuSheet() {
    if (!AppState.instance.loggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    final input = TextEditingController();
    bool showEmoji = false;
    bool sending = false;
    const c = LvguoColors.dark;

    showGlassSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final kb = MediaQuery.viewInsetsOf(ctx).bottom;
          Future<void> submit() async {
            final text = input.text.trim();
            if (text.isEmpty || sending || _episodes.isEmpty) return;
            final vid = _epVid(_episodes[_current]);
            if (vid.isEmpty) return;
            setS(() => sending = true);
            final offsetMs = _pos.inMilliseconds;
            try {
              await LvguoCore.instance.sendDanmaku(
                id: _seriesId,
                vid: vid,
                text: text,
                offsetMs: offsetMs,
              );
              if (mounted) {
                final curList = List<DanmakuItem>.from(_danmakuMap[_current] ?? const []);
                curList.add(DanmakuItem(
                  id: 'mine_${DateTime.now().millisecondsSinceEpoch}',
                  text: text,
                  offsetMs: offsetMs,
                  color: const Color(0xFFA6E86A),
                  isMine: true,
                ));
                setState(() => _danmakuMap[_current] = curList);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            } catch (e) {
              setS(() => sending = false);
              if (mounted) {
                showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
              }
            }
          }

          return Padding(
            padding: EdgeInsets.only(bottom: kb),
            child: LiquidSheet(
              darkOverride: true,
              padding: EdgeInsets.fromLTRB(12, 10, 12, 12 + (kb > 0 ? 0 : MediaQuery.paddingOf(ctx).bottom)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          alignment: Alignment.centerLeft,
                          child: TextField(
                            controller: input,
                            autofocus: true,
                            onChanged: (_) => setS(() {}),
                            onSubmitted: (_) => submit(),
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: const InputDecoration(
                              hintText: '发一条友善的弹幕见证当下...',
                              hintStyle: TextStyle(color: Colors.white54, fontSize: 12.5),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => setS(() => showEmoji = !showEmoji),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            CupertinoIcons.smiley,
                            size: 21,
                            color: showEmoji ? c.accent : Colors.white70,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: sending || input.text.trim().isEmpty ? null : submit,
                        child: Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: input.text.trim().isNotEmpty ? c.accent : Colors.white12,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: sending
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accentInk),
                                )
                              : Text(
                                  '发送',
                                  style: TextStyle(
                                    color: input.text.trim().isNotEmpty ? c.accentInk : Colors.white38,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                  if (showEmoji) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 144,
                      child: GridView.builder(
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 8,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: kHongguoEmojiNames.length,
                        itemBuilder: (_, idx) {
                          final name = kHongguoEmojiNames[idx];
                          final asset = hongguoEmojiAsset(name)!;
                          return GestureDetector(
                            onTap: () {
                              input.text = '${input.text}[$name]';
                              input.selection = TextSelection.collapsed(offset: input.text.length);
                              setS(() {});
                            },
                            child: Image.asset(asset, fit: BoxFit.contain),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlaySettingsContent(BuildContext ctx, LvguoColors c, {required bool isDrawer}) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (ctx, _) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isDrawer) ...[
              Row(
                children: [
                  const Text('播放设置', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(CupertinoIcons.xmark, color: Colors.white70, size: 18),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ] else ...[
              Center(
                child: Container(
                  width: 32,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (isDrawer)
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.35,
                children: [
                  _drawerQuickAction(CupertinoIcons.cloud_download, '缓存本集', () {
                    Navigator.pop(ctx);
                    _downloadCurrent();
                  }),
                  _drawerQuickAction(CupertinoIcons.paperplane, '发弹幕', () {
                    Navigator.pop(ctx);
                    _showSendDanmakuSheet();
                  }),
                  _drawerQuickAction(
                    CupertinoIcons.moon_stars,
                    AppState.instance.sleepMode == SleepTimerMode.off ? '睡眠定时' : AppState.instance.sleepLabel,
                    () {
                      Navigator.pop(ctx);
                      showSleepTimerSheet(context, darkOverride: true);
                    },
                  ),
                  _drawerQuickAction(
                    CupertinoIcons.rectangle_on_rectangle,
                    '画中画',
                    () {
                      Navigator.pop(ctx);
                      _enterPip();
                    },
                  ),
                ],
              )
            else
              Row(
                children: [
                  _sheetQuickAction(
                    c,
                    CupertinoIcons.cloud_download,
                    '缓存本集',
                    () {
                      Navigator.pop(ctx);
                      _downloadCurrent();
                    },
                  ),
                  const SizedBox(width: 8),
                  _sheetQuickAction(
                    c,
                    CupertinoIcons.paperplane,
                    '发弹幕',
                    () {
                      Navigator.pop(ctx);
                      _showSendDanmakuSheet();
                    },
                  ),
                  const SizedBox(width: 8),
                  _sheetQuickAction(
                    c,
                    CupertinoIcons.rectangle_on_rectangle,
                    '画中画',
                    () {
                      Navigator.pop(ctx);
                      _enterPip();
                    },
                  ),
                  const SizedBox(width: 8),
                  _sheetQuickAction(
                    c,
                    CupertinoIcons.moon_stars,
                    AppState.instance.sleepMode == SleepTimerMode.off ? '睡眠定时' : AppState.instance.sleepLabel,
                    () {
                      Navigator.pop(ctx);
                      showSleepTimerSheet(context, darkOverride: true);
                    },
                  ),
                ],
              ),
            const SizedBox(height: 16),
            const Text('画面比例', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: const [(0, '适应'), (1, '铺满'), (2, '拉伸')].map((m) {
                final on = _fitMode == m.$1;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: m.$1 == 2 ? 0 : 8),
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _fitMode = m.$1);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: Container(
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on ? c.accent : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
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
            const SizedBox(height: 16),
            const Text('倍速播放', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: [0.75, 1.0, 1.25, 1.5, 2.0].asMap().entries.map((entry) {
                final idx = entry.key;
                final sp = entry.value;
                final on = (AppState.instance.playbackSpeed - sp).abs() < 0.01;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: idx == 4 ? 0 : 6),
                    child: GestureDetector(
                      onTap: () async {
                        await AppState.instance.setPlaybackSpeed(sp);
                        await _controllers[_current]?.setPlaybackSpeed(sp);
                      },
                      child: Container(
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on ? c.accent : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${sp}x',
                          maxLines: 1,
                          style: TextStyle(
                            color: on ? c.accentInk : Colors.white,
                            fontSize: 12,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            const Text('画质偏好', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(
              children: ['1080p', '720p', '540p'].map((q) {
                final on = AppState.instance.preferredQuality == q;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: q == '540p' ? 0 : 8),
                    child: GestureDetector(
                      onTap: () async {
                        await AppState.instance.setPreferredQuality(q);
                        final old = _controllers.remove(_current);
                        old?.dispose();
                        await _activateEpisode(_current);
                      },
                      child: Container(
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on ? c.accent : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          q,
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
    );
  }

  Widget _drawerQuickAction(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 17),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPlaySettings() {
    const c = LvguoColors.dark;
    final sz = MediaQuery.sizeOf(context);
    final isLand = _isFullscreen || sz.width > sz.height;
    if (isLand) {
      _showRightSideDrawer((ctx) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: _buildPlaySettingsContent(ctx, c, isDrawer: true),
          ));
      return;
    }
    showGlassSheet(
      context: context,
      barrierColor: Colors.black38,
      isScrollControlled: true,
      builder: (ctx) => LiquidSheet(
        darkOverride: true,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: _buildPlaySettingsContent(ctx, c, isDrawer: false),
      ),
    );
  }

  Widget _sheetQuickAction(LvguoColors c, IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = pickTitle(_detail).isNotEmpty ? pickTitle(_detail) : widget.titleHint;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: PopScope(
        canPop: !_isFullscreen && !_cleanMode,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_isFullscreen) {
            _toggleFullscreen();
          } else if (_cleanMode) {
            setState(() => _cleanMode = false);
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _loading
              ? _buildInstantPreviewStage(title)
              : _episodes.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('暂无可播放剧集', style: TextStyle(color: Colors.white70)),
                          const SizedBox(height: 12),
                          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('返回')),
                        ],
                      ),
                    )
                  : _inPip
                      ? _buildVideoSurface(_current)
                      : _isFullscreen
                          ? _buildFullscreenView(title)
                          : PageView.builder(
                              controller: _pageCtrl,
                              scrollDirection: Axis.vertical,
                              itemCount: _episodes.length,
                              onPageChanged: (idx) => _activateEpisode(idx),
                              itemBuilder: (_, idx) => _buildEpisodeSlide(idx, title),
                            ),
        ),
      ),
    );
  }

  /// 秒开预览幕布：点击卡片立刻展示封面模糊背景 + 剧名与集数信息，彻底消除黑屏等待
  Widget _buildInstantPreviewStage(String title) {
    final cover = pickCover(_detail);
    final epCount = pickEpisodeCount(_detail);
    final topPad = MediaQuery.paddingOf(context).top;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (cover.isNotEmpty)
          CachedNetworkImage(
            imageUrl: cover,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => const ColoredBox(color: Colors.black),
          )
        else
          const ColoredBox(color: Color(0xFF0E1318)),
        BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: Container(color: Colors.black.withValues(alpha: 0.56)),
        ),
        Positioned(
          top: topPad + 10,
          left: 14,
          child: GestureDetector(
            onTap: () => Navigator.pop(context),
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(18),
              darkOverride: true,
              clear: true,
              child: const SizedBox(
                width: 36,
                height: 36,
                child: Icon(CupertinoIcons.chevron_back, color: Colors.white, size: 18),
              ),
            ),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (cover.isNotEmpty)
                  Container(
                    width: 112,
                    height: 150,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
                  ),
                if (title.isNotEmpty)
                  Text(
                    title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                if (epCount > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    '全 $epCount 集',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12.5),
                  ),
                ],
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.7),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '正在加载第 ${_current + 1} 集...',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 内测专用：探测 core 能否提供 H.264 源，以及设备有无软件 HEVC 解码器
  Future<void> _showCodecProbeDialog(int idx) async {
    final vid = idx < _episodes.length ? _epVid(_episodes[idx]) : '';
    if (vid.isEmpty || !mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: Color(0xFF1E1E22),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 14),
            Text('正在探测 H.264 源…', style: TextStyle(color: Colors.white, fontSize: 13)),
          ],
        ),
      ),
    );
    final res = await CodecProbe.run(vid);
    debugPrint('[CodecProbe]\n$res');
    if (!mounted) return;
    Navigator.of(context).pop();
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E22),
        title: const Text('编码探测报告', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              res,
              style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.4),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoSurface(int idx) {
    final ctrl = _controllers[idx];
    final cover = pickCover(_detail);
    if (ctrl == null || !ctrl.value.isInitialized) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty)
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
              ),
            )
          else
            const ColoredBox(color: Colors.black),
          Container(color: Colors.black.withValues(alpha: 0.45)),
          if (_episodeErrors.containsKey(idx))
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Colors.white70, size: 28),
                    const SizedBox(height: 10),
                    const Text('播放失败', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(
                      '${_episodeErrors[idx]}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.45),
                    ),
                    const SizedBox(height: 16),
                    GestureDetector(
                      onTap: () {
                        _episodeErrors.remove(idx);
                        setState(() {});
                        _activateEpisode(idx);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                        ),
                        child: const Text('重试', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () => _showCodecProbeDialog(idx),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
                        ),
                        child: const Text('探测 H.264 源', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2)),
        ],
      );
    }

    final ar = ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 9 / 16;
    final sz = ctrl.value.size;
    final vp = VideoPlayer(
      ctrl,
      key: ValueKey('vp_${idx}_${_isFullscreen ? 1 : 0}_${_inPip ? 1 : 0}'),
    );
    // 竖屏视频在竖屏播放页默认铺满（红果那种效果）：原来默认「适应」会在视频上下
    // 留两条「封面 + 高斯模糊 + 黑罩」的填充带，把可视面积吃掉一大块。
    // 但两种情况必须回退为完整显示，否则铺满会裁掉太多：
    //   全屏 / 画中画：竖屏视频铺满会把上下裁掉大半；
    //   横屏视频（16:9）竖屏播放：铺满会把左右裁掉大半。
    int mode = _fitMode;
    if (_isFullscreen || _inPip) {
      mode = 0;
    } else if (ar >= 1.0 && mode == 1) {
      mode = 0;
    }
    if (mode == 1) {
      return ClipRect(
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: sz.width > 0 ? sz.width : 1600,
              height: sz.height > 0 ? sz.height : (1600 / ar),
              child: vp,
            ),
          ),
        ),
      );
    }
    if (mode == 2) {
      return SizedBox.expand(child: vp);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!_isFullscreen && !_inPip && cover.isNotEmpty) ...[
          ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
            ),
          ),
          ColoredBox(color: Colors.black.withValues(alpha: 0.42)),
        ],
        Center(
          child: AspectRatio(
            aspectRatio: ar,
            child: vp,
          ),
        ),
      ],
    );
  }

  Widget _buildEpisodeSlide(int idx, String title) {
    final ctrl = _controllers[idx];
    final isReady = ctrl != null && ctrl.value.isInitialized;
    final isLandscapeVideo = isReady && ctrl.value.aspectRatio > 1.05;
    final isOffline = _isOfflineMap[idx] == true;
    final vid = _epVid(_episodes[idx]);
    final safeTop = MediaQuery.paddingOf(context).top;
    final safeBot = MediaQuery.paddingOf(context).bottom;

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_cleanMode) {
              setState(() => _cleanMode = false);
            } else {
              _togglePlayPause();
            }
          },
          onDoubleTap: _togglePlayPause,
          onLongPressStart: (_) async {
            final ctrl = _controllers[_current];
            if (ctrl == null || !ctrl.value.isInitialized) return;
            _speedBeforeBoost = AppState.instance.playbackSpeed;
            setState(() => _longPressBoost = true);
            await ctrl.setPlaybackSpeed(2.0);
          },
          onLongPressEnd: (_) async {
            if (!_longPressBoost) return;
            setState(() => _longPressBoost = false);
            await _controllers[_current]?.setPlaybackSpeed(_speedBeforeBoost);
          },
          onHorizontalDragStart: (d) {
            if (_dur.inMilliseconds <= 0) return;
            setState(() {
              _gestureSeeking = true;
              _gestureSeekStartPos = _pos;
              _gestureSeekPos = _pos;
              _gestureDragDx = 0;
            });
          },
          onHorizontalDragUpdate: (d) {
            if (!_gestureSeeking || _dur.inMilliseconds <= 0) return;
            _gestureDragDx += d.delta.dx;
            final w = MediaQuery.sizeOf(context).width.clamp(240.0, 1200.0);
            // 滑动整屏宽度对应总时长 40%（最多 ±60s 每半屏），手感顺滑跟手
            final deltaMs = (_gestureDragDx / w * (_dur.inMilliseconds * 0.65).clamp(15000, 120000)).round();
            final targetMs = (_gestureSeekStartPos.inMilliseconds + deltaMs).clamp(0, _dur.inMilliseconds);
            setState(() {
              _gestureSeekPos = Duration(milliseconds: targetMs);
            });
          },
          onHorizontalDragEnd: (_) {
            if (!_gestureSeeking) return;
            final target = _gestureSeekPos;
            setState(() {
              _gestureSeeking = false;
              _pos = target;
            });
            _controllers[_current]?.seekTo(target);
          },
          onHorizontalDragCancel: () {
            if (_gestureSeeking) setState(() => _gestureSeeking = false);
          },
          child: _buildVideoSurface(idx),
        ),
        // 弹幕层
        if (idx == _current)
          Positioned(
            left: 0,
            right: 0,
            top: safeTop + 44,
            bottom: 160 + safeBot,
            child: AnimatedBuilder(
              animation: AppState.instance,
              builder: (_, __) => DanmakuLayer(
                items: _danmakuMap[idx] ?? const [],
                positionMs: _pos.inMilliseconds,
                isPlaying: _isPlaying,
                playbackSpeed: AppState.instance.playbackSpeed,
                settings: AppState.instance.danmaku,
              ),
            ),
          ),
        // 顶部和底部轻渐变遮罩（保证无底色白字图标清晰）。
        // 参数刻意压得很淡：这两层是常驻的，越黑视频被压掉的可见面积越多。
        // 顶部暗角：给顶栏控件垫底。纯净模式下顶栏整排隐藏，这层暗角也一起去掉，画面更干净。
        // 底部暗角保留（纯净模式下只剩 44dp 极淡一层），细进度条仍看得清。
        if (!_cleanMode) Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: safeTop + 52,
          child: const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Colors.transparent],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: (_cleanMode ? 44 : 118) + safeBot,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: _cleanMode
                      ? const [Color(0x33000000), Colors.transparent]
                      : const [Color(0x47000000), Color(0x14000000), Colors.transparent],
                ),
              ),
            ),
          ),
        ),
        // 暂停图标
        if (idx == _current && isReady && !_isPlaying && !_gestureSeeking)
          const IgnorePointer(
            child: Center(
              child: Icon(
                CupertinoIcons.play_fill,
                color: Color(0xCCFFFFFF),
                size: 48,
                shadows: [Shadow(color: Color(0x66000000), blurRadius: 16)],
              ),
            ),
          ),
        // 长按 2.0x 倍速快进顶部提示胶囊
        if (_longPressBoost && idx == _current)
          Positioned(
            top: safeTop + 52,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: LiquidGlass(
                  borderRadius: BorderRadius.circular(18),
                  blur: 20,
                  darkOverride: true,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.forward_fill, color: Color(0xFFA6E86A), size: 13),
                      SizedBox(width: 5),
                      Text('2.0x 快进中', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // 左右滑动手势调进度居中液态玻璃 HUD
        if (_gestureSeeking && idx == _current)
          IgnorePointer(
            child: Center(
              child: LiquidGlass(
                borderRadius: BorderRadius.circular(18),
                blur: 24,
                darkOverride: true,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${fmtDuration(_gestureSeekPos)} / ${fmtDuration(_dur)}',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: 140,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: _dur.inMilliseconds > 0
                              ? (_gestureSeekPos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0)
                              : 0.0,
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation(Color(0xFFA6E86A)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // 对齐红果官方顶栏：左「< 第X集」 + 右「⏱ 1.0x 倍速」「⋮ 更多」。
        // 纯净模式下整排隐藏（含返回箭头），退出纯净模式靠轻点画面，退出后再点返回。
        if (!_cleanMode) Positioned(
          left: 4,
          right: 6,
          top: safeTop + 2,
          height: 40,
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.pop(context),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Icon(
                    CupertinoIcons.chevron_back,
                    color: Colors.white,
                    size: 20,
                    shadows: [Shadow(color: Color(0x66000000), blurRadius: 6)],
                  ),
                ),
              ),
              Text(
                '第${idx + 1}集',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(color: Color(0x66000000), blurRadius: 6)],
                ),
              ),
              if (isOffline) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: const Color(0xCC1FA44F),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text('离线', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ],
              const Spacer(),
              // 睡眠定时运行中实时小徽章（统一 30dp 低眩光液态玻璃胶囊）
              AnimatedBuilder(
                animation: AppState.instance,
                builder: (_, __) {
                  if (AppState.instance.sleepMode == SleepTimerMode.off) {
                    return const SizedBox.shrink();
                  }
                  return GestureDetector(
                    onTap: () => showSleepTimerSheet(context, darkOverride: true),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: SizedBox(
                        height: 30,
                        child: LiquidGlass(
                          borderRadius: BorderRadius.circular(15),
                          blur: 20,
                          darkOverride: true,
                          color: const Color(0x5210141A),
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const ModernIcon(ModernIconType.sleepTimer, size: 13.5, color: Color(0xFFA6E86A)),
                              const SizedBox(width: 4),
                              Text(
                                AppState.instance.sleepLabel,
                                style: const TextStyle(color: Color(0xFFA6E86A), fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              // 右上角液态玻璃倍速胶囊（统一 30dp 高）
              AnimatedBuilder(
                animation: AppState.instance,
                builder: (_, __) {
                  final sp = AppState.instance.playbackSpeed;
                  final isDefault = (sp - 1.0).abs() < 0.01;
                  final spText = isDefault ? '倍速' : (sp == sp.roundToDouble() ? '${sp.toStringAsFixed(1)}x' : '${sp}x');
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openSpeedPicker,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: SizedBox(
                        height: 30,
                        child: LiquidGlass(
                          borderRadius: BorderRadius.circular(15),
                          blur: 20,
                          darkOverride: true,
                          color: const Color(0x5210141A),
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ModernIcon(
                                ModernIconType.speed,
                                size: 14.5,
                                color: isDefault ? Colors.white : const Color(0xFFA6E86A),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                spText,
                                style: TextStyle(
                                  color: isDefault ? Colors.white : const Color(0xFFA6E86A),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              // 右上角液态玻璃弹幕设置胶囊（统一 30dp 高）
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => showDanmakuSettingsSheet(context, darkOverride: true),
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: SizedBox(
                    height: 30,
                    child: LiquidGlass(
                      borderRadius: BorderRadius.circular(15),
                      blur: 20,
                      darkOverride: true,
                      color: const Color(0x5210141A),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: AppState.instance,
                            builder: (_, __) => ModernIcon(
                              ModernIconType.danmakuSettings,
                              size: 14.5,
                              color: AppState.instance.danmaku.enabled ? const Color(0xFFA6E86A) : Colors.white70,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            '弹幕',
                            style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 右上角液态玻璃「··· 更多」（统一 30×30 圆形）
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _showPlaySettings,
                child: SizedBox(
                  width: 30,
                  height: 30,
                  child: LiquidGlass(
                    borderRadius: BorderRadius.circular(15),
                    blur: 20,
                    darkOverride: true,
                    color: const Color(0x5210141A),
                    padding: EdgeInsets.zero,
                    child: const Center(
                      child: ModernIcon(ModernIconType.moreDots, size: 14.5, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // 横屏视频「全屏观看」按钮：紧贴横屏视频画面下方 16dp，不悬在底部空白处
        if (idx == _current && isReady && isLandscapeVideo && !_cleanMode)
          Builder(
            builder: (ctx) {
              final sz = MediaQuery.sizeOf(ctx);
              final ar = ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 16 / 9;
              final videoH = (sz.width / ar).clamp(120.0, sz.height * 0.72);
              final topPos = (sz.height / 2 + videoH / 2 + 16).clamp(
                safeTop + 80.0,
                sz.height - safeBot - 156.0,
              );
              return Positioned(
                left: 0,
                right: 0,
                top: topPos,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleFullscreen,
                    child: LiquidGlass(
                      borderRadius: BorderRadius.circular(18),
                      blur: 22,
                      darkOverride: true,
                      color: const Color(0x4610141A),
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.fullscreen, size: 14, color: Colors.white),
                          SizedBox(width: 6),
                          Text(
                            '全屏观看',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        // 右侧互动栏（创作者/剧集头像 + 追剧心形 / 评论 / 弹幕，清屏时隐藏）
        if (!_cleanMode)
          Positioned(
            right: 10,
            bottom: 112 + safeBot,
            child: Column(
              children: [
                Builder(
                  builder: (_) {
                    final rawCreators = _detail['creators'] ?? _detail['actors'] ?? _detail['authors'];
                    Map<String, dynamic>? creator;
                    if (rawCreators is List && rawCreators.isNotEmpty && rawCreators.first is Map) {
                      creator = Map<String, dynamic>.from(rawCreators.first as Map);
                    }
                    final avatarUrl = (creator?['avatar'] ??
                            creator?['avatarUrl'] ??
                            _detail['authorAvatar'] ??
                            _detail['creatorAvatar'] ??
                            pickCover(_detail))
                        .toString();
                    final cid = (creator?['id'] ?? creator?['userId'] ?? _detail['authorId'] ?? '').toString();
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        final cName = (creator?['name'] ?? _detail['authorName'] ?? '').toString();
                        if (cid.isNotEmpty || cName.isNotEmpty) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => CreatorPage(
                                id: cid,
                                name: cName.isNotEmpty ? cName : title,
                                role: (creator?['role'] ?? '').toString(),
                                avatar: avatarUrl,
                                encryptedId: (creator?['encryptedId'] ?? '').toString(),
                              ),
                            ),
                          );
                        } else {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DetailPage(seriesId: _seriesId, preview: _detail),
                            ),
                          );
                        }
                      },
                      child: Container(
                        width: 40,
                        height: 40,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.6),
                          boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
                        ),
                        child: ClipOval(
                          child: avatarUrl.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: avatarUrl,
                                  memCacheWidth: 160,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) => const ColoredBox(
                                    color: Color(0xFF2C2C2E),
                                    child: Icon(CupertinoIcons.person_fill, color: Colors.white70, size: 19),
                                  ),
                                )
                              : const ColoredBox(
                                  color: Color(0xFF2C2C2E),
                                  child: Icon(CupertinoIcons.person_fill, color: Colors.white70, size: 19),
                                ),
                        ),
                      ),
                    );
                  },
                ),
                _railBtn(
                  _favorited ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                  _favorited ? '已追剧' : '追剧',
                  () async {
                    if (!AppState.instance.loggedIn) {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
                      return;
                    }
                    final next = !_favorited;
                    setState(() => _favorited = next);
                    await LvguoCore.instance.favoriteSet(_seriesId, next);
                    AppState.instance.markDirty(fav: true);
                  },
                  color: _favorited ? const Color(0xFFFF4D6A) : Colors.white,
                ),
                const SizedBox(height: 16),
                _railBtn(
                  CupertinoIcons.chat_bubble_text_fill,
                  _commentTotal > 0 ? fmtHeat(_commentTotal) : '评论',
                  () async {
                    await showCommentSheet(
                      context,
                      seriesId: _seriesId,
                      vid: vid,
                      title: title,
                      darkOverride: true,
                    );
                    // 发过评论 / 删过评论后总数会变，关掉面板重取一次
                    if (mounted) {
                      _commentTotalCache.remove('$_seriesId|$_currentVid');
                      _refreshCommentTotal();
                    }
                  },
                ),
                const SizedBox(height: 16),
                AnimatedBuilder(
                  animation: AppState.instance,
                  builder: (_, __) {
                    final on = AppState.instance.danmaku.enabled;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => AppState.instance.setDanmaku(
                        AppState.instance.danmaku.copyWith(enabled: !on),
                      ),
                      onLongPress: () => showDanmakuSettingsSheet(context, darkOverride: true),
                      child: SizedBox(
                        width: 40,
                        child: Column(
                          children: [
                            DanmakuBadgeIcon(
                              enabled: on,
                              size: 22,
                              color: on ? const Color(0xFFA6E86A) : Colors.white70,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              on ? '弹幕开' : '弹幕关',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                                shadows: [Shadow(color: Color(0x70000000), blurRadius: 6)],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        // 拖动进度条时居中浮显时间提示
        if (_dragging && idx == _current)
          Positioned(
            left: 0,
            right: 0,
            bottom: 92 + safeBot,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${fmtDuration(Duration(milliseconds: (_dragValue * _dur.inMilliseconds).round()))} / ${fmtDuration(_dur)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        // 底部剧名 + 选集/纯净模式条。纯净模式下整条不渲染，画面只留视频本身；
        // 退出纯净模式靠轻点画面（见本视图最外层 GestureDetector 的 onTap），
        // 所以纯净模式里不需要再留一个「退出」按钮。
        Positioned(
          left: 12,
          right: 12,
          bottom: 12 + safeBot,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_cleanMode)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DetailPage(seriesId: _seriesId, preview: _detail),
                            ),
                          ),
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
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    shadows: [Shadow(color: Color(0x66000000), blurRadius: 6)],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(CupertinoIcons.chevron_right, color: Colors.white70, size: 14),
                            ],
                          ),
                        ),
                      ),
                      if (_dur.inMilliseconds > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${fmtDuration(_dragging ? Duration(milliseconds: (_dragValue * _dur.inMilliseconds).round()) : (_gestureSeeking ? _gestureSeekPos : _pos))} / ${fmtDuration(_dur)}',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            fontFeatures: [FontFeature.tabularFigures()],
                            shadows: [Shadow(color: Color(0x66000000), blurRadius: 4)],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (!_cleanMode) Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: _showEpisodeSheet,
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: _cleanMode ? 0.10 : 0.14),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: _cleanMode ? 0.12 : 0.16),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '选集 · 第${idx + 1}集 · 全${_episodes.length}集',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Icon(CupertinoIcons.chevron_up, color: Colors.white70, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 纯净模式入口：这一整条只在非纯净模式渲染，所以这里恒为「进入」状态，
                  // 不再需要「退出」文字与绿色高亮（退出纯净模式改为轻点画面）。
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _cleanMode = true),
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ModernIcon(
                            ModernIconType.cleanScreen,
                            size: 17,
                            color: Colors.white,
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
        // 贴底极简纯进度指示条（非拖动条，平时纤细低调，横滑调进度时轻柔加粗高亮）
        Positioned(
          left: 0,
          right: 0,
          bottom: safeBot,
          child: IgnorePointer(
            child: Builder(
              builder: (_) {
                final progress = _dur.inMilliseconds > 0
                    ? (_gestureSeeking
                            ? _gestureSeekPos.inMilliseconds / _dur.inMilliseconds
                            : _pos.inMilliseconds / _dur.inMilliseconds)
                        .clamp(0.0, 1.0)
                    : 0.0;
                final active = _gestureSeeking;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  height: active ? 3.6 : 2.0,
                  width: double.infinity,
                  color: Colors.white.withValues(alpha: active ? 0.22 : 0.14),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: progress,
                    heightFactor: 1.0,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      decoration: BoxDecoration(
                        color: active
                            ? const Color(0xFFA6E86A)
                            : Colors.white.withValues(alpha: 0.62),
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(2)),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFullscreenView(String title) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _showFsHud = !_showFsHud),
          onDoubleTap: _togglePlayPause,
          onHorizontalDragStart: (d) {
            if (_dur.inMilliseconds <= 0) return;
            setState(() {
              _gestureSeeking = true;
              _gestureSeekStartPos = _pos;
              _gestureSeekPos = _pos;
              _gestureDragDx = 0;
            });
          },
          onHorizontalDragUpdate: (d) {
            if (!_gestureSeeking || _dur.inMilliseconds <= 0) return;
            _gestureDragDx += d.delta.dx;
            final w = MediaQuery.sizeOf(context).width.clamp(320.0, 1600.0);
            final deltaMs = (_gestureDragDx / w * (_dur.inMilliseconds * 0.65).clamp(15000, 120000)).round();
            final targetMs = (_gestureSeekStartPos.inMilliseconds + deltaMs).clamp(0, _dur.inMilliseconds);
            setState(() => _gestureSeekPos = Duration(milliseconds: targetMs));
          },
          onHorizontalDragEnd: (_) {
            if (!_gestureSeeking) return;
            final target = _gestureSeekPos;
            setState(() {
              _gestureSeeking = false;
              _pos = target;
            });
            _controllers[_current]?.seekTo(target);
          },
          onHorizontalDragCancel: () {
            if (_gestureSeeking) setState(() => _gestureSeeking = false);
          },
          child: _buildVideoSurface(_current),
        ),
        Positioned.fill(
          child: AnimatedBuilder(
            animation: AppState.instance,
            builder: (_, __) => DanmakuLayer(
              items: _danmakuMap[_current] ?? const [],
              positionMs: _pos.inMilliseconds,
              isPlaying: _isPlaying,
              playbackSpeed: AppState.instance.playbackSpeed,
              settings: AppState.instance.danmaku,
            ),
          ),
        ),
        if (_gestureSeeking && _dur.inMilliseconds > 0)
          IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.7),
                ),
                child: Text(
                  '${fmtDuration(_gestureSeekPos)} / ${fmtDuration(_dur)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        if (_showFsHud) ...[
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: 0.72), Colors.transparent],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: _toggleFullscreen,
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                      ),
                      Expanded(
                        child: Text(
                          '$title · 第 ${_current + 1} 集',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      GestureDetector(
                        onTap: _enterPip,
                        child: Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.52),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.75),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 15),
                              SizedBox(width: 5),
                              Text('画中画', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: _showPlaySettings,
                        child: Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.52),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.75),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(CupertinoIcons.slider_horizontal_3, color: Colors.white, size: 15),
                              SizedBox(width: 5),
                              Text('设置', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black.withValues(alpha: 0.80), Colors.transparent],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2.5,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                          activeTrackColor: const Color(0xFFA6E86A),
                          inactiveTrackColor: Colors.white24,
                          thumbColor: const Color(0xFFA6E86A),
                        ),
                        child: Slider(
                          value: _dur.inMilliseconds > 0
                              ? (_dragging ? _dragValue : _pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0)
                              : 0.0,
                          onChangeStart: (v) => setState(() {
                            _dragging = true;
                            _dragValue = v;
                          }),
                          onChanged: (v) => setState(() => _dragValue = v),
                          onChangeEnd: (v) {
                            setState(() => _dragging = false);
                            _controllers[_current]?.seekTo(Duration(milliseconds: (v * _dur.inMilliseconds).round()));
                          },
                        ),
                      ),
                      AnimatedBuilder(
                        animation: AppState.instance,
                        builder: (_, __) {
                          final dmOn = AppState.instance.danmaku.enabled;
                          final sp = AppState.instance.playbackSpeed;
                          final spLabel = (sp - 1.0).abs() < 0.01 ? '倍速' : '${sp}x';
                          final qLabel = AppState.instance.preferredQuality;
                          return Row(
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _togglePlayPause,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Icon(
                                    _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                ),
                              ),
                              if (_current + 1 < _episodes.length)
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _activateEpisode(_current + 1),
                                  child: const Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Icon(Icons.skip_next_rounded, color: Colors.white, size: 24),
                                  ),
                                ),
                              const SizedBox(width: 6),
                              Text(
                                '${fmtDuration(_pos)} / ${fmtDuration(_dur)}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const Spacer(),
                              _fsQuickPill(
                                label: dmOn ? '弹幕 开' : '弹幕 关',
                                active: dmOn,
                                onTap: () {
                                  final cur = AppState.instance.danmaku;
                                  AppState.instance.setDanmaku(cur.copyWith(enabled: !cur.enabled));
                                },
                              ),
                              const SizedBox(width: 8),
                              _fsQuickPill(
                                label: spLabel,
                                active: (sp - 1.0).abs() >= 0.01,
                                onTap: _showFsSpeedSheet,
                              ),
                              const SizedBox(width: 8),
                              _fsQuickPill(
                                label: qLabel,
                                onTap: _showFsQualitySheet,
                              ),
                              // 全屏不再放「选集」胶囊：全屏只留播放相关控制，画面更纯粹；
                              // 换集走上一集/下一集或退出全屏后的选集条。
                              const SizedBox(width: 6),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _toggleFullscreen,
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(Icons.fullscreen_exit_rounded, color: Colors.white, size: 22),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _fsQuickPill({required String label, bool active = false, required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? const Color(0xFFA6E86A).withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? const Color(0xFFA6E86A).withValues(alpha: 0.65) : Colors.white.withValues(alpha: 0.18),
            width: 0.7,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? const Color(0xFFA6E86A) : Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  void _showFsSpeedSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.fromLTRB(24, 0, 24, 18),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: const Color(0xEB15181C),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('播放倍速', style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Row(
              children: [0.75, 1.0, 1.25, 1.5, 2.0].asMap().entries.map((e) {
                final sp = e.value;
                final on = (AppState.instance.playbackSpeed - sp).abs() < 0.01;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: e.key == 4 ? 0 : 8),
                    child: GestureDetector(
                      onTap: () async {
                        await AppState.instance.setPlaybackSpeed(sp);
                        await _controllers[_current]?.setPlaybackSpeed(sp);
                        if (mounted) Navigator.pop(context);
                      },
                      child: Container(
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on ? const Color(0xFFA6E86A) : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${sp}x',
                          style: TextStyle(
                            color: on ? const Color(0xFF0A1407) : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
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
    );
  }

  void _showFsQualitySheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.fromLTRB(24, 0, 24, 18),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: const Color(0xEB15181C),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('画质偏好', style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Row(
              children: ['1080p', '720p', '540p'].asMap().entries.map((e) {
                final q = e.value;
                final on = AppState.instance.preferredQuality == q;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: e.key == 2 ? 0 : 8),
                    child: GestureDetector(
                      onTap: () async {
                        await AppState.instance.setPreferredQuality(q);
                        if (mounted) Navigator.pop(context);
                        final old = _controllers.remove(_current);
                        old?.dispose();
                        await _activateEpisode(_current);
                      },
                      child: Container(
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on ? const Color(0xFFA6E86A) : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          q,
                          style: TextStyle(
                            color: on ? const Color(0xFF0A1407) : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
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
    );
  }

  Widget _railBtn(IconData icon, String label, VoidCallback onTap, {Color color = Colors.white}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        child: Column(
          children: [
            Icon(
              icon,
              color: color,
              size: 23,
              shadows: const [Shadow(color: Color(0x70000000), blurRadius: 8, offset: Offset(0, 1))],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Color(0x70000000), blurRadius: 6)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
