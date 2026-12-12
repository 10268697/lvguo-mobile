import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../core/format.dart';
import '../core/native_bridge.dart';
import '../core/theme.dart';

/// 氛围光晕液态画布背景：让上层液态玻璃拥有真实的透光、折射与层次感
class LiquidBackground extends StatelessWidget {
  final Widget child;
  const LiquidBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: c.bg),
                Positioned(
                  top: -110,
                  left: -80,
                  child: Container(
                    width: 340,
                    height: 340,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [c.ambientOrb1, c.ambientOrb1.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 90,
                  right: -100,
                  child: Container(
                    width: 300,
                    height: 300,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [c.ambientOrb2, c.ambientOrb2.withValues(alpha: 0)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// 基于 liquid_glass_widgets 原生 GlassContainer 的液态玻璃封装（零自定义假玻璃盒子）
class LiquidGlass extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final Color? color;
  final bool showBorder;
  final bool darkOverride;
  final List<BoxShadow>? boxShadow;
  final double refraction;
  final bool clear;
  final bool useBlur;

  const LiquidGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.padding,
    this.blur = 14,
    this.color,
    this.showBorder = true,
    this.darkOverride = false,
    this.boxShadow,
    this.refraction = 0.0,
    this.clear = false,
    this.useBlur = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isDark = darkOverride || c.isDark;
    final r = borderRadius.topLeft.x;
    final glassColor = color ??
        (isDark
            ? Colors.white.withValues(alpha: clear ? 0.10 : 0.14)
            : Colors.white.withValues(alpha: clear ? 0.42 : 0.58));

    return lgw.GlassContainer(
      useOwnLayer: true,
      quality: lgw.GlassQuality.premium,
      padding: padding,
      shape: lgw.LiquidRoundedSuperellipse(borderRadius: r),
      settings: lgw.LiquidGlassSettings(
        thickness: clear ? 18 : 26,
        blur: blur.clamp(6.0, 22.0),
        glassColor: glassColor,
        lightIntensity: isDark ? 1.15 : 1.35,
        ambientStrength: isDark ? 0.45 : 0.55,
      ),
      child: child,
    );
  }
}

/// 全局提示：Android 普通提示直接走系统原生 Toast（完全跟随当前手机系统样式）；
/// 仅带可点击操作按钮（action）或非 Android 平台时回退为轻量 SnackBar
void showLvguoToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 2),
  EdgeInsetsGeometry? margin,
  SnackBarAction? action,
}) {
  if (message.trim().isEmpty) return;
  if (Platform.isAndroid && action == null) {
    NativeBridge.showToast(message, isLong: duration.inMilliseconds >= 3000);
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: duration,
      margin: margin,
      action: action,
      content: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.asset(
              'assets/images/logo.png',
              width: 20,
              height: 20,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
}

/// 顶部渐进毛玻璃栏（仅使用 liquid_glass_widgets 原生单 Pass GPU ProgressiveBlur）
/// 强模糊 + 轻透渐变底纱：确保标题清晰不与下方滚动文字重叠，同时下沿自然无级消融无硬边
class TopProgressiveHeader extends StatelessWidget {
  final Widget child;
  final double fadeTail;
  final double maxSigma;

  const TopProgressiveHeader({
    super.key,
    required this.child,
    this.fadeTail = 26,
    this.maxSigma = 26,
  });

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          bottom: -fadeTail,
          child: IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                lgw.ProgressiveBlur(
                  maxSigma: maxSigma,
                  falloff: 1.2,
                  direction: lgw.ProgressiveBlurDirection.topToBottom,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        c.bg.withValues(alpha: c.isDark ? 0.78 : 0.82),
                        c.bg.withValues(alpha: c.isDark ? 0.44 : 0.48),
                        c.bg.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.58, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: topPad),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              shadows: [
                Shadow(
                  color: c.bg.withValues(alpha: c.isDark ? 0.55 : 0.78),
                  blurRadius: 7,
                ),
              ],
            ),
            child: child,
          ),
        ),
      ],
    );
  }
}

class PosterCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? badgeOverride;
  final int? rankIndex;

  const PosterCard({
    super.key,
    required this.item,
    this.onTap,
    this.onLongPress,
    this.badgeOverride,
    this.rankIndex,
  });

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final title = pickTitle(item);
    final cover = pickCover(item);
    final epCount = pickEpisodeCount(item);
    final watchedEp = item['episodeIndex'] ?? item['lastEpisode'] ?? item['index'];
    final sub = _subtitle(epCount, watchedEp, item);
    final badge = badgeOverride ?? (epCount > 0 ? '$epCount集' : '');

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onLongPress!();
            },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 3 / 4.05,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: c.fill),
                  if (cover.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: cover,
                      memCacheWidth: 360,
                      fit: BoxFit.cover,
                      fadeInDuration: const Duration(milliseconds: 120),
                      errorWidget: (_, __, ___) => Center(
                        child: Icon(Icons.movie_outlined, color: c.t3, size: 22),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 32,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black.withValues(alpha: 0.38)],
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: c.isDark ? 0.12 : 0.4),
                            width: 0.6,
                          ),
                        ),
                      ),
                    ),
                    if (badge.isNotEmpty)
                      Positioned(
                        left: 5,
                        bottom: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.52),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                    if (rankIndex != null)
                      Positioned(
                        left: 5,
                        top: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            gradient: rankIndex! < 3
                                ? const LinearGradient(
                                    colors: [Color(0xFFFF7A3D), Color(0xFFE63E6D)],
                                  )
                                : null,
                            color: rankIndex! < 3 ? null : Colors.black.withValues(alpha: 0.56),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            'TOP${rankIndex! + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ),
          const SizedBox(height: 5),
          Text(
            title.isEmpty ? '未命名剧集' : title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.t1,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.15,
              height: 1.2,
            ),
          ),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: 1.5),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.t2, fontSize: 10, height: 1.2),
            ),
          ],
        ],
      ),
    );
  }

  String _subtitle(int epCount, dynamic watchedEp, Map<String, dynamic> it) {
    final w = int.tryParse(watchedEp?.toString() ?? '') ?? 0;
    if (w > 0) {
      return epCount > 0 ? '看到第$w集 · 共$epCount集' : '看到第$w集';
    }
    final heat = fmtHeat(it['heat'] ?? it['score'] ?? it['hot']);
    if (heat.isNotEmpty) return '$heat 热度';
    final tags = it['tags'] ?? it['category'] ?? it['genre'];
    if (tags is List && tags.isNotEmpty) return tags.take(2).join(' · ');
    if (tags is String && tags.isNotEmpty) {
      return tags.split(',').take(2).join(' · ');
    }
    return '';
  }
}

/// 统一丝滑液态玻璃底部弹窗（平滑减速曲线 + 柔和遮罩）
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  Color barrierColor = const Color(0x66000000),
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: barrierColor,
    isScrollControlled: isScrollControlled,
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 300),
      reverseDuration: Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: builder,
  );
}

/// 统一液态玻璃确认/提示弹窗（原生 GlassContainer 质感 + 触感反馈 + 弹性缩放过渡）
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required String title,
  String? content,
  String cancelText = '取消',
  String confirmText = '确定',
  bool destructive = false,
  bool darkOverride = false,
  IconData? icon,
}) {
  HapticFeedback.lightImpact();
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: Colors.black.withValues(alpha: 0.42),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, _, __) {
      final c = darkOverride ? LvguoColors.dark : LvguoColors.of(ctx);
      final isDark = darkOverride || c.isDark;
      final accentCol = destructive ? const Color(0xFFE5484D) : c.accent;
      final badgeIcon = icon ?? (destructive ? Icons.delete_outline_rounded : Icons.refresh_rounded);
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 34),
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 316),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.16),
                      blurRadius: 36,
                      spreadRadius: -4,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: lgw.GlassContainer(
                  useOwnLayer: true,
                  quality: lgw.GlassQuality.premium,
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                  shape: const lgw.LiquidRoundedSuperellipse(borderRadius: 26),
                  settings: lgw.LiquidGlassSettings(
                    thickness: 28,
                    blur: 22,
                    glassColor: isDark
                        ? const Color(0xBF181D24)
                        : const Color(0xD9FFFFFF),
                    lightIntensity: isDark ? 1.25 : 1.45,
                    ambientStrength: isDark ? 0.50 : 0.62,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: accentCol.withValues(alpha: isDark ? 0.18 : 0.12),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accentCol.withValues(alpha: isDark ? 0.36 : 0.24),
                            width: 0.9,
                          ),
                        ),
                        child: Icon(badgeIcon, color: accentCol, size: 21),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: c.t1,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                      if (content != null && content.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          content,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.t2, fontSize: 13, height: 1.5),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.pop(ctx, false);
                              },
                              child: Container(
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.10)
                                        : Colors.black.withValues(alpha: 0.04),
                                    width: 0.7,
                                  ),
                                ),
                                child: Text(
                                  cancelText,
                                  style: TextStyle(color: c.t1.withValues(alpha: 0.78), fontSize: 14, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.mediumImpact();
                                Navigator.pop(ctx, true);
                              },
                              child: Container(
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: accentCol,
                                  borderRadius: BorderRadius.circular(14),
                                  boxShadow: [
                                    BoxShadow(
                                      color: accentCol.withValues(alpha: 0.28),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  confirmText,
                                  style: TextStyle(
                                    color: destructive ? Colors.white : c.accentInk,
                                    fontSize: 14,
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
        ),
      );
    },
    transitionBuilder: (_, anim, __, child) {
      final fade = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      final scale = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(scale),
          child: child,
        ),
      );
    },
  );
}

class LiquidSheet extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double? height;
  final bool darkOverride;
  final bool floating;

  const LiquidSheet({
    super.key,
    required this.child,
    this.padding,
    this.height,
    this.darkOverride = false,
    this.floating = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isDark = darkOverride || c.isDark;
    final safeBot = MediaQuery.paddingOf(context).bottom;
    final radius = floating
        ? BorderRadius.circular(24)
        : const BorderRadius.vertical(top: Radius.circular(24));

    return Padding(
      padding: floating
          ? EdgeInsets.fromLTRB(10, 0, 10, 10 + safeBot)
          : EdgeInsets.zero,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.56 : 0.16),
              blurRadius: 34,
              spreadRadius: -2,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
            child: Container(
              height: height,
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: radius,
                color: isDark ? const Color(0xD212171E) : const Color(0xEBFFFFFF),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          Colors.white.withValues(alpha: 0.13),
                          Colors.white.withValues(alpha: 0.04),
                          Colors.white.withValues(alpha: 0.06),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.96),
                          Colors.white.withValues(alpha: 0.84),
                          Colors.white.withValues(alpha: 0.90),
                        ],
                ),
                border: floating
                    ? Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.22)
                            : Colors.white.withValues(alpha: 0.85),
                        width: 0.9,
                      )
                    : Border(
                        top: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.85),
                          width: 0.8,
                        ),
                      ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionText;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionText,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: c.isDark ? 0.14 : 0.10),
                shape: BoxShape.circle,
                border: Border.all(
                  color: c.accent.withValues(alpha: c.isDark ? 0.24 : 0.16),
                  width: 1,
                ),
              ),
              child: Icon(icon, size: 30, color: c.accentText),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.t1, fontSize: 15.5, fontWeight: FontWeight.w700),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.t3, fontSize: 12.5, height: 1.45),
              ),
            ],
            if (actionText != null && onAction != null) ...[
              const SizedBox(height: 18),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    actionText!,
                    style: TextStyle(
                      color: c.accentInk,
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
    );
  }
}

/// 通用液态玻璃「返回顶部」悬浮按钮（仅在滚动超过阈值时平滑浮现，零额外重绘开销）
class ScrollToTopButton extends StatefulWidget {
  final ScrollController controller;
  final double bottom;
  final double right;
  final double threshold;
  final VoidCallback? onTap;

  const ScrollToTopButton({
    super.key,
    required this.controller,
    this.bottom = 108,
    this.right = 16,
    this.threshold = 460,
    this.onTap,
  });

  @override
  State<ScrollToTopButton> createState() => _ScrollToTopButtonState();
}

class _ScrollToTopButtonState extends State<ScrollToTopButton> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    _syncNow();
  }

  @override
  void didUpdateWidget(covariant ScrollToTopButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
      _syncNow();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _syncNow() {
    final next = widget.controller.hasClients && widget.controller.offset > widget.threshold;
    if (next != _visible && mounted) {
      setState(() => _visible = next);
    }
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final next = widget.controller.offset > widget.threshold;
    if (next != _visible && mounted) {
      setState(() => _visible = next);
    }
  }

  void _scrollTop() {
    if (widget.onTap != null) {
      widget.onTap!();
      return;
    }
    if (widget.controller.hasClients) {
      widget.controller.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    return Positioned(
      right: widget.right,
      bottom: widget.bottom,
      child: IgnorePointer(
        ignoring: !_visible,
        child: AnimatedOpacity(
          opacity: _visible ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: AnimatedScale(
            scale: _visible ? 1.0 : 0.82,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: lgw.GlassButton(
              icon: Icon(
                Icons.arrow_upward_rounded,
                size: 20,
                color: c.t1,
              ),
              onTap: _scrollTop,
              width: 42,
              height: 42,
              useOwnLayer: true,
              quality: lgw.GlassQuality.premium,
            ),
          ),
        ),
      ),
    );
  }
}
