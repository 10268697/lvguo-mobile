import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 红果官方 53 枚评论/弹幕表情映射（与 lvguo-web / TV 端同一套资源）
const Map<String, int> kHongguoEmojiMap = {
  '微笑': 1,
  '偷笑': 2,
  '笑': 3,
  '什么': 4,
  '害羞': 5,
  '爱慕': 6,
  '飞吻': 7,
  '奸笑': 8,
  '尬笑': 9,
  '思考': 10,
  '撇嘴': 11,
  '做鬼脸': 12,
  '酷': 13,
  '翻白眼': 14,
  '惊呆': 15,
  '震惊': 16,
  '送心': 17,
  '委屈': 18,
  '快哭了': 19,
  '笑哭': 20,
  '哭': 21,
  '大笑': 22,
  '舔屏': 23,
  '怒': 24,
  '捂脸': 25,
  '吐': 26,
  '恐惧': 27,
  '抓狂': 28,
  '敬礼': 29,
  '石化': 30,
  'OK': 31,
  '赞': 32,
  '爱心': 33,
  '伤心': 34,
  'KISS': 35,
  '懂了': 36,
  '探究': 37,
  '重拳出击': 38,
  '吃瓜': 39,
  '盯': 40,
  '你细品': 41,
  '赶稿中': 42,
  '注意': 43,
  '饱了': 44,
  '码住': 45,
  '学会了': 46,
  '顶帖': 47,
  '求爆更': 48,
  '求关注': 49,
  '爽': 50,
  '鼓掌': 51,
  '没看够': 52,
  '送花': 53,
};

final List<String> kHongguoEmojiNames = kHongguoEmojiMap.keys.toList(growable: false);

/// 快捷表情条（高频常用）
const List<String> kQuickEmojiNames = [
  '笑哭',
  '爽',
  '没看够',
  '送花',
  '鼓掌',
  '偷笑',
  '求爆更',
  '爱慕',
  '震惊',
  '赞',
];

final RegExp _emojiTokenRe = RegExp(r'\[([^\[\]\r\n]{1,8})\]');

String? hongguoEmojiAsset(String name) {
  final n = kHongguoEmojiMap[name];
  return n == null ? null : 'assets/emoji/e$n.webp';
}

/// 将包含 `[笑哭]` / `[送花]` 等短码的文本转为带内联表情图的 TextSpan
TextSpan buildEmojiTextSpan(
  String text, {
  required TextStyle style,
  double? emojiSize,
  List<InlineSpan>? prefix,
}) {
  final size = emojiSize ?? ((style.fontSize ?? 14) * 1.32);
  final spans = <InlineSpan>[if (prefix != null) ...prefix];
  int last = 0;
  for (final m in _emojiTokenRe.allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start), style: style));
    }
    final name = m.group(1) ?? '';
    final asset = hongguoEmojiAsset(name);
    if (asset != null) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: Image.asset(
              asset,
              width: size,
              height: size,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
      );
    } else {
      spans.add(TextSpan(text: m.group(0), style: style));
    }
    last = m.end;
  }
  if (last < text.length) {
    spans.add(TextSpan(text: text.substring(last), style: style));
  }
  return TextSpan(children: spans, style: style);
}

class EmojiSegment {
  final bool isEmoji;
  final String text;
  const EmojiSegment.text(this.text) : isEmoji = false;
  const EmojiSegment.emoji(this.text) : isEmoji = true;
}

List<EmojiSegment> parseEmojiSegments(String text) {
  final out = <EmojiSegment>[];
  int last = 0;
  for (final m in _emojiTokenRe.allMatches(text)) {
    if (m.start > last) {
      out.add(EmojiSegment.text(text.substring(last, m.start)));
    }
    final name = m.group(1) ?? '';
    if (kHongguoEmojiMap.containsKey(name)) {
      out.add(EmojiSegment.emoji(name));
    } else {
      out.add(EmojiSegment.text(m.group(0) ?? ''));
    }
    last = m.end;
  }
  if (last < text.length) {
    out.add(EmojiSegment.text(text.substring(last)));
  }
  return out;
}

/// 供 Canvas 弹幕引擎使用的 ui.Image 表情缓存
class EmojiCanvasCache {
  EmojiCanvasCache._();
  static final EmojiCanvasCache instance = EmojiCanvasCache._();

  final Map<String, ui.Image> _images = {};
  final Set<String> _loading = {};

  ui.Image? getOrLoad(String name, VoidCallback onLoaded) {
    final hit = _images[name];
    if (hit != null) return hit;
    if (_loading.contains(name)) return null;
    final asset = hongguoEmojiAsset(name);
    if (asset == null) return null;
    _loading.add(name);
    _decode(name, asset, onLoaded);
    return null;
  }

  Future<void> _decode(String name, String asset, VoidCallback onLoaded) async {
    try {
      final data = await rootBundle.load(asset);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(),
        targetWidth: 48,
        targetHeight: 48,
      );
      final frame = await codec.getNextFrame();
      _images[name] = frame.image;
      onLoaded();
    } catch (_) {
    } finally {
      _loading.remove(name);
    }
  }
}
