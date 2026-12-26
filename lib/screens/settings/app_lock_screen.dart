import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/settings/app_lock_keypad.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(appLockProvider.notifier).refreshSystemAvailability();
    });
  }

  Future<bool> _verifyCurrentLock() async {
    final lock = ref.read(appLockProvider);
    final notifier = ref.read(appLockProvider.notifier);
    if (lock.mode == AppLockMode.none) return true;
    if (lock.mode == AppLockMode.system) {
      return notifier.authenticateSystem(reason: 'Verify current App Lock');
    }
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const _PinFlowScreen(mode: _PinFlowMode.verify),
      ),
    );
    return result == true;
  }

  Future<void> _setupCustomPin({required bool requireVerification}) async {
    if (requireVerification) {
      final verified = await _verifyCurrentLock();
      if (!verified || !mounted) return;
    }
    final createdPin = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _PinFlowScreen(mode: _PinFlowMode.setup),
      ),
    );
    if (createdPin == null || !mounted) return;
    await ref.read(appLockProvider.notifier).enablePin(createdPin);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('PIN lock enabled')),
    );
  }

  Future<void> _enableSystemLock({required bool requireVerification}) async {
    if (requireVerification) {
      final verified = await _verifyCurrentLock();
      if (!verified || !mounted) return;
    }
    final ok = await ref.read(appLockProvider.notifier).enableSystemLock();
    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('System lock enabled')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not enable System lock')),
      );
    }
  }

  Future<void> _disableLock() async {
    final verified = await _verifyCurrentLock();
    if (!verified || !mounted) return;
    await ref.read(appLockProvider.notifier).disable();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('App Lock turned off')),
    );
  }

  Future<void> _showMethodPicker({required bool requireVerification}) async {
    final lock = ref.read(appLockProvider);
    final chosen = await showModalBottomSheet<AppLockMode>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final systemSubtitle = kIsWeb
            ? 'Not supported on Web'
            : (lock.systemLockAvailable
                ? 'Use biometrics or device screen lock'
                : 'Set up biometrics or a screen lock in device settings');
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Choose lock method',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  enabled: lock.systemLockAvailable,
                  leading: Icon(
                    Icons.fingerprint_rounded,
                    color: lock.systemLockAvailable
                        ? cs.primary
                        : cs.onSurfaceVariant,
                  ),
                  title: const Text('System lock'),
                  subtitle: Text(systemSubtitle),
                  onTap: lock.systemLockAvailable
                      ? () => Navigator.of(ctx).pop(AppLockMode.system)
                      : null,
                ),
                ListTile(
                  leading: Icon(Icons.pin_outlined, color: cs.primary),
                  title: const Text('Custom PIN'),
                  subtitle: const Text('4 to 8 digits stored securely on device'),
                  onTap: () => Navigator.of(ctx).pop(AppLockMode.pin),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    if (chosen == AppLockMode.system) {
      await _enableSystemLock(requireVerification: requireVerification);
    } else if (chosen == AppLockMode.pin) {
      await _setupCustomPin(requireVerification: requireVerification);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final cs = Theme.of(context).colorScheme;
    final systemSubtitle = kIsWeb
        ? 'Not supported on Web.'
        : (lock.systemLockAvailable
            ? 'Biometrics or device screen lock.'
            : 'No biometrics or screen lock configured on this device.');

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'App Lock',
        fallbackRoute: '/settings',
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: SwitchListTile(
                secondary: Icon(Icons.lock_outline_rounded, color: cs.primary),
                title: const Text(
                  'App Lock',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(lock.mode.label),
                value: lock.isEnabled,
                onChanged: (enable) {
                  if (enable) {
                    _showMethodPicker(requireVerification: false);
                  } else {
                    _disableLock();
                  }
                },
              ),
            ),
            const SizedBox(height: 16),
            _MethodCard(
              icon: Icons.fingerprint_rounded,
              title: 'System Lock',
              subtitle: systemSubtitle,
              selected: lock.mode == AppLockMode.system,
              enabled: lock.systemLockAvailable,
              onTap: () {
                if (lock.mode == AppLockMode.system) return;
                _enableSystemLock(requireVerification: lock.isEnabled);
              },
            ),
            const SizedBox(height: 12),
            _MethodCard(
              icon: Icons.pin_outlined,
              title: 'Custom PIN',
              subtitle: '4 to 8 numeric digits with custom keypad.',
              selected: lock.mode == AppLockMode.pin,
              enabled: true,
              onTap: () {
                if (lock.mode == AppLockMode.pin) return;
                _setupCustomPin(requireVerification: lock.isEnabled);
              },
            ),
            if (lock.isEnabled) ...[
              const SizedBox(height: 20),
              Card(
                child: Column(
                  children: [
                    if (lock.mode == AppLockMode.pin) ...[
                      ListTile(
                        leading: const HugeIcon(
                          icon: HugeIcons.strokeRoundedEdit02,
                        ),
                        title: const Text('Change PIN'),
                        onTap: () => _setupCustomPin(requireVerification: true),
                      ),
                      const Divider(),
                    ],
                    ListTile(
                      leading: const HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowLeftRight,
                      ),
                      title: const Text('Switch lock method'),
                      onTap: () => _showMethodPicker(requireVerification: true),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MethodCard extends StatelessWidget {
  const _MethodCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1.0 : 0.5,
      child: Material(
        color: cs.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: cs.primary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle_rounded, color: cs.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _PinFlowMode { setup, verify }

class _PinFlowScreen extends ConsumerStatefulWidget {
  const _PinFlowScreen({required this.mode});

  final _PinFlowMode mode;

  @override
  ConsumerState<_PinFlowScreen> createState() => _PinFlowScreenState();
}

class _PinFlowScreenState extends ConsumerState<_PinFlowScreen> {
  String? _firstPin;
  String? _errorText;
  int _shakeTrigger = 0;

  Future<bool> _handleSubmit(String pin) async {
    if (widget.mode == _PinFlowMode.verify) {
      final ok = await ref.read(appLockProvider.notifier).verifyPin(pin);
      if (!mounted) return false;
      if (ok) {
        Navigator.of(context).pop(true);
        return true;
      }
      setState(() {
        _errorText = 'Incorrect PIN. Try again.';
        _shakeTrigger++;
      });
      return false;
    }

    if (_firstPin == null) {
      setState(() {
        _firstPin = pin;
        _errorText = null;
      });
      return true;
    }

    if (pin == _firstPin) {
      Navigator.of(context).pop(pin);
      return true;
    }

    setState(() {
      _errorText = 'PINs do not match. Try again.';
      _shakeTrigger++;
    });
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final isConfirmStep =
        widget.mode == _PinFlowMode.setup && _firstPin != null;
    final title = widget.mode == _PinFlowMode.verify
        ? 'Enter current PIN'
        : (isConfirmStep ? 'Confirm PIN' : 'Create PIN');
    final subtitle = widget.mode == _PinFlowMode.verify
        ? 'Verify your PIN to continue.'
        : (isConfirmStep
            ? 'Re-enter your PIN to confirm.'
            : 'Choose a 4 to 8 digit numeric PIN.');

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: AppLockPinView(
        key: ValueKey('${widget.mode.name}_$isConfirmStep'),
        title: title,
        subtitle: subtitle,
        errorText: _errorText,
        lockoutUntilMs:
            widget.mode == _PinFlowMode.verify ? lock.lockoutUntilMs : null,
        shakeTrigger: _shakeTrigger,
        onCooldownExpired: () {
          ref.read(appLockProvider.notifier).clearLockoutIfExpired();
          if (mounted) setState(() => _errorText = null);
        },
        onSubmit: _handleSubmit,
      ),
    );
  }
}
