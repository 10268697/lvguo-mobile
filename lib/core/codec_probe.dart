import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'lvguo_core.dart';

/// 鸿蒙 4.2 HEVC 硬解失败的内测诊断：探测同一视频能否从 core 拿到 H.264 源。
///
/// 只用于内测包，不参与正常播放链路。原理：
/// 1. 调一次 core.play() 拿到原始返回字段（mediaUrl / definition / codec 等）；
/// 2. 对 URL 的 q / codec 参数做若干变体，各拉前 256KB，扫描 MP4 stsd 里的
///    avc1(H.264) / hvc1、hev1(H.265) 标记，判定真实编码；
/// 3. 通过原生 MediaCodecList 列出设备支持的 video/hevc 解码器。
class CodecProbe {
  static const MethodChannel _native = MethodChannel('lvguo_mobile/native');

  static Future<String> run(String vid) async {
    final buf = StringBuffer();
    buf.writeln('=== 编码探测报告 ===');
    buf.writeln('vid: $vid');
    buf.writeln('core: ${LvguoCore.instance.coreVersion}');
    buf.writeln('mediaBaseUrl: ${LvguoCore.instance.mediaBaseUrl}');

    Map<String, dynamic> playRes = {};
    try {
      playRes = await LvguoCore.instance.play(vid, q: '540p').timeout(const Duration(seconds: 15));
    } catch (e) {
      buf.writeln('play() 失败: $e');
    }
    buf.writeln('--- play() 原始返回 ---');
    if (playRes.isEmpty) {
      buf.writeln('(空)');
    } else {
      playRes.forEach((k, v) {
        final s = v.toString();
        buf.writeln('$k: ${s.length > 260 ? "${s.substring(0, 260)}…" : s}');
      });
    }

    final origin = (playRes['playUrl'] ?? '').toString();
    final rawMedia = (playRes['mediaUrl'] ?? '').toString();
    final candidates = <String>[];

    void add(String u) {
      if (u.startsWith('http://') || u.startsWith('https://')) {
        if (!candidates.contains(u)) candidates.add(u);
      }
    }

    add(origin);
    if (rawMedia.isNotEmpty && rawMedia != origin) {
      add(rawMedia.startsWith('/')
          ? '${LvguoCore.instance.mediaBaseUrl}$rawMedia'
          : rawMedia);
    }
    final base = origin.isNotEmpty
        ? origin
        : '${LvguoCore.instance.mediaBaseUrl}/media/${Uri.encodeComponent(vid)}.mp4?q=540p';

    // 只针对 q / codec 参数做变体，逐个拉前 256KB 看 MP4 stsd 编码标记
    for (final q in [
      '540p',
      '360p',
      '720p',
      '540p_h264',
      '540p&codec=h264',
      '540p&force_codec=h264',
      '540p&codec_type=1',
      '540p&codec_type=0',
      'h264',
    ]) {
      add(base.replaceFirst(RegExp(r'([?&])q=[^&]*'), '\$1q=$q'));
    }
    if (!base.contains('q=')) {
      final sep = base.contains('?') ? '&' : '?';
      add('$base${sep}force_codec=h264');
    }

    buf.writeln('--- URL 编码探测（前 256KB stsd）---');
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 8);
    for (final u in candidates) {
      final codec = await _sniff(client, u);
      final short = u.length > 150 ? '${u.substring(0, 150)}…' : u;
      buf.writeln('$codec  <-  $short');
    }
    client.close();

    buf.writeln('--- 设备 video/hevc 解码器 ---');
    try {
      final res = await _native.invokeMethod('listHevcDecoders');
      final map = Map<String, dynamic>.from(res as Map);
      if (map['ok'] == true) {
        final list = (map['decoders'] as List?) ?? const [];
        buf.writeln(list.isEmpty ? '(无)' : list.join('\n'));
      } else {
        buf.writeln('获取失败: ${map['error']}');
      }
    } catch (e) {
      buf.writeln('获取失败: $e');
    }
    return buf.toString();
  }

  static Future<String> _sniff(HttpClient client, String url) async {
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Range', 'bytes=0-262143');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      final tags = <String>[];
      if (_hasAscii(bytes, 'avc1')) tags.add('avc1(H.264)');
      if (_hasAscii(bytes, 'hvc1')) tags.add('hvc1(H.265)');
      if (_hasAscii(bytes, 'hev1')) tags.add('hev1(H.265)');
      return '[${resp.statusCode} ${bytes.length}B] ${tags.isEmpty ? "未命中(可能moov在尾部)" : tags.join("+")}';
    } catch (e) {
      return '[ERR] ${e.toString().replaceAll(RegExp(r'\s+'), ' ')}';
    }
  }

  static bool _hasAscii(List<int> bytes, String token) {
    final t = utf8.encode(token);
    for (var i = 0; i + t.length <= bytes.length; i++) {
      var ok = true;
      for (var j = 0; j < t.length; j++) {
        if (bytes[i + j] != t[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }
}
