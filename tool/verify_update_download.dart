// 发版前自检：复刻 UpdateService.downloadApk 的下载循环，打真实 Release 直链。
//
// 背景：v1.0.21 引入断点续传时，200 分支在写数据前无条件 `partFile.delete()`，
// 全新下载时 `.part` 不存在 → PathNotFoundException（errno 2），在线更新完全不可用，
// 直到 v1.0.23 真机点更新才暴露。这个脚本就是那次事故的护栏。
//
// 用法（不需要 Flutter 工程，纯 dart 脚本）：
//   dart tool/verify_update_download.dart <apk-url> <expected-size>
//   dart tool/verify_update_download.dart <apk-url> <expected-size> --resume
//
//   --resume：先下成整包，再切出 40% 作为 .part 模拟断流现场，走 Range 续传，
//             最后校验总大小与 SHA-256 是否与线上一致。
//
// 退出码 0 = 通过，非 0 = 失败。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Future<void> removeQuietly(File f) async {
  try {
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

Future<int> download({
  required String url,
  required int expectedSize,
  required File apkFile,
  required File partFile,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    String targetUrl = url;
    for (int hop = 0; hop < 4; hop++) {
      final req = await client.getUrl(Uri.parse(targetUrl));
      req.headers.set(HttpHeaders.userAgentHeader, 'lvguo-mobile');
      int have = 0;
      if (await partFile.exists()) have = await partFile.length();
      if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');

      final resp = await req.close();
      final code = resp.statusCode;
      print('  hop=$hop code=$code have=$have');

      if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
        final loc = resp.headers.value('location');
        if (loc == null || loc.trim().isEmpty) throw Exception('空重定向');
        targetUrl = Uri.parse(targetUrl).resolve(loc.trim()).toString();
        await resp.transform(utf8.decoder).join();
        continue;
      }

      if (code == 416) {
        await removeQuietly(partFile);
        continue;
      }

      if (code == 206 && have > 0) {
        final cr = resp.headers.value('content-range');
        if (cr == null || !cr.startsWith('bytes $have-')) {
          await removeQuietly(partFile);
          continue;
        }
        final sink = partFile.openWrite(mode: FileMode.append);
        try {
          await for (final chunk in resp) {
            sink.add(chunk);
          }
        } finally {
          await sink.close();
        }
      } else if (code == 200 || code == 206) {
        await removeQuietly(partFile);
        final sink = partFile.openWrite();
        try {
          await for (final chunk in resp) {
            sink.add(chunk);
          }
        } finally {
          await sink.close();
        }
      } else {
        throw Exception('下载失败 (HTTP $code)');
      }

      final wroteOk = await partFile.exists() && (await partFile.length()) > 0;
      if (wroteOk) {
        await removeQuietly(apkFile);
        await partFile.rename(apkFile.path);
      }
      if (expectedSize > 0 && wroteOk) {
        final len = await apkFile.length();
        if (len != expectedSize) {
          await removeQuietly(apkFile);
          throw Exception('大小异常 $len / 期望 $expectedSize');
        }
      }
      return 0;
    }
    throw Exception('重定向次数过多');
  } finally {
    client.close(force: true);
  }
}

Future<void> main(List<String> args) async {
  final positional = args.where((a) => !a.startsWith('--')).toList();
  if (positional.length < 2) {
    stderr.writeln('用法: dart tool/verify_update_download.dart <apk-url> <expected-size> [--resume]');
    exit(64);
  }
  final url = positional[0];
  final expectedSize = int.tryParse(positional[1]) ?? 0;
  final resume = args.contains('--resume');

  final dir = Directory('${Directory.systemTemp.path}/lvguo_dl_verify');
  await dir.create(recursive: true);
  final apkFile = File('${dir.path}/verify.apk');
  final partFile = File('${dir.path}/verify.apk.part');
  await removeQuietly(apkFile);
  await removeQuietly(partFile);

  print('[1/2] 全新下载');
  await download(url: url, expectedSize: expectedSize, apkFile: apkFile, partFile: partFile);
  final fullLen = await apkFile.length();
  final fullSha = await _sha256(apkFile);
  print('  OK $fullLen 字节 sha256=$fullSha');
  if (expectedSize > 0 && fullLen != expectedSize) {
    stderr.writeln('大小不符');
    exit(1);
  }

  if (resume) {
    print('[2/2] 断点续传（预置 40% .part）');
    final bytes = await apkFile.readAsBytes();
    final cut = (bytes.length * 0.4).toInt();
    await removeQuietly(apkFile);
    await partFile.writeAsBytes(bytes.sublist(0, cut));
    await download(url: url, expectedSize: expectedSize, apkFile: apkFile, partFile: partFile);
    final resumedLen = await apkFile.length();
    final resumedSha = await _sha256(apkFile);
    print('  OK $resumedLen 字节 sha256=$resumedSha');
    if (resumedLen != fullLen || resumedSha != fullSha) {
      stderr.writeln('续传结果与整包不一致！');
      exit(1);
    }
    print('  续传结果与整包逐位一致');
  }
  print('通过');
}

Future<String> _sha256(File f) async {
  // 直接读文件算摘要：走 certutil 的话中文 Windows 输出是 GBK，
  // 用 utf8.decoder 解码会抛 FormatException（踩过一次）。
  final bytes = await f.readAsBytes();
  return sha256.convert(bytes).toString();
}
