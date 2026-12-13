import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'core_fallback_updater.dart';
import 'semver.dart';

typedef _LvguoCoreVersionNative = Pointer<Utf8> Function();
typedef _LvguoCoreVersionDart = Pointer<Utf8> Function();

typedef _LvguoInitNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _LvguoInitDart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _LvguoCallNative = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _LvguoCallDart = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);

typedef _LvguoMediaReviveNative = Void Function();
typedef _LvguoMediaReviveDart = void Function();

typedef _LvguoFreeNative = Void Function(Pointer<Utf8>);
typedef _LvguoFreeDart = void Function(Pointer<Utf8>);

class _CacheEntry {
  final DateTime ts;
  final dynamic data;
  _CacheEntry(this.ts, this.data);
}

class _IsolateReq {
  final int id;
  final String cmd;
  final String? a;
  final String? b;
  _IsolateReq(this.id, this.cmd, [this.a, this.b]);
}

class _IsolateRes {
  final int id;
  final bool ok;
  final dynamic data;
  final String? error;
  _IsolateRes(this.id, this.ok, this.data, [this.error]);
}

/// 持久化后台 Isolate 中运行 lvguo-core C-ABI FFI，避免阻塞 UI 渲染线程。
class LvguoCore {
  LvguoCore._();
  static final LvguoCore instance = LvguoCore._();

  static const Duration _cacheTtl = Duration(minutes: 3);
  /// 磁盘持久化缓存的有效期：冷启动时页面先按这个期限内的旧数据秒出，再后台无感刷新
  static const Duration _diskCacheTtl = Duration(hours: 24);
  static const String _diskCachePrefix = 'lvguo.corecache.';
  static const int _diskCacheMaxEntries = 200;
  /// play 的媒体地址带时效签名，落盘复用可能拿到过期地址，禁止持久化
  static const Set<String> _diskPersistSkip = {'play'};
  static const Set<String> _cacheableActions = {
    'home',
    'rank',
    'foryou',
    'category.options',
    'category.list',
    'detail',
    'seasons',
    'play',
    'history.list',
    'favorites.list',
    'reservations.list',
    'comments',
  };

  static const int _poolSize = 4;
  final List<SendPort> _workers = [];
  final List<ReceivePort> _recvPorts = [];
  Future<void>? _poolInitFuture;
  int _fgCursor = 0;
  int _bgCursor = 0;
  int _nextId = 1;
  final Map<int, Completer<dynamic>> _pending = {};
  final Map<String, _CacheEntry> _memCache = {};
  final Map<String, Future<dynamic>> _inflight = {};

  bool _initialized = false;
  String mediaBaseUrl = '';
  String coreVersion = '';
  String dataDir = '';
  String? _resolvedLibPath;
  bool loadedFromHot = false;

  bool get isInitialized => _initialized;

  /// 解析热更 Core 路径（Android 支持 `<dataDir>/core_hot/liblvguo_core.so` + 2次失败自动回退基线）
  ///
  /// `baselineVersion` 来自打包内置的 `assets/core_version.txt`；按 UPDATE_SPEC
  /// 「以版本较新者为准」：热更版本不高于基线、或缺少版本记录时，清理热更文件并直接用基线。
  String? _resolveHotCorePath(String dir, String baselineVersion) {
    if (!Platform.isAndroid) return null;
    try {
      final hotDir = Directory('$dir/core_hot');
      final hotFile = File('${hotDir.path}/liblvguo_core.so');
      final attemptFile = File('${hotDir.path}/.attempt');
      final versionFile = File('${hotDir.path}/version.txt');
      if (!hotFile.existsSync()) return null;
      if (hotFile.lengthSync() <= 16 * 1024) {
        try { hotFile.deleteSync(); } catch (_) {}
        try { versionFile.deleteSync(); } catch (_) {}
        try { attemptFile.deleteSync(); } catch (_) {}
        return null;
      }
      final hotVersion = versionFile.existsSync() ? versionFile.readAsStringSync().trim() : '';
      // 官方通道（update.pengfei.ink）下 core 内建 updater 只落 .so、不写 version.txt，
      // 因此缺版本记录时按「可信」处理，保持上游原有行为；只有明确记录了旧版本才清理。
      if (hotVersion.isNotEmpty && baselineVersion.isNotEmpty && !semverNewer(hotVersion, baselineVersion)) {
        try { hotFile.deleteSync(); } catch (_) {}
        try { versionFile.deleteSync(); } catch (_) {}
        try { attemptFile.deleteSync(); } catch (_) {}
        return null;
      }
      int attempts = 0;
      if (attemptFile.existsSync()) {
        attempts = int.tryParse(attemptFile.readAsStringSync().trim()) ?? 0;
      }
      if (attempts >= 2) {
        try { hotFile.deleteSync(); } catch (_) {}
        try { versionFile.deleteSync(); } catch (_) {}
        try { attemptFile.deleteSync(); } catch (_) {}
        return null;
      }
      attemptFile.writeAsStringSync('${attempts + 1}');
      return hotFile.path;
    } catch (_) {
      return null;
    }
  }

  void _markHotHealthy(String dir) {
    if (!Platform.isAndroid) return;
    try {
      final attemptFile = File('$dir/core_hot/.attempt');
      if (attemptFile.existsSync()) attemptFile.deleteSync();
    } catch (_) {}
  }

  Future<SendPort> _spawnOneWorker() async {
    final ready = Completer<SendPort>();
    final rp = ReceivePort();
    _recvPorts.add(rp);
    rp.listen((msg) {
      if (msg is SendPort) {
        if (!ready.isCompleted) ready.complete(msg);
        return;
      }
      if (msg is _IsolateRes) {
        final c = _pending.remove(msg.id);
        if (c != null && !c.isCompleted) {
          if (msg.ok) {
            c.complete(msg.data);
          } else {
            c.completeError(Exception(msg.error ?? '核心调用失败'));
          }
        }
      }
    });
    await Isolate.spawn(_workerMain, (rp.sendPort, _resolvedLibPath));
    return ready.future;
  }

  Future<void> _ensurePool() async {
    if (_workers.length >= _poolSize) return;
    _poolInitFuture ??= () async {
      final spawned = await Future.wait(
        List.generate(_poolSize - _workers.length, (_) => _spawnOneWorker()),
      );
      _workers.addAll(spawned);
    }();
    await _poolInitFuture;
  }

  Future<dynamic> _send(String cmd, [String? a, String? b, bool background = false]) async {
    await _ensurePool();
    final id = _nextId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    // 0,1 为前台高优通道，2,3 为后台预载通道，彻底杜绝预载阻塞点开搜索/播放
    final SendPort target;
    if (cmd == 'init' || cmd == 'revive' || cmd == 'version') {
      target = _workers[0];
    } else if (background && _workers.length >= 4) {
      target = _workers[2 + (_bgCursor++ % 2)];
    } else {
      final fgCount = _workers.length >= 2 ? 2 : _workers.length;
      target = _workers[_fgCursor++ % fgCount];
    }
    target.send(_IsolateReq(id, cmd, a, b));
    return completer.future;
  }

  Future<Map<String, dynamic>> init(String dir) async {
    if (_initialized) {
      return {
        'mediaBaseUrl': mediaBaseUrl,
        'version': coreVersion,
        'dataDir': dataDir,
      };
    }
    dataDir = dir;
    String baselineVersion = '';
    try {
      baselineVersion = (await rootBundle.loadString('assets/core_version.txt')).trim();
    } catch (_) {}
    _resolvedLibPath = _resolveHotCorePath(dir, baselineVersion);
    loadedFromHot = _resolvedLibPath != null;
    final hostKind = Platform.isIOS ? 'ios' : 'android';
    final cfg = jsonEncode({
      'dataDir': dir,
      'hostKind': hostKind,
      // 核心热更走官方通道 https://update.pengfei.ink/api/v1/core/check（core 内建 updater），
      // 上游 lvguo-core 的 android-tv 与手机端共用同一个 target（android-arm64-v8a）与同一清单。
      'updateMode': Platform.isAndroid ? 'default' : 'disabled',
      'customUpdateUrl': '',
      // Core 1.3.0 可选策略：分类页单次请求默认只跑 1 轮上游翻页，让首屏先出结果；
      // 续拉（翻页）在 category.list 里单次传 maxRounds=4 仍多轮凑齐。
      'options': {'categoryMaxRounds': 1},
    });
    final res = await _send('init', cfg);
    final map = (res is Map) ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    mediaBaseUrl = (map['mediaBaseUrl'] ?? '').toString().replaceAll(RegExp(r'/+$'), '');
    coreVersion = (map['version'] ?? '').toString();
    if (coreVersion.isEmpty) {
      try {
        coreVersion = (await _send('version')).toString();
      } catch (_) {}
    }
    _markHotHealthy(dir);
    _initialized = true;
    // 还原磁盘缓存（必须在首页 hydrate 之前完成，冷启动才能秒出旧数据）
    await _restoreDiskCache();
    // Android 后台静默检查并暂存 Core 热更新（不阻塞冷启动，下次重启自动生效）
    if (Platform.isAndroid) {
      Future.delayed(const Duration(seconds: 4), () => _checkCoreUpdateOnLaunch(dir));
    }
    return map;
  }

  /// 启动后静默检查核心更新：官方通道（update.pengfei.ink）优先，
  /// 官方没有更新的核心或检查失败时，回退到上游 GitHub Release 兜底。
  Future<void> _checkCoreUpdateOnLaunch(String dir) async {
    var officialStaged = false;
    var stagedVersion = '';
    try {
      final res = await coreUpdateCheck(download: true);
      stagedVersion = (res['stagedVersion'] ?? '').toString().trim();
      officialStaged = res['stagedExists'] == true &&
          stagedVersion.isNotEmpty &&
          semverNewer(stagedVersion, coreVersion);
    } catch (_) {}
    if (officialStaged) return;
    try {
      await CoreFallbackUpdater.instance.checkAndStage(
        dataDir: dir,
        currentVersion: coreVersion,
        stagedVersion: stagedVersion,
      );
    } catch (_) {}
  }

  Future<Map<String, dynamic>> coreUpdateStatus() async {
    final d = await call('core.update.status', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> coreUpdateCheck({bool download = true}) async {
    final d = await call('core.update.check', {'download': download}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> coreUpdateRollback() async {
    final d = await call('core.update.rollback', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<void> reviveMedia() async {
    if (!_initialized) return;
    try {
      await _send('revive');
    } catch (_) {}
  }

  void invalidateCache([String? prefix]) {
    if (prefix == null || prefix.isEmpty) {
      _memCache.clear();
      return;
    }
    _memCache.removeWhere((k, _) => k.startsWith(prefix));
  }

  /// 把成功的缓存响应落盘（fire-and-forget），冷启动时还原，让常用页免等网络秒出
  void _persistCacheEntry(String cacheKey, dynamic data) {
    final action = cacheKey.split(':').first;
    if (_diskPersistSkip.contains(action)) return;
    try {
      SharedPreferences.getInstance().then((prefs) async {
        final now = DateTime.now();
        await prefs.setString(
          '$_diskCachePrefix$cacheKey',
          jsonEncode({'ts': now.millisecondsSinceEpoch, 'data': data}),
        );
        // 超量时按时间戳淘汰最旧的一批（只动持久层，不影响内存缓存）
        final keys = prefs.getKeys().where((k) => k.startsWith(_diskCachePrefix)).toList();
        if (keys.length <= _diskCacheMaxEntries) return;
        final scored = <MapEntry<String, int>>[];
        for (final k in keys) {
          final raw = prefs.getString(k);
          var ts = 0;
          if (raw != null && raw.isNotEmpty) {
            try {
              ts = ((jsonDecode(raw) as Map<String, dynamic>)['ts'] as num?)?.toInt() ?? 0;
            } catch (_) {}
          }
          scored.add(MapEntry(k, ts));
        }
        scored.sort((a, b) => a.value.compareTo(b.value));
        final drop = scored.take(keys.length - _diskCacheMaxEntries + 20).map((e) => e.key).toList();
        for (final k in drop) {
          await prefs.remove(k);
        }
      }).catchError((_) {});
    } catch (_) {}
  }

  /// 启动时把磁盘缓存还原进内存（带原始时间戳，超过 24h 的顺手清掉）。
  /// 必须在首页 hydrate 之前完成，因此由 init() 串行 await。
  Future<void> _restoreDiskCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys().where((k) => k.startsWith(_diskCachePrefix)).toList();
      if (keys.isEmpty) return;
      final now = DateTime.now();
      final stale = <String>[];
      for (final k in keys) {
        final raw = prefs.getString(k);
        if (raw == null || raw.isEmpty) {
          stale.add(k);
          continue;
        }
        try {
          final m = jsonDecode(raw) as Map<String, dynamic>;
          final ts = DateTime.fromMillisecondsSinceEpoch((m['ts'] as num).toInt());
          if (now.difference(ts) > _diskCacheTtl) {
            stale.add(k);
            continue;
          }
          final key = k.substring(_diskCachePrefix.length);
          final existing = _memCache[key];
          if (existing != null && !existing.ts.isBefore(ts)) continue;
          _memCache[key] = _CacheEntry(ts, m['data']);
        } catch (_) {
          stale.add(k);
        }
      }
      for (final k in stale) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  /// 同步读取缓存供页面首帧直接渲染。
  /// 接受 24 小时内的条目（含冷启动从磁盘还原的旧数据）：页面拿到旧数据秒出，
  /// 随后各自的 _load 会走 call() 按 3 分钟新鲜度判定触发网络刷新，实现「先旧后新」。
  dynamic peekCache(String action, [Map<String, dynamic> params = const {}]) {
    final key = '$action:${jsonEncode(params)}';
    final hit = _memCache[key];
    if (hit != null && DateTime.now().difference(hit.ts) < _diskCacheTtl) {
      return hit.data;
    }
    return null;
  }

  /// 乐观删除：先从本地历史缓存中立刻剔除指定剧集，做到秒删
  void removeHistoryFromCache(String seriesId) {
    if (seriesId.isEmpty) return;
    for (final entry in _memCache.entries) {
      if (!entry.key.startsWith('history.list:')) continue;
      final data = entry.value.data;
      if (data is Map && data['items'] is List) {
        final next = (data['items'] as List).where((e) {
          if (e is! Map) return true;
          final id = (e['seriesId'] ?? e['bookId'] ?? e['id'] ?? '').toString();
          return id != seriesId;
        }).toList();
        data['items'] = next;
      }
    }
  }

  Future<dynamic> call(
    String action, [
    Map<String, dynamic> params = const {},
    bool noCache = false,
    bool background = false,
  ]) async {
    final canCache = _cacheableActions.contains(action) && !noCache;
    final cacheKey = canCache ? '$action:${jsonEncode(params)}' : '';
    if (canCache) {
      final hit = _memCache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.ts) < _cacheTtl) {
        return hit.data;
      }
      final inflight = _inflight[cacheKey];
      if (inflight != null) return inflight;
    }

    final future = _send('call', action, jsonEncode(params), background).then((data) {
      if (canCache) {
        _memCache[cacheKey] = _CacheEntry(DateTime.now(), data);
        _persistCacheEntry(cacheKey, data);
      }
      return data;
    });

    if (canCache) {
      _inflight[cacheKey] = future;
      future.whenComplete(() => _inflight.remove(cacheKey));
    }
    return future;
  }

  String buildMediaUrl(String vid, {String quality = '1080p'}) {
    if (vid.isEmpty || mediaBaseUrl.isEmpty) return '';
    return '$mediaBaseUrl/media/${Uri.encodeComponent(vid)}.mp4?q=${Uri.encodeComponent(quality)}';
  }

  String normalizeMediaUrl(String? rawUrl, String vid, {String quality = '1080p'}) {
    if (rawUrl != null && rawUrl.isNotEmpty) {
      if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://') || rawUrl.startsWith('file://')) {
        return rawUrl;
      }
      if (rawUrl.startsWith('/media/') && mediaBaseUrl.isNotEmpty) {
        return '$mediaBaseUrl$rawUrl';
      }
    }
    return buildMediaUrl(vid, quality: quality);
  }

  // ---------------- 常用业务封装 ----------------

  Future<Map<String, dynamic>> home({bool noCache = false}) async {
    final d = await call('home', {}, noCache);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> foryou({
    String channel = '16',
    int offset = 0,
    String cell = '',
    String session = '',
    bool noCache = false,
  }) async {
    final d = await call('foryou', {
      'channel': channel,
      'offset': offset,
      'cell': cell,
      'session': session,
    }, noCache);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> rank({
    String board = 'ranklist_hot_sc',
    int offset = 0,
    String session = '',
    bool noCache = false,
  }) async {
    final d = await call('rank', {
      'board': board,
      'offset': offset,
      'session': session,
    }, noCache);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> categoryOptions({String type = 'all'}) async {
    final d = await call('category.options', {'type': type});
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> categoryList({
    String type = 'all',
    String board = '',
    Map<String, String> selected = const {},
    int offset = 0,
    String session = '',
    bool noCache = false,
    int? maxRounds,
  }) async {
    final params = <String, dynamic>{
      'type': type,
      'board': board,
      'selected': selected,
      'offset': offset,
      'session': session,
      // 仅在需要覆盖默认轮次时带上：首屏不传（走 init 的 1 轮），翻页传 4 多轮凑齐。
      // 不传时也能与预热写入的缓存 key 保持一致。
      if (maxRounds != null) 'maxRounds': maxRounds,
    };
    final d = await call('category.list', params, noCache);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> search(String q, {int page = 1}) async {
    final d = await call('search', {'q': q, 'page': page}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<List<String>> suggest(String q) async {
    final d = await call('suggest', {'q': q}, true);
    if (d is Map && d['items'] is List) {
      return (d['items'] as List).map((e) => e.toString()).toList();
    }
    if (d is List) return d.map((e) => e.toString()).toList();
    return [];
  }

  Future<Map<String, dynamic>> shareResolve(String q) async {
    final d = await call('share.resolve', {'q': q}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> detail(String id, {bool lite = false, bool noCache = false}) async {
    final d = await call('detail', {'id': id, 'lite': lite}, noCache);
    if (d is Map) {
      final map = Map<String, dynamic>.from(d);
      if (map['detail'] is Map) {
        final inner = Map<String, dynamic>.from(map['detail'] as Map);
        map.forEach((k, v) {
          if (k != 'detail' && !inner.containsKey(k)) {
            inner[k] = v;
          }
        });
        return inner;
      }
      return map;
    }
    return {};
  }

  Future<Map<String, dynamic>> seasons(String id, {bool quick = false}) async {
    final d = await call('seasons', {'id': id, 'quick': quick});
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> creatorProfile({
    String id = '',
    String name = '',
    String kind = '',
    String role = '',
    String avatar = '',
    String encryptedId = '',
  }) async {
    final d = await call('creator.profile', {
      if (id.isNotEmpty) 'id': id,
      if (name.isNotEmpty) 'name': name,
      if (kind.isNotEmpty) 'kind': kind,
      if (role.isNotEmpty) 'role': role,
      if (avatar.isNotEmpty) 'avatar': avatar,
      if (encryptedId.isNotEmpty) 'encryptedId': encryptedId,
    });
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> creatorWorks({
    String id = '',
    String name = '',
    String kind = '',
    String encryptedId = '',
  }) async {
    final d = await call('creator.works', {
      if (id.isNotEmpty) 'id': id,
      if (name.isNotEmpty) 'name': name,
      if (kind.isNotEmpty) 'kind': kind,
      if (encryptedId.isNotEmpty) 'encryptedId': encryptedId,
    });
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> play(String vid, {String q = '1080p', bool fresh = false}) async {
    final d = await call('play', {
      'vid': vid,
      'q': q,
      'fresh': fresh,
      'prefetch': false,
    }, fresh);
    final map = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
    map['playUrl'] = normalizeMediaUrl(
      map['mediaUrl']?.toString(),
      vid,
      quality: map['definition']?.toString() ?? q,
    );
    return map;
  }

  Future<Map<String, dynamic>> danmaku({
    required String id,
    required String vid,
    bool all = true,
  }) async {
    final d = await call('danmaku', {
      'id': id,
      'vid': vid,
      'all': all,
      'count': 120,
    }, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<dynamic> sendDanmaku({
    required String id,
    required String vid,
    required String text,
    int offsetMs = 0,
    String color = '#FFFFFF',
    String mode = 'scroll',
  }) {
    return call('danmaku.send', {
      'id': id,
      'vid': vid,
      'text': text,
      'offsetMs': offsetMs,
      'color': color,
      'mode': mode,
    }, true);
  }

  Future<Map<String, dynamic>> comments({
    required String id,
    String vid = '',
    int offset = 0,
    bool noCache = false,
  }) async {
    final d = await call('comments', {'id': id, 'vid': vid, 'offset': offset}, noCache);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> uploadCommentImage({
    required String base64Data,
    String name = 'comment.jpg',
    String mime = 'image/jpeg',
  }) async {
    final d = await call('comments.upload', {
      'data': base64Data,
      'name': name,
      'mime': mime,
    }, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<dynamic> sendComment({
    required String id,
    String vid = '',
    required String text,
    List<Map<String, dynamic>> images = const [],
  }) {
    invalidateCache('comments:');
    return call('comments.send', {
      'id': id,
      'vid': vid,
      'text': text,
      if (images.isNotEmpty) 'images': images,
    }, true);
  }

  Future<dynamic> commentLike({required String commentId, required bool liked}) {
    return call('comments.like', {'commentId': commentId, 'liked': liked}, true);
  }

  Future<dynamic> commentDelete({required String commentId}) {
    invalidateCache('comments:');
    return call('comments.delete', {'commentId': commentId}, true);
  }

  Future<Map<String, dynamic>> commentReplies({
    required String seriesId,
    String vid = '',
    required String commentId,
    String cursor = '',
  }) async {
    final d = await call('comments.replies', {
      'seriesId': seriesId,
      'vid': vid,
      'commentId': commentId,
      'cursor': cursor,
    }, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<dynamic> commentReply({
    required String seriesId,
    String vid = '',
    required String commentId,
    required String text,
    List<Map<String, dynamic>> images = const [],
  }) {
    invalidateCache('comments:');
    return call('comments.reply', {
      'seriesId': seriesId,
      'vid': vid,
      'commentId': commentId,
      'text': text,
      if (images.isNotEmpty) 'images': images,
    }, true);
  }

  // ---------------- 账号登录与云同步 ----------------

  Future<Map<String, dynamic>> me() async {
    final d = await call('me', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> loginQrStart() async {
    final d = await call('login.qr.start', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> loginQrPoll(String token) async {
    final d = await call('login.qr.poll', {'token': token}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> loginPhoneSend(String phone, {String sessionId = ''}) async {
    final d = await call('login.phone.send', {'phone': phone, 'sessionId': sessionId}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> loginPhoneLogin(String sessionId, String code) async {
    final d = await call('login.phone.login', {'sessionId': sessionId, 'code': code}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<Map<String, dynamic>> loginPhoneVerify(String sessionId) async {
    final d = await call('login.phone.verify', {'sessionId': sessionId}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<void> logout() async {
    invalidateCache();
    await call('logout', {}, true);
    invalidateCache();
  }

  Future<List<Map<String, dynamic>>> historyList({int limit = 60, bool noCache = false}) async {
    final d = await call('history.list', {'limit': limit}, noCache);
    if (d is Map && d['items'] is List) {
      return (d['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  Future<void> historyDelete(String seriesId) async {
    invalidateCache('history.list');
    await call('history.delete', {'seriesId': seriesId}, true);
    invalidateCache('history.list');
  }

  Future<List<Map<String, dynamic>>> favoritesList({bool noCache = false}) async {
    final d = await call('favorites.list', {}, noCache);
    if (d is Map && d['items'] is List) {
      return (d['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  Future<void> favoriteSet(String seriesId, bool add) async {
    invalidateCache('favorites.list');
    invalidateCache('detail:');
    await call('favorite.set', {'seriesId': seriesId, 'add': add}, true);
    invalidateCache('favorites.list');
    invalidateCache('detail:');
  }

  Future<Map<String, List<Map<String, dynamic>>>> reservationsList({bool noCache = false}) async {
    final results = await Future.wait([
      call('reservations.list', {'online': true}, noCache).catchError((_) => null),
      call('reservations.list', {'online': false}, noCache).catchError((_) => null),
    ]);
    List<Map<String, dynamic>> parse(dynamic d) {
      if (d is Map && d['items'] is List) {
        return (d['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return [];
    }
    return {'online': parse(results[0]), 'upcoming': parse(results[1])};
  }

  Future<void> reservationSet(String seriesId, bool add, {bool online = false}) async {
    invalidateCache('reservations.list');
    invalidateCache('detail:');
    await call('reservation.set', {'seriesId': seriesId, 'add': add, 'online': online}, true);
  }

  Future<void> progressReport({
    required String seriesId,
    required String vid,
    required int index,
    required int positionMs,
    String title = '',
    String cover = '',
    int episodeCount = 0,
  }) async {
    invalidateCache('history.list');
    await call('progress.report', {
      'seriesId': seriesId,
      'vid': vid,
      'index': index,
      'positionMs': positionMs < 0 ? 0 : positionMs,
      'title': title,
      'cover': cover,
      'episodeCount': episodeCount,
    }, true);
  }

  // ---------------- 多线程离线下载 ----------------

  Future<List<Map<String, dynamic>>> downloadList() async {
    final d = await call('download.list', {}, true);
    if (d is Map && d['tasks'] is List) {
      return (d['tasks'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    if (d is Map && d['items'] is List) {
      return (d['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    if (d is List) {
      return d.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> downloadSummary() async {
    final d = await call('download.summary', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<dynamic> downloadAdd({
    required String seriesId,
    required String seriesTitle,
    required String vid,
    required int episodeIndex,
    String cover = '',
    String definition = '1080p',
  }) {
    return call('download.add', {
      'seriesId': seriesId,
      'seriesTitle': seriesTitle,
      'vid': vid,
      'episodeIndex': episodeIndex,
      'cover': cover,
      'definition': definition,
    }, true);
  }

  Future<dynamic> downloadAddBatch({
    required String seriesId,
    required String seriesTitle,
    String cover = '',
    String definition = '1080p',
    required List<Map<String, dynamic>> episodes,
  }) {
    final items = episodes.map((e) {
      final idx = int.tryParse((e['episodeIndex'] ?? e['index'] ?? '1').toString()) ?? 1;
      return {
        'seriesId': seriesId,
        'seriesTitle': seriesTitle,
        'cover': cover,
        'vid': (e['vid'] ?? '').toString(),
        'episodeIndex': idx,
        'episodeTitle': (e['episodeTitle'] ?? e['title'] ?? '第 $idx 集').toString(),
        'definition': definition,
      };
    }).where((e) => (e['vid'] as String).isNotEmpty).toList();
    return call('download.add_batch', {'items': items}, true);
  }

  Future<dynamic> downloadAction(String id, String action, {bool removeFile = true}) {
    return call('download.action', {
      'id': id,
      'action': action,
      'removeFile': removeFile,
    }, true);
  }

  Future<dynamic> downloadDeleteBatch({String? seriesId, List<String>? ids, bool removeFile = true}) {
    return call('download.delete_batch', {
      if (seriesId != null) 'seriesId': seriesId,
      if (ids != null) 'ids': ids,
      'removeFile': removeFile,
    }, true);
  }

  Future<String?> downloadLocal(String vid) async {
    try {
      final d = await call('download.local', {'vid': vid}, true);
      if (d is Map) {
        final p = (d['path'] ?? d['filePath'] ?? '').toString();
        if (p.isNotEmpty && File(p).existsSync()) return p;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> downloadSettingsGet() async {
    final d = await call('download.settings.get', {}, true);
    return d is Map ? Map<String, dynamic>.from(d) : {};
  }

  Future<dynamic> downloadSettingsSet(Map<String, dynamic> settings) {
    return call('download.settings.set', settings, true);
  }
}

void _workerMain((SendPort, String?) args) {
  final (mainPort, hotLibPath) = args;
  final port = ReceivePort();
  mainPort.send(port.sendPort);

  DynamicLibrary openCoreLib() {
    if (Platform.isIOS) return DynamicLibrary.process();
    if (hotLibPath != null && hotLibPath.isNotEmpty) {
      try {
        return DynamicLibrary.open(hotLibPath);
      } catch (_) {
        try {
          File(hotLibPath).deleteSync();
        } catch (_) {}
      }
    }
    return DynamicLibrary.open('liblvguo_core.so');
  }

  final DynamicLibrary lib = openCoreLib();

  final fnVersion = lib.lookupFunction<_LvguoCoreVersionNative, _LvguoCoreVersionDart>('lvguo_core_version');
  final fnInit = lib.lookupFunction<_LvguoInitNative, _LvguoInitDart>('lvguo_init');
  final fnCall = lib.lookupFunction<_LvguoCallNative, _LvguoCallDart>('lvguo_call');
  final fnRevive = lib.lookupFunction<_LvguoMediaReviveNative, _LvguoMediaReviveDart>('lvguo_media_revive');
  final fnFree = lib.lookupFunction<_LvguoFreeNative, _LvguoFreeDart>('lvguo_free');

  Map<String, dynamic> decodeEnvelope(Pointer<Utf8> ptr) {
    if (ptr == nullptr) {
      throw Exception('核心返回空指针');
    }
    try {
      final str = ptr.toDartString();
      final decoded = jsonDecode(str);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'ok': true, 'data': decoded};
    } finally {
      fnFree(ptr);
    }
  }

  port.listen((message) {
    if (message is! _IsolateReq) return;
    try {
      if (message.cmd == 'version') {
        final v = fnVersion();
        mainPort.send(_IsolateRes(message.id, true, v == nullptr ? '' : v.toDartString()));
        return;
      }
      if (message.cmd == 'revive') {
        fnRevive();
        mainPort.send(_IsolateRes(message.id, true, true));
        return;
      }
      if (message.cmd == 'init') {
        final cfgPtr = (message.a ?? '{}').toNativeUtf8();
        try {
          final env = decodeEnvelope(fnInit(cfgPtr));
          if (env['ok'] == true) {
            mainPort.send(_IsolateRes(message.id, true, env['data']));
          } else {
            mainPort.send(_IsolateRes(message.id, false, null, (env['error'] ?? '初始化失败').toString()));
          }
        } finally {
          malloc.free(cfgPtr);
        }
        return;
      }
      if (message.cmd == 'call') {
        final actPtr = (message.a ?? '').toNativeUtf8();
        final paramPtr = (message.b ?? '{}').toNativeUtf8();
        try {
          final env = decodeEnvelope(fnCall(actPtr, paramPtr));
          if (env['ok'] == true) {
            mainPort.send(_IsolateRes(message.id, true, env['data']));
          } else {
            mainPort.send(_IsolateRes(message.id, false, null, (env['error'] ?? '请求失败').toString()));
          }
        } finally {
          malloc.free(actPtr);
          malloc.free(paramPtr);
        }
        return;
      }
      mainPort.send(_IsolateRes(message.id, false, null, '未知命令: ${message.cmd}'));
    } catch (e) {
      mainPort.send(_IsolateRes(message.id, false, null, e.toString()));
    }
  });
}
