import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../core/app_state.dart';
import '../core/core_fallback_updater.dart';
import '../core/lvguo_core.dart';
import '../core/native_bridge.dart';
import '../core/theme.dart';
import '../core/update_service.dart';
import '../widgets/glass.dart';
import '../widgets/modern_icons.dart';
import 'downloads_page.dart';

/// 通用睡眠定时悬浮液态玻璃面板（播放页快捷调用）
Future<void> showSleepTimerSheet(BuildContext context, {bool darkOverride = true}) {
  return showGlassSheet(
    context: context,
    barrierColor: Colors.black38,
    isScrollControlled: false,
    builder: (ctx) => AnimatedBuilder(
      animation: AppState.instance,
      builder: (ctx, _) {
        final c = darkOverride ? LvguoColors.dark : LvguoColors.of(ctx);
        final s = AppState.instance;
        const options = <(String, SleepTimerMode, int)>[
          ('不开启', SleepTimerMode.off, 0),
          ('播完本集暂停', SleepTimerMode.afterEpisode, 0),
          ('15 分钟', SleepTimerMode.minutes, 15),
          ('30 分钟', SleepTimerMode.minutes, 30),
          ('60 分钟', SleepTimerMode.minutes, 60),
          ('90 分钟', SleepTimerMode.minutes, 90),
        ];

        return LiquidSheet(
          darkOverride: darkOverride,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: c.t3.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ModernIcon(ModernIconType.sleepTimer, size: 18, color: c.accent),
                  const SizedBox(width: 8),
                  Text('睡眠定时', style: TextStyle(color: c.t1, fontSize: 15.5, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  if (s.sleepMode != SleepTimerMode.off)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        s.sleepLabel,
                        style: TextStyle(color: c.accentText, fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (ctx, box) {
                  final itemW = (box.maxWidth - 16) / 3;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: options.map((opt) {
                      final isOn = (opt.$2 == SleepTimerMode.off && s.sleepMode == SleepTimerMode.off) ||
                          (opt.$2 == SleepTimerMode.afterEpisode && s.sleepMode == SleepTimerMode.afterEpisode);
                      return GestureDetector(
                        onTap: () {
                          s.setSleepTimer(opt.$2, minutes: opt.$3);
                          Navigator.pop(ctx);
                          showLvguoToast(
                            context,
                            opt.$2 == SleepTimerMode.off ? '已关闭睡眠定时' : '已开启睡眠定时：${opt.$1}',
                          );
                        },
                        child: Container(
                          width: itemW,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isOn ? c.accent : (darkOverride ? Colors.white.withValues(alpha: 0.10) : c.fill2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            opt.$1,
                            style: TextStyle(
                              color: isOn ? c.accentInk : c.t1,
                              fontSize: 12.5,
                              fontWeight: isOn ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// 独立完整液态玻璃设置页（全内联分段与可展开控制，无生硬底部弹窗）
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _expandSleep = false;
  bool _expandDanmaku = true;
  // 系统导航模式：0 三键 / 1 双键或全面屏 / 2 手势 / -1 未知。
  // 底部导航适配要靠它和手势区高度联合判断，这里读一次用于「底部适配诊断」行。
  int _navMode = -1;

  @override
  void initState() {
    super.initState();
    NativeBridge.getNavigationMode().then((m) {
      if (mounted && m != _navMode) setState(() => _navMode = m);
    });
  }

  Future<void> _pickMinute(
    BuildContext context, {
    required String title,
    required int currentMin,
    required ValueChanged<int> onPicked,
  }) async {
    final res = await showTimePicker(
      context: context,
      helpText: title,
      initialTime: TimeOfDay(hour: (currentMin ~/ 60) % 24, minute: currentMin % 60),
    );
    if (res != null) {
      onPicked(res.hour * 60 + res.minute);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;

    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final s = AppState.instance;
        final dm = s.danmaku;
        final themeIdx = s.themeScheduleEnabled
            ? 3
            : switch (s.themeMode) {
                ThemeMode.light => 1,
                ThemeMode.dark => 2,
                _ => 0,
              };
        final chimeIdx = s.clockChimeMinutes == 30 ? 1 : (s.clockChimeMinutes == 60 ? 2 : 0);

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: LiquidBackground(
            child: Stack(
              children: [
                CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: SizedBox(height: topPad + 60)),

                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(16, 2, 16, 36 + botPad),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                      // 1. 外观与主题（置于最顶部，直接内联分段选择）
                      _sectionTitle(c, '外观与主题'),
                      _glassGroup(c, [
                        _inlineSegmentRow(
                          c,
                          icon: CupertinoIcons.circle_lefthalf_fill,
                          iconTint: const Color(0xFF7C5CFA),
                          title: '界面主题',
                          options: const ['跟随系统', '浅色', '深色', '定时深色'],
                          selectedIndex: themeIdx,
                          onSelected: (i) {
                            if (i == 3) {
                              s.setThemeMode(ThemeMode.system, schedule: true);
                            } else if (i == 1) {
                              s.setThemeMode(ThemeMode.light, schedule: false);
                            } else if (i == 2) {
                              s.setThemeMode(ThemeMode.dark, schedule: false);
                            } else {
                              s.setThemeMode(ThemeMode.system, schedule: false);
                            }
                          },
                        ),
                        if (s.themeScheduleEnabled) ...[
                          _divider(c),
                          _choiceRow(
                            c,
                            icon: CupertinoIcons.moon,
                            iconTint: const Color(0xFF7C5CFA),
                            title: '深色开始',
                            value: AppState.formatMinute(s.darkStartMinute),
                            onTap: () => _pickMinute(
                              context,
                              title: '深色模式开始时间',
                              currentMin: s.darkStartMinute,
                              onPicked: (m) => s.setDarkWindow(m, s.darkEndMinute),
                            ),
                          ),
                          _divider(c),
                          _choiceRow(
                            c,
                            icon: CupertinoIcons.sun_max,
                            iconTint: const Color(0xFFE08A2E),
                            title: '深色结束',
                            value: (s.darkEndMinute <= s.darkStartMinute ? '次日 ' : '') +
                                AppState.formatMinute(s.darkEndMinute),
                            onTap: () => _pickMinute(
                              context,
                              title: '深色模式结束时间',
                              currentMin: s.darkEndMinute,
                              onPicked: (m) => s.setDarkWindow(s.darkStartMinute, m),
                            ),
                          ),
                        ],
                      ]),

                      // 2. 定时与健康守护（TV 端全量迁移，全内联调节）
                      _sectionTitle(c, '定时与健康守护'),
                      _glassGroup(c, [
                        _expandHeaderRow(
                          c,
                          icon: CupertinoIcons.moon_stars,
                          iconTint: const Color(0xFF5B6AF0),
                          title: '睡眠定时',
                          value: s.sleepLabel,
                          accentValue: s.sleepMode != SleepTimerMode.off,
                          expanded: _expandSleep,
                          onTap: () => setState(() => _expandSleep = !_expandSleep),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: _expandSleep
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(0, 2, 0, 12),
                                  child: _sleepInlineGrid(c, s),
                                )
                              : const SizedBox.shrink(),
                        ),
                        _divider(c),
                        _switchRow(
                          c,
                          icon: CupertinoIcons.eyeglasses,
                          iconTint: const Color(0xFF5B6AF0),
                          title: '久看提醒',
                          subtitle: '连续观看满 1 小时轻柔提醒休息',
                          value: s.watchCareRemind,
                          onChanged: s.setWatchCareRemind,
                        ),
                        _divider(c),
                        _inlineSegmentRow(
                          c,
                          icon: CupertinoIcons.bell,
                          iconTint: const Color(0xFFE08A2E),
                          title: '整点报时',
                          options: const ['关闭', '30分钟', '每小时'],
                          selectedIndex: chimeIdx,
                          onSelected: (i) => s.setClockChimeMinutes(const [0, 30, 60][i]),
                        ),
                        _divider(c),
                        _switchRow(
                          c,
                          icon: CupertinoIcons.bed_double,
                          iconTint: const Color(0xFF5B6AF0),
                          title: '定时休息时段',
                          subtitle: '进入时段后自动暂停并提醒休息',
                          value: s.restModeEnabled,
                          onChanged: (v) => s.setRestMode(v),
                        ),
                        if (s.restModeEnabled) ...[
                          _divider(c),
                          _choiceRow(
                            c,
                            icon: CupertinoIcons.clock,
                            iconTint: const Color(0xFF5B6AF0),
                            title: '休息开始时间',
                            value: AppState.formatMinute(s.restStartMinute),
                            onTap: () => _pickMinute(
                              context,
                              title: '选择休息开始时间',
                              currentMin: s.restStartMinute,
                              onPicked: (m) => s.setRestMode(true, startMin: m),
                            ),
                          ),
                          _divider(c),
                          _choiceRow(
                            c,
                            icon: CupertinoIcons.sunrise,
                            iconTint: const Color(0xFFE08A2E),
                            title: '休息结束时间',
                            value: (s.restEndMinute <= s.restStartMinute ? '次日 ' : '') +
                                AppState.formatMinute(s.restEndMinute),
                            onTap: () => _pickMinute(
                              context,
                              title: '选择休息结束时间',
                              currentMin: s.restEndMinute,
                              onPicked: (m) => s.setRestMode(true, endMin: m),
                            ),
                          ),
                        ],
                      ]),

                      // 3. 播放与清晰度
                      _sectionTitle(c, '播放与清晰度'),
                      _glassGroup(c, [
                        _inlineSegmentRow(
                          c,
                          icon: CupertinoIcons.sparkles,
                          iconTint: const Color(0xFF15A352),
                          title: '默认画质',
                          options: const ['1080p', '720p', '540p'],
                          selectedIndex: const ['1080p', '720p', '540p'].indexOf(s.preferredQuality).clamp(0, 2),
                          onSelected: (i) => s.setPreferredQuality(const ['1080p', '720p', '540p'][i]),
                        ),
                        _divider(c),
                        _inlineSegmentRow(
                          c,
                          icon: CupertinoIcons.gauge,
                          iconTint: const Color(0xFF15A352),
                          title: '默认倍速',
                          options: const ['0.75x', '1.0x', '1.25x', '1.5x', '2.0x'],
                          selectedIndex: [0.75, 1.0, 1.25, 1.5, 2.0]
                              .indexWhere((sp) => (sp - s.playbackSpeed).abs() < 0.01)
                              .clamp(0, 4),
                          onSelected: (i) => s.setPlaybackSpeed(const [0.75, 1.0, 1.25, 1.5, 2.0][i]),
                        ),
                        _divider(c),
                        _switchRow(
                          c,
                          icon: CupertinoIcons.play_circle,
                          iconTint: const Color(0xFF15A352),
                          title: '自动连播',
                          subtitle: '播完自动下一集，季末续播下一季',
                          value: s.autoPlayNext,
                          onChanged: s.setAutoPlayNext,
                        ),
                        _divider(c),
                        _switchRow(
                          c,
                          icon: CupertinoIcons.lock,
                          iconTint: const Color(0xFF15A352),
                          title: '保持倍速',
                          subtitle: '切集或重进短剧时保留当前倍速',
                          value: s.keepSpeed,
                          onChanged: s.setKeepSpeed,
                        ),
                      ]),

                      // 4. 弹幕偏好（直接内联展开调节，不弹底部窗口）
                      _sectionTitle(c, '弹幕偏好'),
                      _glassGroup(c, [
                        _switchRow(
                          c,
                          icon: CupertinoIcons.text_bubble,
                          iconTint: const Color(0xFF0E9AA7),
                          title: '默认开启弹幕',
                          value: dm.enabled,
                          onChanged: (v) => s.setDanmaku(dm.copyWith(enabled: v)),
                        ),
                        _divider(c),
                        _expandHeaderRow(
                          c,
                          icon: CupertinoIcons.slider_horizontal_3,
                          iconTint: const Color(0xFF0E9AA7),
                          title: '弹幕样式与轨道参数',
                          value: '字号 ${dm.fontSize.round()} · ${(dm.opacity * 100).round()}%',
                          expanded: _expandDanmaku,
                          onTap: () => setState(() => _expandDanmaku = !_expandDanmaku),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          child: _expandDanmaku
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 12),
                                  child: Column(
                                    children: [
                                      _inlineSlider(
                                        c,
                                        label: '字号',
                                        valueLabel: '${dm.fontSize.round()}',
                                        value: dm.fontSize,
                                        min: 12,
                                        max: 22,
                                        onChanged: (v) => s.setDanmaku(dm.copyWith(fontSize: v)),
                                      ),
                                      _inlineSlider(
                                        c,
                                        label: '透明度',
                                        valueLabel: '${(dm.opacity * 100).round()}%',
                                        value: dm.opacity,
                                        min: 0.3,
                                        max: 1.0,
                                        onChanged: (v) => s.setDanmaku(dm.copyWith(opacity: v)),
                                      ),
                                      const SizedBox(height: 6),
                                      _miniSegRow(
                                        c,
                                        label: '速度',
                                        options: const ['慢', '适中', '快', '极快'],
                                        selected: dm.speedLevel,
                                        onSelected: (i) => s.setDanmaku(dm.copyWith(speedLevel: i)),
                                      ),
                                      const SizedBox(height: 8),
                                      _miniSegRow(
                                        c,
                                        label: '密度',
                                        options: const ['少', '正常', '多', '不限'],
                                        selected: dm.densityLevel,
                                        onSelected: (i) => s.setDanmaku(dm.copyWith(densityLevel: i)),
                                      ),
                                      const SizedBox(height: 8),
                                      _miniSegRow(
                                        c,
                                        label: '区域',
                                        options: DanmakuSettings.areaLabels,
                                        selected: dm.areaLevel,
                                        values: DanmakuSettings.areaValues,
                                        onSelected: (v) => s.setDanmaku(dm.copyWith(areaLevel: v)),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ]),

                      // 5. 关于
                      _sectionTitle(c, '关于'),
                      _glassGroup(c, [
                        _choiceRow(
                          c,
                          icon: CupertinoIcons.arrow_down_circle,
                          iconTint: const Color(0xFF3E7BFA),
                          title: '离线缓存管理',
                          value: s.activeDownloads > 0 ? '${s.activeDownloads} 个进行中' : '查看已缓存',
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const DownloadsPage()),
                          ),
                        ),
                        _divider(c),
                        _choiceRow(
                          c,
                          icon: CupertinoIcons.cube_box,
                          iconTint: const Color(0xFF5D6F67),
                          title: '核心引擎',
                          value: 'LvguoCore ${LvguoCore.instance.coreVersion.isNotEmpty ? LvguoCore.instance.coreVersion : "内置"}',
                          onTap: () => _checkCoreUpdate(context),
                        ),
                        _divider(c),
                        _choiceRow(
                          c,
                          icon: CupertinoIcons.arrow_up_circle,
                          iconTint: const Color(0xFF2E9E66),
                          title: '检查更新',
                          value: 'v${UpdateService.instance.appVersionName}',
                          onTap: () => _checkAppUpdate(context),
                        ),
                        _divider(c),
                        // 自动识别依赖系统手势区高度，个别 ROM 三种导航模式上报值完全一样，
                        // 这时由用户手动选一次即可（设置会持久化）
                        _miniSegRow(
                          c,
                          label: '底部',
                          options: const ['自动', '手势', '导航键'],
                          selected: s.navAdaptMode == -1 ? 0 : (s.navAdaptMode == 1 ? 1 : 2),
                          onSelected: (i) => s.setNavAdaptMode(i == 0 ? -1 : (i == 1 ? 1 : 0)),
                        ),
                        _divider(c),
                        // 只读诊断行：按「上报安全区 / 系统手势区 / 导航模式」三项数值
                        // 就能判断当前机型走的是哪条分支（切换系统导航方式后再进来会变）。
                        _choiceRow(
                          c,
                          icon: CupertinoIcons.device_phone_portrait,
                          iconTint: const Color(0xFF8A8F98),
                          title: '底部适配诊断',
                          value:
                              '${MediaQuery.viewPaddingOf(context).bottom.toStringAsFixed(0)} / '
                              '${MediaQuery.systemGestureInsetsOf(context).bottom.toStringAsFixed(0)} / '
                              '$_navMode',
                          showChevron: false,
                        ),
                      ]),

                      if (s.loggedIn) ...[
                        const SizedBox(height: 18),
                        GestureDetector(
                          onTap: () async {
                            final ok = await showGlassDialog<bool>(
                              context: context,
                              title: '退出登录',
                              content: '退出后将暂停云端追剧、预约与观看进度的同步，确定要退出当前账号吗？',
                              confirmText: '退出登录',
                              destructive: true,
                            );
                            if (ok == true) {
                              await AppState.instance.logout();
                              if (context.mounted) {
                                showLvguoToast(context, '已退出登录');
                              }
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: c.isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.white.withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: c.isDark
                                    ? Colors.white.withValues(alpha: 0.11)
                                    : Colors.black.withValues(alpha: 0.05),
                                width: 0.7,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: c.isDark ? 0.18 : 0.04),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.logout_rounded, size: 18, color: Color(0xFFE5484D)),
                                SizedBox(width: 8),
                                Text(
                                  '退出登录',
                                  style: TextStyle(
                                    color: Color(0xFFE5484D),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ]),
                  ),
                ),
              ],
            ),
                // 固定顶部「< 设置」毛玻璃渐隐顶栏（滚动时保持固定）
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: TopProgressiveHeader(
                    fadeTail: 22,
                    maxSigma: 18,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
                      child: Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.maybePop(context),
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: LiquidGlass(
                                  borderRadius: BorderRadius.circular(20),
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(CupertinoIcons.chevron_back, color: c.t1, size: 19),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '设置',
                            style: TextStyle(
                              color: c.t1,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const Spacer(),
                          if (s.sleepMode != SleepTimerMode.off)
                            GestureDetector(
                              onTap: () => setState(() => _expandSleep = !_expandSleep),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ModernIcon(ModernIconType.sleepTimer, size: 13, color: c.accentText),
                                    const SizedBox(width: 4),
                                    Text(
                                      s.sleepLabel,
                                      style: TextStyle(
                                        color: c.accentText,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sleepInlineGrid(LvguoColors c, AppState s) {
    const options = <(String, SleepTimerMode, int)>[
      ('不开启', SleepTimerMode.off, 0),
      ('播完本集', SleepTimerMode.afterEpisode, 0),
      ('15 分钟', SleepTimerMode.minutes, 15),
      ('30 分钟', SleepTimerMode.minutes, 30),
      ('60 分钟', SleepTimerMode.minutes, 60),
      ('90 分钟', SleepTimerMode.minutes, 90),
    ];
    return LayoutBuilder(
      builder: (_, box) {
        final w = (box.maxWidth - 14) / 3;
        return Wrap(
          spacing: 7,
          runSpacing: 7,
          children: options.map((opt) {
            final on = (opt.$2 == SleepTimerMode.off && s.sleepMode == SleepTimerMode.off) ||
                (opt.$2 == SleepTimerMode.afterEpisode && s.sleepMode == SleepTimerMode.afterEpisode);
            return GestureDetector(
              onTap: () => s.setSleepTimer(opt.$2, minutes: opt.$3),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: w,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? c.accent : c.fill2,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  opt.$1,
                  style: TextStyle(
                    color: on ? c.accentInk : c.t1,
                    fontSize: 12,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _inlineSlider(
    LvguoColors c, {
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 46, child: Text(label, style: TextStyle(color: c.t2, fontSize: 12))),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              activeColor: c.accent,
              inactiveColor: c.fill,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            valueLabel,
            textAlign: TextAlign.right,
            style: TextStyle(color: c.t1, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _miniSegRow(
    LvguoColors c, {
    required String label,
    required List<String> options,
    required int selected,
    required ValueChanged<int> onSelected,
    List<int>? values,
  }) {
    return Row(
      children: [
        SizedBox(width: 46, child: Text(label, style: TextStyle(color: c.t2, fontSize: 12))),
        Expanded(
          child: Row(
            children: List.generate(options.length, (i) {
              final value = (values != null && i < values.length) ? values[i] : i;
              final on = value == selected;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i == options.length - 1 ? 0 : 6),
                  child: GestureDetector(
                    onTap: () => onSelected(value),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      height: 30,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: on ? c.accent : c.fill2,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          options[i],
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

  Widget _inlineSegmentRow(
    LvguoColors c, {
    required IconData icon,
    required Color iconTint,
    required String title,
    required List<String> options,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _iconBadge(icon, iconTint),
              const SizedBox(width: 12),
              Text(title, style: TextStyle(color: c.t1, fontSize: 14.5, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.fill2,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: List.generate(options.length, (i) {
                final on = i == selectedIndex;
                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelected(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? c.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        options[i],
                        style: TextStyle(
                          color: on ? c.accentInk : c.t2,
                          fontSize: 12,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _expandHeaderRow(
    LvguoColors c, {
    required IconData icon,
    required Color iconTint,
    required String title,
    required String value,
    bool accentValue = false,
    required bool expanded,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _iconBadge(icon, iconTint),
            const SizedBox(width: 12),
            Text(title, style: TextStyle(color: c.t1, fontSize: 14.5, fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: accentValue ? c.accentText : c.t2,
                  fontSize: 13,
                  fontWeight: accentValue ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 4),
            AnimatedRotation(
              duration: const Duration(milliseconds: 200),
              turns: expanded ? 0.5 : 0.0,
              child: Icon(CupertinoIcons.chevron_down, size: 14, color: c.t3),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(LvguoColors c, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 6, 7),
      child: Text(
        title,
        style: TextStyle(color: c.t2, fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.2),
      ),
    );
  }

  Widget _glassGroup(LvguoColors c, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      decoration: BoxDecoration(
        color: c.isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: c.isDark
              ? Colors.white.withValues(alpha: 0.11)
              : Colors.black.withValues(alpha: 0.05),
          width: 0.7,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.18 : 0.04),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }

  Widget _divider(LvguoColors c) => Divider(height: 0.6, thickness: 0.6, indent: 42, color: c.sep);

  Widget _iconBadge(IconData icon, Color tint) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(9),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 16.5, color: tint),
    );
  }

  Widget _switchRow(
    LvguoColors c, {
    required IconData icon,
    required Color iconTint,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          _iconBadge(icon, iconTint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: c.t1, fontSize: 14.5, fontWeight: FontWeight.w600)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.t3, fontSize: 11.5, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 46,
            height: 28,
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.centerRight,
              child: CupertinoSwitch(
                value: value,
                activeTrackColor: c.accent,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _choiceRow(
    LvguoColors c, {
    required IconData icon,
    required Color iconTint,
    required String title,
    required String value,
    bool accentValue = false,
    bool showChevron = true,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _iconBadge(icon, iconTint),
            const SizedBox(width: 12),
            Text(title, style: TextStyle(color: c.t1, fontSize: 14.5, fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: accentValue ? c.accentText : c.t2,
                  fontSize: 13,
                  fontWeight: accentValue ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (showChevron && onTap != null) ...[
              const SizedBox(width: 4),
              Icon(CupertinoIcons.chevron_right, size: 14, color: c.t3),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _checkCoreUpdate(BuildContext context) async {
    showLvguoToast(context, '正在检查核心引擎更新...');
    final core = LvguoCore.instance;
    var stagedVersion = '';
    var officialOk = false;
    try {
      final res = await core.coreUpdateCheck(download: true);
      officialOk = true;
      stagedVersion = (res['stagedVersion'] ?? res['latestVersion'] ?? '').toString().trim();
      final updated = res['stagedExists'] == true && stagedVersion.isNotEmpty && stagedVersion != core.coreVersion;
      if (updated) {
        if (!context.mounted) return;
        await showGlassDialog<bool>(
          context: context,
          title: '核心引擎已更新',
          content: '已通过官方通道下载 LvguoCore $stagedVersion，重启应用后生效。',
          confirmText: '知道了',
          cancelText: '稍后',
        );
        return;
      }
    } catch (_) {}

    // 官方通道没有更新的核心（或不可达）→ 兜底查上游 GitHub Release
    final fb = await CoreFallbackUpdater.instance.checkAndStage(
      dataDir: core.dataDir,
      currentVersion: core.coreVersion,
      stagedVersion: stagedVersion,
    );
    if (!context.mounted) return;
    if (fb.staged) {
      await showGlassDialog<bool>(
        context: context,
        title: '核心引擎已更新',
        content: '官方通道暂无新版本，已从上游 ${fb.tag} 下载 LvguoCore ${fb.version}，重启应用后生效。',
        confirmText: '知道了',
        cancelText: '稍后',
      );
    } else if (fb.hasUpdate) {
      showLvguoToast(context, '发现上游核心 ${fb.version}，请稍后重试');
    } else if (fb.checked) {
      showLvguoToast(context, '核心引擎已是最新版本（v${core.coreVersion}）');
    } else if (!officialOk) {
      showLvguoToast(context, '检查失败：${fb.error ?? '官方通道与上游均不可用'}');
    } else {
      showLvguoToast(context, '官方通道暂无更新，上游检查失败：${fb.error ?? '未知错误'}');
    }
  }

  Future<void> _checkAppUpdate(BuildContext context) async {
    showLvguoToast(context, '正在检查新版本...');
    try {
      final info = await UpdateService.instance.checkAppUpdate();
      if (!context.mounted) return;
      if (info.hasUpdate) {
        await UpdateService.instance.showUpdateDialog(context, info);
      } else {
        showLvguoToast(context, '当前已是最新版本 (v${UpdateService.instance.appVersionName})');
      }
    } catch (e) {
      if (context.mounted) {
        showLvguoToast(context, '检查更新失败：${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }
}
