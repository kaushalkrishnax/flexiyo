import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flexiyo/widgets/settings/app_lock_keypad.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

String appLockSubtitle(AppLockMode mode) {
  return switch (mode) {
    AppLockMode.none => 'Off',
    AppLockMode.pin => 'PIN lock',
    AppLockMode.system => 'Biometrics or device lock screen',
  };
}

Future<void> showAppLockSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => const _AppLockSheet(),
  );
}

class _AppLockSheet extends ConsumerStatefulWidget {
  const _AppLockSheet();

  @override
  ConsumerState<_AppLockSheet> createState() => _AppLockSheetState();
}

class _AppLockSheetState extends ConsumerState<_AppLockSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(appLockProvider.notifier).refreshSystemAvailability();
      }
    });
  }

  Future<bool> _verifyCurrentLock(BuildContext hostContext) async {
    final lock = ref.read(appLockProvider);
    final notifier = ref.read(appLockProvider.notifier);
    if (lock.mode == AppLockMode.none) return true;
    if (lock.mode == AppLockMode.system) {
      return notifier.authenticateSystem(reason: 'Verify current App Lock');
    }
    final result = await Navigator.of(hostContext).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const _PinFlowScreen(mode: _PinFlowMode.verify),
      ),
    );
    return result == true;
  }

  Future<void> _selectMode(AppLockMode target) async {
    final lock = ref.read(appLockProvider);
    if (target == lock.mode) {
      Navigator.of(context).pop();
      return;
    }

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final hostContext = navigator.context;
    final notifier = ref.read(appLockProvider.notifier);

    if (target == AppLockMode.none) {
      final verified = await _verifyCurrentLock(hostContext);
      if (!verified) return;
      await notifier.disable();
      if (mounted) navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('App Lock turned off')),
      );
      return;
    }

    if (target == AppLockMode.system) {
      if (!lock.systemLockAvailable) return;
      if (lock.isEnabled) {
        final verified = await _verifyCurrentLock(hostContext);
        if (!verified) return;
      }
      final ok = await notifier.enableSystemLock();
      if (!ok) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not enable System Lock')),
        );
        return;
      }
      if (mounted) navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('System Lock enabled')),
      );
      return;
    }

    if (lock.isEnabled) {
      final verified = await _verifyCurrentLock(hostContext);
      if (!verified || !hostContext.mounted) return;
    }
    final createdPin = await Navigator.of(hostContext).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _PinFlowScreen(mode: _PinFlowMode.setup),
      ),
    );
    if (createdPin == null) return;
    await notifier.enablePin(createdPin);
    if (mounted) navigator.pop();
    messenger.showSnackBar(
      const SnackBar(content: Text('PIN lock enabled')),
    );
  }

  Future<void> _changePin() async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final hostContext = navigator.context;
    final verified = await _verifyCurrentLock(hostContext);
    if (!verified || !hostContext.mounted) return;
    final createdPin = await Navigator.of(hostContext).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _PinFlowScreen(mode: _PinFlowMode.setup),
      ),
    );
    if (createdPin == null) return;
    await ref.read(appLockProvider.notifier).enablePin(createdPin);
    if (mounted) navigator.pop();
    messenger.showSnackBar(
      const SnackBar(content: Text('PIN updated')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final cs = Theme.of(context).colorScheme;
    final systemSubtitle = kIsWeb
        ? 'Not supported on Web'
        : (lock.systemLockAvailable
            ? 'Biometrics or device lock screen'
            : 'No biometrics or screen lock configured');

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'App Lock',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            _SheetOptionCard(
              icon: HugeIcons.strokeRoundedSquareUnlock02,
              title: 'Off',
              subtitle: 'Do not lock the app',
              selected: lock.mode == AppLockMode.none,
              enabled: true,
              onTap: () => _selectMode(AppLockMode.none),
            ),
            const SizedBox(height: 8),
            _SheetOptionCard(
              icon: HugeIcons.strokeRoundedFingerPrint,
              title: 'System Lock',
              subtitle: systemSubtitle,
              selected: lock.mode == AppLockMode.system,
              enabled: lock.systemLockAvailable,
              onTap: () => _selectMode(AppLockMode.system),
            ),
            const SizedBox(height: 8),
            _SheetOptionCard(
              icon: HugeIcons.strokeRoundedDialpadCircle02,
              title: 'Custom PIN',
              subtitle: '4 to 8 digit keypad',
              selected: lock.mode == AppLockMode.pin,
              enabled: true,
              onTap: () => _selectMode(AppLockMode.pin),
            ),
            if (lock.mode == AppLockMode.pin) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _changePin,
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedPencilEdit01,
                    size: 18,
                    color: cs.primary,
                  ),
                  label: Text(
                    'Change PIN',
                    style: TextStyle(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SheetOptionCard extends StatelessWidget {
  const _SheetOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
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
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant,
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Row(
              children: [
                HugeIcon(
                  icon: icon,
                  size: 22,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 1),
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
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                    color: cs.primary,
                    size: 22,
                  ),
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
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 22),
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
