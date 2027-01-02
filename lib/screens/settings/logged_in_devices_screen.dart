import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class LoggedInDevicesScreen extends ConsumerStatefulWidget {
  const LoggedInDevicesScreen({super.key});

  @override
  ConsumerState<LoggedInDevicesScreen> createState() =>
      _LoggedInDevicesScreenState();
}

class _LoggedInDevicesScreenState extends ConsumerState<LoggedInDevicesScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _sessions = const [];
  int? _currentSessionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (ref.read(authProvider).user == null) {
      setState(() {
        _loading = false;
        _error = 'Sign in to manage login sessions.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiServiceProvider);
      final currentSessionId = await api.getCurrentSessionId();
      final rows = await api.fetchDevices();
      if (!mounted) return;
      setState(() {
        _currentSessionId = currentSessionId;
        _sessions = rows;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _describe(error);
      });
    }
  }

  Future<void> _revoke(Map<String, dynamic> session) async {
    final sessionId = (session['sessionId'] as num?)?.toInt();
    if (sessionId == null) return;
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Sign out this session?',
      message: 'This login will be signed out immediately.',
      confirmLabel: 'Sign out',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiServiceProvider).revokeDevice(sessionId);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Login session signed out')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Could not sign out session: ${_describe(error)}')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeOtherSessions() async {
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Sign out other sessions?',
      message: 'All other logins will be signed out immediately.',
      confirmLabel: 'Sign out others',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiServiceProvider).revokeOtherSessions();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Other login sessions signed out')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Could not sign out sessions: ${_describe(error)}')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final otherSessions = _sessions.where(
      (session) => session['sessionId'] != _currentSessionId,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Logged In Devices'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft02),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/settings'),
          tooltip: 'Back',
        ),
      ),
      body: SafeArea(
        child: ResponsiveCenter(
          maxWidth: 720,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Text(
                    'ACTIVE LOGIN SESSIONS',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  _ErrorPanel(message: _error!, onRetry: _load)
                else if (_sessions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Text('No active login sessions.'),
                  )
                else ...[
                  ..._sessions.map((session) {
                    final sessionId = (session['sessionId'] as num?)?.toInt();
                    final current = sessionId == _currentSessionId;
                    return _SessionTile(
                      session: session,
                      current: current,
                      busy: _busy,
                      onRevoke: () => _revoke(session),
                    );
                  }),
                  if (otherSessions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _busy ? null : _revokeOtherSessions,
                          icon: const HugeIcon(
                            icon: HugeIcons.strokeRoundedLogout02,
                            size: 18,
                            color: Color(0xFFFF2E63),
                          ),
                          label: const Text(
                            'Sign out all other sessions',
                            style: TextStyle(color: Color(0xFFFF2E63)),
                          ),
                        ),
                      ),
                    ),
                ],
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedShieldKey,
                          size: 16,
                        ),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Each login unlocks the same account Key Vault. Signing out a session prevents it from accessing account data.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({
    required this.session,
    required this.current,
    required this.busy,
    required this.onRevoke,
  });

  final Map<String, dynamic> session;
  final bool current;
  final bool busy;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final platform = session['platform'] as String?;
    final rawDeviceName = (session['deviceName'] as String?)?.trim();
    final hasDeviceName = rawDeviceName != null && rawDeviceName.isNotEmpty;
    final platformLabel = _displayPlatform(platform);
    final title = hasDeviceName
        ? '$rawDeviceName • $platformLabel'
        : (current ? 'This device • $platformLabel' : platformLabel);
    final lastSeen = (session['lastSeenAt'] as num?)?.toInt();
    final created = (session['createdAt'] as num?)?.toInt();
    final subtitle = <String>[
      if (current) 'This device' else if (!hasDeviceName) platformLabel,
      if (lastSeen != null) _relativeTime(lastSeen),
      if (lastSeen == null && created != null)
        'Signed in ${_relativeTime(created)}',
    ].join(' • ');

    return ListTile(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: current
            ? theme.colorScheme.primary.withValues(alpha: 0.14)
            : theme.colorScheme.surfaceContainerHighest,
        child: HugeIcon(
          icon: current
              ? HugeIcons.strokeRoundedPhone
              : HugeIcons.strokeRoundedComputerPhoneSync,
          size: 20,
          color: current ? theme.colorScheme.primary : null,
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(subtitle),
      trailing: current
          ? null
          : IconButton(
              tooltip: 'Sign out session',
              onPressed: busy ? null : onRevoke,
              icon: const HugeIcon(
                icon: HugeIcons.strokeRoundedDelete02,
                size: 20,
                color: Color(0xFFFF2E63),
              ),
            ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        children: [
          const HugeIcon(
            icon: HugeIcons.strokeRoundedAlert02,
            size: 32,
            color: Color(0xFFFF2E63),
          ),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onRetry,
            icon:
                const HugeIcon(icon: HugeIcons.strokeRoundedRefresh, size: 18),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

String _displayPlatform(String? platform) {
  final trimmed = platform?.trim() ?? '';
  if (trimmed.isEmpty) return 'Login session';
  return switch (trimmed.toLowerCase()) {
    'ios' => 'iOS',
    'macos' => 'macOS',
    _ => trimmed[0].toUpperCase() + trimmed.substring(1).toLowerCase(),
  };
}

String _relativeTime(int unixSeconds) {
  final when = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  final diff = DateTime.now().difference(when);
  if (diff.inSeconds < 60) return 'seen just now';
  if (diff.inMinutes < 60) return 'seen ${diff.inMinutes}m ago';
  if (diff.inHours < 24) return 'seen ${diff.inHours}h ago';
  if (diff.inDays < 7) return 'seen ${diff.inDays}d ago';
  final month = when.month.toString().padLeft(2, '0');
  final day = when.day.toString().padLeft(2, '0');
  return 'seen ${when.year}-$month-$day';
}

String _describe(Object error) {
  if (error is FlexiyoException) return error.message;
  final text = error.toString();
  for (final prefix in ['Exception: ', 'Bad state: ']) {
    if (text.startsWith(prefix)) return text.substring(prefix.length);
  }
  return text;
}
