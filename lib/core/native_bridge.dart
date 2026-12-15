import 'dart:io';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class NativeBridge {
  static const MethodChannel _ch = MethodChannel('lvguo_mobile/native');

  /// 检测设备是否安装红果短剧（Android 包名 com.phoenix.read）
  static Future<bool> isHongguoInstalled() async {
    if (Platform.isAndroid) {
      try {
        final ok = await _ch.invokeMethod<bool>('isHongguoInstalled');
        return ok ?? false;
      } catch (_) {}
    }
    if (Platform.isIOS) {
      try {
        if (await canLaunchUrl(Uri.parse('dragon8662://'))) return true;
        return await canLaunchUrl(Uri.parse('dragonread://'));
      } catch (_) {}
    }
    return false;
  }

  /// 一键跳转红果短剧打开二维码授权链接
  static Future<Map<String, dynamic>> openHongguoAuth(String openUrl) async {
    if (openUrl.isEmpty) {
      return {'ok': false, 'error': '授权链接尚未就绪'};
    }
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMethod<Map>('openHongguoAuth', {'url': openUrl});
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (_) {}
    }
    // iOS / 兜底：优先尝试 dragon8662://webview?url=...，其次 dragonread://webview?url=...
    for (final scheme in ['dragon8662', 'dragonread']) {
      final schemeUri = Uri.parse('$scheme://webview?url=${Uri.encodeComponent(openUrl)}');
      try {
        if (await canLaunchUrl(schemeUri)) {
          final ok = await launchUrl(schemeUri, mode: LaunchMode.externalApplication);
          if (ok) return {'ok': true, 'mode': 'hongguo'};
        }
      } catch (_) {}
    }
    try {
      final ok = await launchUrl(Uri.parse(openUrl), mode: LaunchMode.externalApplication);
      return {'ok': ok, 'mode': 'browser', if (!ok) 'error': '无法打开授权链接'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  /// 一键打开系统短信应用并预填收信号码与验证短信内容
  static Future<Map<String, dynamic>> openSmsComposer({
    required String number,
    required String body,
  }) async {
    if (number.isEmpty) {
      return {'ok': false, 'error': '收信号码为空'};
    }
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMethod<Map>('openSmsComposer', {
          'number': number,
          'body': body,
        });
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (_) {}
    }
    // iOS / 兜底：使用标准 sms: URI（iOS 需使用 &body=，Android 用 ?body=）
    final encodedBody = Uri.encodeComponent(body);
    final uri = Platform.isIOS
        ? Uri.parse('sms:$number&body=$encodedBody')
        : Uri.parse('sms:$number?body=$encodedBody');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      return {'ok': ok, if (!ok) 'error': '无法打开系统短信应用'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  /// 保存图片字节到系统相册
  static Future<Map<String, dynamic>> saveImage(Uint8List bytes, {String? name}) async {
    if (bytes.isEmpty) return {'ok': false, 'error': '图片数据为空'};
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMethod<Map>('saveImage', {
          'bytes': bytes,
          'name': name ?? 'lvguo_qr_${DateTime.now().millisecondsSinceEpoch}.png',
        });
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }
    return {'ok': false, 'error': '当前平台暂不支持保存相册'};
  }

  /// 获取当前 App 的 versionName 与 versionCode
  static Future<Map<String, dynamic>> getAppVersion() async {
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMethod<Map>('getAppVersion');
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (_) {}
    }
    return {'versionName': '1.0.0', 'versionCode': 1};
  }

  /// 系统原生 Toast（仅 Android）：普通提示走系统样式，不受应用布局与弹窗影响
  static Future<void> showToast(String message, {bool isLong = false}) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('showToast', {
        'message': message,
        'isLong': isLong,
      });
    } catch (_) {}
  }

  /// 调起系统安装器安装已下载的 APK。
  /// [sha256] 传非空时由原生在后台线程流式校验，校验失败会删除安装包并返回失败。
  static Future<Map<String, dynamic>> installApk(String path, {String? sha256}) async {
    if (Platform.isAndroid) {
      try {
        final args = <String, dynamic>{'path': path};
        if (sha256 != null && sha256.trim().isNotEmpty) {
          args['sha256'] = sha256.trim();
        }
        final res = await _ch.invokeMethod<Map>('installApk', args);
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }
    return {'ok': false, 'error': '当前平台暂不支持自动安装'};
  }

  /// 跳转系统设置页前落盘待安装 APK 路径（防止进程重启丢失）
  static Future<bool> savePendingApk(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _ch.invokeMethod<bool>('savePendingApk', {'path': path});
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// 查询是否有待续装的 APK（开启未知来源权限后返回）
  static Future<String?> peekPendingApk() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _ch.invokeMethod<Map>('peekPendingApk');
      if (res != null) {
        final path = (res['path'] ?? '').toString();
        return path.isEmpty ? null : path;
      }
    } catch (_) {}
    return null;
  }

  /// 清除待续装记录
  static Future<void> clearPendingApk() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('clearPendingApk');
    } catch (_) {}
  }

  /// 返回前台时尝试自动续装待安装包
  static Future<bool> resumePendingInstall() async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _ch.invokeMethod<bool>('resumePendingInstall');
      return res == true;
    } catch (_) {
      return false;
    }
  }
}
