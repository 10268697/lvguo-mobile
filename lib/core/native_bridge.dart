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

  /// 系统导航模式：0 三键 / 1 双键 / 2 手势 / -1 未知（非 Android 或 ROM 未写入时为 -1）
  static Future<int> getNavigationMode() async {
    if (Platform.isAndroid) {
      try {
        final mode = await _ch.invokeMethod<int>('getNavigationMode');
        if (mode != null) return mode;
      } catch (_) {}
    }
    return -1;
  }

  /// 调起系统安装器安装已下载的 APK
  static Future<Map<String, dynamic>> installApk(String path) async {
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMethod<Map>('installApk', {'path': path});
        if (res != null) return Map<String, dynamic>.from(res);
      } catch (e) {
        return {'ok': false, 'error': e.toString()};
      }
    }
    return {'ok': false, 'error': '当前平台暂不支持自动安装'};
  }
}
