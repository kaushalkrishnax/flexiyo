import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/models/paired_device.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

// Lists every installation registered to the account and exposes the pairing entry points. Keys are provisioned per device, so a device that is not listed here cannot read chat key messages.
class LinkedDevicesScreen extends ConsumerStatefulWidget {
  const LinkedDevicesScreen({super.key});

  @override
  ConsumerState<LinkedDevicesScreen> createState() =>
      _LinkedDevicesScreenState();
}

class _LinkedDevicesScreenState extends ConsumerState<LinkedDevicesScreen> {
  bool _loading = true;
  String? _error;
  List<PairedDevice> _devices = const [];
  int? _currentDeviceId;
  bool _revoking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final user = ref.read(authProvider).user;
    if (user == null) {
      setState(() {
        _loading = false;
        _error = 'Sign in to manage linked devices.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final store = ref.read(localChatKeyStoreProvider);
      // Resolve/register this installation so its row can be labelled. On an unpaired installation this throws pairing_required, which is expected.
      try {
        await ref
            .read(chatCryptoProvider)
            .ensureDeviceRegistered(userId: user.id);
      } catch (_) {}
      final currentDeviceId = await store.readDeviceId(user.id);
      final api = ref.read(apiServiceProvider);
      final rows = await api.fetchDevices();
      final devices = rows.map(PairedDevice.fromJson).toList()
        ..sort((a, b) {
          if (a.id == currentDeviceId) return -1;
          if (b.id == currentDeviceId) return 1;
          if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
          return a.id.compareTo(b.id);
        });

      if (!mounted) return;
      setState(() {
        _devices = devices;
        _currentDeviceId = currentDeviceId;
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

  Future<void> _pairNewDevice() async {
    final paired = await context.push<bool>('/settings/devices/pair');
    if (paired == true) await _load();
  }

  Future<void> _linkThisDevice() async {
    final linked = await context.push<bool>('/settings/devices/scan');
    if (linked == true) await _load();
  }

  Future<void> _transferPrimary(PairedDevice device) async {
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Transfer primary device?',
      message: 'This device will become a linked companion, and '
          '${device.displayName} will become your primary device.',
      confirmLabel: 'Transfer',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;

    setState(() => _revoking = true);
    try {
      await ref.read(apiServiceProvider).transferPrimaryDevice(device.id);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Primary device transferred')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not transfer primary: ${_describe(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _revoking = false);
    }
  }

  Future<void> _revoke(PairedDevice device) async {
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Revoke device?',
      message: 'The device is signed out immediately. Every chat rotates '
          'to a new key that the revoked device cannot read.',
      confirmLabel: 'Revoke',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;

    setState(() => _revoking = true);
    try {
      await ref.read(apiServiceProvider).revokeDevice(device.id);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Device revoked')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not revoke device: ${_describe(error)}')),
      );
    } finally {
      if (mounted) setState(() => _revoking = false);
    }
  }

  Future<void> _logoutAllOtherDevices() async {
    final currentId = _currentDeviceId;
    if (currentId == null) return;
    final confirmed = await ConfirmPopup.show(
      context,
      title: 'Log out all other devices?',
      message: 'Every other linked device will be signed out immediately and '
          'all chats will rotate to a new key.',
      confirmLabel: 'Log out all',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted) return;

    setState(() => _revoking = true);
    try {
      await ref
          .read(apiServiceProvider)
          .revokeDevice(currentId, revokeAll: true);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Other linked devices logged out')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Could not log out devices: ${_describe(error)}')),
      );
    } finally {
      if (mounted) setState(() => _revoking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final username = ref.watch(authProvider).activeProfile?.username;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Linked devices'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft02),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/settings'),
          tooltip: 'Back',
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  username == null
                      ? 'Each linked device holds its own copy of your '
                          'chat keys.'
                      : 'Devices linked to $username each hold their own copy '
                          'of your chat keys.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Link a device'),
                subtitle: const Text(
                    'Scan the QR code or enter a pairing link from your new device'),
                trailing: const HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowRight01,
                  size: 20,
                ),
                onTap: _linkThisDevice,
              ),
              ListTile(
                leading: const Icon(Icons.add_link),
                title: const Text('Show pairing QR'),
                subtitle: const Text('Display a QR code and pairing link'),
                trailing: const HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowRight01,
                  size: 20,
                ),
                onTap: _pairNewDevice,
              ),
              const Divider(height: 24),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'THIS ACCOUNT',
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
              else if (_devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Text('No devices are linked to this account yet.'),
                )
              else ...[
                ..._devices.map(
                  (device) {
                    final currentIsPrimary = _devices.any(
                      (d) => d.id == _currentDeviceId && d.isPrimary,
                    );
                    return _DeviceTile(
                      device: device,
                      current: device.id == _currentDeviceId,
                      canTransferPrimary: currentIsPrimary &&
                          device.isActive &&
                          !device.isPrimary,
                      busy: _revoking,
                      onTransferPrimary: () => _transferPrimary(device),
                      onRevoke: () => _revoke(device),
                    );
                  },
                ),
                if (_devices.where((d) => d.isActive).length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _revoking ? null : _logoutAllOtherDevices,
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedLogout02,
                          size: 18,
                          color: Color(0xFFFF2E63),
                        ),
                        label: const Text(
                          'Log out all other devices',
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
                        'Pairing is approved on a device you already trust. '
                        'Flexiyo never sends plaintext chat keys to '
                        'the server.',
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
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.current,
    required this.canTransferPrimary,
    required this.busy,
    required this.onTransferPrimary,
    required this.onRevoke,
  });

  final PairedDevice device;
  final bool current;
  final bool canTransferPrimary;
  final bool busy;
  final VoidCallback onTransferPrimary;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = <String>[
      if (device.isPrimary) 'Primary' else 'Companion',
      current ? 'This device' : _statusLabel(device),
      if (device.lastSeenAt != null) _relativeTime(device.lastSeenAt!),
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
        current ? 'This device' : device.displayName,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(subtitle),
      trailing: device.isActive && !current
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canTransferPrimary)
                  IconButton(
                    tooltip: 'Make primary device',
                    onPressed: busy ? null : onTransferPrimary,
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedCrown,
                      size: 18,
                    ),
                  ),
                IconButton(
                  tooltip: 'Revoke device',
                  onPressed: busy ? null : onRevoke,
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedDelete02,
                    size: 20,
                    color: Color(0xFFFF2E63),
                  ),
                ),
              ],
            )
          : null,
    );
  }

  String _statusLabel(PairedDevice device) {
    if (device.wasRevoked) return 'Revoked';
    switch (device.status) {
      case 'active':
        return 'Active';
      case 'pending':
        return 'Awaiting approval';
      default:
        return device.status;
    }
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
