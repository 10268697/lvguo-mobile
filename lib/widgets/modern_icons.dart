import 'dart:math' as math;
import 'package:flutter/material.dart';

enum ModernIconType {
  speed,
  danmakuSettings,
  sleepTimer,
  cleanScreen,
  download,
  settings,
  moreDots,
  navHome,
  navFeed,
  navRank,
  navBrowse,
  navMe,
}

/// 现代极简细线条矢量图标（类 SF Symbols / Lucide 风格，1.7px 圆角描边）
class ModernIcon extends StatelessWidget {
  final ModernIconType type;
  final double size;
  final Color color;
  final double strokeWidth;
  final bool active;

  const ModernIcon(
    this.type, {
    super.key,
    this.size = 20,
    this.color = Colors.white,
    this.strokeWidth = 1.75,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ModernIconPainter(
          type: type,
          color: color,
          strokeWidth: strokeWidth,
          active: active,
        ),
      ),
    );
  }
}

class _ModernIconPainter extends CustomPainter {
  final ModernIconType type;
  final Color color;
  final double strokeWidth;
  final bool active;

  _ModernIconPainter({
    required this.type,
    required this.color,
    required this.strokeWidth,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (type) {
      case ModernIconType.speed:
        // 极简现代仪表盘：开放弧 + 指向右上方的指针 + 圆心点
        final rect = Rect.fromCircle(center: Offset(12 * s, 13 * s), radius: 8.5 * s);
        canvas.drawArc(rect, math.pi * 0.82, math.pi * 1.36, false, stroke);
        canvas.drawLine(Offset(12 * s, 13 * s), Offset(16.6 * s, 8.8 * s), stroke);
        canvas.drawCircle(Offset(12 * s, 13 * s), 1.6 * s, fill);
        break;

      case ModernIconType.danmakuSettings:
        // 极简弹幕调节图标：三条现代轨道滑块（上中下带圆点，清晰代表弹幕参数调节）
        canvas.drawLine(Offset(4 * s, 6.5 * s), Offset(20 * s, 6.5 * s), stroke);
        canvas.drawLine(Offset(4 * s, 12 * s), Offset(20 * s, 12 * s), stroke);
        canvas.drawLine(Offset(4 * s, 17.5 * s), Offset(20 * s, 17.5 * s), stroke);
        final dotBg = Paint()
          ..color = const Color(0xFF1A1D21)
          ..style = PaintingStyle.fill;
        for (final pt in [Offset(9 * s, 6.5 * s), Offset(15.5 * s, 12 * s), Offset(10.5 * s, 17.5 * s)]) {
          canvas.drawCircle(pt, 2.5 * s, dotBg);
          canvas.drawCircle(pt, 2.2 * s, stroke);
        }
        break;

      case ModernIconType.sleepTimer:
        // 现代睡眠定时图标：轻盈弦月 + 右上小星/刻度
        final path = Path()
          ..moveTo(19.5 * s, 14.5 * s)
          ..arcToPoint(
            Offset(9.5 * s, 4.5 * s),
            radius: Radius.circular(7.2 * s),
            clockwise: true,
          )
          ..arcToPoint(
            Offset(19.5 * s, 14.5 * s),
            radius: Radius.circular(8.8 * s),
            largeArc: true,
            clockwise: false,
          );
        canvas.drawPath(path, stroke);
        canvas.drawCircle(Offset(17.5 * s, 6.5 * s), 1.1 * s, fill);
        break;

      case ModernIconType.cleanScreen:
        // 极简四角清屏取景框（干净无多余修饰）
        final r = 3.2 * s;
        // Top-left
        canvas.drawPath(
          Path()
            ..moveTo(4 * s, 9 * s)
            ..lineTo(4 * s, 4 * s + r)
            ..quadraticBezierTo(4 * s, 4 * s, 4 * s + r, 4 * s)
            ..lineTo(9 * s, 4 * s),
          stroke,
        );
        // Top-right
        canvas.drawPath(
          Path()
            ..moveTo(15 * s, 4 * s)
            ..lineTo(20 * s - r, 4 * s)
            ..quadraticBezierTo(20 * s, 4 * s, 20 * s, 4 * s + r)
            ..lineTo(20 * s, 9 * s),
          stroke,
        );
        // Bottom-left
        canvas.drawPath(
          Path()
            ..moveTo(4 * s, 15 * s)
            ..lineTo(4 * s, 20 * s - r)
            ..quadraticBezierTo(4 * s, 20 * s, 4 * s + r, 20 * s)
            ..lineTo(9 * s, 20 * s),
          stroke,
        );
        // Bottom-right
        canvas.drawPath(
          Path()
            ..moveTo(15 * s, 20 * s)
            ..lineTo(20 * s - r, 20 * s)
            ..quadraticBezierTo(20 * s, 20 * s, 20 * s, 20 * s - r)
            ..lineTo(20 * s, 15 * s),
          stroke,
        );
        break;

      case ModernIconType.download:
        // 现代下载托盘图标：细箭杆 + 轻盈 U 型托盘
        canvas.drawLine(Offset(12 * s, 4 * s), Offset(12 * s, 14.8 * s), stroke);
        canvas.drawPath(
          Path()
            ..moveTo(8.2 * s, 11.4 * s)
            ..lineTo(12 * s, 15.2 * s)
            ..lineTo(15.8 * s, 11.4 * s),
          stroke,
        );
        canvas.drawPath(
          Path()
            ..moveTo(4.5 * s, 15.5 * s)
            ..lineTo(4.5 * s, 17.5 * s)
            ..quadraticBezierTo(4.5 * s, 19.8 * s, 6.8 * s, 19.8 * s)
            ..lineTo(17.2 * s, 19.8 * s)
            ..quadraticBezierTo(19.5 * s, 19.8 * s, 19.5 * s, 17.5 * s)
            ..lineTo(19.5 * s, 15.5 * s),
          stroke,
        );
        break;

      case ModernIconType.settings:
        // 现代设置图标：精致六瓣/双环极简齿轮
        canvas.drawCircle(Offset(12 * s, 12 * s), 3.1 * s, stroke);
        final outerR = 7.4 * s;
        canvas.drawCircle(Offset(12 * s, 12 * s), outerR, stroke);
        for (int i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          canvas.drawLine(
            Offset(12 * s + math.cos(a) * outerR, 12 * s + math.sin(a) * outerR),
            Offset(12 * s + math.cos(a) * (outerR + 2.0 * s), 12 * s + math.sin(a) * (outerR + 2.0 * s)),
            stroke,
          );
        }
        break;

      case ModernIconType.moreDots:
        for (final x in [5.5, 12.0, 18.5]) {
          canvas.drawCircle(Offset(x * s, 12 * s), 1.65 * s, fill);
        }
        break;

      case ModernIconType.navHome:
        // 现代圆润拱顶首页图标（选中时柔和双色调填充 + 底部小门弧）
        final homePath = Path()
          ..moveTo(4.2 * s, 10.6 * s)
          ..quadraticBezierTo(4.2 * s, 9.2 * s, 5.4 * s, 8.2 * s)
          ..lineTo(10.8 * s, 4.0 * s)
          ..quadraticBezierTo(12 * s, 3.1 * s, 13.2 * s, 4.0 * s)
          ..lineTo(18.6 * s, 8.2 * s)
          ..quadraticBezierTo(19.8 * s, 9.2 * s, 19.8 * s, 10.6 * s)
          ..lineTo(19.8 * s, 17.6 * s)
          ..quadraticBezierTo(19.8 * s, 19.8 * s, 17.6 * s, 19.8 * s)
          ..lineTo(6.4 * s, 19.8 * s)
          ..quadraticBezierTo(4.2 * s, 19.8 * s, 4.2 * s, 17.6 * s)
          ..close();
        if (active) {
          canvas.drawPath(homePath, Paint()..color = color.withValues(alpha: 0.22));
        }
        canvas.drawPath(homePath, stroke);
        // 底部极简横弧门柱
        canvas.drawLine(Offset(9.6 * s, 15.6 * s), Offset(14.4 * s, 15.6 * s), stroke);
        break;

      case ModernIconType.navFeed:
        // 现代竖屏短剧/Reel 播放卡片图标
        final card = RRect.fromRectAndRadius(
          Rect.fromLTWH(5.2 * s, 3.8 * s, 13.6 * s, 16.4 * s),
          Radius.circular(4.2 * s),
        );
        if (active) {
          canvas.drawRRect(card, Paint()..color = color.withValues(alpha: 0.22));
        }
        canvas.drawRRect(card, stroke);
        // 居中圆润播放三角
        final play = Path()
          ..moveTo(10.2 * s, 9.2 * s)
          ..lineTo(15.2 * s, 12.0 * s)
          ..lineTo(10.2 * s, 14.8 * s)
          ..close();
        if (active) {
          canvas.drawPath(play, fill);
        } else {
          canvas.drawPath(play, stroke);
        }
        break;

      case ModernIconType.navRank:
        // 现代榜单柱状跃升图标（三根圆角不等高阶梯柱）
        final bars = [
          Rect.fromLTWH(4.6 * s, 11.5 * s, 3.6 * s, 7.8 * s),
          Rect.fromLTWH(10.2 * s, 4.8 * s, 3.6 * s, 14.5 * s),
          Rect.fromLTWH(15.8 * s, 8.6 * s, 3.6 * s, 10.7 * s),
        ];
        for (int i = 0; i < bars.length; i++) {
          final rr = RRect.fromRectAndRadius(bars[i], Radius.circular(1.8 * s));
          if (active) {
            canvas.drawRRect(
              rr,
              Paint()..color = color.withValues(alpha: i == 1 ? 0.92 : 0.28),
            );
          }
          canvas.drawRRect(rr, stroke);
        }
        break;

      case ModernIconType.navBrowse:
        // 现代 Bento 四宫格分类图标（右上角菱形跃动方格）
        final tl = RRect.fromRectAndRadius(Rect.fromLTWH(4.2 * s, 4.2 * s, 6.4 * s, 6.4 * s), Radius.circular(2.1 * s));
        final bl = RRect.fromRectAndRadius(Rect.fromLTWH(4.2 * s, 13.4 * s, 6.4 * s, 6.4 * s), Radius.circular(2.1 * s));
        final br = RRect.fromRectAndRadius(Rect.fromLTWH(13.4 * s, 13.4 * s, 6.4 * s, 6.4 * s), Radius.circular(2.1 * s));
        for (final r in [tl, bl, br]) {
          if (active) canvas.drawRRect(r, Paint()..color = color.withValues(alpha: 0.22));
          canvas.drawRRect(r, stroke);
        }
        canvas.save();
        canvas.translate(16.6 * s, 7.4 * s);
        canvas.rotate(math.pi / 4);
        final tr = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: 5.6 * s, height: 5.6 * s),
          Radius.circular(1.7 * s),
        );
        if (active) canvas.drawRRect(tr, fill);
        canvas.drawRRect(tr, stroke);
        canvas.restore();
        break;

      case ModernIconType.navMe:
        // 现代极简个人头像轮廓（圆头 + 悬浮弧肩）
        if (active) {
          canvas.drawCircle(Offset(12 * s, 8.2 * s), 3.4 * s, Paint()..color = color.withValues(alpha: 0.24));
        }
        canvas.drawCircle(Offset(12 * s, 8.2 * s), 3.4 * s, stroke);
        final shoulder = Path()
          ..moveTo(5.2 * s, 19.4 * s)
          ..cubicTo(5.6 * s, 15.0 * s, 8.6 * s, 13.8 * s, 12 * s, 13.8 * s)
          ..cubicTo(15.4 * s, 13.8 * s, 18.4 * s, 15.0 * s, 18.8 * s, 19.4 * s);
        if (active) {
          final closed = Path.from(shoulder)..close();
          canvas.drawPath(closed, Paint()..color = color.withValues(alpha: 0.22));
        }
        canvas.drawPath(shoulder, stroke);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _ModernIconPainter old) {
    return old.type != type || old.color != color || old.strokeWidth != strokeWidth || old.active != active;
  }
}
