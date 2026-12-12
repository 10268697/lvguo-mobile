import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'creator_page.dart';
import 'downloads_page.dart';
import 'login_page.dart';
import 'player_page.dart';
import 'search_page.dart';

class DetailPage extends StatefulWidget {
  final String seriesId;
  final Map<String, dynamic>? preview;
  const DetailPage({super.key, required this.seriesId, this.preview});

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with SingleTickerProviderStateMixin {
  late String _currentId;
  late final AnimationController _skCtrl;
  Map<String, dynamic> _detail = {};
  List<Map<String, dynamic>> _episodes = [];
  List<Map<String, dynamic>> _seasons = [];
  bool _loading = true;
  bool _favorited = false;
  bool _reserved = false;
  bool _introExpanded = false;

  @override
  void initState() {
    super.initState();
    _skCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _currentId = widget.seriesId;
    if (widget.preview != null) {
      _detail = Map<String, dynamic>.from(widget.preview!);
    }
    _load();
  }

  @override
  void dispose() {
    _skCtrl.dispose();
    super.dispose();
  }

  Widget _skBox({
    double? width,
    required double height,
    double radius = 8,
    bool onDark = false,
  }) {
    final c = LvguoColors.of(context);
    final base = onDark
        ? Colors.white.withValues(alpha: 0.16)
        : (c.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.07));
    return AnimatedBuilder(
      animation: _skCtrl,
      builder: (_, __) {
        final alpha = 0.45 + 0.55 * _skCtrl.value;
        return Opacity(
          opacity: alpha,
          child: Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(radius),
            ),
          ),
        );
      },
    );
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        LvguoCore.instance.detail(_currentId, noCache: true),
        LvguoCore.instance.seasons(_currentId).catchError((_) => <String, dynamic>{}),
      ]);
      final d = results[0];
      final s = results[1];
      final eps = (d['episodes'] is List)
          ? (d['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final sList = (s['items'] is List)
          ? (s['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : (s['seasons'] is List
              ? (s['seasons'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : <Map<String, dynamic>>[]);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _episodes = eps;
        _seasons = sList;
        _favorited = d['favorited'] == true || d['inFavorites'] == true;
        _reserved = d['reserved'] == true;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _toggleFav() async {
    if (!AppState.instance.loggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    final next = !_favorited;
    setState(() => _favorited = next);
    try {
      await LvguoCore.instance.favoriteSet(_currentId, next);
      AppState.instance.markDirty(fav: true);
    } catch (_) {
      if (mounted) setState(() => _favorited = !next);
    }
  }

  Future<void> _toggleResv() async {
    if (!AppState.instance.loggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    final next = !_reserved;
    setState(() => _reserved = next);
    try {
      await LvguoCore.instance.reservationSet(_currentId, next);
      AppState.instance.markDirty(resv: true);
    } catch (_) {
      if (mounted) setState(() => _reserved = !next);
    }
  }

  void _playAt(int idx) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          seriesId: _currentId,
          initialEpisodeIndex: idx,
          titleHint: pickTitle(_detail),
        ),
      ),
    );
  }

  String _fmtNum(num n) {
    if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    return '${n.toInt()}';
  }

  Future<void> _openBatchDownload() async {
    if (_episodes.isEmpty) return;
    final selected = <int>{};
    final c = LvguoColors.of(context);
    await showGlassSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => LiquidSheet(
          height: MediaQuery.sizeOf(ctx).height * 0.66,
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.paddingOf(ctx).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('选择离线缓存集数', style: TextStyle(color: c.t1, fontSize: 16, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setS(() {
                      if (selected.length == _episodes.length) {
                        selected.clear();
                      } else {
                        selected.addAll(List.generate(_episodes.length, (i) => i));
                      }
                    }),
                    child: Text(selected.length == _episodes.length ? '取消全选' : '全选'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: GridView.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: Responsive.isTablet(ctx) ? 8 : 5,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.5,
                  ),
                  itemCount: _episodes.length,
                  itemBuilder: (_, i) {
                    final on = selected.contains(i);
                    return GestureDetector(
                      onTap: () => setS(() {
                        if (on) {
                          selected.remove(i);
                        } else {
                          selected.add(i);
                        }
                      }),
                      child: Container(
                        decoration: BoxDecoration(
                          color: on ? c.accent : c.fill2,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            color: on ? c.accentInk : c.t1,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton.icon(
                  onPressed: selected.isEmpty
                      ? null
                      : () async {
                          final title = pickTitle(_detail);
                          final cover = pickCover(_detail);
                          final sorted = selected.toList()..sort();
                          final epsPayload = sorted.map((i) {
                            final ep = _episodes[i];
                            return {
                              'vid': (ep['vid'] ?? ep['itemId'] ?? ep['id'] ?? '').toString(),
                              'episodeIndex': i + 1,
                            };
                          }).toList();
                          final nav = Navigator.of(context);
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await LvguoCore.instance.downloadAddBatch(
                              seriesId: _currentId,
                              seriesTitle: title,
                              cover: cover,
                              definition: AppState.instance.preferredQuality,
                              episodes: epsPayload,
                            );
                            AppState.instance.markDirty(download: true);
                            AppState.instance.refreshDownloadSummary();
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              showLvguoToast(
                                context,
                                '已添加 ${epsPayload.length} 集到离线缓存',
                                action: SnackBarAction(
                                  label: '查看',
                                  onPressed: () {
                                    if (nav.mounted) {
                                      nav.push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
                                    }
                                  },
                                ),
                              );
                            }
                          } catch (e) {
                            if (ctx.mounted) {
                              showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
                            }
                          }
                        },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text('缓存所选 (${selected.length} 集)'),
                  style: FilledButton.styleFrom(
                    backgroundColor: c.accent,
                    foregroundColor: c.accentInk,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isTab = Responsive.isTablet(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final title = pickTitle(_detail);
    final cover = pickCover(_detail);
    final intro = (_detail['intro'] ?? _detail['abstract'] ?? _detail['description'] ?? '').toString().trim();
    final epTotal = _episodes.isNotEmpty ? _episodes.length : pickEpisodeCount(_detail);
    final lastIdx = int.tryParse((_detail['lastEpisode'] ?? _detail['progressIndex'] ?? '0').toString()) ?? 0;

    // 指标数据（对齐红果官方详情页三栏指标）
    final scoreRaw = _detail['score'] ?? _detail['rating'];
    final scoreNum = (scoreRaw is num) ? scoreRaw.toDouble() : double.tryParse('$scoreRaw') ?? 0;
    final playsNum = (_detail['plays'] is num) ? (_detail['plays'] as num) : 0;
    final favNum = (_detail['favorites'] is num)
        ? (_detail['favorites'] as num)
        : ((_detail['collectCount'] is num) ? (_detail['collectCount'] as num) : 0);

    // 题材标签
    final rawTags = <String>[];
    if (_detail['tags'] is List) {
      for (final t in (_detail['tags'] as List)) {
        final s = t.toString().trim();
        if (s.isNotEmpty && !rawTags.contains(s)) rawTags.add(s);
      }
    }
    final catStr = (_detail['category'] ?? '').toString();
    if (catStr.isNotEmpty) {
      for (final part in catStr.split(RegExp(r'[,，/·\s]+'))) {
        final s = part.trim();
        if (s.isNotEmpty && !rawTags.contains(s)) rawTags.add(s);
      }
    }

    // 演职员列表
    final cast = <Map<String, dynamic>>[];
    if (_detail['cast'] is List) {
      for (final item in (_detail['cast'] as List)) {
        if (item is Map) {
          final m = Map<String, dynamic>.from(item);
          if ((m['name'] ?? '').toString().trim().isNotEmpty) {
            cast.add(m);
          }
        }
      }
    }
    final author = (_detail['author'] ?? '').toString().trim();
    if (cast.isEmpty && author.isNotEmpty) {
      cast.add({
        'name': author,
        'role': '原著作者',
        'id': (_detail['authorId'] ?? '').toString(),
        'avatar': (_detail['authorAvatar'] ?? '').toString(),
        'kind': 'author',
      });
    }

    final heroContent = Stack(
      children: [
        if (cover.isNotEmpty)
          Positioned.fill(
            child: ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
              ),
            ),
          )
        else
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF4A2528), Color(0xFF241A1C)],
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.36),
                  Colors.black.withValues(alpha: 0.52),
                  Colors.black.withValues(alpha: 0.72),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, topPad + 58, 16, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面 + 剧名 + 全X集 + 立即观看/收藏
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: isTab ? 116 : 98,
                    height: isTab ? 158 : 136,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.42),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(color: Colors.white12),
                          if (cover.isNotEmpty)
                            CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.22),
                                width: 0.8,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: SizedBox(
                      height: isTab ? 158 : 136,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title.isNotEmpty)
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                                height: 1.24,
                              ),
                            )
                          else
                            _skBox(width: 170, height: 22, radius: 6, onDark: true),
                          const SizedBox(height: 6),
                          if (_loading && epTotal == 0)
                            _skBox(width: 140, height: 20, radius: 5, onDark: true)
                          else ...[
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    epTotal > 0 ? '全$epTotal集' : '待上线',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.88),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (lastIdx > 0)
                                  Text(
                                    '看到第$lastIdx集',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.72),
                                      fontSize: 11.5,
                                    ),
                                  ),
                              ],
                            ),
                            if (!_loading && (scoreNum > 0 || playsNum > 0 || favNum > 0)) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (scoreNum > 0)
                                    _inlineHeroStat(Icons.stars_rounded, '${scoreNum.toStringAsFixed(1)}分'),
                                  if (playsNum > 0)
                                    _inlineHeroStat(Icons.local_fire_department_rounded, '${_fmtNum(playsNum)}热度'),
                                  if (favNum > 0)
                                    _inlineHeroStat(Icons.star_rounded, '${_fmtNum(favNum)}收藏'),
                                ],
                              ),
                            ],
                          ],
                          const Spacer(),
                          if (_loading)
                            Row(
                              children: [
                                Expanded(child: _skBox(height: 38, radius: 19, onDark: true)),
                                const SizedBox(width: 8),
                                _skBox(width: 74, height: 38, radius: 19, onDark: true),
                              ],
                            )
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: SizedBox(
                                    height: 38,
                                    child: FilledButton.icon(
                                      onPressed: _episodes.isEmpty
                                          ? _toggleResv
                                          : () => _playAt(lastIdx > 0 ? lastIdx - 1 : 0),
                                      icon: Icon(
                                        _episodes.isEmpty
                                            ? (_reserved ? Icons.notifications_active_rounded : Icons.notifications_none_rounded)
                                            : Icons.play_arrow_rounded,
                                        size: 19,
                                      ),
                                      label: Text(
                                        _episodes.isEmpty
                                            ? (_reserved ? '已预约' : '预约上线')
                                            : (lastIdx > 0 ? '继续第$lastIdx集' : '立即观看'),
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                      ),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: c.accent,
                                        foregroundColor: c.accentInk,
                                        padding: const EdgeInsets.symmetric(horizontal: 12),
                                        shape: const StadiumBorder(),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: _toggleFav,
                                  child: Container(
                                    height: 38,
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    decoration: BoxDecoration(
                                      color: _favorited
                                          ? const Color(0xFFFFC94D).withValues(alpha: 0.24)
                                          : Colors.white.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(19),
                                      border: Border.all(
                                        color: _favorited
                                            ? const Color(0xFFFF4D6A).withValues(alpha: 0.48)
                                            : Colors.white.withValues(alpha: 0.22),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _favorited ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                                          size: 15,
                                          color: _favorited ? const Color(0xFFFF4D6A) : Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _favorited ? '已追' : '追剧',
                                          style: TextStyle(
                                            color: _favorited ? const Color(0xFFFF4D6A) : Colors.white,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              // 加载中简介骨架屏
              if (_loading) ...[
                const SizedBox(height: 16),
                _skBox(width: 64, height: 15, radius: 5, onDark: true),
                const SizedBox(height: 8),
                _skBox(width: double.infinity, height: 13, radius: 4, onDark: true),
                const SizedBox(height: 6),
                _skBox(width: 220, height: 13, radius: 4, onDark: true),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _skBox(width: 58, height: 22, radius: 11, onDark: true),
                    const SizedBox(width: 8),
                    _skBox(width: 66, height: 22, radius: 11, onDark: true),
                    const SizedBox(width: 8),
                    _skBox(width: 52, height: 22, radius: 11, onDark: true),
                  ],
                ),
              ],

              // 剧情简介 + 题材标签
              if (!_loading && (intro.isNotEmpty || rawTags.isNotEmpty)) ...[
                const SizedBox(height: 16),
                const Text(
                  '剧情简介',
                  style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                if (intro.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: () => setState(() => _introExpanded = !_introExpanded),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          intro,
                          maxLines: _introExpanded ? 12 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.84),
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                        if (intro.length > 48)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              _introExpanded ? '收起' : '展开全部',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (rawTags.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 6,
                    children: rawTags.take(6).map((t) {
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => SearchPage(initialQuery: t)),
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                              width: 0.6,
                            ),
                          ),
                          child: Text(
                            '$t ›',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.90), fontSize: 11.5),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],

              // 演职员横向头像栏（点击进主演主页）
              if (cast.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  '主演与主创',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 94,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: cast.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 14),
                    itemBuilder: (_, i) {
                      final m = cast[i];
                      final name = (m['name'] ?? '').toString();
                      final role = (m['role'] ?? '').toString();
                      final avatar = (m['avatar'] ?? '').toString();
                      return GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CreatorPage(
                              id: (m['id'] ?? '').toString(),
                              name: name,
                              role: role,
                              avatar: avatar,
                              encryptedId: (m['encryptedId'] ?? '').toString(),
                              kind: (m['kind'] ?? 'actor').toString(),
                            ),
                          ),
                        ),
                        child: SizedBox(
                          width: 66,
                          child: Column(
                            children: [
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white54, width: 1.5),
                                ),
                                child: ClipOval(
                                  child: avatar.isNotEmpty
                                      ? CachedNetworkImage(imageUrl: avatar, fit: BoxFit.cover)
                                      : const ColoredBox(
                                          color: Color(0xFF3A3A3C),
                                          child: Icon(CupertinoIcons.person_fill, color: Colors.white70, size: 22),
                                        ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                              ),
                              if (role.isNotEmpty)
                                Text(
                                  role,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 10.5),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final bodySection = Transform.translate(
      offset: const Offset(0, -18),
      child: Container(
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(16, 18, 16, 28 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 多季切换
            if (_seasons.length > 1) ...[
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _seasons.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final s = _seasons[i];
                  final sid = pickId(s);
                  final on = sid == _currentId;
                  return GestureDetector(
                    onTap: () {
                      if (sid.isNotEmpty && sid != _currentId) {
                        setState(() => _currentId = sid);
                        _load();
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? c.accentSoft : c.fill2,
                        borderRadius: BorderRadius.circular(15),
                        border: on ? Border.all(color: c.accent, width: 1) : null,
                      ),
                      child: Text(
                        pickSeasonLabel(s, i),
                        style: TextStyle(
                          color: on ? c.accentText : c.t1,
                          fontSize: 12,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],

            // 选集网格
            if (_seasons.length > 1) const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  '选集',
                  style: TextStyle(color: c.t1, fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 8),
                if (_loading)
                  _skBox(width: 52, height: 15, radius: 5)
                else
                  Text(
                    '共${_episodes.length}集',
                    style: TextStyle(color: c.t2, fontSize: 12.5, fontWeight: FontWeight.w500),
                  ),
                const Spacer(),
                if (_loading)
                  _skBox(width: 78, height: 26, radius: 13)
                else if (_episodes.isNotEmpty)
                  GestureDetector(
                    onTap: _openBatchDownload,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.download_rounded, size: 14, color: c.accentText),
                          const SizedBox(width: 4),
                          Text(
                            '批量缓存',
                            style: TextStyle(color: c.accentText, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              GridView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isTab ? 8 : 6,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.42,
                ),
                itemCount: isTab ? 24 : 18,
                itemBuilder: (_, __) => _skBox(height: 36, radius: 11),
              )
            else if (_episodes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(child: Text('暂无剧集，可点击上方预约上线', style: TextStyle(color: c.t2, fontSize: 13))),
              )
            else
              GridView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isTab ? 8 : 6,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.42,
                ),
                itemCount: _episodes.length,
                itemBuilder: (_, i) {
                  final watched = (i + 1) == lastIdx;
                  return InkWell(
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => _playAt(i),
                    child: Container(
                      decoration: BoxDecoration(
                        color: watched ? c.accentSoft : c.fill2,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: watched ? c.accent : c.sep.withValues(alpha: 0.45),
                          width: watched ? 1.1 : 0.6,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: watched ? c.accentText : c.t1,
                          fontWeight: watched ? FontWeight.w700 : FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );

    Widget topGlassCircle(IconData icon, VoidCallback onTap, {double iconSize = 18}) {
      return GestureDetector(
        onTap: onTap,
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(18),
          darkOverride: true,
          clear: true,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.24),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, color: Colors.white, size: iconSize),
          ),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        // 页面下半是浅色底（选集/简介），导航键必须用深色图标；
        // 不写这一项会沿用上一页留下的值（从深色栏页面进来就是白色图标，在浅底上等于隐形）
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: c.bg,
        body: Stack(
          children: [
            SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heroContent,
                  bodySection,
                ],
              ),
            ),
            // 顶部渐进毛玻璃模糊栏 + 固定液态玻璃操作按钮（滚动后内容平滑消融不穿帮）
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: SizedBox(
                  height: topPad + 72,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const lgw.ProgressiveBlur(
                        maxSigma: 22,
                        falloff: 1.45,
                        direction: lgw.ProgressiveBlurDirection.topToBottom,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.56),
                              Colors.black.withValues(alpha: 0.26),
                              Colors.black.withValues(alpha: 0.0),
                            ],
                            stops: const [0.0, 0.58, 1.0],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Padding(
                padding: EdgeInsets.fromLTRB(14, topPad + 8, 14, 8),
                child: Row(
                  children: [
                    topGlassCircle(CupertinoIcons.chevron_back, () => Navigator.pop(context), iconSize: 18),
                    const Spacer(),
                    topGlassCircle(Icons.download_rounded, _openBatchDownload, iconSize: 18),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inlineHeroStat(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white.withValues(alpha: 0.85), size: 13.5),
        const SizedBox(width: 3),
        Text(
          text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.88),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _metricCell({
    required IconData icon,
    required String value,
    required String label,
    bool hasLeftSep = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: hasLeftSep
          ? BoxDecoration(
              border: Border(left: BorderSide(color: Colors.white.withValues(alpha: 0.16), width: 0.8)),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 15),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.68), fontSize: 11),
          ),
        ],
      ),
    );
  }
}
