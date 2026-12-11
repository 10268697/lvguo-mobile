import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'semver.dart';

/// 上游核心更新兜底（GitHub Release）。
///
/// 主通道是 core 内建 updater（`update.pengfei.ink/api/v1/core/check`），但它固定
/// `redirect(Policy::none())`，无法跟随 GitHub Release 的 302 跳转，因此 GitHub 兜底
/// 只能在宿主侧用 Dart 实现：查 `Amor5207/lvguo-core` 最新 `core-v*` Release，
/// 取 `core-manifest.json` 里的 `android-arm64-v8a` 产物，校验后落到 `core_hot/`。
///
/// 只在官方通道「没有更新的核心」或「检查失败」时调用，避免两套逻辑互抢同一个目录。
class CoreFallbackResult {
  const CoreFallbackResult({
    required this.checked,
    this.hasUpdate = false,
    this.staged = false,
    this.version = '',
    this.tag = '',
    this.notes = '',
    this.error,
  });

  /// 是否成功拿到上游版本信息
  final bool checked;

  /// 上游是否有比当前更新的核心
  final bool hasUpdate;

  /// 是否已下载并落盘（下次启动生效）
  final bool staged;
  final String version;
  final String tag;
  final String notes;
  final String? error;

  bool get ok => checked;
}

class CoreFallbackUpdater {
  CoreFallbackUpdater._();

  static final CoreFallbackUpdater instance = CoreFallbackUpdater._();

  static const String _repo = 'Amor5207/lvguo-core';
  static const String _targetId = 'android-arm64-v8a';
  static const String _libraryName = 'liblvguo_core.so';

  bool _running = false;

  /// 查询上游最新核心；`download=true` 时校验并落盘。
  ///
  /// [dataDir] 与 core 的 `dataDir` 一致，热更文件写入 `<dataDir>/core_hot/`。
  /// [currentVersion] 为当前生效的核心版本，[stagedVersion] 为官方通道已暂存的版本。
  Future<CoreFallbackResult> checkAndStage({
    required String dataDir,
    required String currentVersion,
    String stagedVersion = '',
    bool download = true,
  }) async {
    if (!Platform.isAndroid || dataDir.isEmpty) {
      return const CoreFallbackResult(checked: false, error: '仅 Android 支持核心热更');
    }
    // 上游只发布 arm64-v8a / armeabi-v7a 的 Android 核心；
    // x86_64 模拟器调试包绝不能去下载 arm64 的核心，否则重启后直接崩。
    if (Abi.current() != Abi.androidArm64) {
      return const CoreFallbackResult(checked: false, error: '当前架构无上游核心产物');
    }
    if (_running) {
      return const CoreFallbackResult(checked: false, error: '正在检查中');
    }
    _running = true;
    // 注意：不能用 autoUncompress=false —— GitHub 的 API/清单响应是 gzip 编码的，
    // 关掉自动解压会导致 UTF-8 解码失败。二进制下载单独要求 identity 并做 gzip 兜底。
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final release = await _latestCoreRelease(client);
      if (release == null) {
        return const CoreFallbackResult(checked: false, error: '上游没有 core-v* 发布');
      }
      final tag = (release['tag_name'] ?? '').toString();
      final assets = <String, Map<String, dynamic>>{};
      for (final a in (release['assets'] as List?) ?? const []) {
        if (a is Map) assets[(a['name'] ?? '').toString()] = Map<String, dynamic>.from(a);
      }
      final manifestAsset = assets['core-manifest.json'];
      if (manifestAsset == null) {
        return CoreFallbackResult(checked: false, tag: tag, error: '$tag 缺少 core-manifest.json');
      }

      final manifest = await _getJson(client, Uri.parse((manifestAsset['browser_download_url'] ?? '').toString()));
      if (manifest == null) {
        return CoreFallbackResult(checked: false, tag: tag, error: '核心清单读取失败');
      }
      final version = (manifest['version'] ?? '').toString().trim();
      final notes = (manifest['notes'] ?? '').toString().trim();
      if (version.isEmpty) {
        return CoreFallbackResult(checked: false, tag: tag, error: '核心清单缺少版本号');
      }

      // 只认「比当前生效版本更新」的；比官方已暂存版本旧也不再处理
      final newerThanCurrent = semverNewer(version, currentVersion);
      final newerThanStaged = stagedVersion.isEmpty || semverNewer(version, stagedVersion);
      if (!newerThanCurrent || !newerThanStaged) {
        return CoreFallbackResult(checked: true, version: version, tag: tag, notes: notes);
      }

      final art = _pickArtifact(manifest);
      if (art == null) {
        return CoreFallbackResult(
          checked: false,
          tag: tag,
          version: version,
          error: '$tag 清单缺少 $_targetId 产物',
        );
      }
      if (!download) {
        return CoreFallbackResult(checked: true, hasUpdate: true, version: version, tag: tag, notes: notes);
      }

      final hotDir = Directory('$dataDir/core_hot');
      final hotFile = File('${hotDir.path}/$_libraryName');
      final versionFile = File('${hotDir.path}/version.txt');
      // 已存在无版本记录的热更文件时按「官方通道已暂存」处理，不覆盖
      if (hotFile.existsSync() && !versionFile.existsSync()) {
        return CoreFallbackResult(checked: true, version: version, tag: tag, notes: notes);
      }
      final hotVersion = versionFile.existsSync() ? versionFile.readAsStringSync().trim() : '';
      if (hotVersion.isNotEmpty && !semverNewer(version, hotVersion)) {
        return CoreFallbackResult(checked: true, version: version, tag: tag, notes: notes);
      }

      final url = (art['url'] ?? '').toString();
      if (url.isEmpty) {
        return CoreFallbackResult(checked: false, tag: tag, version: version, error: '产物下载地址为空');
      }
      final bytes = await _download(client, Uri.parse(url));
      final size = (art['size'] is num) ? (art['size'] as num).toInt() : 0;
      if (size > 0 && bytes.length != size) {
        return CoreFallbackResult(
          checked: false,
          tag: tag,
          version: version,
          error: '大小校验失败 ${bytes.length}/$size',
        );
      }
      final expected = (art['sha256'] ?? '').toString().toLowerCase().trim();
      if (expected.isNotEmpty && _sha256(bytes) != expected) {
        return CoreFallbackResult(checked: false, tag: tag, version: version, error: 'SHA-256 校验失败');
      }
      if (!_looksLikeElf(bytes)) {
        return CoreFallbackResult(checked: false, tag: tag, version: version, error: '下载内容不是有效的 .so');
      }

      await hotDir.create(recursive: true);
      final part = File('${hotFile.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      if (hotFile.existsSync()) {
        try {
          hotFile.deleteSync();
        } catch (_) {}
      }
      await part.rename(hotFile.path);
      await versionFile.writeAsString('$version\n', flush: true);
      final attemptFile = File('${hotDir.path}/.attempt');
      if (attemptFile.existsSync()) {
        try {
          attemptFile.deleteSync();
        } catch (_) {}
      }

      return CoreFallbackResult(
        checked: true,
        hasUpdate: true,
        staged: true,
        version: version,
        tag: tag,
        notes: notes,
      );
    } catch (e) {
      return CoreFallbackResult(checked: false, error: e.toString().replaceFirst('Exception: ', ''));
    } finally {
      client.close(force: true);
      _running = false;
    }
  }

  // ---------------- 上游 Release ----------------

  Future<Map<String, dynamic>?> _latestCoreRelease(HttpClient client) async {
    final data = await _getJson(
      client,
      Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=30'),
    );
    if (data == null) return null;
    final list = data['_list'];
    if (list is! List) return null;
    Map<String, dynamic>? best;
    String bestVersion = '';
    for (final e in list) {
      if (e is! Map) continue;
      final tag = (e['tag_name'] ?? '').toString();
      if (!tag.startsWith('core-v')) continue;
      final v = tag.substring(6);
      if (best == null || semverNewer(v, bestVersion)) {
        best = Map<String, dynamic>.from(e);
        bestVersion = v;
      }
    }
    return best;
  }

  Map<String, dynamic>? _pickArtifact(Map<String, dynamic> manifest) {
    final artifacts = manifest['artifacts'];
    if (artifacts is Map) {
      final a = artifacts[_targetId];
      if (a is Map) return Map<String, dynamic>.from(a);
    }
    final single = manifest['artifact'];
    if (single is Map) {
      final m = Map<String, dynamic>.from(single);
      if ((m['url'] ?? '').toString().contains(_targetId)) return m;
    }
    return null;
  }

  /// [_getJson] 对 List 响应做了包一层 `_list` 的处理，方便统一返回 Map。
  Future<Map<String, dynamic>?> _getJson(HttpClient client, Uri uri) async {
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'lvguo-mobile');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw Exception('GitHub 请求失败 (${resp.statusCode})');
    }
    final decoded = jsonDecode(body);
    if (decoded is List) return <String, dynamic>{'_list': decoded};
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return null;
  }

  Future<Uint8List> _download(HttpClient client, Uri uri) async {
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, 'lvguo-mobile');
    // 拿原始字节做 sha256 校验，不要压缩后的内容
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final resp = await req.close().timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('核心下载失败 (${resp.statusCode})');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
    }
    var bytes = builder.takeBytes();
    // 少数代理/节点会无视 identity 仍返回 gzip，这里兜底解一次
    if (bytes.length > 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
      bytes = Uint8List.fromList(gzip.decode(bytes));
    }
    return bytes;
  }

  static String _sha256(List<int> bytes) => sha256.convert(bytes).toString();

  static bool _looksLikeElf(List<int> bytes) =>
      bytes.length > 4096 && bytes[0] == 0x7F && bytes[1] == 0x45 && bytes[2] == 0x4C && bytes[3] == 0x46;
}
