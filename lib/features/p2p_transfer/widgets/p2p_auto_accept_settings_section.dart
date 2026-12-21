import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/features/p2p_transfer/providers/p2p_auto_accept_provider.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class P2pAutoAcceptSettingsSection extends ConsumerStatefulWidget {
  const P2pAutoAcceptSettingsSection({super.key});

  @override
  ConsumerState<P2pAutoAcceptSettingsSection> createState() =>
      _P2pAutoAcceptSettingsSectionState();
}

class _P2pAutoAcceptSettingsSectionState
    extends ConsumerState<P2pAutoAcceptSettingsSection> {
  bool _notificationsEnabled = true;

  @override
  void initState() {
    super.initState();
    _checkNotificationPermission();
  }

  Future<void> _checkNotificationPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      final allowed = settings.authorizationStatus ==
              AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (mounted) setState(() => _notificationsEnabled = allowed);
    } catch (_) {}
  }

  Future<int?> _promptCustomNumber(
    BuildContext context, {
    required String title,
    required String suffix,
  }) async {
    final ctrl = TextEditingController();
    final value = await showDialog<int?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(suffixText: suffix),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(int.tryParse(ctrl.text.trim())),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return (value != null && value > 0) ? value : null;
  }

  String _formatSizeLimit(int? bytes) {
    if (bytes == null) return 'Unlimited';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(mb % 1024 == 0 ? 0 : 1)} GB';
    return '${mb.round()} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = ref.watch(p2pAutoAcceptProvider);
    final notifier = ref.read(p2pAutoAcceptProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Storage & P2P',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ListTile(
          leading: const HugeIcon(icon: HugeIcons.strokeRoundedPeerToPeer02),
          title: const Text('Auto-accept P2P files'),
          subtitle: Text(
            !_notificationsEnabled
                ? 'Notifications are required to wake the app for incoming transfers.'
                : (settings.mode == P2pAutoAcceptMode.friendsOnly
                    ? 'Friends only'
                    : 'Off'),
          ),
          enabled: _notificationsEnabled,
          onTap: _notificationsEnabled
              ? () => _showAutoAcceptDialog(context, settings, notifier)
              : null,
        ),
        if (settings.mode == P2pAutoAcceptMode.friendsOnly) ...[
          ListTile(
            title: const Text('Max file size'),
            subtitle: Text(_formatSizeLimit(settings.maxFileSizeBytes)),
            onTap: () => _pickMaxSize(context, settings, notifier),
          ),
          ListTile(
            title: const Text('Max files per window'),
            subtitle: Text(
              settings.maxFilesPerWindow == null
                  ? 'Unlimited'
                  : '${settings.maxFilesPerWindow} per ${settings.rateWindow.name}',
            ),
            onTap: () => _pickMaxCount(context, settings, notifier),
          ),
          SwitchListTile(
            title: const Text('Auto-accept on Wi-Fi only'),
            value: settings.wifiOnly,
            onChanged: (val) =>
                notifier.update(settings.copyWith(wifiOnly: val)),
          ),
        ],
      ],
    );
  }

  void _showAutoAcceptDialog(
    BuildContext context,
    P2pAutoAcceptSettings settings,
    P2pAutoAcceptController notifier,
  ) {
    showAppPopup<void>(
      context: context,
      maxWidth: 380,
      builder: (ctx) => AppPopup(
        title: 'Auto-accept P2P files',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s12),
          child: RadioGroup<P2pAutoAcceptMode>(
            groupValue: settings.mode,
            onChanged: (mode) {
              if (mode != null) {
                notifier.update(settings.copyWith(mode: mode));
                Navigator.of(ctx).pop();
              }
            },
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<P2pAutoAcceptMode>(
                  title: Text('Off'),
                  value: P2pAutoAcceptMode.off,
                ),
                RadioListTile<P2pAutoAcceptMode>(
                  title: Text('Friends only'),
                  value: P2pAutoAcceptMode.friendsOnly,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickMaxSize(
    BuildContext context,
    P2pAutoAcceptSettings settings,
    P2pAutoAcceptController notifier,
  ) async {
    final choice = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mb in const <int>[25, 100, 500, 1024])
              ListTile(
                title: Text(mb == 1024 ? '1 GB' : '$mb MB'),
                onTap: () => Navigator.of(ctx).pop(mb * 1024 * 1024),
              ),
            ListTile(
              title: const Text('Custom size'),
              onTap: () => Navigator.of(ctx).pop(-2),
            ),
            ListTile(
              title: const Text('Unlimited'),
              onTap: () => Navigator.of(ctx).pop(-1),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == -1) {
      await notifier.update(settings.copyWith(clearMaxFileSize: true));
    } else if (choice == -2) {
      final mb = await _promptCustomNumber(
        context,
        title: 'Custom max file size',
        suffix: 'MB',
      );
      if (mb != null) {
        await notifier.update(
          settings.copyWith(maxFileSizeBytes: mb * 1024 * 1024),
        );
      }
    } else {
      await notifier.update(settings.copyWith(maxFileSizeBytes: choice));
    }
  }

  Future<void> _pickMaxCount(
    BuildContext context,
    P2pAutoAcceptSettings settings,
    P2pAutoAcceptController notifier,
  ) async {
    final choice = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final count in const <int>[3, 5, 10, 20])
              ListTile(
                title: Text('$count per ${settings.rateWindow.name}'),
                onTap: () => Navigator.of(ctx).pop(count),
              ),
            ListTile(
              title: const Text('Switch window (hour / day)'),
              onTap: () => Navigator.of(ctx).pop(-3),
            ),
            ListTile(
              title: const Text('Custom count'),
              onTap: () => Navigator.of(ctx).pop(-2),
            ),
            ListTile(
              title: const Text('Unlimited'),
              onTap: () => Navigator.of(ctx).pop(-1),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == -1) {
      await notifier.update(settings.copyWith(clearMaxFiles: true));
    } else if (choice == -3) {
      final nextWindow = settings.rateWindow == P2pRateWindow.hour
          ? P2pRateWindow.day
          : P2pRateWindow.hour;
      await notifier.update(settings.copyWith(rateWindow: nextWindow));
    } else if (choice == -2) {
      final count = await _promptCustomNumber(
        context,
        title: 'Custom max files',
        suffix: 'files',
      );
      if (count != null) {
        await notifier.update(settings.copyWith(maxFilesPerWindow: count));
      }
    } else {
      await notifier.update(settings.copyWith(maxFilesPerWindow: choice));
    }
  }
}
