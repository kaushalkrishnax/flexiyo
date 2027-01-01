import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class AppLockPinView extends StatefulWidget {
  const AppLockPinView({
    super.key,
    required this.title,
    required this.subtitle,
    this.errorText,
    this.lockoutUntilMs,
    this.minDigits = 4,
    this.maxDigits = 8,
    this.onSubmit,
    this.onCooldownExpired,
    this.headerIcon = HugeIcons.strokeRoundedLockPassword,
    this.shakeTrigger = 0,
  });

  final String title;
  final String subtitle;
  final String? errorText;
  final int? lockoutUntilMs;
  final int minDigits;
  final int maxDigits;
  final FutureOr<bool> Function(String pin)? onSubmit;
  final VoidCallback? onCooldownExpired;
  final List<List<dynamic>> headerIcon;
  final int shakeTrigger;

  @override
  State<AppLockPinView> createState() => _AppLockPinViewState();
}

class _AppLockPinViewState extends State<AppLockPinView>
    with SingleTickerProviderStateMixin {
  String _digits = '';
  bool _submitting = false;
  Timer? _cooldownTimer;
  int _remainingSeconds = 0;
  late final AnimationController _shakeController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _syncCooldown();
  }

  @override
  void didUpdateWidget(covariant AppLockPinView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shakeTrigger != widget.shakeTrigger &&
        widget.shakeTrigger > 0) {
      _triggerShakeAndClear();
    }
    if (oldWidget.lockoutUntilMs != widget.lockoutUntilMs) {
      _syncCooldown();
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _shakeController.dispose();
    super.dispose();
  }

  void _syncCooldown() {
    _cooldownTimer?.cancel();
    final until = widget.lockoutUntilMs;
    if (until == null) {
      if (_remainingSeconds != 0 && mounted) {
        setState(() => _remainingSeconds = 0);
      }
      return;
    }
    _updateRemaining(until);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _updateRemaining(until);
    });
  }

  void _updateRemaining(int untilMs) {
    final diffMs = untilMs - DateTime.now().millisecondsSinceEpoch;
    final secs = diffMs <= 0 ? 0 : (diffMs / 1000).ceil();
    setState(() => _remainingSeconds = secs);
    if (secs <= 0) {
      _cooldownTimer?.cancel();
      widget.onCooldownExpired?.call();
    }
  }

  void _triggerShakeAndClear() {
    HapticFeedback.heavyImpact();
    _shakeController.forward(from: 0);
    setState(() => _digits = '');
  }

  void _onDigit(String digit) {
    if (_submitting || _remainingSeconds > 0) return;
    if (_digits.length >= widget.maxDigits) return;
    HapticFeedback.selectionClick();
    setState(() => _digits += digit);
  }

  void _onBackspace() {
    if (_submitting || _digits.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  Future<void> _submit() async {
    if (_submitting || _remainingSeconds > 0) return;
    if (_digits.length < widget.minDigits) return;
    final callback = widget.onSubmit;
    if (callback == null) return;
    setState(() => _submitting = true);
    final pin = _digits;
    final ok = await callback(pin);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (!ok) {
      _triggerShakeAndClear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canSubmit = _digits.length >= widget.minDigits &&
        !_submitting &&
        _remainingSeconds == 0;
    final isLockedOut = _remainingSeconds > 0;
    final statusText = isLockedOut
        ? 'Too many attempts. Try again in ${_remainingSeconds}s.'
        : (widget.errorText ?? widget.subtitle);
    final statusColor = isLockedOut || widget.errorText != null
        ? cs.error
        : cs.onSurfaceVariant;

    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: HugeIcon(
                      icon: widget.headerIcon,
                      size: 28,
                      color: cs.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 36,
                  child: Text(
                    statusText,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: statusColor,
                        ),
                  ),
                ),
                const SizedBox(height: 16),
                AnimatedBuilder(
                  animation: _shakeController,
                  builder: (context, child) {
                    final offset =
                        math.sin(_shakeController.value * math.pi * 4) *
                            12 *
                            (1 - _shakeController.value);
                    return Transform.translate(
                      offset: Offset(offset, 0),
                      child: child,
                    );
                  },
                  child: SizedBox(
                    height: 28,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0;
                            i < math.max(widget.minDigits, _digits.length);
                            i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            margin: const EdgeInsets.symmetric(horizontal: 7),
                            width: i < _digits.length ? 15 : 13,
                            height: i < _digits.length ? 15 : 13,
                            decoration: BoxDecoration(
                              color: i < _digits.length
                                  ? cs.primary
                                  : Colors.transparent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: i < _digits.length
                                    ? cs.primary
                                    : cs.onSurfaceVariant
                                        .withValues(alpha: 0.45),
                                width: 1.8,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                _KeypadGrid(
                  onDigit: _onDigit,
                  onBackspace: _onBackspace,
                  onSubmit: _submit,
                  canSubmit: canSubmit,
                  hasDigits: _digits.isNotEmpty,
                  disabled: isLockedOut || _submitting,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KeypadGrid extends StatelessWidget {
  const _KeypadGrid({
    required this.onDigit,
    required this.onBackspace,
    required this.onSubmit,
    required this.canSubmit,
    required this.hasDigits,
    required this.disabled,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback onSubmit;
  final bool canSubmit;
  final bool hasDigits;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final digit in row)
                _KeypadButton(
                  label: digit,
                  disabled: disabled,
                  onTap: () => onDigit(digit),
                ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _KeypadActionButton(
              icon: HugeIcons.strokeRoundedDelete01,
              enabled: hasDigits && !disabled,
              onTap: onBackspace,
            ),
            _KeypadButton(
              label: '0',
              disabled: disabled,
              onTap: () => onDigit('0'),
            ),
            _KeypadActionButton(
              icon: HugeIcons.strokeRoundedTick02,
              enabled: canSubmit,
              isPrimary: true,
              onTap: onSubmit,
            ),
          ],
        ),
      ],
    );
  }
}

class _KeypadButton extends StatelessWidget {
  const _KeypadButton({
    required this.label,
    required this.onTap,
    this.disabled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: disabled ? null : onTap,
        child: SizedBox(
          width: 72,
          height: 72,
          child: Center(
            child: Text(
              label,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: disabled
                        ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                        : cs.onSurface,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeypadActionButton extends StatelessWidget {
  const _KeypadActionButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.isPrimary = false,
  });

  final List<List<dynamic>> icon;
  final bool enabled;
  final VoidCallback onTap;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = isPrimary
        ? (enabled ? cs.primary : cs.surfaceContainer)
        : Colors.transparent;
    final fgColor = isPrimary
        ? (enabled ? cs.onPrimary : cs.onSurfaceVariant.withValues(alpha: 0.4))
        : (enabled
            ? cs.onSurface
            : cs.onSurfaceVariant.withValues(alpha: 0.35));

    return Material(
      color: bgColor,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 72,
          height: 72,
          child: Center(
            child: HugeIcon(icon: icon, size: 26, color: fgColor),
          ),
        ),
      ),
    );
  }
}
