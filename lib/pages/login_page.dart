import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../core/lvguo_core.dart';
import '../core/native_bridge.dart';
import '../core/theme.dart';
import '../widgets/glass.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with WidgetsBindingObserver {
  int _tab = 0; // 0: 扫码/红果跳转, 1: 手机号短信

  // QR 状态
  Uint8List? _qrBytes;
  String _qrToken = '';
  String _qrOpenUrl = '';
  String _qrStatus = 'loading'; // loading | waiting | scanned | confirmed | expired | error
  String _qrStatusText = '正在获取登录二维码...';
  bool _hongguoInstalled = false;
  Timer? _qrTimer;
  bool _polling = false;
  bool _done = false;

  // 手机号状态
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();
  String _sessionId = '';
  int _countdown = 0;
  Timer? _cdTimer;
  bool _sendingCode = false;
  bool _loggingIn = false;

  // 短信风控上行验证（MFA）状态
  bool _mfaRequired = false;
  String _mfaNumber = '';
  String _mfaContent = '';
  bool _verifyingMfa = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkHongguo();
    _startQr();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _qrTimer?.cancel();
    _cdTimer?.cancel();
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _done) return;
    // 从红果短剧授权页或系统短信应用切回时，立刻补检一次登录/验证状态
    if (_tab == 0 &&
        _qrToken.isNotEmpty &&
        (_qrStatus == 'waiting' || _qrStatus == 'scanned' || _qrStatus == 'authorizing')) {
      if (_qrStatus == 'authorizing') {
        setState(() => _qrStatusText = '正在同步授权状态，请稍候...');
      }
      _ensureQrPolling();
      _pollQr();
    } else if (_tab == 1 && _mfaRequired && _sessionId.isNotEmpty) {
      _verifyMfa(silent: true);
    }
  }

  Future<void> _checkHongguo() async {
    final installed = await NativeBridge.isHongguoInstalled();
    if (mounted) setState(() => _hongguoInstalled = installed);
  }

  void _ensureQrPolling() {
    if (_qrTimer != null || _done) return;
    _qrTimer = Timer.periodic(const Duration(milliseconds: 1800), (_) => _pollQr());
  }

  Future<void> _startQr() async {
    _qrTimer?.cancel();
    _qrTimer = null;
    _done = false;
    setState(() {
      _qrStatus = 'loading';
      _qrStatusText = '正在获取登录二维码...';
      _qrBytes = null;
      _qrToken = '';
      _qrOpenUrl = '';
    });
    try {
      final res = await LvguoCore.instance.loginQrStart();
      final qrStr = (res['qr'] ?? '').toString();
      final b64 = qrStr.replaceFirst(RegExp(r'^data:image/\w+;base64,'), '');
      Uint8List? bytes;
      if (b64.isNotEmpty) {
        bytes = base64Decode(b64);
      }
      if (!mounted) return;
      setState(() {
        _qrBytes = bytes;
        _qrToken = (res['token'] ?? '').toString();
        _qrOpenUrl = (res['open'] ?? '').toString();
        _qrStatus = 'waiting';
        _qrStatusText = '红果短剧扫码，或一键跳转授权';
      });
      _ensureQrPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _qrStatus = 'error';
        _qrStatusText = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _pollQr() async {
    if (_qrToken.isEmpty || _polling || _done) return;
    _polling = true;
    try {
      final res = await LvguoCore.instance.loginQrPoll(_qrToken);
      final st = (res['state'] ?? res['status'] ?? 'waiting').toString();
      if (!mounted) return;
      if (st == 'scanned') {
        setState(() {
          _qrStatus = 'scanned';
          _qrStatusText = '已扫码，请在红果短剧点击确认登录';
        });
      } else if (st == 'confirmed') {
        _onLoginSuccess();
      } else if (st == 'expired' || st == 'canceled' || st == 'refused') {
        _qrTimer?.cancel();
        _qrTimer = null;
        setState(() {
          _qrStatus = 'expired';
          _qrStatusText = st == 'canceled' ? '已取消登录，点击刷新二维码' : '二维码已过期，点击刷新';
        });
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  Future<void> _saveQrImage() async {
    final bytes = _qrBytes;
    if (bytes == null || bytes.isEmpty) {
      _showTip('二维码尚未就绪');
      return;
    }
    HapticFeedback.lightImpact();
    final res = await NativeBridge.saveImage(bytes);
    if (!mounted) return;
    if (res['ok'] == true) {
      _showTip('二维码已保存到相册');
    } else {
      _showTip((res['error'] ?? '保存失败').toString());
    }
  }

  Future<void> _jumpToHongguo() async {
    if (_qrOpenUrl.isEmpty) {
      _showTip('二维码尚未就绪，请稍候');
      return;
    }
    _ensureQrPolling();
    final res = await NativeBridge.openHongguoAuth(_qrOpenUrl);
    if (!mounted) return;
    if (res['ok'] == true) {
      setState(() {
        _qrStatus = 'authorizing';
        _qrStatusText = '已跳转红果短剧，等待授权确认...';
      });
    } else {
      _showTip((res['error'] ?? '无法调起红果短剧，请直接扫码').toString());
    }
  }

  Future<void> _sendCode() async {
    if (_countdown > 0 || _sendingCode) return;
    final phone = _phoneCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      _showTip('请输入 11 位中国大陆手机号');
      return;
    }
    setState(() => _sendingCode = true);
    try {
      final res = await LvguoCore.instance.loginPhoneSend(phone, sessionId: _sessionId);
      if (!mounted) return;
      setState(() {
        _sessionId = (res['sessionId'] ?? _sessionId).toString();
        _countdown = 60;
        _mfaRequired = false;
      });
      _showTip('验证码已发送');
      _cdTimer?.cancel();
      _cdTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        if (_countdown <= 1) {
          t.cancel();
          setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
    } catch (e) {
      _showTip(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sendingCode = false);
    }
  }

  Future<void> _phoneLogin() async {
    if (_loggingIn) return;
    if (_sessionId.isEmpty) {
      _showTip('请先获取短信验证码');
      return;
    }
    final code = _codeCtrl.text.trim();
    if (code.length < 4) {
      _showTip('请输入短信验证码');
      return;
    }
    setState(() => _loggingIn = true);
    try {
      final res = await LvguoCore.instance.loginPhoneLogin(_sessionId, code);
      if (!mounted) return;
      if (res['status'] == 'mfa') {
        setState(() {
          _mfaRequired = true;
          _mfaNumber = (res['number'] ?? '').toString();
          _mfaContent = (res['content'] ?? '').toString();
        });
        return;
      }
      _onLoginSuccess();
    } catch (e) {
      _showTip(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _openSmsApp() async {
    final res = await NativeBridge.openSmsComposer(
      number: _mfaNumber,
      body: _mfaContent,
    );
    if (!mounted) return;
    if (res['ok'] == true) {
      _showTip('发完短信后切回本应用将自动验证');
    } else {
      _showTip((res['error'] ?? '无法打开系统短信应用，请复制信息手动发送').toString());
    }
  }

  Future<void> _verifyMfa({bool silent = false}) async {
    if (_verifyingMfa || _sessionId.isEmpty) return;
    setState(() => _verifyingMfa = true);
    try {
      final res = await LvguoCore.instance.loginPhoneVerify(_sessionId);
      if (!mounted) return;
      if (res['status'] == 'ok') {
        _onLoginSuccess();
      } else if (!silent) {
        _showTip('暂未收到上行短信，请稍候重试');
      }
    } catch (e) {
      if (!silent) _showTip(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _verifyingMfa = false);
    }
  }

  Future<void> _onLoginSuccess() async {
    if (_done) return;
    _done = true;
    _qrTimer?.cancel();
    _cdTimer?.cancel();
    LvguoCore.instance.invalidateCache();
    AppState.instance.markDirty(auth: true, history: true, fav: true, resv: true);
    await AppState.instance.refreshMe();
    if (!mounted) return;
    _showTip('登录成功，已同步账号数据');
    Navigator.pop(context, true);
  }

  void _showTip(String msg) {
    if (!mounted) return;
    showLvguoToast(context, msg);
  }

  @override
  Widget build(BuildContext context) {
    final c = LvguoColors.of(context);
    final isTab = Responsive.isTablet(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final overlay = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: c.isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: c.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: c.isDark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LiquidBackground(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 6),
                child: Row(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.pop(context),
                      child: LiquidGlass(
                        borderRadius: BorderRadius.circular(18),
                        padding: const EdgeInsets.all(8),
                        child: Icon(CupertinoIcons.chevron_back, color: c.t1, size: 18),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '登录',
                      style: TextStyle(color: c.t1, fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isTab ? 480 : double.infinity),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 顶部双模式切换胶囊
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: c.isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                _segBtn(c, 0, '扫码授权'),
                                _segBtn(c, 1, '手机登录'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          if (_tab == 0) _buildQrCard(c) else _buildPhoneCard(c),
                          const SizedBox(height: 16),
                          Text(
                            '登录用于同步追剧、历史与预约，未登录也可免费看剧',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.t3, fontSize: 12, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segBtn(LvguoColors c, int idx, String label) {
    final on = _tab == idx;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() => _tab = idx);
          if (idx == 0 && _qrBytes == null && _qrStatus != 'loading') _startQr();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: on ? c.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            boxShadow: on
                ? [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 8, offset: const Offset(0, 2))]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: on ? c.t1 : c.t2,
              fontSize: 14,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQrCard(LvguoColors c) {
    final canJump = _qrOpenUrl.isNotEmpty &&
        (_qrStatus == 'waiting' || _qrStatus == 'scanned' || _qrStatus == 'authorizing');
    final isAuthorizing = _qrStatus == 'authorizing' || _qrStatus == 'scanned';
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: (_qrStatus == 'expired' || _qrStatus == 'error') ? _startQr : null,
            child: Container(
              width: 210,
              height: 210,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: isAuthorizing ? c.accent.withValues(alpha: 0.55) : c.sep),
              ),
              child: _qrStatus == 'loading'
                  ? const Center(child: CircularProgressIndicator())
                  : _qrBytes != null
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(_qrBytes!, fit: BoxFit.contain),
                            if (isAuthorizing)
                              Container(
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: c.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _qrStatus == 'scanned' ? '已扫码，确认中...' : '正在授权中...',
                                      style: TextStyle(
                                        color: c.t1,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '正在等待红果短剧返回',
                                      style: TextStyle(color: c.t3, fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                            if (_qrStatus == 'expired' || _qrStatus == 'error')
                              Container(
                                color: Colors.white.withOpacity(0.9),
                                alignment: Alignment.center,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.refresh_rounded, size: 32, color: c.accent),
                                    const SizedBox(height: 6),
                                    Text('点击刷新', style: TextStyle(color: c.t1, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                          ],
                        )
                      : Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.qr_code_2_rounded, size: 42, color: c.t3),
                              const SizedBox(height: 8),
                              Text('点击重试', style: TextStyle(color: c.t2, fontSize: 13)),
                            ],
                          ),
                        ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _qrStatusText,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isAuthorizing ? c.accentText : c.t2,
              fontSize: 13.5,
              fontWeight: isAuthorizing ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          const SizedBox(height: 20),
          // 核心功能：保留二维码，下方直接一键跳转红果短剧打开二维码链接
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              onPressed: canJump ? _jumpToHongguo : null,
              icon: const Icon(Icons.bolt_rounded, size: 20),
              label: Text(
                isAuthorizing
                    ? '重新跳转授权'
                    : (_hongguoInstalled ? '一键跳转授权' : '打开授权链接'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
                shape: const StadiumBorder(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _qrBytes != null ? _saveQrImage : null,
                  child: Container(
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(CupertinoIcons.arrow_down_to_line, size: 15, color: c.t1),
                        const SizedBox(width: 5),
                        Text('保存图片', style: TextStyle(color: c.t1, fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _startQr,
                  child: Container(
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.refresh_rounded, size: 16, color: c.t1),
                        const SizedBox(width: 5),
                        Text('刷新二维码', style: TextStyle(color: c.t1, fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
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

  Widget _buildPhoneCard(LvguoColors c) {
    if (_mfaRequired) {
      return Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.sms_rounded, color: c.accent, size: 22),
                const SizedBox(width: 8),
                Text('需要短信二次验证', style: TextStyle(color: c.t1, fontSize: 16, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '请使用当前手机号向以下号码发送指定验证短信，发送后切回本应用即可完成登录：',
              style: TextStyle(color: c.t2, fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 16),
            _mfaRow(c, '收信号码', _mfaNumber),
            const SizedBox(height: 10),
            _mfaRow(c, '短信内容', _mfaContent),
            const SizedBox(height: 20),
            // 核心功能：下方直接添加「前往发送」按钮，打开系统短信 App 并填好号码与内容
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                onPressed: _openSmsApp,
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text('一键发送', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.accentInk,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: OutlinedButton(
                onPressed: _verifyingMfa ? null : () => _verifyMfa(silent: false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.t1,
                  side: BorderSide(color: c.sep),
                  shape: const StadiumBorder(),
                ),
                child: _verifyingMfa
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('我已发送，立即验证'),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => setState(() => _mfaRequired = false),
              child: Text('返回修改手机号', style: TextStyle(color: c.t2, fontSize: 13)),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            decoration: InputDecoration(
              counterText: '',
              labelText: '手机号',
              hintText: '请输入 11 位手机号',
              filled: true,
              fillColor: c.fill2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _codeCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: '短信验证码',
                    hintText: '请输入验证码',
                    filled: true,
                    fillColor: c.fill2,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                child: FilledButton.tonal(
                  onPressed: (_countdown > 0 || _sendingCode) ? null : _sendCode,
                  style: FilledButton.styleFrom(
                    backgroundColor: c.accentSoft,
                    foregroundColor: c.accentText,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: _sendingCode
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_countdown > 0 ? '${_countdown}s' : '获取验证码'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: _loggingIn ? null : _phoneLogin,
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: c.accentInk,
                shape: const StadiumBorder(),
              ),
              child: _loggingIn
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('登录', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mfaRow(LvguoColors c, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.fill2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Text(label, style: TextStyle(color: c.t2, fontSize: 13)),
          const SizedBox(width: 12),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '--' : value,
              style: TextStyle(color: c.t1, fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              _showTip('已复制$label');
            },
            icon: Icon(Icons.copy_rounded, size: 18, color: c.accentText),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
