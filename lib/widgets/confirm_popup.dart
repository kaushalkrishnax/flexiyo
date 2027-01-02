import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:material_ui/material_ui.dart';

class ConfirmPopup extends StatelessWidget {
  const ConfirmPopup({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    this.destructive = true,
  });

  static const double width = 260;

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
    required String cancelLabel,
    bool destructive = true,
  }) async {
    final result = await showAppPopup<bool>(
      context: context,
      maxWidth: width,
      builder: (_) => ConfirmPopup(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        destructive: destructive,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final titleColor = cs.onSurface;
    final bodyColor = cs.onSurfaceVariant;
    final dividerColor = cs.outlineVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            FlexiyoSpacing.s24,
            FlexiyoSpacing.s20,
            FlexiyoSpacing.s24,
            FlexiyoSpacing.s18,
          ),
          child: Column(
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: titleColor,
                  fontSize: FlexiyoText.sizeSm,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const FlexiyoGap.v(FlexiyoSpacing.s8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: bodyColor,
                  fontSize: FlexiyoText.sizeXs,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        Container(height: 0.5, color: dividerColor),
        InkWell(
          onTap: () => Navigator.of(context).pop(true),
          child: SizedBox(
            width: double.infinity,
            height: FlexiyoHeight.lg,
            child: Center(
              child: Text(
                confirmLabel,
                style: TextStyle(
                  color: destructive ? cs.error : titleColor,
                  fontSize: FlexiyoText.sizeSm,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        Container(height: 0.5, color: dividerColor),
        InkWell(
          onTap: () => Navigator.of(context).pop(false),
          child: SizedBox(
            width: double.infinity,
            height: FlexiyoHeight.lg,
            child: Center(
              child: Text(
                cancelLabel,
                style: TextStyle(
                  color: titleColor,
                  fontSize: FlexiyoText.sizeSm,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
