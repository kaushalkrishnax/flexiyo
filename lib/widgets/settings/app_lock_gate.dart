import 'package:flexiyo/providers/app_lock_provider.dart';
import 'package:flexiyo/providers/app_theme_provider.dart';
import 'package:flexiyo/services/app_lock_service.dart';
import 'package:flexiyo/widgets/settings/app_lock_keypad.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  bool _promptedForCurrentLock = false;
  bool _systemAuthInFlight = false;
  String? _pinError;
  int _shakeTrigger = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final notifier = ref.read(appLockProvider.notifier);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      notifier.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      notifier.onAppResumed();
    }
  }

  Future<void> _triggerSystemUnlock(String appName) async {
    if (_systemAuthInFlight) return;
    _systemAuthInFlight = true;
    await ref
        .read(appLockProvider.notifier)
        .unlockWithSystem(reason: 'Unlock $appName');
    _systemAuthInFlight = false;
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final appName = ref.watch(appThemePresetProvider).launcherLabel;

    if (!lock.isLocked) {
      _promptedForCurrentLock = false;
      _pinError = null;
    } else if (lock.mode == AppLockMode.system && !_promptedForCurrentLock) {
      _promptedForCurrentLock = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _triggerSystemUnlock(appName);
      });
    }

    final cs = Theme.of(context).colorScheme;
    final showCurtain = !lock.initialized;
    final showLockOverlay = lock.initialized && lock.isLocked;

    return Stack(
      children: [
        widget.child,
        if (showCurtain)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
            ),
          ),
        if (showLockOverlay)
          Positioned.fill(
            child: Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: lock.mode == AppLockMode.pin
                  ? AppLockPinView(
                      title: '$appName is locked',
                      subtitle: 'Enter your PIN to unlock.',
                      errorText: _pinError,
                      lockoutUntilMs: lock.lockoutUntilMs,
                      shakeTrigger: _shakeTrigger,
                      onCooldownExpired: () {
                        ref
                            .read(appLockProvider.notifier)
                            .clearLockoutIfExpired();
                        if (mounted) setState(() => _pinError = null);
                      },
                      onSubmit: (pin) async {
                        final ok = await ref
                            .read(appLockProvider.notifier)
                            .unlockWithPin(pin);
                        if (!mounted) return ok;
                        if (!ok) {
                          setState(() {
                            _pinError = 'Incorrect PIN. Try again.';
                            _shakeTrigger++;
                          });
                        }
                        return ok;
                      },
                    )
                  : SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 68,
                                height: 68,
                                decoration: BoxDecoration(
                                  color: cs.primary.withValues(alpha: 0.14),
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedFingerPrint,
                                    size: 34,
                                    color: cs.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                '$appName is locked',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Authenticate to continue.',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                              const SizedBox(height: 24),
                              FilledButton.icon(
                                onPressed: () => _triggerSystemUnlock(appName),
                                icon: HugeIcon(
                                  icon: HugeIcons.strokeRoundedSquareUnlock02,
                                  size: 20,
                                  color: cs.onPrimary,
                                ),
                                label: const Text('Unlock'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
      ],
    );
  }
}
