import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'native_bridge.dart';
import 'theme.dart';

class AppUpdateInfo {
  final bool hasUpdate;
  final String versionName;
  final int versionCode;
  final int size;
  final String sha256;
  final String url;
  final String notes;
  final bool force;
  final String kind;

  const AppUpdateInfo({
    required this.hasUpdate,
    this.versionName = '',
    this.versionCode = 0,
    this.size = 0,
    this.sha256 = '',
    this.url = '',
    this.notes = '',
    this.force = false,
    this.kind = 'full',
  });
}

class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  /// 本仓库（fork）的 Release 清单：由 CI 在每次发版时生成并作为 Release 资源上传。
  /// 形如 `https://github.com/10268697/lvguo-mobile/releases/latest/download/version.json`，
  /// 静态清单恒为最新版本，是否真的有更新由客户端比较 versionCode 决定。
  static const String repo = '10268697/lvguo-mobile';
  static const String _manifestUrl =
      'https://github.com/10268697/lvguo-mobile/releases/latest/download/version.json';

  /// 原生安装器回调通道：后台延迟安装 / 授权返回后的结果都从这里回传
  static const MethodChannel _updateEvents = MethodChannel('lvguo_mobile/update_events');

  String appVersionName = '1.0.0';
  int appVersionCode = 1;
  bool _checkedOnLaunch = false;

  Future<void> loadAppVersion() async {
    final info = await NativeBridge.getAppVersion();
    final name = (info['versionName'] ?? '').toString().trim();
    final code = info['versionCode'];
    if (name.isNotEmpty) appVersionName = name;
    if (code is int && code > 0) appVersionCode = code;
  }

  Future<AppUpdateInfo> checkAppUpdate() async {
    await loadAppVersion();
    // HttpClient 默认跟随重定向，GitHub Release 资产的 302 能正常穿过
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(_manifestUrl));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'lvguo-mobile/$appVersionName');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        return const AppUpdateInfo(hasUpdate: false);
      }
      final body = await resp.transform(utf8.decoder).join();
      if (body.trim().isEmpty) return const AppUpdateInfo(hasUpdate: false);
      final data = jsonDecode(body);
      if (data is! Map) return const AppUpdateInfo(hasUpdate: false);

      final versionCode =
          (data['versionCode'] is num) ? (data['versionCode'] as num).toInt() : 0;
      final versionName = (data['versionName'] ?? '').toString();
      final url = (data['url'] ?? '').toString();
      // 静态清单本身即最新版本：没有更高 versionCode 或没有下载地址就当「已是最新」
      if (data['update'] == false || versionCode <= appVersionCode || url.isEmpty) {
        return AppUpdateInfo(hasUpdate: false, versionName: versionName, versionCode: versionCode);
      }
      return AppUpdateInfo(
        hasUpdate: true,
        versionName: versionName,
        versionCode: versionCode,
        size: (data['size'] is num) ? (data['size'] as num).toInt() : 0,
        sha256: (data['sha256'] ?? '').toString(),
        url: url,
        notes: (data['notes'] ?? '').toString().trim(),
        force: data['force'] == true,
        kind: (data['kind'] ?? 'full').toString(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> checkOnLaunch(BuildContext context) async {
    if (_checkedOnLaunch) return;
    _checkedOnLaunch = true;
    try {
      // 待安装包的续装统一由原生 onResume() 负责（能覆盖后台延迟与授权返回两种情况），
      // Dart 侧不再插手，避免两处抢同一条 pending 记录。
      final info = await checkAppUpdate();
      if (!info.hasUpdate || info.kind == 'signature' || !context.mounted) return;
      await showUpdateDialog(context, info);
    } catch (_) {}
  }

  /// 删除临时文件，不存在时静默跳过。
  /// `File.delete()` 在文件不存在时会抛 PathNotFoundException —— 首次下载时 `.part` 并不存在，
  /// v1.0.21/v1.0.22 就是在这里踩了无条件 delete 的坑，导致全新下载直接失败。
  static Future<void> _removeQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 把底层异常翻译成用户看得懂的话。
  /// 之前直接把 `e.toString()` 贴到界面上，用户看到的是
  /// `SocketHTTP connection timed out after 0:00:08.000000, host: github.com, port: 443` 这种原文，
  /// 既不知道发生了什么也不知道该怎么办。网络类异常一律归为「网络问题」并引导用浏览器兜底。
  static String friendlyError(Object e) {
    final raw = e.toString().replaceFirst('Exception: ', '').trim();
    // 代码里主动抛的中文提示（安装包大小异常、校验不通过等）已经是人话，原样返回
    if (RegExp(r'[\u4e00-\u9fa5]').hasMatch(raw)) return raw;
    final low = raw.toLowerCase();
    const netSigns = [
      'timed out',
      'timeout',
      'socketexception',
      'connection refused',
      'connection reset',
      'connection closed',
      'failed host lookup',
      'network is unreachable',
      'network unreachable',
      'no route to host',
      'handshake',
      'os error: connection',
    ];
    if (netSigns.any(low.contains)) {
      return '网络连接失败，请检查网络后重试';
    }
    if (low.contains('pathnotfound') || low.contains('no such file')) {
      return '本地缓存异常，请重试';
    }
    if (low.contains('certificate') || low.contains('handshake failed')) {
      return '安全连接建立失败，请检查网络后重试';
    }
    return '更新失败：$raw';
  }

  Future<String> downloadApk(
    String url, {
    required void Function(double progress) onProgress,
    int versionCode = 0,
    int expectedSize = 0,
  }) async {
    final dir = await getTemporaryDirectory();
    // 按版本号命名：从「未知来源」设置页返回或再次点击更新时，能直接复用已下完的包，不必重下 13MB
    final name = versionCode > 0 ? 'lvguo_update_$versionCode.apk' : 'lvguo_update.apk';
    final apkFile = File('${dir.path}/$name');
    final partFile = File('${dir.path}/$name.part');

    // 已下载且大小完整：直接复用（sha256 交给原生安装器在后台线程复核）
    if (await apkFile.exists()) {
      final len = await apkFile.length();
      if (len > 0 && (expectedSize <= 0 || len == expectedSize)) {
        onProgress(1.0);
        return apkFile.path;
      }
      await _removeQuietly(apkFile);
    }

    // 清理其它版本残留（完整包与 .part），只保留本次要用的这两个文件
    try {
      await for (final entity in dir.list()) {
        final n = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
        if (n.startsWith('lvguo_update') && n != name && n != '$name.part') {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      String targetUrl = url;
      for (int hop = 0; hop < 4; hop++) {
        final req = await client.getUrl(Uri.parse(targetUrl));
        req.headers.set(HttpHeaders.userAgentHeader, 'lvguo-mobile');

        // 已存在部分下载：尝试 Range 续传
        int have = 0;
        if (await partFile.exists()) {
          have = await partFile.length();
        }
        if (have > 0) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        }

        final resp = await req.close();
        final code = resp.statusCode;

        // 处理重定向（301/302/303/307/308）
        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
          final loc = resp.headers.value('location');
          if (loc == null || loc.trim().isEmpty) {
            throw Exception('下载失败：服务器返回空重定向');
          }
          targetUrl = Uri.parse(targetUrl).resolve(loc.trim()).toString();
          // 消费掉重定向响应体，避免连接未正确释放
          await resp.transform(utf8.decoder).join();
          continue;
        }

        // 416 Range Not Satisfiable：已有字节数 >= 总大小，清理 .part 重头来
        if (code == 416) {
          await _removeQuietly(partFile);
          have = 0;
          // 重新发起请求（不带 Range）
          continue;
        }

        // 206 Partial Content：续传
        if (code == 206 && have > 0) {
          final cr = resp.headers.value('content-range');
          if (cr == null || !cr.startsWith('bytes $have-')) {
            // Content-Range 不匹配：清理 .part 重头来
            await _removeQuietly(partFile);
            have = 0;
            // 重新发起请求（不带 Range）
            continue;
          }
          // 续传：追加写入
          final sink = partFile.openWrite(mode:FileMode.append);
          try {
            int received = have;
            final total = resp.contentLength > 0 ? resp.contentLength + have : 0;
            await for (final chunk in resp) {
              sink.add(chunk);
              received += chunk.length;
              if (total > 0) {
                onProgress((received / total).clamp(0.0, 1.0));
              }
            }
          } finally {
            await sink.close();
          }
        } else if (code == 200 || code == 206) {
          // 服务器不支持续传（或没带 Range 也回了 206）：从头写
          await _removeQuietly(partFile);
          have = 0;
          final total = resp.contentLength;
          int received = 0;
          final sink = partFile.openWrite();
          try {
            await for (final chunk in resp) {
              sink.add(chunk);
              received += chunk.length;
              if (total > 0) {
                onProgress((received / total).clamp(0.0, 1.0));
              }
            }
          } finally {
            await sink.close();
          }
        } else {
          throw Exception('下载失败 (HTTP $code)');
        }

        // 下载完成：把 .part 重命名为正式 APK（sha256 由原生安装器在后台线程流式复核，避免阻塞 UI）
        final wroteOk = await partFile.exists() && (await partFile.length()) > 0;
        if (wroteOk) {
          await _removeQuietly(apkFile);
          await partFile.rename(apkFile.path);
        }

        // 大小对不上说明服务端返回了错误内容，删掉重来，别把坏包交给安装器
        if (expectedSize > 0 && wroteOk) {
          final len = await apkFile.length();
          if (len != expectedSize) {
            await _removeQuietly(apkFile);
            throw Exception('安装包大小异常（$len/$expectedSize），请重试');
          }
        }
        onProgress(1.0);
        return apkFile.path;
      }
      throw Exception('下载失败：重定向次数过多');
    } catch (e) {
      // 网络中途断流（Clean EOF）：保留 .part，下次调用时自动续传
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> showUpdateDialog(BuildContext context, AppUpdateInfo info) async {
    final c = LvguoColors.of(context);
    double progress = 0;
    bool downloading = false;
    String? errorText;

    String fmtSize(int bytes) {
      if (bytes <= 0) return '';
      final mb = bytes / (1024 * 1024);
      return '${mb.toStringAsFixed(1)} MB';
    }

    // 原生安装器把结果（成功 / 待授权 / 已延迟到回前台 / 失败）回传到这里，
    // 弹窗不在前台时 setDlg 会因 dialogCtx 已卸载而自动跳过。
    StateSetter? dialogSetState;
    BuildContext? dialogCtx;
    if (Platform.isAndroid) {
      _updateEvents.setMethodCallHandler((call) async {
        if (call.method != 'onInstallResult' || call.arguments is! Map) return;
        final res = Map<String, dynamic>.from(call.arguments as Map);
        final dCtx = dialogCtx;
        final setDlg = dialogSetState;
        if (dCtx == null || !dCtx.mounted || setDlg == null) return;
        if (res['deferred'] == true) {
          setDlg(() {
            downloading = false;
            errorText = '下载完成，返回应用后将自动继续安装';
          });
        } else if (res['ok'] == true) {
          if (!info.force) {
            Navigator.pop(dCtx);
          } else {
            setDlg(() {
              downloading = false;
              errorText = null;
            });
          }
        } else if (res['needPermission'] == true) {
          setDlg(() {
            downloading = false;
            errorText = (res['error'] ??
                    '请在系统设置中允许安装未知来源应用，返回后将自动继续（或再次点击立即更新）')
                .toString();
          });
        } else {
          setDlg(() {
            downloading = false;
            errorText = (res['error'] ?? '无法调起安装器').toString();
          });
        }
      });
    }

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !info.force,
        barrierColor: Colors.black.withValues(alpha: c.isDark ? 0.56 : 0.34),
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            dialogCtx = ctx;
            dialogSetState = setDlg;
            return PopScope(
            canPop: !info.force && !downloading,
            child: Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.symmetric(horizontal: 30),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                color: c.isDark ? const Color(0xF01C2128) : const Color(0xF6FFFFFF),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: c.isDark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.black.withValues(alpha: 0.06),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: c.isDark ? 0.45 : 0.14),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.asset('assets/images/logo.png', width: 32, height: 32, fit: BoxFit.cover),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              info.force ? '重要版本更新 v${info.versionName}' : '发现新版本 v${info.versionName}',
                              style: TextStyle(color: c.t1, fontSize: 16.5, fontWeight: FontWeight.w800),
                            ),
                            if (info.size > 0)
                              Text(
                                '安装包大小 ${fmtSize(info.size)}',
                                style: TextStyle(color: c.t3, fontSize: 12),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (info.notes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: Text(
                          info.notes,
                          style: TextStyle(color: c.t2, fontSize: 13.5, height: 1.5),
                        ),
                      ),
                    ),
                  ],
                  if (downloading) ...[
                    const SizedBox(height: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                        minHeight: 6,
                        color: c.accent,
                        backgroundColor: c.fill2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      progress > 0 ? '正在下载 ${(progress * 100).round()}%...' : '正在连接更新服务...',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.t2, fontSize: 12),
                    ),
                  ],
                  if (errorText != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorText!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.danger, fontSize: 12.5),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      if (!info.force && !downloading) ...[
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.pop(ctx),
                            child: Container(
                              height: 44,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: c.isDark
                                    ? Colors.white.withValues(alpha: 0.10)
                                    : Colors.black.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: Text('暂不更新', style: TextStyle(color: c.t2, fontSize: 14.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: downloading
                              ? null
                              : () async {
                                  if (!Platform.isAndroid) {
                                    if (info.url.isNotEmpty) {
                                      await launchUrl(Uri.parse(info.url), mode: LaunchMode.externalApplication);
                                    }
                                    if (ctx.mounted && !info.force) Navigator.pop(ctx);
                                    return;
                                  }
                                  setDlg(() {
                                    downloading = true;
                                    progress = 0;
                                    errorText = null;
                                  });
                                  String? downloadedPath;
                                  try {
                                    downloadedPath = await downloadApk(
                                      info.url,
                                      versionCode: info.versionCode,
                                      expectedSize: info.size,
                                      onProgress: (p) {
                                        if (ctx.mounted) setDlg(() => progress = p);
                                      },
                                    );
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setDlg(() {
                                        downloading = false;
                                        errorText = friendlyError(e);
                                      });
                                    }
                                    return;
                                  }

                                  // 下载完成：只有弹窗仍在前台时才自动进入安装
                                  if (!ctx.mounted) return;

                                  // sha256 一并交给原生，由后台线程流式复核后再调起安装器
                                  final res = await NativeBridge.installApk(
                                    downloadedPath,
                                    sha256: info.sha256,
                                  );
                                  if (!ctx.mounted) return;
                                  if (res['deferred'] == true) {
                                    setDlg(() {
                                      downloading = false;
                                      errorText = '下载完成，返回应用后将自动继续安装';
                                    });
                                  } else if (res['ok'] == true) {
                                    if (!info.force) {
                                      Navigator.pop(ctx);
                                    } else {
                                      setDlg(() {
                                        downloading = false;
                                        errorText = null;
                                      });
                                    }
                                  } else if (res['needPermission'] == true) {
                                    setDlg(() {
                                      downloading = false;
                                      errorText = '请在系统设置中允许安装未知来源应用，返回后将自动继续（或再次点击立即更新）';
                                    });
                                  } else {
                                    setDlg(() {
                                      downloading = false;
                                      errorText = (res['error'] ?? '无法调起安装器').toString();
                                    });
                                  }
                                },
                          child: Container(
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: downloading ? c.accent.withValues(alpha: 0.55) : c.accent,
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: Text(
                              downloading ? '下载中...' : '立即更新',
                              style: TextStyle(
                                color: c.accentInk,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  // 应用内下载走不通时（网络被拦、被限速等）给一条一定能走的路：
                  // 用系统浏览器打开本通道的下载地址，用户自己开代理也能装上。
                  // 只在出错后出现，平时不占位置；打的仍是本通道的地址，不跨通道。
                  if (Platform.isAndroid && errorText != null && !downloading) ...[
                    const SizedBox(height: 10),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        final u = info.url;
                        if (u.isEmpty) return;
                        await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
                      },
                      child: Container(
                        height: 38,
                        alignment: Alignment.center,
                        child: Text(
                          '用浏览器下载',
                          style: TextStyle(
                            color: c.accent,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
            );
          },
        ),
      );
    } finally {
      dialogCtx = null;
      dialogSetState = null;
      if (Platform.isAndroid) {
        _updateEvents.setMethodCallHandler(null);
      }
    }
  }
}
