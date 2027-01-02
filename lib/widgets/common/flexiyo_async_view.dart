import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class FlexiyoAsyncView<T> extends StatelessWidget {
  const FlexiyoAsyncView({
    super.key,
    required this.value,
    required this.data,
    this.loading,
    this.error,
    this.empty,
    this.onRetry,
    this.errorMessage = 'Something went wrong.',
    this.isEmpty,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final Widget? loading;
  final Widget Function(Object error)? error;
  final Widget? empty;
  final VoidCallback? onRetry;
  final String errorMessage;
  final bool Function(T data)? isEmpty;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return value.when(
      loading: () => loading ?? const Center(child: FlexiyoSpinner()),
      error: (err, _) {
        if (error != null) return error!(err);
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(FlexiyoSpacing.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedAlertCircle,
                  color: cs.error,
                  size: FlexiyoSpacing.s36,
                ),
                const FlexiyoGap.v(FlexiyoSpacing.s12),
                Text(
                  errorMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeMd,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                if (onRetry != null) ...[
                  const FlexiyoGap.v(FlexiyoSpacing.s12),
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Retry'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
      data: (resolved) {
        if (isEmpty != null && isEmpty!(resolved) && empty != null) {
          return empty!;
        }
        return data(resolved);
      },
    );
  }
}
