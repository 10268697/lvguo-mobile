import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';
import 'player_page.dart';

class CreatorPage extends StatefulWidget {
  final String id;
  final String name;
  final String role;
  final String avatar;
  final String encryptedId;
  final String kind;

  const CreatorPage({
    super.key,
    this.id = '',
    required this.name,
    this.role = '',
    this.avatar = '',
    this.encryptedId = '',
    this.kind = '',
  });

  @override
  State<CreatorPage> createState() => _CreatorPageState();
}

class _CreatorPageState extends State<CreatorPage> with SingleTickerProviderStateMixin {
  Map<String, dynamic> _profile = {};
  List<Map<String, dynamic>> _works = [];
  List<Map<String, dynamic>> _collaborators = [];
  bool _loading = true;
  late final AnimationController _skCtrl;

  @override
  void initState() {
    super.initState();
    _skCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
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
    bool darkOnHero = false,
    required LvguoColors c,
  }) {
    return AnimatedBuilder(
      animation: _skCtrl,
      builder: (_, __) {
        final t = _skCtrl.value;
        final color = darkOnHero
            ? Colors.white.withValues(alpha: 0.14 + 0.10 * t)
            : (c.isDark
                ? Colors.white.withValues(alpha: 0.08 + 0.06 * t)
                : Colors.black.withValues(alpha: 0.06 + 0.05 * t));
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
          ),
        );
      },
    );
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final profRes = await LvguoCore.instance
          .creatorProfile(
            id: widget.id,
            name: widget.name,
            kind: widget.kind,
            role: widget.role,
            avatar: widget.avatar,
            encryptedId: widget.encryptedId,
          )
          .catchError((_) => <String, dynamic>{});

      final profile = profRes['profile'] is Map
          ? Map<String, dynamic>.from(profRes['profile'] as Map)
          : profRes;

      List<Map<String, dynamic>> works = [];
      if (profRes['items'] is List && (profRes['items'] as List).isNotEmpty) {
        works = (profRes['items'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } else {
        final worksRes = await LvguoCore.instance
            .creatorWorks(
              id: widget.id,
              name: widget.name,
              kind: widget.kind,
              encryptedId: widget.encryptedId,
            )
            .catchError((_) => <String, dynamic>{});
        final raw = worksRes['items'] ?? worksRes['works'];
        if (raw is List) {
          works = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }

      final collabs = (profRes['collaborators'] is List)
          ? (profRes['collaborators'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      if (!mounted) return;
      setState(() {
        _profile = profile;
        _works = works;
        _collaborators = collabs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatCount(num n) {
    if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    return '${n.toInt()}';
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final name = (_profile['name'] ?? widget.name).toString();
    final role = (_profile['role'] ?? widget.role).toString();
    final avatar = (_profile['avatar'] ?? widget.avatar).toString();
    final cover = (_profile['cover'] ?? '').toString();
    final heroBg = avatar.isNotEmpty ? avatar : cover;
    final intro = (_profile['intro'] ?? _profile['bio'] ?? '').toString().trim();
    final creatorId = (_profile['id'] ?? widget.id).toString();
    final worksCount = (_profile['worksCount'] is num)
        ? (_profile['worksCount'] as num).toInt()
        : _works.length;
    final totalPlays = (_profile['totalPlays'] is num) ? (_profile['totalPlays'] as num) : 0;
    final tags = (_profile['tags'] is List)
        ? (_profile['tags'] as List).map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    final works = _works;

    return Scaffold(
      backgroundColor: c.bg,
      body: CustomScrollView(
        slivers: [
          // 顶部沉浸式红果官方主演头图区
          SliverToBoxAdapter(
            child: Stack(
              children: [
                if (heroBg.isNotEmpty)
                  Positioned.fill(
                    child: ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                        child: CachedNetworkImage(
                          imageUrl: heroBg,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => const ColoredBox(color: Color(0xFF2B2220)),
                        ),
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
                          colors: [Color(0xFF3A2C2A), Color(0xFF1F1C1D)],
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
                          Colors.black.withValues(alpha: 0.34),
                          Colors.black.withValues(alpha: 0.56),
                          Colors.black.withValues(alpha: 0.72),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, topPad + 6, 16, 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 顶部返回栏 + 右侧规整数据胶囊
                      Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.maybePop(context),
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.24),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.chevron_back,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.18),
                                width: 0.7,
                              ),
                            ),
                            child: _loading
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _skBox(width: 34, height: 14, radius: 5, darkOnHero: true, c: c),
                                      const SizedBox(width: 16),
                                      _skBox(width: 48, height: 14, radius: 5, darkOnHero: true, c: c),
                                      const SizedBox(width: 16),
                                      _skBox(width: 34, height: 14, radius: 5, darkOnHero: true, c: c),
                                    ],
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _statCol('$worksCount', '作品'),
                                      if (totalPlays > 0) ...[
                                        _statDivider(),
                                        _statCol(_formatCount(totalPlays), '累计播放'),
                                      ],
                                      if (_collaborators.isNotEmpty) ...[
                                        _statDivider(),
                                        _statCol('${_collaborators.length}', '合作搭档'),
                                      ],
                                    ],
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      // 头像 + 名称 + 认证标识 + ID
                      Row(
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white70, width: 2),
                            ),
                            child: ClipOval(
                              child: avatar.isNotEmpty
                                  ? CachedNetworkImage(imageUrl: avatar, fit: BoxFit.cover)
                                  : const ColoredBox(
                                      color: Color(0xFF3A3A3C),
                                      child: Icon(CupertinoIcons.person_fill, size: 32, color: Colors.white70),
                                    ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 21,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.22),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: const Text(
                                        '创作者',
                                        style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Container(
                                      width: 15,
                                      height: 15,
                                      alignment: Alignment.center,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFFFA800),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Text(
                                        'V',
                                        style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        role.isNotEmpty ? role : '主演 / 创作者',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 12.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      // 擅长题材 / 荣誉标签条（加载中用骨架占位，避免 0 值闪烁）
                      if (_loading) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            _skBox(width: 110, height: 22, radius: 11, darkOnHero: true, c: c),
                            const SizedBox(width: 8),
                            _skBox(width: 68, height: 22, radius: 11, darkOnHero: true, c: c),
                            const SizedBox(width: 8),
                            _skBox(width: 74, height: 22, radius: 11, darkOnHero: true, c: c),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _skBox(width: double.infinity, height: 13, radius: 6, darkOnHero: true, c: c),
                        const SizedBox(height: 7),
                        _skBox(width: 210, height: 13, radius: 6, darkOnHero: true, c: c),
                      ] else ...[
                        if (tags.isNotEmpty || totalPlays >= 10000000) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 26,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                if (totalPlays >= 10000000)
                                  _badgeChip('🔥 ${_formatCount(totalPlays)}播放剧主演'),
                                ...tags.take(6).map((t) => _badgeChip(t)),
                              ],
                            ),
                          ),
                        ],
                        // 个人简介
                        if (intro.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            intro,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.86),
                              fontSize: 12.5,
                              height: 1.48,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                // 底部圆角过渡
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    height: 16,
                    decoration: BoxDecoration(
                      color: c.bg,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 常合作演员横向头像区
          if (_collaborators.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('合作演员', style: TextStyle(color: c.t1, fontSize: 14, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 82,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _collaborators.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 14),
                        itemBuilder: (_, i) {
                          final co = _collaborators[i];
                          final coAvatar = (co['avatar'] ?? '').toString();
                          final coName = (co['name'] ?? '').toString();
                          final coCount = (co['count'] is num) ? (co['count'] as num).toInt() : 0;
                          return GestureDetector(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => CreatorPage(
                                  id: (co['id'] ?? '').toString(),
                                  name: coName,
                                  role: (co['role'] ?? '').toString(),
                                  avatar: coAvatar,
                                  encryptedId: (co['encryptedId'] ?? '').toString(),
                                  kind: (co['kind'] ?? 'actor').toString(),
                                ),
                              ),
                            ),
                            child: SizedBox(
                              width: 58,
                              child: Column(
                                children: [
                                  CircleAvatar(
                                    radius: 22,
                                    backgroundColor: c.fill2,
                                    backgroundImage: coAvatar.isNotEmpty ? CachedNetworkImageProvider(coAvatar) : null,
                                    child: coAvatar.isEmpty
                                        ? Icon(CupertinoIcons.person_fill, size: 18, color: c.t3)
                                        : null,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    coName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: c.t1, fontSize: 11, fontWeight: FontWeight.w500),
                                  ),
                                  if (coCount > 0)
                                    Text(
                                      '合作$coCount部',
                                      style: TextStyle(color: c.t3, fontSize: 9.5),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 作品栏头部
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  if (_loading)
                    _skBox(width: 78, height: 18, radius: 6, c: c)
                  else
                    Text(
                      '作品 ($worksCount)',
                      style: TextStyle(color: c.t1, fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                ],
              ),
            ),
          ),

          if (_loading)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(14, 0, 14, 24 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: Responsive.isTablet(context) ? 5 : 3,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.56,
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, __) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _skBox(width: double.infinity, height: double.infinity, radius: 10, c: c),
                      ),
                      const SizedBox(height: 7),
                      _skBox(width: 84, height: 12, radius: 5, c: c),
                      const SizedBox(height: 5),
                      _skBox(width: 56, height: 10, radius: 4, c: c),
                    ],
                  ),
                  childCount: Responsive.isTablet(context) ? 10 : 9,
                ),
              ),
            )
          else if (works.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text('暂无关联作品', style: TextStyle(color: c.t2, fontSize: 13)),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(14, 0, 14, 24 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: Responsive.isTablet(context) ? 5 : 3,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.56,
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) {
                    final it = works[i];
                    final id = pickId(it);
                    final poster = pickCover(it);
                    final title = pickTitle(it);
                    final ep = pickEpisodeCount(it);
                    final plays = (it['plays'] is num) ? (it['plays'] as num) : 0;
                    final cat = (it['category'] ?? '').toString().split(',').first.trim();
                    final sub = [if (cat.isNotEmpty) cat, if (ep > 0) '$ep集'].join(' · ');

                    return GestureDetector(
                      onTap: id.isEmpty
                          ? null
                          : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PlayerPage(seriesId: id, titleHint: pickTitle(it)),
                                ),
                              ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  poster.isNotEmpty
                                      ? CachedNetworkImage(imageUrl: poster, fit: BoxFit.cover)
                                      : ColoredBox(color: c.fill2),
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(6, 18, 6, 5),
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [Colors.transparent, Color(0xCC000000)],
                                        ),
                                      ),
                                      child: plays > 0
                                          ? Row(
                                              children: [
                                                const Icon(Icons.local_fire_department_rounded,
                                                    color: Color(0xFFFF8A50), size: 12),
                                                const SizedBox(width: 2),
                                                Expanded(
                                                  child: Text(
                                                    '${_formatCount(plays)}热度',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 10.5,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            )
                                          : (ep > 0
                                              ? Text(
                                                  '全$ep集',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                )
                                              : const SizedBox.shrink()),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.t1, fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          if (sub.isNotEmpty) ...[
                            const SizedBox(height: 1.5),
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.t3, fontSize: 11),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                  childCount: works.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _badgeChip(String label) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _statDivider() {
    return Container(
      width: 0.7,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: Colors.white.withValues(alpha: 0.18),
    );
  }

  Widget _statCol(String val, String label) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          val,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: 9.5,
            height: 1.0,
          ),
        ),
      ],
    );
  }
}
