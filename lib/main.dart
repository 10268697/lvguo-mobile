import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'core/app_state.dart';
import 'core/lvguo_core.dart';
import 'core/nav.dart';
import 'core/theme.dart';
import 'pages/shell_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );
  await LiquidGlassWidgets.initialize();
  await ProgressiveBlur.preload();
  runApp(
    LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: const GlassThemeData.ios27(),
      child: const LvguoMobileApp(),
    ),
  );
}

class LvguoMobileApp extends StatefulWidget {
  const LvguoMobileApp({super.key});

  @override
  State<LvguoMobileApp> createState() => _LvguoMobileAppState();
}

class _LvguoMobileAppState extends State<LvguoMobileApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppState.instance.boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  DateTime? _lastReviveAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final now = DateTime.now();
      if (_lastReviveAt == null || now.difference(_lastReviveAt!) > const Duration(seconds: 15)) {
        _lastReviveAt = now;
        Future.delayed(const Duration(milliseconds: 350), () {
          LvguoCore.instance.reviveMedia();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        return MaterialApp(
          title: '绿果',
          debugShowCheckedModeBanner: false,
          theme: buildLvguoTheme(Brightness.light),
          darkTheme: buildLvguoTheme(Brightness.dark),
          themeMode: s.effectiveThemeMode,
          navigatorObservers: [lvguoRouteObserver],
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            final mq = MediaQuery.of(context);
            final size = mq.size;
            // 竖屏手机统一以 360dp 标准旗舰宽度等比自适应缩放（不同 DPI / 显示大小下元素饱满、比例完全一致）；
            // 横屏全屏播放与平板保持原生逻辑尺寸，仅锁定系统字体缩放避免排版错位
            final isPortraitPhone = size.width < 600 && size.width <= size.height && size.width > 0;
            if (!isPortraitPhone) {
              return MediaQuery(
                data: mq.copyWith(textScaler: TextScaler.noScaling),
                child: child,
              );
            }
            const designWidth = 360.0;
            final scale = (size.width / designWidth).clamp(0.85, 1.35);
            final scaledSize = Size(designWidth, size.height / scale);
            EdgeInsets scaleInsets(EdgeInsets e) => EdgeInsets.fromLTRB(
                  e.left / scale,
                  e.top / scale,
                  e.right / scale,
                  e.bottom / scale,
                );
            return FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: scaledSize.width,
                height: scaledSize.height,
                child: MediaQuery(
                  data: mq.copyWith(
                    size: scaledSize,
                    padding: scaleInsets(mq.padding),
                    viewPadding: scaleInsets(mq.viewPadding),
                    viewInsets: scaleInsets(mq.viewInsets),
                    textScaler: TextScaler.noScaling,
                  ),
                  child: child,
                ),
              ),
            );
          },
          home: Builder(
            builder: (ctx) {
              final isDark = Theme.of(ctx).brightness == Brightness.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
                  statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
                ),
                child: s.ready
                    ? const ShellPage()
                    : _BootScreen(error: s.bootError, onRetry: () => AppState.instance.boot()),
              );
            },
          ),
        );
      },
    );
  }
}

class _BootScreen extends StatelessWidget {
  final String? error;
  final VoidCallback onRetry;
  const _BootScreen({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Image.asset('assets/images/logo.png', width: 76, height: 76),
              ),
              const SizedBox(height: 16),
              Text('绿果', style: TextStyle(color: c.t1, fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              if (error == null)
                const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
              else ...[
                Text(
                  '核心引擎初始化失败：$error',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.danger, fontSize: 13),
                ),
                const SizedBox(height: 14),
                FilledButton(onPressed: onRetry, child: const Text('重试')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
