import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class CompactSearchBar extends StatelessWidget {
  const CompactSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.focusNode,
    this.onClear,
    this.showBackOnNonEmpty = false,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final VoidCallback? onClear;
  final bool showBackOnNonEmpty;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fill = cs.surfaceContainerHighest.withValues(alpha: 0.72);

    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s14),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(FlexiyoRadius.full),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              if (showBackOnNonEmpty && value.text.isNotEmpty) {
                return GestureDetector(
                  onTap: () {
                    controller.clear();
                    onChanged('');
                    onClear?.call();
                    FocusManager.instance.primaryFocus?.unfocus();
                  },
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowLeft01,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                );
              }
              return HugeIcon(
                icon: HugeIcons.strokeRoundedSearch01,
                size: 18,
                color: cs.onSurfaceVariant,
              );
            },
          ),
          const SizedBox(width: FlexiyoSpacing.s8),
          Expanded(
            child: Theme(
              data: Theme.of(context).copyWith(
                inputDecorationTheme: const InputDecorationTheme(
                  filled: false,
                  fillColor: Colors.transparent,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                ),
              ),
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onTapOutside: (_) =>
                    FocusManager.instance.primaryFocus?.unfocus(),
                textInputAction: TextInputAction.search,
                style: TextStyle(fontSize: FlexiyoText.sizeSm, color: cs.onSurface),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: TextStyle(
                    fontSize: FlexiyoText.sizeSm,
                    color: cs.onSurfaceVariant,
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              if (value.text.isEmpty) return const SizedBox.shrink();
              return GestureDetector(
                onTap: () {
                  controller.clear();
                  onChanged('');
                  onClear?.call();
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
