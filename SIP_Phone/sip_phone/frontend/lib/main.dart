import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sip_ua/sip_ua.dart';

import 'api_service.dart';
import 'sip_service.dart';

void main() => runApp(const SipPhoneApp());

class SipPhoneApp extends StatelessWidget {
  const SipPhoneApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Softphone',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      scaffoldBackgroundColor: const Color(0xFFF4F4F1),
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E5D5F)),
      fontFamily: 'Arial',
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF7F6F3),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFF1E5D5F), width: 1.2),
        ),
      ),
    ),
    home: const PhoneHomePage(),
  );
}

// ─────────────────────────────────────────────────────────────────────────────

class PhoneHomePage extends StatefulWidget {
  const PhoneHomePage({super.key});

  @override
  State<PhoneHomePage> createState() => _PhoneHomePageState();
}

class _PhoneHomePageState extends State<PhoneHomePage> {
  // ── Controllers ──────────────────────────────────────────────────────────
  final _numberController = TextEditingController();
  final _searchController = TextEditingController();
  final _loginExtCtrl = TextEditingController();
  final _loginPassCtrl = TextEditingController();

  // ── Services ─────────────────────────────────────────────────────────────
  final _api = SipPhoneApi();
  final _sipService = SipService();

  // ── App state ─────────────────────────────────────────────────────────────
  bool _isWorkspaceOpen = false;
  bool _isSigningIn = false;
  int _selectedTab = 0;
  String? _userExtension;
  String? _authToken;
  List<ApiRecentCall> _serverRecentCalls = [];

  // ── SIP state ─────────────────────────────────────────────────────────────
  SipRegistrationState _regState = SipRegistrationState.unregistered;
  ActiveCall? _activeCall;
  bool _showIncoming = false;
  bool _speakerOn = false;
  bool _showDtmfPad = false;
  Timer? _callTimer;
  DateTime? _callConnectedAt;
  Duration _callDuration = Duration.zero;

  static const _savedUsernameKey = 'sip_username';
  static const _savedPasswordKey = 'sip_password';

  // ── Colors ───────────────────────────────────────────────────────────────
  static const Color foreground = Color(0xFF17232B);
  static const Color muted = Color(0xFF677783);
  static const Color accent = Color(0xFF1E5D5F);
  static const Color accentSoft = Color(0xFFE7F1F1);
  static const Color mint = Color(0xFF73C7A0);
  static const Color danger = Color(0xFFE76F68);
  static const Color subtleBorder = Color(0xFFE9E5E0);

  // ── Lifecycle ─────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _sipService.addListener(_onSipStateChanged);
    _restoreSavedCredentials();
  }

  @override
  void dispose() {
    _numberController.dispose();
    _searchController.dispose();
    _loginExtCtrl.dispose();
    _loginPassCtrl.dispose();
    _callTimer?.cancel();
    _sipService.removeListener(_onSipStateChanged);
    super.dispose();
  }

  void _onSipStateChanged() {
    if (!mounted) return;
    final activeCall = _sipService.activeCall;
    _syncCallTimer(activeCall);
    if (activeCall == null && (_showDtmfPad || _speakerOn)) {
      _showDtmfPad = false;
      _speakerOn = false;
      unawaited(
        _sipService.setSpeakerOutput(false).catchError((
          Object error,
          StackTrace stackTrace,
        ) {
          debugPrint('Could not reset call audio output: $error');
          debugPrintStack(stackTrace: stackTrace);
        }),
      );
    }
    setState(() {
      _regState = _sipService.registrationState;
      _activeCall = activeCall;
      if (_activeCall != null && _activeCall!.isIncoming) {
        final cs = _activeCall!.call.state;
        _showIncoming =
            cs == CallStateEnum.CALL_INITIATION || cs == CallStateEnum.PROGRESS;
      } else {
        _showIncoming = false;
      }
    });
  }

  void _syncCallTimer(ActiveCall? call) {
    if (call == null ||
        call.call.state == CallStateEnum.ENDED ||
        call.call.state == CallStateEnum.FAILED) {
      _callTimer?.cancel();
      _callTimer = null;
      _callConnectedAt = null;
      _callDuration = Duration.zero;
      return;
    }

    if (call.call.state == CallStateEnum.CONFIRMED && _callTimer == null) {
      _callConnectedAt = DateTime.now();
      _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _callConnectedAt == null) return;
        setState(() {
          _callDuration = DateTime.now().difference(_callConnectedAt!);
        });
      });
    }
  }

  String get _formattedCallDuration {
    final minutes = _callDuration.inMinutes.toString().padLeft(2, '0');
    final seconds = (_callDuration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  void _addDigit(String digit) =>
      setState(() => _numberController.text += digit);

  String get _displayName => _userExtension ?? 'Guest';
  String get _initials {
    final ext = _userExtension ?? 'GU';
    return ext.length >= 2 ? ext.substring(0, 2) : ext.padRight(2, ext[0]);
  }

  String get _regLabel {
    switch (_regState) {
      case SipRegistrationState.registered:
        return 'Online';
      case SipRegistrationState.registering:
        return 'Registering…';
      case SipRegistrationState.failed:
        return 'Reg. failed';
      case SipRegistrationState.unregistered:
        return 'Offline';
    }
  }

  Color get _regColor {
    switch (_regState) {
      case SipRegistrationState.registered:
        return mint;
      case SipRegistrationState.registering:
        return const Color(0xFFE5A020);
      case SipRegistrationState.failed:
        return danger;
      case SipRegistrationState.unregistered:
        return muted;
    }
  }

  // ── Login ─────────────────────────────────────────────────────────────────
  Future<void> _showLoginDialog() async {
    _loginExtCtrl.text = _userExtension ?? '';
    _loginPassCtrl.clear();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          'Sign in to Softphone',
          style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _loginExtCtrl,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Extension',
                  prefixIcon: Icon(Icons.dialpad_rounded),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _loginPassCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'SIP Password',
                  prefixIcon: Icon(Icons.lock_outline_rounded),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign in'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final ext = _loginExtCtrl.text.trim();
    final pass = _loginPassCtrl.text;

    await _signIn(ext, pass);
  }

  Future<void> _restoreSavedCredentials() async {
    final preferences = await SharedPreferences.getInstance();
    final username = preferences.getString(_savedUsernameKey);
    final password = preferences.getString(_savedPasswordKey);
    if (username == null || password == null || !mounted) return;
    await _signIn(username, password, automatic: true);
  }

  Future<void> _signIn(
    String username,
    String password, {
    bool automatic = false,
  }) async {
    if (mounted) setState(() => _isSigningIn = true);
    try {
      await _sipService.initAndLogin(username: username, password: password);
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_savedUsernameKey, username);
      await preferences.setString(_savedPasswordKey, password);
      if (!mounted) return;
      setState(() => _userExtension = username);

      try {
        final user = await _api.login(extension: username, password: password);
        if (!mounted) return;
        setState(() {
          _authToken = user.token;
          _userExtension = user.extension;
        });
        await _loadRecentCalls(user.token);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'SIP registered; local call history is unavailable: $error',
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        final message = automatic
            ? 'Could not restore SIP registration. Sign in again.'
            : error is SipRegistrationException &&
                  error.message == 'Invalid extension or password.'
            ? 'Invalid extension or password'
            : 'SIP registration failed: $error';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _isSigningIn = false);
    }
  }

  Future<void> _logOut() async {
    final token = _authToken;
    if (token != null) {
      try {
        await _api.logout(token);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not end the local API session: $error'),
            ),
          );
        }
      }
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_savedUsernameKey);
    await preferences.remove(_savedPasswordKey);
    await _sipService.unregister();
    if (mounted) {
      setState(() {
        _authToken = null;
        _userExtension = null;
        _serverRecentCalls = [];
        _activeCall = null;
      });
    }
  }

  Future<void> _loadRecentCalls(String token) async {
    final calls = await _api.recentCalls(token);
    if (mounted) setState(() => _serverRecentCalls = calls);
  }

  // ── Call actions ──────────────────────────────────────────────────────────
  Future<void> _startCall() async {
    final destination = _numberController.text.trim();
    if (destination.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter a number to call.')));
      return;
    }
    if (_userExtension == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sign in before calling.')));
      return;
    }
    if (_regState != SipRegistrationState.registered) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Waiting for SIP registration…')),
      );
      return;
    }
    try {
      await _sipService.makeCall(destination);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
      return;
    }
    if (_authToken != null) {
      try {
        await _api.recordCall(_authToken!, destination);
        await _loadRecentCalls(_authToken!);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not update call history: $error')),
          );
        }
      }
    }
  }

  void _hangup() => _sipService.hangupOrReject();

  Future<void> _answer() async {
    try {
      await _sipService.answerCall();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _rejectIncoming() => _sipService.hangupOrReject();

  void _toggleHold() => _sipService.toggleHold();

  void _toggleMute() {
    final activeCall = _activeCall;
    if (activeCall != null) _sipService.toggleMute(!activeCall.isMuted);
  }

  Future<void> _toggleSpeaker() async {
    final enabled = !_speakerOn;
    try {
      await _sipService.setSpeakerOutput(enabled);
      if (mounted) setState(() => _speakerOn = enabled);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not change audio output: $error')),
        );
      }
    }
  }

  void _sendDtmf(String d) => _sipService.sendDtmf(d);

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        // Main UI
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFF3F3EE), Color(0xFFF7F6F3), Color(0xFFF0F4F5)],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final compact = constraints.maxWidth < 900;
                return Column(
                  children: [
                    _buildTopBar(compact),
                    Expanded(
                      child: compact
                          ? _buildMobileLayout()
                          : _buildDesktopLayout(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        // Active call screen
        if (_activeCall != null && !_showIncoming)
          Positioned.fill(child: _buildActiveCallScreen()),
        // Incoming call overlay
        if (_showIncoming && _activeCall != null) _buildIncomingCallOverlay(),
      ],
    ),
  );

  // ── Top bar ───────────────────────────────────────────────────────────────
  Widget _buildTopBar(bool compact) => Container(
    height: 78,
    padding: const EdgeInsets.symmetric(horizontal: 24),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.75),
      border: const Border(bottom: BorderSide(color: Color(0xFFE7E5E1))),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A000000),
          blurRadius: 12,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Row(
      children: [
        if (compact) ...[
          IconButton(
            onPressed: () =>
                setState(() => _isWorkspaceOpen = !_isWorkspaceOpen),
            icon: Icon(
              _isWorkspaceOpen ? Icons.close_rounded : Icons.menu_rounded,
              color: accent,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: accentSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFDDEBEC)),
          ),
          child: const Icon(
            Icons.phone_in_talk_rounded,
            color: accent,
            size: 22,
          ),
        ),
        const SizedBox(width: 12),
        const Text(
          'Softphone',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: foreground,
          ),
        ),
        const Spacer(),
        IconButton(
          onPressed: () {},
          icon: const Icon(Icons.settings_outlined, color: muted),
        ),
        const SizedBox(width: 10),
        if (_userExtension == null)
          FilledButton.icon(
            onPressed: _isSigningIn ? null : _showLoginDialog,
            icon: const Icon(Icons.login_rounded, size: 18),
            label: Text(_isSigningIn ? 'Connecting…' : 'Log in'),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          )
        else
          PopupMenuButton<String>(
            tooltip: 'Account menu',
            onSelected: (v) {
              if (v == 'logout') _logOut();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'logout', child: Text('Log out')),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F6F4),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFE8E2DB)),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: accentSoft,
                    child: Text(
                      _initials,
                      style: const TextStyle(
                        color: accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _displayName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  // ── Layouts ───────────────────────────────────────────────────────────────
  Widget _buildDesktopLayout() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
    child: Row(
      children: [
        SizedBox(width: 260, child: _buildSidebar()),
        const SizedBox(width: 22),
        Expanded(child: _buildWorkspace()),
      ],
    ),
  );

  Widget _buildMobileLayout() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 22),
    children: [
      if (_isWorkspaceOpen) ...[_buildSidebar(), const SizedBox(height: 16)],
      _buildWorkspace(),
    ],
  );

  // ── Sidebar ───────────────────────────────────────────────────────────────
  Widget _buildSidebar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF1B2D35),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF2B3B45)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0E0F2630),
            blurRadius: 20,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          const Text(
            'Workspace',
            style: TextStyle(
              color: Color(0xFFABC0C4),
              fontSize: 11,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          _navItem(Icons.dashboard_rounded, 'Overview', 0),
          _navItem(Icons.person_outline_rounded, 'Contacts', 1),
          _navItem(Icons.history_rounded, 'Call history', 2),
          const SizedBox(height: 18),
          const Divider(color: Color(0xFF2D3E45), thickness: 1),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF213A42),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Account',
                  style: TextStyle(
                    fontSize: 11,
                    color: Color(0xFF99AEB5),
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: const Color(0xFFE7F1F1),
                      child: Text(
                        _initials,
                        style: const TextStyle(
                          color: accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(Icons.circle, size: 8, color: _regColor),
                    const SizedBox(width: 6),
                    Text(
                      _regLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: _regColor,
                        fontWeight: FontWeight.w600,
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

  Widget _navItem(IconData icon, String label, int index) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: () => setState(() {
      _selectedTab = index;
      _isWorkspaceOpen = false;
    }),
    child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: _selectedTab == index
            ? const Color(0xFF284A56)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: _selectedTab == index
                ? Colors.white
                : const Color(0xFFC2CDD1),
          ),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              color: _selectedTab == index
                  ? Colors.white
                  : const Color(0xFFCFD9DD),
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  // ── Workspace ─────────────────────────────────────────────────────────────
  Widget _buildWorkspace() => LayoutBuilder(
    builder: (ctx, constraints) => SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 80),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Good morning',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _displayName,
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        color: foreground,
                        letterSpacing: -0.8,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: subtleBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.circle, size: 10, color: _regColor),
                      const SizedBox(width: 6),
                      Text(
                        _regLabel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _regColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 26),
            if (_selectedTab == 0) _buildCallPanel(),
            if (_selectedTab == 1) _buildContactsPanel(),
            if (_selectedTab == 2) _buildCallHistoryPanel(),
          ],
        ),
      ),
    ),
  );

  // ── Call panel ────────────────────────────────────────────────────────────
  Widget _buildCallPanel() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.75),
      borderRadius: BorderRadius.circular(30),
      border: Border.all(color: subtleBorder),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0F0F172A),
          blurRadius: 18,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: _buildDialPadBody(),
  );

  Widget _buildDialPadBody() {
    final isInCall = _activeCall != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'Dial pad',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
            const Spacer(),
            if (isInCall)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDECEC),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'In call · ${_activeCall!.remoteIdentity}',
                  style: const TextStyle(
                    color: danger,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),

        // Number / DTMF input
        TextField(
          controller: _numberController,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.phone,
          style: const TextStyle(
            fontSize: 24,
            letterSpacing: 1.5,
            fontWeight: FontWeight.w700,
            color: foreground,
          ),
          decoration: InputDecoration(
            hintText: isInCall ? 'DTMF…' : 'Enter number',
            hintStyle: const TextStyle(
              fontSize: 17,
              color: Color(0xFF9AA6AE),
              letterSpacing: 0,
            ),
            filled: true,
            fillColor: const Color(0xFFF7F7F5),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
          ),
        ),
        const SizedBox(height: 8),

        // Dial pad grid
        GridView.count(
          shrinkWrap: true,
          crossAxisCount: 3,
          childAspectRatio: 3.6,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          physics: const NeverScrollableScrollPhysics(),
          children: ['1', '2', '3', '4', '5', '6', '7', '8', '9', '*', '0', '#']
              .map(
                (digit) => InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    _addDigit(digit);
                    if (isInCall) _sendDtmf(digit);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F7F4),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFEAE5DF)),
                    ),
                    child: Center(
                      child: Text(
                        digit,
                        style: const TextStyle(
                          fontSize: 17,
                          color: foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 10),

        // Buttons
        if (isInCall)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _controlButton(
                _activeCall!.isOnHold
                    ? Icons.play_arrow_rounded
                    : Icons.pause_rounded,
                _activeCall!.isOnHold ? 'Unhold' : 'Hold',
                const Color(0xFF4A7B9D),
                _toggleHold,
              ),
              const SizedBox(width: 10),
              _controlButton(
                _activeCall!.isMuted
                    ? Icons.mic_rounded
                    : Icons.mic_off_rounded,
                _activeCall!.isMuted ? 'Unmute' : 'Mute',
                const Color(0xFF7B4A9D),
                _toggleMute,
              ),
              const SizedBox(width: 10),
              _callActionButton(Icons.call_end_rounded, 'End', danger, _hangup),
            ],
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _actionButton(
                Icons.backspace_rounded,
                'Clear',
                const Color(0xFF6F7E88),
                () => setState(() => _numberController.clear()),
              ),
              const SizedBox(width: 12),
              _callActionButton(Icons.call_rounded, 'Call', accent, _startCall),
            ],
          ),
      ],
    );
  }

  // ── Incoming call overlay ─────────────────────────────────────────────────
  Widget _buildIncomingCallOverlay() => Positioned.fill(
    child: Container(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: Container(
          width: 360,
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 32,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 36,
                backgroundColor: accentSoft,
                child: const Icon(Icons.call_rounded, color: accent, size: 36),
              ),
              const SizedBox(height: 16),
              const Text(
                'Incoming Call',
                style: TextStyle(
                  fontSize: 13,
                  color: muted,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _activeCall?.remoteIdentity ?? 'Unknown',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
              const SizedBox(height: 32),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GestureDetector(
                    onTap: _rejectIncoming,
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: danger,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: danger.withValues(alpha: 0.4),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.call_end_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                  const SizedBox(width: 40),
                  GestureDetector(
                    onTap: _answer,
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: mint,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: mint.withValues(alpha: 0.4),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.call_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Decline',
                    style: TextStyle(
                      color: danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 72),
                  Text(
                    'Answer',
                    style: TextStyle(color: mint, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  // ── Active call screen ────────────────────────────────────────────────────
  Widget _buildActiveCallScreen() {
    final activeCall = _activeCall!;
    final callStatus = activeCall.isRemoteHeld
        ? 'Call held by caller'
        : activeCall.isOnHold
        ? 'On hold'
        : activeCall.isMuted
        ? 'Microphone muted'
        : _callConnectedAt == null
        ? 'Connecting'
        : 'Connected';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF020817), Color(0xFF07163A), Color(0xFF020714)],
        ),
      ),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            top: -190,
            left: -150,
            child: _callAmbientGlow(
              430,
              const Color(0xFF0758FF).withValues(alpha: 0.32),
            ),
          ),
          Positioned(
            right: -180,
            bottom: -240,
            child: _callAmbientGlow(
              500,
              const Color(0xFF153FFF).withValues(alpha: 0.3),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 600;
                final orbSize = (constraints.maxHeight * 0.29)
                    .clamp(176.0, 236.0)
                    .toDouble();

                return Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 18,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(height: compact ? 4 : 12),
                            _buildCallOrb(orbSize),
                            const SizedBox(height: 22),
                            Text(
                              _callConnectedAt == null
                                  ? 'Calling…'
                                  : _formattedCallDuration,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 34 : 40,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              activeCall.remoteIdentity,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: const Color(0xFFA8B8D7),
                                fontSize: compact ? 18 : 21,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Text(
                                callStatus,
                                style: TextStyle(
                                  color:
                                      activeCall.isOnHold ||
                                          activeCall.isRemoteHeld
                                      ? const Color(0xFFFFD166)
                                      : const Color(0xFF8DA4C8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_showDtmfPad) ...[
                              const SizedBox(height: 18),
                              _buildPhoneDtmfPad(),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        8,
                        20,
                        compact ? 22 : 28,
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _callControl(
                                activeCall.isOnHold
                                    ? Icons.play_arrow_rounded
                                    : Icons.pause_rounded,
                                activeCall.isRemoteHeld
                                    ? 'Held'
                                    : activeCall.isOnHold
                                    ? 'Resume'
                                    : 'Hold',
                                activeCall.isOnHold || activeCall.isRemoteHeld,
                                activeCall.isRemoteHeld ? () {} : _toggleHold,
                              ),
                              SizedBox(width: compact ? 46 : 64),
                              _callControl(
                                activeCall.isMuted
                                    ? Icons.mic_rounded
                                    : Icons.mic_off_rounded,
                                activeCall.isMuted ? 'Unmute' : 'Mute',
                                activeCall.isMuted,
                                _toggleMute,
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _callUtilityButton(
                                _speakerOn
                                    ? Icons.volume_up_rounded
                                    : Icons.volume_down_rounded,
                                'Speaker',
                                _speakerOn,
                                _toggleSpeaker,
                              ),
                              const SizedBox(width: 12),
                              _callUtilityButton(
                                Icons.dialpad_rounded,
                                _showDtmfPad ? 'Hide keypad' : 'Keypad',
                                _showDtmfPad,
                                () => setState(
                                  () => _showDtmfPad = !_showDtmfPad,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          GestureDetector(
                            onTap: _hangup,
                            child: Container(
                              width: 66,
                              height: 66,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFFFF5269),
                                    Color(0xFFD91E42),
                                  ],
                                ),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF244D)
                                        .withValues(alpha: 0.32),
                                    blurRadius: 28,
                                    spreadRadius: 1,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.call_end_rounded,
                                color: Colors.white,
                                size: 31,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'End Call',
                            style: TextStyle(
                              color: Color(0xFFD5DCEF),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _callAmbientGlow(double size, Color color) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
    ),
  );

  Widget _buildCallOrb(double size) => SizedBox(
    width: size,
    height: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: const Color(0xFF226DFF).withValues(alpha: 0.22),
              width: 1.2,
            ),
          ),
        ),
        Container(
          width: size * 0.78,
          height: size * 0.78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: const Color(0xFF477EFF).withValues(alpha: 0.36),
              width: 1.4,
            ),
          ),
        ),
        Container(
          width: size * 0.62,
          height: size * 0.62,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF102E73), Color(0xFF291B75)],
            ),
            border: Border.all(color: const Color(0xFF648EFF), width: 2),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF176BFF).withValues(alpha: 0.4),
                blurRadius: 28,
                spreadRadius: 3,
              ),
              BoxShadow(
                color: const Color(0xFF854BFF).withValues(alpha: 0.27),
                blurRadius: 42,
                spreadRadius: 5,
              ),
            ],
          ),
          child: const Icon(
            Icons.call_rounded,
            color: Color(0xFFF2F6FF),
            size: 52,
          ),
        ),
      ],
    ),
  );

  Widget _callControl(
    IconData icon,
    String label,
    bool active,
    VoidCallback onTap,
  ) => SizedBox(
    width: 76,
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: active ? const Color(0xFF173B70) : const Color(0xFF0B1935),
              shape: BoxShape.circle,
              border: Border.all(
                color: active
                    ? const Color(0xFF477EFF).withValues(alpha: 0.85)
                    : const Color(0xFF29416A),
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0A4EFF).withValues(alpha: 0.16),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Icon(icon, color: const Color(0xFFEAF1FF), size: 28),
          ),
          const SizedBox(height: 9),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFE0E7F5),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _callUtilityButton(
    IconData icon,
    String label,
    bool active,
    VoidCallback onTap,
  ) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(999),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: active
            ? const Color(0xFF142E58)
            : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: active
              ? const Color(0xFF477EFF).withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.1),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: const Color(0xFFDCE7FF), size: 18),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFFDCE7FF),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildPhoneDtmfPad() {
    const digits = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['*', '0', '#'],
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 54),
      child: Column(
        children: digits
            .map(
              (row) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: row
                      .map(
                        (digit) => SizedBox(
                          width: 64,
                          height: 48,
                          child: OutlinedButton(
                            onPressed: () => _sendDtmf(digit),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF3A4B54)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: Text(
                              digit,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  // ── Contacts panel ────────────────────────────────────────────────────────
  Widget _buildContactsPanel() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.75),
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: subtleBorder),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0F0F172A),
          blurRadius: 18,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: Column(
      children: [
        Row(
          children: [
            const Text(
              'Contacts',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
            const Spacer(),
            IconButton(
              onPressed: () {},
              icon: const Icon(Icons.person_add_alt_1_rounded, color: accent),
              tooltip: 'Add contact',
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _searchController,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded, color: muted),
            hintText: 'Search contacts',
          ),
        ),
        const SizedBox(height: 24),
        const SizedBox(
          height: 180,
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.people_alt_rounded,
                  size: 44,
                  color: Color(0xFF9AA9AF),
                ),
                SizedBox(height: 12),
                Text(
                  'No contacts yet',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF53616B),
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Add a contact to start dialing faster.',
                  style: TextStyle(color: Color(0xFF7D8B93), fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  // ── Call history panel ────────────────────────────────────────────────────
  Widget _buildCallHistoryPanel() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.75),
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: subtleBorder),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0F0F172A),
          blurRadius: 18,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: Column(
      children: [
        Row(
          children: [
            const Text(
              'Recent calls',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
            const Spacer(),
            IconButton(
              onPressed: _authToken == null
                  ? null
                  : () => _loadRecentCalls(_authToken!),
              icon: const Icon(Icons.refresh_rounded, color: accent),
              tooltip: 'Refresh',
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_serverRecentCalls.isEmpty)
          const SizedBox(
            height: 180,
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 44,
                    color: Color(0xFF9AA9AF),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'No recent calls',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF53616B),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Your call history will appear here.',
                    style: TextStyle(color: Color(0xFF7D8B93), fontSize: 13),
                  ),
                ],
              ),
            ),
          )
        else
          ..._serverRecentCalls
              .take(8)
              .map(
                (call) => Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: const Color(0xFFF7F7F4),
                    border: Border.all(color: const Color(0xFFEAE5DF)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: call.direction == 'missed'
                              ? const Color(0xFFFDECEC)
                              : const Color(0xFFEAF8F1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          call.direction == 'missed'
                              ? Icons.call_missed_rounded
                              : call.direction == 'incoming'
                              ? Icons.call_received_rounded
                              : Icons.call_made_rounded,
                          color: call.direction == 'missed'
                              ? danger
                              : const Color(0xFF2D7B5F),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              call.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: foreground,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              call.time,
                              style: const TextStyle(
                                fontSize: 12,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ],
    ),
  );

  // ── Reusable button widgets ───────────────────────────────────────────────
  Widget _actionButton(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Container(
      width: 110,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F7F5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEAE5DF)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _callActionButton(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(18),
    child: Container(
      width: 150,
      padding: const EdgeInsets.symmetric(vertical: 15),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _controlButton(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ],
      ),
    ),
  );
}
