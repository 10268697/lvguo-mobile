import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'lvguo_core.dart';

enum SleepTimerMode { off, afterEpisode, minutes }

class DanmakuSettings {
  final bool enabled;
  final double fontSize; // 13..22
  final double opacity; // 0.3..1.0
  final int speedLevel; // 0慢 1适中 2快 3极快
  final int densityLevel; // 0少 1正常 2多 3不限
  // 0: 1/4屏, 1: 半屏, 2: 3/4屏, 3: 全屏, 4: 1行, 5: 2行
  // 0~3 沿用旧语义，4/5 为后加的更小区域（固定 1/2 条轨道），旧配置不会失效
  final int areaLevel;

  /// 区域选项取值（UI 展示顺序：1行 → 2行 → 1/4屏 → … → 全屏）
  static const List<int> areaValues = [4, 5, 0, 1, 2, 3];
  static const List<String> areaLabels = ['1行', '2行', '1/4屏', '半屏', '3/4屏', '全屏'];

  const DanmakuSettings({
    this.enabled = true,
    this.fontSize = 15,
    this.opacity = 0.88,
    this.speedLevel = 1,
    this.densityLevel = 1,
    this.areaLevel = 1,
  });

  DanmakuSettings copyWith({
    bool? enabled,
    double? fontSize,
    double? opacity,
    int? speedLevel,
    int? densityLevel,
    int? areaLevel,
  }) {
    return DanmakuSettings(
      enabled: enabled ?? this.enabled,
      fontSize: fontSize ?? this.fontSize,
      opacity: opacity ?? this.opacity,
      speedLevel: speedLevel ?? this.speedLevel,
      densityLevel: densityLevel ?? this.densityLevel,
      areaLevel: areaLevel ?? this.areaLevel,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'fontSize': fontSize,
        'opacity': opacity,
        'speedLevel': speedLevel,
        'densityLevel': densityLevel,
        'areaLevel': areaLevel,
      };

  static DanmakuSettings fromJson(Map<String, dynamic> m) {
    return DanmakuSettings(
      enabled: m['enabled'] != false,
      fontSize: (m['fontSize'] is num) ? (m['fontSize'] as num).toDouble().clamp(12, 24) : 15,
      opacity: (m['opacity'] is num) ? (m['opacity'] as num).toDouble().clamp(0.25, 1.0) : 0.88,
      speedLevel: (m['speedLevel'] is int) ? (m['speedLevel'] as int).clamp(0, 3) : 1,
      densityLevel: (m['densityLevel'] is int) ? (m['densityLevel'] as int).clamp(0, 3) : 1,
      areaLevel: (m['areaLevel'] is int) ? (m['areaLevel'] as int).clamp(0, 5) : 1,
    );
  }
}

class AppState extends ChangeNotifier {
  static final AppState instance = AppState._();
  AppState._();

  bool ready = false;
  String? bootError;
  ThemeMode themeMode = ThemeMode.system;
  bool themeScheduleEnabled = false;
  int darkStartMinute = 20 * 60; // 20:00
  int darkEndMinute = 7 * 60; // 07:00

  bool loggedIn = false;
  Map<String, dynamic> profile = {};
  int activeDownloads = 0;

  String preferredQuality = '1080p';
  double playbackSpeed = 1.0;
  bool autoPlayNext = true;
  bool keepSpeed = false;
  DanmakuSettings danmaku = const DanmakuSettings();

  /// 底部导航适配：-1 自动识别 / 0 强制按导航键（底部条上抬）/ 1 强制手势（贴底）。
  /// 自动识别依赖系统手势区高度，个别 ROM 三种模式上报的值完全一样，此时可由用户手动指定。
  int navAdaptMode = -1;

  // TV 端迁移：定时提醒、整点报时、休息时段与睡眠定时
  bool watchCareRemind = false;
  int clockChimeMinutes = 0; // 0关闭, 30每半小时, 60每小时
  bool restModeEnabled = false;
  int restStartMinute = 23 * 60 + 30; // 23:30
  int restEndMinute = 7 * 60; // 07:00

  SleepTimerMode sleepMode = SleepTimerMode.off;
  DateTime? sleepDeadline;
  int sleepTriggeredSeq = 0;
  Timer? _sleepTicker;

  int authSeq = 0;
  int historySeq = 0;
  int favSeq = 0;
  int resvSeq = 0;
  int downloadSeq = 0;

  ThemeMode get effectiveThemeMode {
    if (!themeScheduleEnabled) return themeMode;
    return _inMinuteWindow(darkStartMinute, darkEndMinute) ? ThemeMode.dark : ThemeMode.light;
  }

  bool get isInRestWindow =>
      restModeEnabled && _inMinuteWindow(restStartMinute, restEndMinute);

  bool _inMinuteWindow(int start, int end) {
    final now = DateTime.now();
    final cur = now.hour * 60 + now.minute;
    if (start == end) return false;
    if (start < end) return cur >= start && cur < end;
    return cur >= start || cur < end;
  }

  static String formatMinute(int m) {
    final hh = (m ~/ 60) % 24;
    final mm = m % 60;
    return '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
  }

  int get sleepRemainingSeconds {
    if (sleepMode != SleepTimerMode.minutes || sleepDeadline == null) return 0;
    final diff = sleepDeadline!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  String get sleepLabel {
    if (sleepMode == SleepTimerMode.off) return '关闭';
    if (sleepMode == SleepTimerMode.afterEpisode) return '播完本集';
    final rem = sleepRemainingSeconds;
    final m = rem ~/ 60;
    final s = rem % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> boot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tm = prefs.getString('lvguo.themeMode') ?? 'system';
      themeMode = switch (tm) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      themeScheduleEnabled = prefs.getBool('lvguo.themeSchedule') ?? false;
      darkStartMinute = prefs.getInt('lvguo.darkStart') ?? (20 * 60);
      darkEndMinute = prefs.getInt('lvguo.darkEnd') ?? (7 * 60);

      preferredQuality = prefs.getString('lvguo.quality') ?? '1080p';
      playbackSpeed = prefs.getDouble('lvguo.speed') ?? 1.0;
      navAdaptMode = prefs.getInt('lvguo.navAdapt') ?? -1;
      autoPlayNext = prefs.getBool('lvguo.autoPlayNext') ?? true;
      keepSpeed = prefs.getBool('lvguo.keepSpeed') ?? false;
      watchCareRemind = prefs.getBool('lvguo.watchCare') ?? false;
      clockChimeMinutes = prefs.getInt('lvguo.clockChime') ?? 0;
      restModeEnabled = prefs.getBool('lvguo.restOn') ?? false;
      restStartMinute = prefs.getInt('lvguo.restStart') ?? (23 * 60 + 30);
      restEndMinute = prefs.getInt('lvguo.restEnd') ?? (7 * 60);

      final dmRaw = prefs.getString('lvguo.danmaku');
      if (dmRaw != null && dmRaw.isNotEmpty) {
        try {
          danmaku = DanmakuSettings.fromJson(jsonDecode(dmRaw) as Map<String, dynamic>);
        } catch (_) {}
      }

      final supportDir = await getApplicationSupportDirectory();
      final dataDir = '${supportDir.path}/lvguo_core';
      await LvguoCore.instance.init(dataDir);

      // 打开首页前并行预载首屏核心数据（最多等待 700ms，不阻塞进页，命中 _inflight 去重）
      final homePreload = Future.wait([
        LvguoCore.instance.home().catchError((_) => <String, dynamic>{}),
        LvguoCore.instance.rank(board: 'ranklist_hot_sc', offset: 0).catchError((_) => <String, dynamic>{}),
        LvguoCore.instance.historyList(limit: 60).catchError((_) => <Map<String, dynamic>>[]),
      ]);
      refreshMe();
      refreshDownloadSummary();
      await Future.any([
        homePreload,
        Future.delayed(const Duration(milliseconds: 700)),
      ]);

      ready = true;
      bootError = null;
      notifyListeners();
    } catch (e) {
      bootError = e.toString();
      ready = false;
      notifyListeners();
    }
  }

  void setSleepTimer(SleepTimerMode mode, {int minutes = 0}) {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    sleepMode = mode;
    if (mode == SleepTimerMode.minutes && minutes > 0) {
      sleepDeadline = DateTime.now().add(Duration(minutes: minutes));
      _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (sleepMode != SleepTimerMode.minutes || sleepDeadline == null) {
          _sleepTicker?.cancel();
          _sleepTicker = null;
          return;
        }
        if (DateTime.now().isAfter(sleepDeadline!)) {
          _sleepTicker?.cancel();
          _sleepTicker = null;
          sleepMode = SleepTimerMode.off;
          sleepDeadline = null;
          sleepTriggeredSeq++;
          notifyListeners();
        } else {
          notifyListeners();
        }
      });
    } else {
      sleepDeadline = null;
    }
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode, {bool schedule = false}) async {
    themeMode = mode;
    themeScheduleEnabled = schedule;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lvguo.themeSchedule', schedule);
    await prefs.setString('lvguo.themeMode', switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
  }

  Future<void> setDarkWindow(int startMin, int endMin) async {
    darkStartMinute = startMin;
    darkEndMinute = endMin;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('lvguo.darkStart', startMin);
    await prefs.setInt('lvguo.darkEnd', endMin);
  }

  Future<void> setDanmaku(DanmakuSettings next) async {
    danmaku = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lvguo.danmaku', jsonEncode(next.toJson()));
  }

  Future<void> setPreferredQuality(String q) async {
    preferredQuality = q;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lvguo.quality', q);
  }

  Future<void> setNavAdaptMode(int m) async {
    navAdaptMode = m;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('lvguo.navAdapt', m);
  }

  Future<void> setPlaybackSpeed(double s) async {
    playbackSpeed = s;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('lvguo.speed', s);
  }

  Future<void> setAutoPlayNext(bool v) async {
    autoPlayNext = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lvguo.autoPlayNext', v);
  }

  Future<void> setKeepSpeed(bool v) async {
    keepSpeed = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lvguo.keepSpeed', v);
  }

  Future<void> setWatchCareRemind(bool v) async {
    watchCareRemind = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lvguo.watchCare', v);
  }

  Future<void> setClockChimeMinutes(int mins) async {
    clockChimeMinutes = mins;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('lvguo.clockChime', mins);
  }

  Future<void> setRestMode(bool on, {int? startMin, int? endMin}) async {
    restModeEnabled = on;
    if (startMin != null) restStartMinute = startMin;
    if (endMin != null) restEndMinute = endMin;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('lvguo.restOn', on);
    await prefs.setInt('lvguo.restStart', restStartMinute);
    await prefs.setInt('lvguo.restEnd', restEndMinute);
  }

  void markDirty({
    bool auth = false,
    bool history = false,
    bool fav = false,
    bool resv = false,
    bool download = false,
  }) {
    if (auth) authSeq++;
    if (history) historySeq++;
    if (fav) favSeq++;
    if (resv) resvSeq++;
    if (download) downloadSeq++;
    notifyListeners();
  }

  Future<void> refreshMe() async {
    if (!LvguoCore.instance.isInitialized) return;
    try {
      final res = await LvguoCore.instance.me();
      loggedIn = res['loggedIn'] == true;
      profile = (res['profile'] is Map) ? Map<String, dynamic>.from(res['profile']) : {};
      authSeq++;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> logout() async {
    if (!LvguoCore.instance.isInitialized) return;
    try {
      await LvguoCore.instance.logout();
    } catch (_) {}
    loggedIn = false;
    profile = {};
    authSeq++;
    favSeq++;
    resvSeq++;
    notifyListeners();
  }

  Future<void> refreshDownloadSummary() async {
    if (!LvguoCore.instance.isInitialized) return;
    try {
      final res = await LvguoCore.instance.downloadSummary();
      final active = res['active'] ?? res['running'] ?? res['downloading'] ?? 0;
      activeDownloads = (active is num) ? active.toInt() : 0;
      notifyListeners();
    } catch (_) {}
  }
}
