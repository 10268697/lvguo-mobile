import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'lvguo_core.dart';
import 'semver.dart';

/// 上游 `lvguo-core` 单文件热更新结果。
class CoreUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String notes;
  final bool hasUpdate;
  final bool staged;
  final String target;
  final String assetName;
  final int size;
  final String releaseTag;

  const CoreUpdateInfo({
    required this.currentVersion,
    this.latestVersion = '',
    this.notes = '',
    this.hasUpdate = false,
    this.staged = false,
    this.target = '',
    this.assetName = '',
    this.size = 0,
    this.releaseTag = '',
  });

  bool get checked => latestVersion.isNotEmpty;

  Map<String, dynamic> toMap() => {
        'currentVersion': currentVersion,
        'latestVersion': latestVersion,
        'notes': notes,
        'hasUpdate': hasUpdate,
        'staged': staged,
        'target': target,
        'assetName': assetName,
        'size': size,
        'releaseTag': releaseTag,
      };
}

/// 直接对接上游 [`Amor5207/lvguo-core`] 的 Release 做核心热更。
///
/// 为什么不复用 core 内建的 `core.update.check`：
/// core 的 HTTP 客户端固定 `redirect(Policy::none())`（core/src/upstream/device.rs），
/// 而 GitHub Release 资源必然是 302 跳转，`releases/latest` 指向的又只是整合包而不是 core 包，
/// 所以改由 Dart 侧（HttpClient 默认跟随重定向）查 Release、下载并按 UPDATE_SPEC 校验后落盘；
/// 启动时仍走 `LvguoCore.init` 的 `core_hot/` 加载与 `.attempt` 两连败回退逻辑。
class UpstreamCoreUpdater {
  UpstreamCoreUpdater._();
  static final UpstreamCoreUpdater instance = UpstreamCoreUpdater._();

  static const String repo = 'Amor5207/lvguo-core';
  static const String _releasesApi = 'https://api.github.com/repos/$repo/releases?per_page=30';
  static const int abiVersion = 1;
  static const String _hotDirName = 'core_hot';
  static const String _hotFileName = 'liblvguo_core.so';

  DateTime? _lastAutoCheckAt;

  // ---------------- 平台映射 ----------------

  String get _target {
    if (Platform.isAndroid && Abi.current() == Abi.androidArm) return 'android-armeabi-v7a';
    return 'android-arm64-v8a';
  }

  String get _assetName {
    if (Platform.isAndroid && Abi.current() == Abi.androidArm) {
      return 'lvguo-core-android-armeabi-v7a.so';
    }
    return 'lvguo-core-android-arm64-v8a.so';
  }

  // ---------------- HTTP ----------------

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'lvguo-mobile-core-updater';

  Future<dynamic> _getJson(HttpClient client, String url) async {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set('X-GitHub-Api-Version', '2022-11-28');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw Exception('上游接口返回 ${resp.statusCode}');
    }
    return jsonDecode(body);
  }

  Future<Uint8List> _getBytes(
    HttpClient client,
    String url, {
    int maxBytes = 128 * 1024 * 1024,
  }) async {
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close().timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw Exception('下载失败 (${resp.statusCode})');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
      if (builder.length > maxBytes) throw Exception('核心文件体积超出限制');
    }
    return builder.takeBytes();
  }

  /// 上游 Release 列表按发布时间倒序，取第一个 `core-v*` 标签的发布。
  Future<Map<String, dynamic>?> _latestCoreRelease(HttpClient client) async {
    final data = await _getJson(client, _releasesApi);
    if (data is! List) throw Exception('上游 Release 列表格式异常');
    for (final e in data) {
      if (e is! Map) continue;
      if ((e['tag_name'] ?? '').toString().startsWith('core-v')) {
        return Map<String, dynamic>.from(e);
      }
    }
    return null;
  }

  // ---------------- 版本比较 ----------------

  /// a 是否严格新于 b（点分语义版本比较）
  static bool isNewer(String a, String b) => semverNewer(a, b);

  // ---------------- 查询 / 落盘 ----------------

  /// 只查询上游最新 core 版本，不下载。
  Future<CoreUpdateInfo> check() async {
    final current = LvguoCore.instance.coreVersion;
    final client = _client();
    try {
      final release = await _latestCoreRelease(client);
      if (release == null) return CoreUpdateInfo(currentVersion: current);
      return _infoFromRelease(current, release);
    } finally {
      client.close(force: true);
    }
  }

  CoreUpdateInfo _infoFromRelease(String current, Map<String, dynamic> release) {
    final tag = (release['tag_name'] ?? '').toString();
    final latest = tag.replaceFirst('core-v', '');
    return CoreUpdateInfo(
      currentVersion: current,
      latestVersion: latest,
      notes: (release['body'] ?? '').toString().trim(),
      hasUpdate: isNewer(latest, current),
      target: _target,
      assetName: _assetName,
      releaseTag: tag,
    );
  }

  /// 有新版本时下载并落盘到 `core_hot/`，重启应用生效。
  Future<CoreUpdateInfo> checkAndStage() async {
    final current = LvguoCore.instance.coreVersion;
    final client = _client();
    try {
      final release = await _latestCoreRelease(client);
      if (release == null) return CoreUpdateInfo(currentVersion: current);

      final info = _infoFromRelease(current, release);
      if (!info.hasUpdate) return info;

      final assets = (release['assets'] is List)
          ? (release['assets'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      final manifestAssets =
          assets.where((a) => (a['name'] ?? '').toString() == 'core-manifest.json').toList();
      if (manifestAssets.isEmpty) throw Exception('上游 ${info.releaseTag} 缺少 core-manifest.json');
      final manifestUrl = (manifestAssets.first['browser_download_url'] ?? '').toString();

      final manifest = await _getJson(client, manifestUrl);
      if (manifest is! Map) throw Exception('core-manifest.json 解析失败');

      final remoteAbi = (manifest['abiVersion'] is num) ? (manifest['abiVersion'] as num).toInt() : abiVersion;
      if (remoteAbi != abiVersion) {
        throw Exception('上游核心 ABI 版本 $remoteAbi 与当前宿主 $abiVersion 不一致');
      }
      final manifestVersion = (manifest['version'] ?? '').toString();
      if (manifestVersion.isNotEmpty && !isNewer(manifestVersion, current)) {
        return CoreUpdateInfo(
          currentVersion: current,
          latestVersion: manifestVersion,
          notes: info.notes,
          releaseTag: info.releaseTag,
          target: _target,
          assetName: _assetName,
        );
      }

      // 优先使用清单中按 target 定制的产物，其次退回 Release 里的 .so 直链
      Map<String, dynamic>? artifact;
      final artifacts = manifest['artifacts'];
      if (artifacts is Map && artifacts[_target] is Map) {
        artifact = Map<String, dynamic>.from(artifacts[_target] as Map);
      } else if (manifest['artifact'] is Map) {
        artifact = Map<String, dynamic>.from(manifest['artifact'] as Map);
      }
      String url = (artifact?['url'] ?? '').toString();
      final expectedSha = (artifact?['sha256'] ?? '').toString().toLowerCase().trim();
      int expectedSize = (artifact?['size'] is num) ? (artifact?['size'] as num).toInt() : 0;
      if (url.isEmpty) {
        final direct = assets.where((a) => (a['name'] ?? '').toString() == _assetName).toList();
        if (direct.isEmpty) throw Exception('上游未提供 $_target 的核心产物');
        url = (direct.first['browser_download_url'] ?? '').toString();
        expectedSize = (direct.first['size'] is num) ? (direct.first['size'] as num).toInt() : 0;
      }

      final bytes = await _getBytes(client, url);
      if (expectedSize > 0 && bytes.length != expectedSize) {
        throw Exception('核心文件大小校验失败（${bytes.length}/$expectedSize）');
      }
      if (expectedSha.isNotEmpty && _sha256Hex(bytes) != expectedSha) {
        throw Exception('核心文件 SHA-256 校验失败');
      }
      if (!_looksLikeElf(bytes)) {
        throw Exception('核心文件不是合法的 Android 动态库');
      }

      final stagedVersion = manifestVersion.isNotEmpty ? manifestVersion : info.latestVersion;
      await _stage(bytes, stagedVersion);

      return CoreUpdateInfo(
        currentVersion: current,
        latestVersion: stagedVersion,
        notes: (manifest['notes'] ?? info.notes).toString().trim(),
        hasUpdate: true,
        staged: true,
        target: _target,
        assetName: _assetName,
        size: bytes.length,
        releaseTag: info.releaseTag,
      );
    } finally {
      client.close(force: true);
    }
  }

  String _sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

  bool _looksLikeElf(Uint8List b) =>
      b.length > 16 && b[0] == 0x7F && b[1] == 0x45 && b[2] == 0x4C && b[3] == 0x46;

  Future<void> _stage(Uint8List bytes, String version) async {
    final dataDir = LvguoCore.instance.dataDir;
    if (dataDir.isEmpty) throw Exception('核心数据目录尚未就绪');
    final hotDir = Directory('$dataDir/$_hotDirName');
    if (!await hotDir.exists()) {
      await hotDir.create(recursive: true);
    }
    final target = File('${hotDir.path}/$_hotFileName');
    final tmp = File('${hotDir.path}/$_hotFileName.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
    await File('${hotDir.path}/version.txt').writeAsString(version, flush: true);
    // 新包尚未验证过，清掉旧的失败计数，交给宿主的 .attempt 两连败回退机制
    final attempt = File('${hotDir.path}/.attempt');
    if (await attempt.exists()) {
      await attempt.delete();
    }
  }

  /// 冷启动后台静默检查（不阻塞首屏，失败静默，6 小时内不重复）。
  void autoCheck() {
    final now = DateTime.now();
    if (_lastAutoCheckAt != null && now.difference(_lastAutoCheckAt!) < const Duration(hours: 6)) {
      return;
    }
    _lastAutoCheckAt = now;
    if (!LvguoCore.instance.isInitialized) return;
    Future.delayed(const Duration(seconds: 6), () async {
      try {
        await checkAndStage();
      } catch (_) {}
    });
  }
}
