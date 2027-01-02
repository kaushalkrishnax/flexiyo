import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:material_ui/material_ui.dart';

class FlexiyoFilterBar<T> extends StatelessWidget {
  const FlexiyoFilterBar({
    super.key,
    required this.items,
    required this.selected,
    required this.labelBuilder,
    required this.onChanged,
  });

  final List<T> items;
  final T selected;
  final String Function(T item) labelBuilder;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            ChoiceChip(
              label: Text(labelBuilder(items[i])),
              selected: items[i] == selected,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(FlexiyoRadius.full),
              ),
              onSelected: (_) => onChanged(items[i]),
            ),
            if (i < items.length - 1) const FlexiyoGap.h(FlexiyoSpacing.s8),
          ],
        ],
      ),
    );
  }
}
