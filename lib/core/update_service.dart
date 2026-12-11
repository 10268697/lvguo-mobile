import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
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
      final info = await checkAppUpdate();
      if (!info.hasUpdate || info.kind == 'signature' || !context.mounted) return;
      await showUpdateDialog(context, info);
    } catch (_) {}
  }

  Future<String> downloadApk(
    String url, {
    required void Function(double progress) onProgress,
    String expectedSha256 = '',
  }) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/lvguo_update.apk');
    if (await file.exists()) {
      await file.delete();
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw Exception('下载失败 (${resp.statusCode})');
      }
      final total = resp.contentLength;
      int received = 0;
      final sink = file.openWrite();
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
      // 清单里带 sha256 时做一次完整性校验，避免半包 / 代理劫持导致装包失败
      if (expectedSha256.isNotEmpty) {
        final digest = sha256.convert(await file.readAsBytes()).toString();
        if (digest != expectedSha256.toLowerCase().trim()) {
          try {
            await file.delete();
          } catch (_) {}
          throw Exception('安装包校验失败，请重试');
        }
      }
      onProgress(1.0);
      return file.path;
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

    await showDialog<void>(
      context: context,
      barrierDismissible: !info.force,
      barrierColor: Colors.black.withValues(alpha: c.isDark ? 0.56 : 0.34),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => PopScope(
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
                              '发现新版本 v${info.versionName}',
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
                                  try {
                                    final path = await downloadApk(
                                      info.url,
                                      expectedSha256: info.sha256,
                                      onProgress: (p) {
                                        if (ctx.mounted) setDlg(() => progress = p);
                                      },
                                    );
                                    final res = await NativeBridge.installApk(path);
                                    if (!ctx.mounted) return;
                                    if (res['ok'] == true) {
                                      if (!info.force) Navigator.pop(ctx);
                                    } else if (res['needPermission'] == true) {
                                      setDlg(() {
                                        downloading = false;
                                        errorText = '请在系统设置中允许安装未知来源应用后重试';
                                      });
                                    } else {
                                      setDlg(() {
                                        downloading = false;
                                        errorText = (res['error'] ?? '无法调起安装器').toString();
                                      });
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setDlg(() {
                                        downloading = false;
                                        errorText = e.toString().replaceFirst('Exception: ', '');
                                      });
                                    }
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
