import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:material_ui/material_ui.dart';

enum FlexiyoSheetHeight {
  compact(0.45),
  medium(0.65),
  large(0.85),
  full(1.0);

  const FlexiyoSheetHeight(this.fraction);
  final double fraction;
}

class FlexiyoSheetSpec {
  const FlexiyoSheetSpec({
    this.height = FlexiyoSheetHeight.medium,
    this.initialChildSize,
    this.minChildSize = 0.25,
    this.maxChildSize = 1.0,
    this.draggable = true,
    this.showHandle = true,
    this.enableDrag = true,
    this.useSafeArea = true,
    this.snap = false,
    this.snapSizes,
    this.shouldCloseOnMinExtent = true,
    this.backgroundColor,
    this.borderRadius,
  });

  final FlexiyoSheetHeight height;
  final double? initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final bool draggable;
  final bool showHandle;
  final bool enableDrag;
  final bool useSafeArea;
  final bool snap;
  final List<double>? snapSizes;
  final bool shouldCloseOnMinExtent;
  final Color? backgroundColor;
  final double? borderRadius;

  double get resolvedInitial => initialChildSize ?? height.fraction;
}

Future<T?> showFlexiyoSheet<T>(
  BuildContext context, {
  WidgetBuilder? builder,
  Widget Function(BuildContext context, ScrollController scrollController)?
      scrollBuilder,
  FlexiyoSheetSpec spec = const FlexiyoSheetSpec(),
  Widget? topLeft,
  Widget? topCenter,
  Widget? topRight,
  bool showTopBar = false,
}) {
  assert(builder != null || scrollBuilder != null);
  final cs = Theme.of(context).colorScheme;
  final radius = spec.borderRadius ?? FlexiyoRadius.xl;
  final surface = spec.backgroundColor ?? cs.surface;

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: spec.useSafeArea,
    enableDrag: spec.enableDrag,
    backgroundColor: surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
    ),
    builder: (sheetCtx) {
      final hasHeader = showTopBar ||
          topLeft != null ||
          topCenter != null ||
          topRight != null;

      Widget wrapChrome(Widget body) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom,
          ),
          child: Column(
            mainAxisSize: spec.draggable ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (spec.showHandle) ...[
                const FlexiyoGap.v(FlexiyoSpacing.s8),
                Center(
                  child: Container(
                    width: FlexiyoSpacing.s36,
                    height: FlexiyoSpacing.s4,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(FlexiyoRadius.full),
                    ),
                  ),
                ),
                const FlexiyoGap.v(FlexiyoSpacing.s8),
              ],
              if (hasHeader) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FlexiyoSpacing.s16,
                    vertical: FlexiyoSpacing.s4,
                  ),
                  child: Row(
                    children: [
                      if (topLeft != null) topLeft,
                      if (topCenter != null)
                        Expanded(
                          child: Align(
                            alignment: topLeft == null
                                ? Alignment.centerLeft
                                : Alignment.center,
                            child: topCenter,
                          ),
                        )
                      else
                        const Spacer(),
                      if (topRight != null) topRight,
                    ],
                  ),
                ),
                Divider(height: FlexiyoSpacing.s1, color: cs.outlineVariant),
              ],
              if (spec.draggable) Expanded(child: body) else body,
            ],
          ),
        );
      }

      if (!spec.draggable) {
        return SafeArea(top: false, child: wrapChrome(builder!(sheetCtx)));
      }

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: spec.resolvedInitial,
        minChildSize: spec.minChildSize,
        maxChildSize: spec.maxChildSize,
        snap: spec.snap,
        snapSizes: spec.snapSizes,
        snapAnimationDuration: FlexiyoMotion.popup,
        shouldCloseOnMinExtent: spec.shouldCloseOnMinExtent,
        builder: (ctx, scrollController) => SafeArea(
          top: false,
          child: wrapChrome(
            scrollBuilder != null
                ? scrollBuilder(ctx, scrollController)
                : builder!(ctx),
          ),
        ),
      );
    },
  );
}
