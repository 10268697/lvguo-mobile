import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../core/emoji.dart';
import '../core/format.dart';
import '../core/lvguo_core.dart';
import '../core/theme.dart';
import '../pages/login_page.dart';
import 'glass.dart';

Future<void> showCommentSheet(
  BuildContext context, {
  required String seriesId,
  String vid = '',
  String title = '评论',
  bool darkOverride = false,
}) {
  return showGlassSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _CommentSheetBody(
      seriesId: seriesId,
      vid: vid,
      title: title,
      darkOverride: darkOverride,
    ),
  );
}

class _CommentSheetBody extends StatefulWidget {
  final String seriesId;
  final String vid;
  final String title;
  final bool darkOverride;
  const _CommentSheetBody({
    required this.seriesId,
    required this.vid,
    required this.title,
    this.darkOverride = false,
  });

  @override
  State<_CommentSheetBody> createState() => _CommentSheetBodyState();
}

class _CommentSheetBodyState extends State<_CommentSheetBody> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  final List<Map<String, dynamic>> _items = [];
  final Map<String, List<Map<String, dynamic>>> _repliesMap = {};
  final Set<String> _loadingReplies = {};
  final Set<String> _expandedReplies = {};

  static const _native = MethodChannel('lvguo_mobile/native');

  bool _loading = true;
  bool _sending = false;
  bool _hasMore = false;
  bool _showEmoji = false;
  bool _composerExpanded = false;
  bool _pickingImage = false;
  Uint8List? _pickedBytes;
  String? _pickedBase64;
  String _pickedName = 'comment.jpg';
  String _pickedMime = 'image/jpeg';
  int _offset = 0;
  int _total = 0;
  String? _replyToId;
  String? _replyToUser;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
    _load(reset: true);
  }

  void _onFocusChange() {
    if (!mounted) return;
    if (_focus.hasFocus) {
      setState(() {
        _composerExpanded = true;
        _showEmoji = false;
      });
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_pickingImage) return;
    if (!AppState.instance.loggedIn) {
      if (!mounted) return;
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    setState(() {
      _pickingImage = true;
      _composerExpanded = true;
    });
    try {
      final res = await _native.invokeMethod<dynamic>('pickImage');
      if (res is Map && res['ok'] == true && res['data'] is String) {
        final b64 = res['data'] as String;
        final bytes = base64Decode(b64);
        if (mounted) {
          setState(() {
            _pickedBase64 = b64;
            _pickedBytes = bytes;
            _pickedName = (res['name'] ?? 'comment.jpg').toString();
            _pickedMime = (res['mime'] ?? 'image/jpeg').toString();
          });
        }
      }
    } catch (e) {
      if (mounted) {
        showLvguoToast(context, '选择图片失败：$e');
      }
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _offset = 0;
      });
    }
    try {
      final res = await LvguoCore.instance.comments(
        id: widget.seriesId,
        vid: widget.vid,
        offset: reset ? 0 : _offset,
        noCache: reset,
      );
      final list = (res['items'] is List)
          ? (res['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final totalRaw = res['total'] ?? res['count'];
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(list);
        _total = (totalRaw is num && totalRaw > 0) ? totalRaw.toInt() : _items.length;
        _hasMore = pickHasMore(res);
        _offset = pickNextOffset(res, _items.length);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleExpandReplies(String cid) async {
    if (_expandedReplies.contains(cid)) {
      setState(() => _expandedReplies.remove(cid));
      return;
    }
    if (_repliesMap.containsKey(cid)) {
      setState(() => _expandedReplies.add(cid));
      return;
    }
    setState(() => _loadingReplies.add(cid));
    try {
      final res = await LvguoCore.instance.commentReplies(
        seriesId: widget.seriesId,
        vid: widget.vid,
        commentId: cid,
      );
      final raw = res['items'] ?? res['replies'] ?? [];
      final list = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _repliesMap[cid] = list;
          _expandedReplies.add(cid);
          _loadingReplies.remove(cid);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingReplies.remove(cid));
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _pickedBase64 == null) || _sending) return;
    if (!AppState.instance.loggedIn) {
      if (!mounted) return;
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    setState(() => _sending = true);
    try {
      final images = <Map<String, dynamic>>[];
      if (_pickedBase64 != null && _pickedBase64!.isNotEmpty) {
        final uploaded = await LvguoCore.instance.uploadCommentImage(
          base64Data: _pickedBase64!,
          name: _pickedName,
          mime: _pickedMime,
        );
        if (uploaded.isNotEmpty) {
          images.add(uploaded);
        }
      }
      final targetCid = _replyToId;
      if (targetCid != null) {
        await LvguoCore.instance.commentReply(
          seriesId: widget.seriesId,
          vid: widget.vid,
          commentId: targetCid,
          text: text,
          images: images,
        );
        _repliesMap.remove(targetCid);
      } else {
        await LvguoCore.instance.sendComment(
          id: widget.seriesId,
          vid: widget.vid,
          text: text,
          images: images,
        );
      }
      _input.clear();
      _focus.unfocus();
      setState(() {
        _replyToId = null;
        _replyToUser = null;
        _showEmoji = false;
        _composerExpanded = false;
        _pickedBase64 = null;
        _pickedBytes = null;
      });
      await _load(reset: true);
      if (targetCid != null) {
        await _toggleExpandReplies(targetCid);
      }
    } catch (e) {
      if (mounted) {
        showLvguoToast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleLike(Map<String, dynamic> item) async {
    if (!AppState.instance.loggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
      return;
    }
    final cid = (item['id'] ?? item['commentId'] ?? '').toString();
    if (cid.isEmpty) return;
    final liked = item['liked'] == true;
    final likes = (item['likes'] is num) ? (item['likes'] as num).toInt() : 0;
    setState(() {
      item['liked'] = !liked;
      item['likes'] = liked ? (likes - 1).clamp(0, 9999999) : likes + 1;
    });
    try {
      await LvguoCore.instance.commentLike(commentId: cid, liked: !liked);
    } catch (_) {}
  }

  void _startReply(String cid, String user) {
    setState(() {
      _replyToId = cid;
      _replyToUser = user;
      _composerExpanded = true;
    });
    _focus.requestFocus();
  }

  void _insertEmoji(String emoji) {
    final text = _input.text;
    final sel = _input.selection;
    if (sel.isValid && sel.start >= 0) {
      final next = text.replaceRange(sel.start, sel.end, emoji);
      _input.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + emoji.length),
      );
    } else {
      _input.text = '$text$emoji';
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.darkOverride ? LvguoColors.dark : LvguoColors.of(context);
    final kb = MediaQuery.viewInsetsOf(context).bottom;
    final padBot = MediaQuery.paddingOf(context).bottom;
    final viewPadBot = MediaQuery.viewPaddingOf(context).bottom;
    // 弹层里的 padding 可能被对话框路由消费成 0，取两者中有效的一份，
    // 否则输入区底部会完全不留白、表情行直接压在系统导航键上。
    final safeBot = padBot > 0 ? padBot : viewPadBot;
    final h = MediaQuery.sizeOf(context).height * 0.72;
    final countLabel = _total > 0 ? '$_total条评论' : '评论';

    return Padding(
      // 面板顶边固定：底边让开键盘（padding=kb）、高度同步减去 kb，
      // 两者抵消后顶边恒在 H-h，不会有整块上移/下坠，也不可能出现「浮起的输入框
      // 与还没收完的键盘重叠」。输入框留在面板内的底边，跟着这条边一起走。
      padding: EdgeInsets.only(bottom: kb),
      child: LiquidSheet(
        height: (h - kb).clamp(140.0, h),
        darkOverride: widget.darkOverride,
        floating: false,
        child: Column(
          children: [
            // 顶栏：左侧显示评论数量，右侧显示「收起」按钮
            SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      countLabel,
                      style: TextStyle(
                        color: c.t1,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: c.isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : Colors.black.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '收起',
                              style: TextStyle(
                                color: c.t2,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(CupertinoIcons.chevron_down, color: c.t2, size: 13),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 0.5, color: c.sep),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : _items.isEmpty
                      ? Center(child: Text('暂无评论，来发第一条吧', style: TextStyle(color: c.t2, fontSize: 13)))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                          itemCount: _items.length + (_hasMore ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (i == _items.length) {
                              return Center(
                                child: TextButton(
                                  onPressed: () => _load(reset: false),
                                  child: Text('加载更多评论', style: TextStyle(color: c.accentText, fontSize: 12.5)),
                                ),
                              );
                            }
                            return _buildCommentRow(c, _items[i]);
                          },
                        ),
            ),
            // 底部红果官方风输入区：默认收起为单行输入框，点击后展开加高输入框 + 表情 / 图片 / 发表工具栏
            Builder(
              builder: (_) {
                final expanded = _composerExpanded ||
                    _focus.hasFocus ||
                    _showEmoji ||
                    _replyToUser != null ||
                    _pickedBytes != null ||
                    _input.text.isNotEmpty;
                final canSend = !_sending && (_input.text.trim().isNotEmpty || _pickedBase64 != null);
                final fieldFill = widget.darkOverride
                    ? Colors.white.withValues(alpha: 0.10)
                    : c.fill2;

                // 输入区留在面板内的底边，不再浮到列表上方：
                // 面板变矮时它自然贴着键盘上沿，全程不盖住任何内容，也不会有独立位移动画。
                // 底部留白按键盘剩余高度连续计算：原来写成「有键盘 8 / 无键盘 safeBot」两档硬切，
                // 键盘收到只剩十几 dp 的那一帧，面板底边已经落到屏幕底、留白却还是 8，
                // 表情行就会被压进系统导航区，然后 kb=0 时又猛地弹开 —— 就是那一瞬的重叠。
                // 现在 safeBot+8-kb 保证「表情行底线」始终停在 H-safeBot-8 这条线上，全程不压导航区、不跳变。
                final bottomGap = safeBot + 8 - kb;
                return Container(
                  padding: EdgeInsets.fromLTRB(12, 8, 12, bottomGap < 8 ? 8 : bottomGap),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.sep, width: 0.5)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_replyToUser != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Text(
                                '回复 @$_replyToUser',
                                style: TextStyle(color: c.accentText, fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                              const Spacer(),
                              GestureDetector(
                                onTap: () => setState(() {
                                  _replyToId = null;
                                  _replyToUser = null;
                                }),
                                child: Icon(CupertinoIcons.xmark_circle_fill, size: 15, color: c.t3),
                              ),
                            ],
                          ),
                        ),
                      if (!expanded)
                        // 默认态：简洁单行输入框 + 右侧表情入口
                        Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  setState(() => _composerExpanded = true);
                                  _focus.requestFocus();
                                },
                                child: Container(
                                  height: 38,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: fieldFill,
                                    borderRadius: BorderRadius.circular(19),
                                  ),
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '有趣评论千千万，不如你也来一条？',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: c.t3, fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () {
                                _focus.unfocus();
                                setState(() {
                                  _composerExpanded = true;
                                  _showEmoji = true;
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(CupertinoIcons.smiley, size: 22, color: c.t2),
                              ),
                            ),
                            GestureDetector(
                              onTap: _pickImage,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(CupertinoIcons.photo, size: 21, color: c.t2),
                              ),
                            ),
                          ],
                        )
                      else ...[
                        // 展开态：更高多行输入框 + 预览图 + 表情/图片/发表操作栏
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: fieldFill,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(
                                controller: _input,
                                focusNode: _focus,
                                minLines: 2,
                                maxLines: 4,
                                onChanged: (_) => setState(() {}),
                                style: TextStyle(color: c.t1, fontSize: 13.5, height: 1.4),
                                decoration: InputDecoration(
                                  hintText: _replyToUser != null
                                      ? '回复 $_replyToUser...'
                                      : '有趣评论千千万，不如你也来一条？',
                                  hintStyle: TextStyle(color: c.t3, fontSize: 13),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                              if (_pickedBytes != null) ...[
                                const SizedBox(height: 8),
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.memory(
                                        _pickedBytes!,
                                        width: 60,
                                        height: 60,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                    Positioned(
                                      top: -6,
                                      right: -6,
                                      child: GestureDetector(
                                        onTap: () => setState(() {
                                          _pickedBytes = null;
                                          _pickedBase64 = null;
                                        }),
                                        child: Container(
                                          width: 18,
                                          height: 18,
                                          decoration: const BoxDecoration(
                                            color: Colors.black87,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(CupertinoIcons.xmark, size: 11, color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            GestureDetector(
                              onTap: () {
                                if (!_showEmoji) {
                                  _focus.unfocus();
                                } else {
                                  _focus.requestFocus();
                                }
                                setState(() => _showEmoji = !_showEmoji);
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Icon(
                                  CupertinoIcons.smiley,
                                  size: 22,
                                  color: _showEmoji ? c.accent : c.t2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: _pickImage,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: _pickingImage
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                                      )
                                    : Icon(
                                        CupertinoIcons.photo,
                                        size: 21,
                                        color: _pickedBytes != null ? c.accent : c.t2,
                                      ),
                              ),
                            ),
                            const Spacer(),
                            GestureDetector(
                              onTap: canSend ? _send : null,
                              child: Container(
                                height: 32,
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: canSend
                                      ? c.accent
                                      : (widget.darkOverride ? Colors.white12 : c.fill2),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: _sending
                                    ? SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: c.accentInk),
                                      )
                                    : Text(
                                        '发表',
                                        style: TextStyle(
                                          color: canSend ? c.accentInk : c.t3,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_showEmoji) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 154,
                          child: GridView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 8,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                            ),
                            itemCount: kHongguoEmojiNames.length,
                            itemBuilder: (_, idx) {
                              final name = kHongguoEmojiNames[idx];
                              final asset = hongguoEmojiAsset(name)!;
                              return GestureDetector(
                                onTap: () => _insertEmoji('[$name]'),
                                child: Image.asset(asset, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
                              );
                            },
                          ),
                        ),
                      ] else if (kb > 0) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 30,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: kQuickEmojiNames.take(8).map((name) {
                              final asset = hongguoEmojiAsset(name)!;
                              return GestureDetector(
                                onTap: () => _insertEmoji('[$name]'),
                                child: Image.asset(asset, width: 26, height: 26, fit: BoxFit.contain),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommentRow(LvguoColors c, Map<String, dynamic> it) {
    final avatar = (it['avatar'] ?? it['userAvatar'] ?? '').toString();
    final user = (it['user'] ?? it['nickname'] ?? it['userName'] ?? '观众').toString();
    final text = (it['text'] ?? it['content'] ?? '').toString();
    final time = (it['time'] ?? it['timeText'] ?? '').toString();
    final liked = it['liked'] == true;
    final likes = (it['likes'] is num) ? (it['likes'] as num).toInt() : 0;
    final cid = (it['id'] ?? it['commentId'] ?? '').toString();
    final replyCount = (it['replyCount'] is num) ? (it['replyCount'] as num).toInt() : 0;
    final expanded = _expandedReplies.contains(cid);
    final loadingRep = _loadingReplies.contains(cid);
    final childReplies = _repliesMap[cid] ?? const [];

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: c.fill,
            backgroundImage: avatar.isNotEmpty ? CachedNetworkImageProvider(avatar) : null,
            child: avatar.isEmpty ? Icon(CupertinoIcons.person_fill, size: 15, color: c.t3) : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.t2, fontSize: 12, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 3),
                RichText(
                  text: buildEmojiTextSpan(
                    text,
                    style: TextStyle(color: c.t1, fontSize: 13.5, height: 1.44),
                  ),
                ),
                if (it['images'] is List && (it['images'] as List).isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: (it['images'] as List).map((img) {
                      final url = (img is Map ? (img['url'] ?? img['thumb'] ?? '') : img).toString();
                      if (url.isEmpty) return const SizedBox.shrink();
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          imageUrl: url,
                          width: 82,
                          height: 82,
                          fit: BoxFit.cover,
                        ),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 5),
                Row(
                  children: [
                    if (time.isNotEmpty) ...[
                      Text(time, style: TextStyle(color: c.t3, fontSize: 11)),
                      const SizedBox(width: 12),
                    ],
                    GestureDetector(
                      onTap: () => _startReply(cid, user),
                      child: Text(
                        '回复',
                        style: TextStyle(color: c.t2, fontSize: 11.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                    if (it['isMine'] == true && cid.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      GestureDetector(
                        onTap: () async {
                          try {
                            await LvguoCore.instance.commentDelete(commentId: cid);
                            if (mounted) {
                              setState(() {
                                _items.removeWhere((e) => (e['id'] ?? e['commentId']).toString() == cid);
                                if (_total > 0) _total--;
                              });
                            }
                          } catch (_) {}
                        },
                        child: Text('删除', style: TextStyle(color: c.t3, fontSize: 11.5)),
                      ),
                    ],
                    const Spacer(),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _toggleLike(it),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Row(
                          children: [
                            Icon(
                              liked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                              size: 14,
                              color: liked ? const Color(0xFFFF5E7E) : c.t3,
                            ),
                            if (likes > 0) ...[
                              const SizedBox(width: 3),
                              Text(
                                '$likes',
                                style: TextStyle(
                                  color: liked ? const Color(0xFFFF5E7E) : c.t3,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                // 二级回复折叠/展开区（对齐官方「—— 展开X条回复 ⌄」）
                if (replyCount > 0 || childReplies.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  if (expanded)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final rep in childReplies) _buildReplyRow(c, cid, rep),
                        GestureDetector(
                          onTap: () => _toggleExpandReplies(cid),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text('收起回复', style: TextStyle(color: c.t3, fontSize: 11.5)),
                          ),
                        ),
                      ],
                    )
                  else
                    GestureDetector(
                      onTap: loadingRep ? null : () => _toggleExpandReplies(cid),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 18, height: 0.8, color: c.sep),
                          const SizedBox(width: 6),
                          Text(
                            loadingRep ? '加载回复中...' : '展开$replyCount条回复',
                            style: TextStyle(color: c.t2, fontSize: 11.5, fontWeight: FontWeight.w500),
                          ),
                          if (!loadingRep) ...[
                            const SizedBox(width: 2),
                            Icon(CupertinoIcons.chevron_down, size: 11, color: c.t2),
                          ],
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReplyRow(LvguoColors c, String parentCid, Map<String, dynamic> rep) {
    final avatar = (rep['avatar'] ?? rep['userAvatar'] ?? '').toString();
    final user = (rep['user'] ?? rep['nickname'] ?? rep['userName'] ?? '观众').toString();
    final text = (rep['text'] ?? rep['content'] ?? '').toString();
    final time = (rep['time'] ?? rep['timeText'] ?? '').toString();
    final liked = rep['liked'] == true;
    final likes = (rep['likes'] is num) ? (rep['likes'] as num).toInt() : 0;

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: c.fill,
            backgroundImage: avatar.isNotEmpty ? CachedNetworkImageProvider(avatar) : null,
            child: avatar.isEmpty ? Icon(CupertinoIcons.person_fill, size: 11, color: c.t3) : null,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user, style: TextStyle(color: c.t2, fontSize: 11, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                RichText(
                  text: buildEmojiTextSpan(
                    text,
                    style: TextStyle(color: c.t1, fontSize: 12.5, height: 1.4),
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (time.isNotEmpty) ...[
                      Text(time, style: TextStyle(color: c.t3, fontSize: 10.5)),
                      const SizedBox(width: 10),
                    ],
                    GestureDetector(
                      onTap: () => _startReply(parentCid, user),
                      child: Text('回复', style: TextStyle(color: c.t2, fontSize: 11)),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => _toggleLike(rep),
                      child: Row(
                        children: [
                          Icon(
                            liked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                            size: 12.5,
                            color: liked ? const Color(0xFFFF5E7E) : c.t3,
                          ),
                          if (likes > 0) ...[
                            const SizedBox(width: 3),
                            Text('$likes', style: TextStyle(color: c.t3, fontSize: 10.5)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
