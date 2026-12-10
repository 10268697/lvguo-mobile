import 'package:flutter/material.dart';

/// iOS 26 Liquid Glass 液态玻璃浅/深双主题色板
class LvguoColors {
  final Color bg;
  final Color grouped;
  final Color surface;
  final Color raised;
  final Color fill;
  final Color fill2;
  final Color sep;
  final Color t1;
  final Color t2;
  final Color t3;
  final Color accent;
  final Color accentInk;
  final Color accentSoft;
  final Color accentText;
  final Color danger;
  final Color glass;
  final Color glassDock;
  final Color glassRim;
  final Color glassHighlight;
  final Color ambientOrb1;
  final Color ambientOrb2;
  final bool isDark;

  const LvguoColors({
    required this.bg,
    required this.grouped,
    required this.surface,
    required this.raised,
    required this.fill,
    required this.fill2,
    required this.sep,
    required this.t1,
    required this.t2,
    required this.t3,
    required this.accent,
    required this.accentInk,
    required this.accentSoft,
    required this.accentText,
    required this.danger,
    required this.glass,
    required this.glassDock,
    required this.glassRim,
    required this.glassHighlight,
    required this.ambientOrb1,
    required this.ambientOrb2,
    required this.isDark,
  });

  static const light = LvguoColors(
    bg: Color(0xFFEEF3F1),
    grouped: Color(0xFFEAF0EE),
    surface: Color(0xCCFFFFFF),
    raised: Color(0xE8FFFFFF),
    fill: Color(0x184A5D54),
    fill2: Color(0x0E4A5D54),
    sep: Color(0x14182820),
    t1: Color(0xFF0C1511),
    t2: Color(0xFF53635B),
    t3: Color(0xFF8A9991),
    accent: Color(0xFF15A352),
    accentInk: Color(0xFFFFFFFF),
    accentSoft: Color(0x1F15A352),
    accentText: Color(0xFF108442),
    danger: Color(0xFFE5484D),
    glass: Color(0xA6FFFFFF),
    glassDock: Color(0xADFFFFFF),
    glassRim: Color(0xF2FFFFFF),
    glassHighlight: Color(0xD9FFFFFF),
    ambientOrb1: Color(0x2B18B860),
    ambientOrb2: Color(0x223B9EF5),
    isDark: false,
  );

  static const dark = LvguoColors(
    bg: Color(0xFF070A09),
    grouped: Color(0xFF070A09),
    surface: Color(0x99191E1C),
    raised: Color(0xCC1E2421),
    fill: Color(0x33FFFFFF),
    fill2: Color(0x1EFFFFFF),
    sep: Color(0x1FFFFFFF),
    t1: Color(0xFFF5F8F6),
    t2: Color(0xFF9BA8A1),
    t3: Color(0xFF64716A),
    accent: Color(0xFF9BE868),
    accentInk: Color(0xFF0A1D0D),
    accentSoft: Color(0x299BE868),
    accentText: Color(0xFFA6EF76),
    danger: Color(0xFFFF6961),
    glass: Color(0x701B201E),
    glassDock: Color(0x8A151918),
    glassRim: Color(0x47FFFFFF),
    glassHighlight: Color(0x33FFFFFF),
    ambientOrb1: Color(0x2E22C55E),
    ambientOrb2: Color(0x242563EB),
    isDark: true,
  );

  static LvguoColors of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

class Responsive {
  /// 平板 / iPad 判定：宽度 >= 720dp 或短边 >= 600dp
  static bool isTablet(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width >= 720 || size.shortestSide >= 600;
  }

  /// 宽屏平板（如横屏 iPad / 大屏 Android 平板）
  static bool isWideTablet(BuildContext context) {
    return MediaQuery.sizeOf(context).width >= 1000;
  }

  /// 响应式海报网格列数
  static int posterColumns(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    if (w >= 1180) return 6;
    if (w >= 900) return 5;
    if (w >= 680) return 4;
    return 3;
  }

  /// 页面水平内边距
  static double pagePadding(BuildContext context) {
    return isTablet(context) ? 24 : 16;
  }
}

ThemeData buildLvguoTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? LvguoColors.dark : LvguoColors.light;
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.accentInk,
      secondary: c.accent,
      onSecondary: c.accentInk,
      error: c.danger,
      onError: Colors.white,
      surface: c.surface,
      onSurface: c.t1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: c.t1,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _LiquidSlidePageTransitionsBuilder(),
        TargetPlatform.iOS: _LiquidSlidePageTransitionsBuilder(),
        TargetPlatform.macOS: _LiquidSlidePageTransitionsBuilder(),
        TargetPlatform.linux: _LiquidSlidePageTransitionsBuilder(),
        TargetPlatform.windows: _LiquidSlidePageTransitionsBuilder(),
      },
    ),
    dividerColor: c.sep,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: brightness == Brightness.dark
          ? const Color(0xEA20262E)
          : const Color(0xF2FFFFFF),
      contentTextStyle: TextStyle(
        color: brightness == Brightness.dark ? Colors.white : c.t1,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: brightness == Brightness.dark
              ? const Color(0x28FFFFFF)
              : const Color(0x16000000),
          width: 0.8,
        ),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
  );
}

class _LiquidSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _LiquidSlidePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final slideIn = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn, reverseCurve: Curves.fastOutSlowIn));

    final slideOut = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-0.18, 0.0),
    ).animate(CurvedAnimation(parent: secondaryAnimation, curve: Curves.fastOutSlowIn, reverseCurve: Curves.fastOutSlowIn));

    return SlideTransition(
      position: slideOut,
      child: SlideTransition(
        position: slideIn,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 24,
                offset: Offset(-6, 0),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
