import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../core/app_state.dart';
import '../core/emoji.dart';
import '../core/theme.dart';
import 'glass.dart';

class DanmakuItem {
  final String id;
  final String text;
  final int offsetMs;
  final Color color;
  final bool isMine;

  DanmakuItem({
    required this.id,
    required this.text,
    required this.offsetMs,
    this.color = Colors.white,
    this.isMine = false,
  });

  static DanmakuItem fromMap(Map<String, dynamic> m, int idx) {
    final rawColor = (m['color'] ?? '').toString().replaceAll('#', '');
    Color col = Colors.white;
    if (rawColor.length == 6) {
      final parsed = int.tryParse('FF$rawColor', radix: 16);
      if (parsed != null) col = Color(parsed);
    }
    final ms = (m['offsetMs'] is num)
        ? (m['offsetMs'] as num).toInt()
        : ((m['offset'] is num) ? ((m['offset'] as num) * 1000).toInt() : idx * 1200);
    return DanmakuItem(
      id: (m['id'] ?? m['commentId'] ?? '$idx').toString(),
      text: (m['text'] ?? m['content'] ?? '').toString(),
      offsetMs: ms,
      color: col,
      isMine: m['isMine'] == true,
    );
  }
}

class _MeasuredPiece {
  final bool isEmoji;
  final String? emojiName;
  final TextPainter? tp;
  final double width;
  final double height;

  _MeasuredPiece.text(this.tp)
      : isEmoji = false,
        emojiName = null,
        width = tp!.width,
        height = tp.height;

  _MeasuredPiece.emoji(this.emojiName, double size)
      : isEmoji = true,
        tp = null,
        width = size + 3,
        height = size;
}

class _LiveBullet {
  final DanmakuItem item;
  List<_MeasuredPiece> pieces;
  double totalWidth;
  final int lane;
  double speedPxPerSec;
  double x;

  _LiveBullet({
    required this.item,
    required this.pieces,
    required this.totalWidth,
    required this.lane,
    required this.speedPxPerSec,
    required this.x,
  });
}

/// 高帧率 60/120fps 真实发射队列 Canvas 弹幕引擎（对齐 lvguo-web）：
/// - 所有弹幕严格从屏幕右边缘入场（x = screenWidth），绝不在画面中间凭空闪现
/// - 独立 VSync Ticker 平滑推进 + 物理防追尾轨道分配
/// - 原生支持红果 53 枚官方 [表情名] 矢量/位图混排
class DanmakuLayer extends StatefulWidget {
  final List<DanmakuItem> items;
  final int positionMs;
  final bool isPlaying;
  final double playbackSpeed;
  final DanmakuSettings settings;

  const DanmakuLayer({
    super.key,
    required this.items,
    required this.positionMs,
    required this.settings,
    this.isPlaying = true,
    this.playbackSpeed = 1.0,
  });

  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

class _DanmakuLayerState extends State<DanmakuLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);
  Duration _lastElapsed = Duration.zero;

  List<DanmakuItem> _sorted = const [];
  final List<_LiveBullet> _live = [];
  final Set<String> _emittedMine = {};
  int _cursor = 0;
  double _clockMs = 0;
  double _viewportW = 0;
  double _viewportH = 0;
  int _lanes = 6;

  static const _durationsMs = [9800, 7400, 5600, 4200];
  static const _maxVisible = [8, 16, 28, 56];
  static const _areaFrac = [0.25, 0.50, 0.75, 0.92];

  /// 按区域档位计算「弹幕区高度 + 可用轨道数」。
  /// 4 = 1行、5 = 2行：固定轨道数，不再受屏幕高度比例影响；
  /// 0~3 沿用原来的 1/4 屏、半屏、3/4 屏、全屏比例。
  static (int, double) areaLayout(double viewportH, double fontSize, int areaLevel) {
    final laneH = fontSize * 1.54;
    // 行模式额外留 3px，避免描边阴影被 ClipRect 切掉
    if (areaLevel == 4) return (1, laneH + 3);
    if (areaLevel == 5) return (2, laneH * 2 + 3);
    final frac = _areaFrac[areaLevel.clamp(0, 3)];
    final h = viewportH * frac;
    return ((h / laneH).floor().clamp(2, 16).toInt(), h);
  }

  @override
  void initState() {
    super.initState();
    _clockMs = widget.positionMs.toDouble();
    _rebuildSorted(resetLive: true);
    _ticker = createTicker(_onTick);
    if (widget.isPlaying && widget.settings.enabled) {
      _ticker.start();
    }
  }

  int _lowerBound(double ms) {
    int lo = 0, hi = _sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_sorted[mid].offsetMs < ms) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  void _rebuildSorted({required bool resetLive}) {
    if (widget.items.isEmpty) {
      _sorted = const [];
      _live.clear();
      _cursor = 0;
      return;
    }
    final prevLen = _sorted.length;
    _sorted = List<DanmakuItem>.from(widget.items)
      ..sort((a, b) => a.offsetMs.compareTo(b.offsetMs));

    if (resetLive || prevLen == 0) {
      _live.clear();
      // 跳过已过去的历史弹幕，保证只从当前时间点之后由屏幕右侧平滑入场
      _cursor = _lowerBound(_clockMs);
    } else {
      // 用户刚发送的新弹幕（isMine）：立即从右边缘发射
      for (final dm in _sorted) {
        if (dm.isMine && !_emittedMine.contains(dm.id)) {
          _emittedMine.add(dm.id);
          _trySpawn(dm, force: true);
        }
      }
      _cursor = _lowerBound(_clockMs);
    }
  }

  @override
  void didUpdateWidget(covariant DanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final itemsChanged = !identical(oldWidget.items, widget.items);
    if (itemsChanged) {
      // 判断是否为切换集数（首条 id 变化或长度骤变）还是新增一条用户弹幕
      final sameEpisode = oldWidget.items.isNotEmpty &&
          widget.items.isNotEmpty &&
          oldWidget.items.first.id == widget.items.first.id &&
          widget.items.length >= oldWidget.items.length;
      _rebuildSorted(resetLive: !sameEpisode);
    }

    // 调节字号/速度/区域时，直接原地更新屏幕现有弹幕，绝不清空重来！
    if ((oldWidget.settings.fontSize - widget.settings.fontSize).abs() > 0.05) {
      _remeasureLive();
      _paintTick.value++;
    }
    if (oldWidget.settings.speedLevel != widget.settings.speedLevel) {
      final durSec = _durationsMs[widget.settings.speedLevel.clamp(0, 3)] / 1000.0;
      for (final b in _live) {
        if (_viewportW > 0) {
          b.speedPxPerSec = (_viewportW + b.totalWidth) / durSec;
        }
      }
      _paintTick.value++;
    }
    if (oldWidget.settings.areaLevel != widget.settings.areaLevel) {
      final (maxLanes, _) = areaLayout(_viewportH, widget.settings.fontSize, widget.settings.areaLevel);
      _live.removeWhere((b) => b.lane >= maxLanes);
      _paintTick.value++;
    }
    if ((oldWidget.settings.opacity - widget.settings.opacity).abs() > 0.01) {
      _paintTick.value++;
    }

    if (!widget.settings.enabled) {
      _live.clear();
    }

    final drift = widget.positionMs - _clockMs;
    if (drift.abs() > 650) {
      // 拖动进度条 / 切集 / 缓冲大跳变：清空屏幕上旧弹幕，从新时间点右侧平滑入场
      _clockMs = widget.positionMs.toDouble();
      _live.clear();
      _cursor = _lowerBound(_clockMs);
      _paintTick.value++;
    } else if (widget.isPlaying && drift.abs() > 140) {
      // 温和纠偏，不清空不跳帧
      _clockMs += drift * 0.22;
    } else if (!widget.isPlaying && drift.abs() > 40) {
      _clockMs = widget.positionMs.toDouble();
    }

    final shouldRun = widget.isPlaying && widget.settings.enabled;
    if (shouldRun && !_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (_lastElapsed == Duration.zero) {
      _lastElapsed = elapsed;
      return;
    }
    final dtSec = (elapsed - _lastElapsed).inMicroseconds / 1000000.0;
    _lastElapsed = elapsed;
    if (dtSec <= 0 || dtSec > 0.25) return;

    final spd = widget.playbackSpeed.clamp(0.5, 2.5);
    _clockMs += dtSec * 1000.0 * spd;

    // 1. 推进现有活跃弹幕
    for (int i = _live.length - 1; i >= 0; i--) {
      final b = _live[i];
      b.x -= b.speedPxPerSec * dtSec * spd;
      if (b.x + b.totalWidth < -24) {
        _live.removeAt(i);
      }
    }

    // 2. 发射到点的新弹幕（严格从 x = _viewportW 右边缘进入）
    if (_viewportW > 0 && _sorted.isNotEmpty) {
      final cap = _maxVisible[widget.settings.densityLevel.clamp(0, 3)];
      int spawnedThisFrame = 0;
      while (_cursor < _sorted.length && _sorted[_cursor].offsetMs <= _clockMs) {
        final dm = _sorted[_cursor++];
        // 如果因暂停/卡顿积压了超过 1.2 秒的旧弹幕，直接丢弃，不堆叠爆发
        if (_clockMs - dm.offsetMs > 1200 && !dm.isMine) continue;
        if (dm.isMine && _emittedMine.contains(dm.id)) continue;
        if (_live.length >= cap && !dm.isMine) continue;
        if (spawnedThisFrame >= 3 && !dm.isMine) continue;
        if (_trySpawn(dm, force: dm.isMine)) {
          spawnedThisFrame++;
        }
      }
    }

    if (_live.isNotEmpty || _paintTick.value == 0) {
      _paintTick.value++;
    }
  }

  void _remeasureLive() {
    final fontSize = widget.settings.fontSize;
    final durSec = _durationsMs[widget.settings.speedLevel.clamp(0, 3)] / 1000.0;
    for (final b in _live) {
      final pieces = _measurePieces(b.item, fontSize);
      double totalW = 0;
      for (final p in pieces) {
        totalW += p.width;
      }
      if (b.item.isMine) totalW += 16;
      b.pieces = pieces;
      b.totalWidth = totalW;
      if (_viewportW > 0) {
        b.speedPxPerSec = (_viewportW + totalW) / durSec;
      }
    }
  }

  List<_MeasuredPiece> _measurePieces(DanmakuItem dm, double fontSize) {
    final segs = parseEmojiSegments(dm.text);
    final emoSize = fontSize * 1.24;
    final style = TextStyle(
      color: dm.color,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.15,
      shadows: const [
        Shadow(color: Color(0xCC000000), blurRadius: 2.5, offset: Offset(0, 1)),
      ],
    );
    final pieces = <_MeasuredPiece>[];
    for (final s in segs) {
      if (s.isEmoji) {
        // 触发异步解码，解码完成后自动重绘
        EmojiCanvasCache.instance.getOrLoad(s.text, () {
          if (mounted) _paintTick.value++;
        });
        pieces.add(_MeasuredPiece.emoji(s.text, emoSize));
      } else if (s.text.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: s.text, style: style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout();
        pieces.add(_MeasuredPiece.text(tp));
      }
    }
    return pieces;
  }

  bool _trySpawn(DanmakuItem dm, {bool force = false}) {
    if (_viewportW <= 0) return false;
    final fontSize = widget.settings.fontSize;
    final pieces = _measurePieces(dm, fontSize);
    if (pieces.isEmpty) return false;

    double totalW = 0;
    for (final p in pieces) {
      totalW += p.width;
    }
    if (dm.isMine) totalW += 16;

    final durSec = _durationsMs[widget.settings.speedLevel.clamp(0, 3)] / 1000.0;
    final speed = (_viewportW + totalW) / durSec;

    // 寻找一条尾部已完全进入屏幕且不会被追尾的轨道
    final lanes = math.max(1, _lanes);
    int chosenLane = -1;
    double bestRightMost = double.infinity;

    for (int l = 0; l < lanes; l++) {
      _LiveBullet? last;
      for (final b in _live) {
        if (b.lane == l) {
          if (last == null || b.x + b.totalWidth > last.x + last.totalWidth) {
            last = b;
          }
        }
      }
      if (last == null) {
        chosenLane = l;
        break;
      }
      final tailX = last.x + last.totalWidth;
      if (tailX < _viewportW - 26) {
        // 追尾检查：前车剩余出屏时间 <= 后车到达左边缘时间
        final prevRemain = (last.x + last.totalWidth) / math.max(1.0, last.speedPxPerSec);
        final nextArrive = _viewportW / math.max(1.0, speed);
        if (prevRemain <= nextArrive + 0.15) {
          chosenLane = l;
          break;
        }
      }
      if (tailX < bestRightMost) {
        bestRightMost = tailX;
        if (force) chosenLane = l;
      }
    }

    if (chosenLane < 0) return false;

    _live.add(
      _LiveBullet(
        item: dm,
        pieces: pieces,
        totalWidth: totalW,
        lane: chosenLane,
        speedPxPerSec: speed,
        x: _viewportW + 4, // 严格从屏幕右边缘外部进入！
      ),
    );
    return true;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _paintTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.settings.enabled) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final laneH = widget.settings.fontSize * 1.54;
            final (areaLanes, areaH) = areaLayout(
              constraints.maxHeight,
              widget.settings.fontSize,
              widget.settings.areaLevel,
            );
            _viewportW = w;
            _viewportH = constraints.maxHeight;
            _lanes = areaLanes.clamp(1, 16).toInt();

            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: w,
                height: areaH,
                child: ClipRect(
                  child: CustomPaint(
                    painter: _DanmakuPainter(
                      repaint: _paintTick,
                      live: _live,
                      laneH: laneH,
                      fontSize: widget.settings.fontSize,
                      opacity: widget.settings.opacity,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  final List<_LiveBullet> live;
  final double laneH;
  final double fontSize;
  final double opacity;

  _DanmakuPainter({
    required super.repaint,
    required this.live,
    required this.laneH,
    required this.fontSize,
    required this.opacity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (live.isEmpty || size.width <= 0 || size.height <= 0) return;

    final useLayer = opacity < 0.99;
    if (useLayer) {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.1, 1.0)),
      );
    }

    final imgPaint = Paint()..filterQuality = FilterQuality.medium;

    for (final b in live) {
      if (b.x > size.width + 8 || b.x + b.totalWidth < -16) continue;
      final y = b.lane * laneH + 4;
      double curX = b.x;

      if (b.item.isMine) {
        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(curX - 6, y - 2, b.totalWidth + 2, fontSize * 1.38),
          const Radius.circular(12),
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = const Color(0xFF000000).withValues(alpha: 0.35)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = const Color(0xFFA6E86A)
            ..strokeWidth = 1.2
            ..style = PaintingStyle.stroke,
        );
        curX += 2;
      }

      for (final p in b.pieces) {
        if (p.isEmoji && p.emojiName != null) {
          final img = EmojiCanvasCache.instance.getOrLoad(p.emojiName!, () {});
          if (img != null) {
            final dst = Rect.fromLTWH(curX + 1.5, y - 1, p.height, p.height);
            final src = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
            canvas.drawImageRect(img, src, dst, imgPaint);
          }
          curX += p.width;
        } else if (p.tp != null) {
          p.tp!.paint(canvas, Offset(curX, y));
          curX += p.width;
        }
      }
    }

    if (useLayer) {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter old) {
    return old.laneH != laneH || old.opacity != opacity || old.fontSize != fontSize;
  }
}

/// 100% 稳定渲染的自定义「弹」字开关图标
class DanmakuBadgeIcon extends StatelessWidget {
  final bool enabled;
  final double size;
  final Color color;

  const DanmakuBadgeIcon({
    super.key,
    required this.enabled,
    this.size = 22,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: size,
            height: size * 0.86,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 0.24),
              border: Border.all(color: color, width: 1.5),
            ),
            child: Text(
              '弹',
              style: TextStyle(
                color: color,
                fontSize: size * 0.50,
                fontWeight: FontWeight.w800,
                height: 1.0,
              ),
            ),
          ),
          if (!enabled)
            Transform.rotate(
              angle: -0.78,
              child: Container(
                width: size * 1.08,
                height: 1.8,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 带齿轮/调节语义的「弹幕设置」图标，一眼区分于普通弹幕开关
class DanmakuSettingsBadgeIcon extends StatelessWidget {
  final double size;
  final Color color;
  const DanmakuSettingsBadgeIcon({super.key, this.size = 20, this.color = Colors.white});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 6,
      height: size + 4,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 2,
            child: DanmakuBadgeIcon(enabled: true, size: size, color: color),
          ),
          Positioned(
            right: -1,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: const BoxDecoration(
                color: Color(0xFF1C1C1E),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.settings_rounded, size: 10, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showDanmakuSettingsSheet(BuildContext context, {bool darkOverride = true}) {
  return showGlassSheet(
    context: context,
    barrierColor: Colors.black26,
    isScrollControlled: false,
    builder: (ctx) => _DanmakuSettingsSheet(darkOverride: darkOverride),
  );
}

class _DanmakuSettingsSheet extends StatelessWidget {
  final bool darkOverride;
  const _DanmakuSettingsSheet({this.darkOverride = true});

  @override
  Widget build(BuildContext context) {
    final c = darkOverride ? LvguoColors.dark : LvguoColors.of(context);
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance.danmaku;
        return LiquidSheet(
          darkOverride: darkOverride,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text('弹幕设置', style: TextStyle(color: c.t1, fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: () => AppState.instance.setDanmaku(const DanmakuSettings()),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text('恢复默认', style: TextStyle(color: c.t2, fontSize: 11)),
                      ),
                    ),
                    const Spacer(),
                    Transform.scale(
                      scale: 0.82,
                      child: Switch(
                        value: s.enabled,
                        activeThumbColor: c.accent,
                        onChanged: (v) => AppState.instance.setDanmaku(s.copyWith(enabled: v)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _sliderRow(
                  c,
                  '字号',
                  '${s.fontSize.round()}',
                  s.fontSize,
                  12,
                  22,
                  (v) => AppState.instance.setDanmaku(s.copyWith(fontSize: v)),
                ),
                _sliderRow(
                  c,
                  '透明度',
                  '${(s.opacity * 100).round()}%',
                  s.opacity,
                  0.3,
                  1.0,
                  (v) => AppState.instance.setDanmaku(s.copyWith(opacity: v)),
                ),
                const SizedBox(height: 6),
                _segRow(
                  c,
                  '速度',
                  const ['慢', '适中', '快', '极快'],
                  s.speedLevel,
                  (i) => AppState.instance.setDanmaku(s.copyWith(speedLevel: i)),
                ),
                const SizedBox(height: 8),
                _segRow(
                  c,
                  '密度',
                  const ['少', '正常', '多', '不限'],
                  s.densityLevel,
                  (i) => AppState.instance.setDanmaku(s.copyWith(densityLevel: i)),
                ),
                const SizedBox(height: 8),
                _segRow(
                  c,
                  '区域',
                  DanmakuSettings.areaLabels,
                  s.areaLevel,
                  (i) => AppState.instance.setDanmaku(s.copyWith(areaLevel: i)),
                  values: DanmakuSettings.areaValues,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sliderRow(
    LvguoColors c,
    String label,
    String val,
    double v,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(width: 48, child: Text(label, style: TextStyle(color: c.t2, fontSize: 12))),
        Expanded(
          child: SliderTheme(
            data: const SliderThemeData(
              trackHeight: 2.5,
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              activeColor: c.accent,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(val, textAlign: TextAlign.right, style: TextStyle(color: c.t1, fontSize: 11.5, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _segRow(
    LvguoColors c,
    String label,
    List<String> labels,
    int current,
    ValueChanged<int> onPick, {
    List<int>? values,
  }) {
    return Row(
      children: [
        SizedBox(width: 48, child: Text(label, style: TextStyle(color: c.t2, fontSize: 12))),
        Expanded(
          child: Row(
            children: List.generate(labels.length, (i) {
              final value = (values != null && i < values.length) ? values[i] : i;
              final on = value == current;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 6),
                  child: GestureDetector(
                    onTap: () => onPick(value),
                    child: Container(
                      height: 28,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: on ? c.accent : c.fill2,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          style: TextStyle(
                            color: on ? c.accentInk : c.t1,
                            fontSize: 11.5,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}
