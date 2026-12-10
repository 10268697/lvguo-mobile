import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'player_page.dart';

class _SeriesGroup {
  final String keyId;
  final String seriesId;
  final String title;
  final String cover;
  final List<Map<String, dynamic>> tasks;

  _SeriesGroup({
    required this.keyId,
    required this.seriesId,
    required this.title,
    required this.cover,
    required this.tasks,
  });

  int get totalCount => tasks.length;
  int get completedCount => tasks.where((t) => (t['status'] ?? '') == 'completed').length;
  int get activeCount => tasks.where((t) => (t['status'] ?? '') != 'completed').length;
  bool get hasActive => activeCount > 0;
  bool get allCompleted => tasks.isNotEmpty && activeCount == 0;

  num get cachedBytes {
    num sum = 0;
    for (final t in tasks) {
      final st = (t['status'] ?? '').toString();
      final dl = (t['downloadedBytes'] is num) ? (t['downloadedBytes'] as num) : 0;
      final tot = (t['totalBytes'] is num) ? (t['totalBytes'] as num) : 0;
      if (st == 'completed') {
        sum += tot > 0 ? tot : dl;
      } else {
        sum += dl;
      }
    }
    return sum;
  }

  double get aggregateProgress {
    if (tasks.isEmpty) return 0;
    double sum = 0;
    for (final t in tasks) {
      final st = (t['status'] ?? '').toString();
      if (st == 'completed') {
        sum += 1.0;
      } else {
        final p = (t['progress'] is num) ? (t['progress'] as num).toDouble() : 0.0;
        sum += (p > 1 ? p / 100.0 : p).clamp(0.0, 1.0);
      }
    }
    return (sum / tasks.length).clamp(0.0, 1.0);
  }
}

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<Map<String, dynamic>> _tasks = [];
  bool _loading = true;
  bool _showPrefs = false;
  int _filter = 0; // 0 = 全部, 1 = 进行中, 2 = 已完成
  int _maxConcurrent = 2;
  String _dlQuality = '1080p';
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _dlQuality = AppState.instance.preferredQuality;
    _load();
    _loadPrefs();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final cur = await LvguoCore.instance.downloadSettingsGet();
      if (!mounted) return;
      setState(() {
        if (cur['maxConcurrent'] is num) {
          _maxConcurrent = (cur['maxConcurrent'] as num).toInt().clamp(1, 5);
        }
        final q = (cur['preferredQuality'] ?? '').toString();
        if (q.isNotEmpty) _dlQuality = q;
      });
    } catch (_) {}
  }

  Future<void> _savePrefs({int? maxConcurrent, String? quality}) async {
    final nextConc = maxConcurrent ?? _maxConcurrent;
    final nextQ = quality ?? _dlQuality;
    setState(() {
      _maxConcurrent = nextConc;
      _dlQuality = nextQ;
    });
    try {
      await LvguoCore.instance.downloadSettingsSet({
        'maxConcurrent': nextConc,
        'preferredQuality': nextQ,
      });
      if (quality != null) {
        await AppState.instance.setPreferredQuality(nextQ);
      }
    } catch (_) {}
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final list = await LvguoCore.instance.downloadList();
      if (!mounted) return;
      setState(() {
        _tasks = list;
        _loading = false;
      });
      AppState.instance.refreshDownloadSummary();
    } catch (_) {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  List<_SeriesGroup> _buildGroups() {
    final map = <String, List<Map<String, dynamic>>>{};
    final order = <String>[];
    for (final t in _tasks) {
      final sid = (t['seriesId'] ?? '').toString().trim();
      final title = (t['seriesTitle'] ?? '未命名剧集').toString().trim();
      final key = sid.isNotEmpty ? sid : title;
      if (!map.containsKey(key)) {
        map[key] = [];
        order.add(key);
      }
      map[key]!.add(t);
    }
    final groups = <_SeriesGroup>[];
    for (final key in order) {
      final list = map[key]!;
      list.sort((a, b) {
        final ea = int.tryParse('${a['episodeIndex'] ?? 0}') ?? 0;
        final eb = int.tryParse('${b['episodeIndex'] ?? 0}') ?? 0;
        return ea.compareTo(eb);
      });
      final first = list.first;
      String cover = '';
      for (final t in list) {
        final cv = (t['cover'] ?? '').toString();
        if (cv.isNotEmpty) {
          cover = cv;
          break;
        }
      }
      groups.add(_SeriesGroup(
        keyId: key,
        seriesId: (first['seriesId'] ?? '').toString(),
        title: (first['seriesTitle'] ?? '未命名剧集').toString(),
        cover: cover,
        tasks: list,
      ));
    }
    // 有进行中任务的剧排在前面
    groups.sort((a, b) {
      if (a.hasActive != b.hasActive) return a.hasActive ? -1 : 1;
      return 0;
    });
    return groups;
  }

  Future<void> _clearCompleted() async {
    final ids = _tasks
        .where((t) => (t['status'] ?? '').toString() == 'completed')
        .map((t) => (t['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      title: '清空已完成缓存',
      content: '确定删除全部已完成缓存的 ${ids.length} 集视频吗？',
      confirmText: '清空',
      destructive: true,
    );
    if (ok != true) return;
    await LvguoCore.instance.downloadDeleteBatch(ids: ids);
    await _load(silent: true);
  }

  Future<void> _deleteSeries(_SeriesGroup g) async {
    final ids = g.tasks.map((t) => (t['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
    if (ids.isEmpty) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      title: '删除整部剧缓存',
      content: '确定删除《${g.title}》的全部 ${ids.length} 集缓存吗？',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true) return;
    await LvguoCore.instance.downloadDeleteBatch(ids: ids);
    await _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;

    final allGroups = _buildGroups();
    final activeGroups = allGroups.where((g) => g.hasActive).toList();
    final completedGroups = allGroups.where((g) => g.completedCount > 0).toList();
    final shown = switch (_filter) {
      1 => activeGroups,
      2 => completedGroups,
      _ => allGroups,
    };

    num totalCachedBytes = 0;
    for (final g in allGroups) {
      totalCachedBytes += g.cachedBytes;
    }

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : RefreshIndicator(
                  edgeOffset: topPad + 60,
                  onRefresh: () => _load(),
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: topPad + 58)),

                      SliverToBoxAdapter(
                        child: AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          child: _showPrefs ? _prefsStrip(c) : const SizedBox.shrink(),
                        ),
                      ),

                      // 筛选条显示「剧的数量」
                      if (allGroups.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                            child: Row(
                              children: [
                                _filterTab(c, 0, '全部', allGroups.length),
                                const SizedBox(width: 16),
                                _filterTab(c, 1, '下载中', activeGroups.length),
                                const SizedBox(width: 16),
                                _filterTab(c, 2, '已完成', completedGroups.length),
                                const Spacer(),
                                Text(
                                  fmtBytes(totalCachedBytes),
                                  style: TextStyle(
                                    color: c.t3,
                                    fontSize: 12,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                      if (shown.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.only(bottom: 48 + botPad),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    CupertinoIcons.arrow_down_circle,
                                    size: 38,
                                    color: c.t3.withValues(alpha: 0.45),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _filter == 1
                                        ? '暂无下载中的剧集'
                                        : (_filter == 2 ? '暂无已完成的缓存' : '暂无离线缓存'),
                                    style: TextStyle(color: c.t3, fontSize: 13.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(16, 0, 16, 28 + botPad),
                          sliver: SliverList.separated(
                            itemCount: shown.length,
                            separatorBuilder: (_, __) => Divider(height: 1, color: c.sep.withValues(alpha: 0.5)),
                            itemBuilder: (_, i) => _seriesRow(c, shown[i]),
                          ),
                        ),
                    ],
                  ),
                ),

          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: TopProgressiveHeader(
              fadeTail: 12,
              maxSigma: 16,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(CupertinoIcons.chevron_back, color: c.t1, size: 20),
                      ),
                      Text(
                        '下载管理',
                        style: TextStyle(
                          color: c.t1,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const Spacer(),
                      if (completedGroups.isNotEmpty)
                        TextButton(
                          onPressed: _clearCompleted,
                          style: TextButton.styleFrom(
                            foregroundColor: c.t2,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          child: const Text('清空', style: TextStyle(fontSize: 13)),
                        ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        onPressed: () => setState(() => _showPrefs = !_showPrefs),
                        icon: Icon(
                          CupertinoIcons.slider_horizontal_3,
                          size: 19,
                          color: _showPrefs ? c.accentText : c.t2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterTab(LvguoColors c, int idx, String label, int count) {
    final on = _filter == idx;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _filter = idx),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count > 0 ? '$label $count' : label,
            style: TextStyle(
              color: on ? c.t1 : c.t2,
              fontSize: 13.5,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: on ? 16 : 0,
            height: 2.2,
            decoration: BoxDecoration(
              color: c.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _prefsStrip(LvguoColors c) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: c.sep.withValues(alpha: 0.5), width: 0.6),
          bottom: BorderSide(color: c.sep.withValues(alpha: 0.5), width: 0.6),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text('缓存画质', style: TextStyle(color: c.t2, fontSize: 12.5)),
              const Spacer(),
              for (final q in const ['1080p', '720p', '540p'])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: GestureDetector(
                    onTap: () => _savePrefs(quality: q),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _dlQuality == q ? c.accent : c.fill2,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        q,
                        style: TextStyle(
                          color: _dlQuality == q ? c.accentInk : c.t2,
                          fontSize: 11.5,
                          fontWeight: _dlQuality == q ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('同时下载数', style: TextStyle(color: c.t2, fontSize: 12.5)),
              const Spacer(),
              for (final n in const [1, 2, 3, 5])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: GestureDetector(
                    onTap: () => _savePrefs(maxConcurrent: n),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _maxConcurrent == n ? c.accent : c.fill2,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$n',
                        style: TextStyle(
                          color: _maxConcurrent == n ? c.accentInk : c.t2,
                          fontSize: 11.5,
                          fontWeight: _maxConcurrent == n ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _seriesRow(LvguoColors c, _SeriesGroup g) {
    final pct = g.aggregateProgress;
    final statusText = g.hasActive
        ? '下载中 · 已完成 ${g.completedCount}/${g.totalCount} 集'
        : '共 ${g.totalCount} 集 · ${fmtBytes(g.cachedBytes)}';

    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _SeriesDownloadDetailPage(
            seriesKey: g.keyId,
            seriesId: g.seriesId,
            title: g.title,
            cover: g.cover,
            onlyActive: _filter == 1,
          ),
        ),
      ).then((_) => _load(silent: true)),
      onLongPress: () {
        HapticFeedback.mediumImpact();
        _deleteSeries(g);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: SizedBox(
                width: 48,
                height: 64,
                child: g.cover.isNotEmpty
                    ? CachedNetworkImage(imageUrl: g.cover, memCacheWidth: 180, fit: BoxFit.cover)
                    : Container(
                        color: c.fill,
                        child: Icon(CupertinoIcons.film, color: c.t3, size: 20),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.t1, fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: g.hasActive ? c.accentText : c.t2,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (g.hasActive)
                        Text(
                          '${(pct * 100).round()}%',
                          style: TextStyle(
                            color: c.t2,
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                  if (g.hasActive) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: pct > 0 ? pct : null,
                        minHeight: 3,
                        backgroundColor: c.fill2,
                        valueColor: AlwaysStoppedAnimation(c.accent),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(CupertinoIcons.chevron_right, size: 16, color: c.t3),
          ],
        ),
      ),
    );
  }
}

/// 单部剧的分集缓存明细页（点击下载列表里的剧进入）
class _SeriesDownloadDetailPage extends StatefulWidget {
  final String seriesKey;
  final String seriesId;
  final String title;
  final String cover;
  final bool onlyActive;

  const _SeriesDownloadDetailPage({
    required this.seriesKey,
    required this.seriesId,
    required this.title,
    required this.cover,
    this.onlyActive = false,
  });

  @override
  State<_SeriesDownloadDetailPage> createState() => _SeriesDownloadDetailPageState();
}

class _SeriesDownloadDetailPageState extends State<_SeriesDownloadDetailPage> {
  List<Map<String, dynamic>> _tasks = [];
  bool _loading = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final all = await LvguoCore.instance.downloadList();
      final filtered = all.where((t) {
        final sid = (t['seriesId'] ?? '').toString().trim();
        final title = (t['seriesTitle'] ?? '未命名剧集').toString().trim();
        final key = sid.isNotEmpty ? sid : title;
        if (key != widget.seriesKey) return false;
        if (widget.onlyActive && (t['status'] ?? '') == 'completed') return false;
        return true;
      }).toList()
        ..sort((a, b) {
          final ea = int.tryParse('${a['episodeIndex'] ?? 0}') ?? 0;
          final eb = int.tryParse('${b['episodeIndex'] ?? 0}') ?? 0;
          return ea.compareTo(eb);
        });
      if (!mounted) return;
      setState(() {
        _tasks = filtered;
        _loading = false;
      });
    } catch (_) {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  Future<void> _action(String id, String act) async {
    try {
      await LvguoCore.instance.downloadAction(id, act);
      await _load(silent: true);
    } catch (_) {}
  }

  Future<void> _deleteAll() async {
    final ids = _tasks.map((t) => (t['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
    if (ids.isEmpty) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      title: '删除本剧缓存',
      content: '确定删除《${widget.title}》的 ${ids.length} 集缓存吗？',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true) return;
    await LvguoCore.instance.downloadDeleteBatch(ids: ids);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _tasks.isEmpty
                  ? Center(
                      child: Text('暂无分集任务', style: TextStyle(color: c.t3, fontSize: 13.5)),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(16, topPad + 60, 16, 28 + botPad),
                      itemCount: _tasks.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: c.sep.withValues(alpha: 0.5)),
                      itemBuilder: (_, i) => _epRow(c, _tasks[i]),
                    ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: TopProgressiveHeader(
              fadeTail: 12,
              maxSigma: 16,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(CupertinoIcons.chevron_back, color: c.t1, size: 20),
                      ),
                      Expanded(
                        child: Text(
                          '${widget.title} (${_tasks.length}集)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.t1, fontSize: 16.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (_tasks.isNotEmpty)
                        TextButton(
                          onPressed: _deleteAll,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFE5484D),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          child: const Text('全删', style: TextStyle(fontSize: 13)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _epRow(LvguoColors c, Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    final ep = int.tryParse('${t['episodeIndex'] ?? 1}') ?? 1;
    final status = (t['status'] ?? '').toString();
    final isDone = status == 'completed';
    final isPaused = status == 'paused';
    final isFailed = status == 'failed';
    final progressRaw = (t['progress'] is num) ? (t['progress'] as num).toDouble() : 0.0;
    final progress = (progressRaw > 1 ? progressRaw / 100.0 : progressRaw).clamp(0.0, 1.0);
    final dlBytes = (t['downloadedBytes'] is num) ? (t['downloadedBytes'] as num) : 0;
    final totBytes = (t['totalBytes'] is num) ? (t['totalBytes'] as num) : 0;
    final quality = (t['definition'] ?? '').toString();

    final statusLabel = isDone
        ? '${fmtBytes(totBytes > 0 ? totBytes : dlBytes)}${quality.isNotEmpty ? ' · $quality' : ''}'
        : (isFailed
            ? '下载失败'
            : (isPaused
                ? '已暂停 · ${(progress * 100).round()}%'
                : (status == 'queued'
                    ? '等待中'
                    : '${(progress * 100).round()}% · ${fmtBytes(dlBytes)}${totBytes > 0 ? ' / ${fmtBytes(totBytes)}' : ''}')));

    return InkWell(
      onTap: isDone && widget.seriesId.isNotEmpty
          ? () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PlayerPage(
                    seriesId: widget.seriesId,
                    initialEpisodeIndex: (ep - 1).clamp(0, 9999),
                    titleHint: widget.title,
                  ),
                ),
              )
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDone ? c.accentSoft : c.fill2,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$ep',
                style: TextStyle(
                  color: isDone ? c.accentText : c.t1,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '第 $ep 集',
                    style: TextStyle(color: c.t1, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    statusLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isFailed ? const Color(0xFFE5484D) : c.t2,
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (!isDone && !isFailed) ...[
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                        minHeight: 2.5,
                        backgroundColor: c.fill2,
                        valueColor: AlwaysStoppedAnimation(isPaused ? c.t3 : c.accent),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (isDone)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: widget.seriesId.isEmpty
                    ? null
                    : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlayerPage(
                              seriesId: widget.seriesId,
                              initialEpisodeIndex: (ep - 1).clamp(0, 9999),
                              titleHint: widget.title,
                            ),
                          ),
                        ),
                icon: Icon(CupertinoIcons.play_fill, color: c.accentText, size: 17),
              )
            else if (isFailed)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: () => _action(id, 'retry'),
                icon: Icon(CupertinoIcons.refresh, color: c.t2, size: 17),
              )
            else
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: () => _action(id, isPaused ? 'resume' : 'pause'),
                icon: Icon(
                  isPaused ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
                  color: c.t2,
                  size: 16,
                ),
              ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
              onPressed: () => _action(id, 'delete'),
              icon: Icon(CupertinoIcons.trash, color: c.t3, size: 16),
            ),
          ],
        ),
      ),
    );
  }
}
