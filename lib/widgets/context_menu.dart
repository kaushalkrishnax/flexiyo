import 'dart:math' as math;

import 'package:flexiyo/core/back_handler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

class FlexiyoContextMenuItem {
  const FlexiyoContextMenuItem({
    required this.id,
    required this.label,
    this.icon,
    this.trailingIcon,
    this.destructive = false,
    this.disabled = false,
    this.focusColor,
  });

  final String id;
  final String label;
  final List<List<dynamic>>? icon;
  final List<List<dynamic>>? trailingIcon;
  final bool destructive;
  final bool disabled;
  final Color? focusColor;
}

enum FlexiyoContextMenuAlign { left, right, auto }

class FlexiyoContextMenuAnchor {
  const FlexiyoContextMenuAnchor({required this.position, required this.size});

  final Offset position;
  final Size size;

  factory FlexiyoContextMenuAnchor.fromContext(
    BuildContext context, {
    double? height,
  }) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return const FlexiyoContextMenuAnchor(
        position: Offset.zero,
        size: Size.zero,
      );
    }
    return FlexiyoContextMenuAnchor(
      position: box.localToGlobal(Offset.zero),
      size: Size(box.size.width, height ?? box.size.height),
    );
  }

  factory FlexiyoContextMenuAnchor.fromOffset(Offset position) {
    return FlexiyoContextMenuAnchor(position: position, size: Size.zero);
  }
}

Rect? flexiyoContextMenuBoundsOf(BuildContext? context) {
  final box = context?.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<String?> showFlexiyoContextMenu({
  required BuildContext context,
  required FlexiyoContextMenuAnchor anchor,
  required List<FlexiyoContextMenuItem> items,
  Widget? header,
  double? headerHeight,
  FlexiyoContextMenuAlign align = FlexiyoContextMenuAlign.auto,
  double? targetHeight,
  double? width,
  Rect? bounds,
}) {
  if (items.isEmpty) return Future.value();
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss menu',
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    requestFocus: false,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _FlexiyoContextMenuOverlay(
        anchor: anchor,
        items: items,
        header: header,
        headerHeight: headerHeight,
        align: align,
        targetHeight: targetHeight,
        width: width,
        bounds: bounds,
      );
    },
  );
}

double computeFlexiyoContextMenuWidth(
  BuildContext context, {
  required List<FlexiyoContextMenuItem> items,
  required double availableWidth,
  double maxWidth = 320.0,
  double fontSize = 16.5,
  FontWeight fontWeight = FontWeight.w700,
  double iconColumn = 26.0,
  double iconGap = 16.0,
  double horizontalPadding = 20.0,
}) {
  final textScaler = MediaQuery.textScalerOf(context);
  final textDirection = Directionality.of(context);
  final baseStyle = DefaultTextStyle.of(context).style.merge(
        TextStyle(
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.2,
        ),
      );
  var widest = 0.0;
  for (final item in items) {
    final painter = TextPainter(
      text: TextSpan(text: item.label, style: baseStyle),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    var width = painter.width + horizontalPadding * 2 + 12.0;
    painter.dispose();
    if (item.icon != null) {
      width += iconColumn + iconGap;
    }
    if (item.trailingIcon != null) {
      width += iconColumn + iconGap;
    }
    widest = math.max(widest, width);
  }
  final cap = math.min(maxWidth, availableWidth);
  return widest.ceilToDouble().clamp(0.0, cap).toDouble();
}

class _MenuMetrics {
  static const double maxWidth = 320.0;
  static const double itemHeight = 50.0;
  static const double edgeInset = 8.0;
  static const double verticalGap = 8.0;
  static const double defaultHeaderHeight = 55.0;
  static const double screenMargin = 12.0;
  static const double safeTop = 16.0;
  static const double iconSize = 21.0;
  static const double iconColumn = 26.0;
  static const double iconGap = 16.0;
  static const double horizontalPadding = 20.0;
  static const double radius = 24.0;
  static const double fontSize = 16.5;
}

class _FlexiyoContextMenuOverlay extends StatefulWidget {
  const _FlexiyoContextMenuOverlay({
    required this.anchor,
    required this.items,
    required this.align,
    this.header,
    this.headerHeight,
    this.targetHeight,
    this.width,
    this.bounds,
  });

  final FlexiyoContextMenuAnchor anchor;
  final List<FlexiyoContextMenuItem> items;
  final Widget? header;
  final double? headerHeight;
  final FlexiyoContextMenuAlign align;
  final double? targetHeight;
  final double? width;
  final Rect? bounds;

  @override
  State<_FlexiyoContextMenuOverlay> createState() =>
      _FlexiyoContextMenuOverlayState();
}

class _FlexiyoContextMenuOverlayState extends State<_FlexiyoContextMenuOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..forward();

  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  late final Animation<double> _scale = Tween<double>(
    begin: 0.95,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));

  @override
  void initState() {
    super.initState();
    BackDismissRegistry.instance.register(this, () {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).maybePop();
      }
    });
  }

  @override
  void dispose() {
    BackDismissRegistry.instance.unregister(this);
    _controller.dispose();
    super.dispose();
  }

  double _intrinsicWidth(BuildContext context, double availableWidth) {
    return computeFlexiyoContextMenuWidth(
      context,
      items: widget.items,
      availableWidth: availableWidth,
      maxWidth: _MenuMetrics.maxWidth,
      fontSize: _MenuMetrics.fontSize,
      iconColumn: _MenuMetrics.iconColumn,
      iconGap: _MenuMetrics.iconGap,
      horizontalPadding: _MenuMetrics.horizontalPadding,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final insets = media.viewPadding;
    final screen = media.size;
    final anchor = widget.anchor;

    final target = widget.targetHeight ?? anchor.size.height;
    final resolvedHeaderHeight = widget.header == null
        ? 0.0
        : (widget.headerHeight ?? _MenuMetrics.defaultHeaderHeight);
    final estimatedHeight = widget.items.length * _MenuMetrics.itemHeight +
        (_MenuMetrics.edgeInset * (widget.header == null ? 2 : 1)) +
        resolvedHeaderHeight +
        2;

    const margin = _MenuMetrics.screenMargin;
    final bounds = widget.bounds;
    final panelLeft = bounds == null ? null : bounds.left + margin;
    final panelRight = bounds == null
        ? null
        : math.max(bounds.left + margin, bounds.right - margin);
    final availableWidth = bounds == null
        ? screen.width - insets.left - insets.right - margin * 2
        : math.max(0.0, panelRight! - panelLeft!);
    final menuWidth = widget.width ?? _intrinsicWidth(context, availableWidth);

    double left;
    if (bounds != null) {
      final maxPanelLeft = math.max(panelLeft!, panelRight! - menuWidth);
      switch (widget.align) {
        case FlexiyoContextMenuAlign.left:
          left = panelLeft;
        case FlexiyoContextMenuAlign.right:
          left = maxPanelLeft;
        case FlexiyoContextMenuAlign.auto:
          left = anchor.position.dx.clamp(panelLeft, maxPanelLeft).toDouble();
      }
    } else {
      final minLeft = insets.left + margin;
      final maxLeft = screen.width - insets.right - menuWidth - margin;
      switch (widget.align) {
        case FlexiyoContextMenuAlign.left:
          left = minLeft;
        case FlexiyoContextMenuAlign.right:
          left = (anchor.position.dx + anchor.size.width - menuWidth)
              .clamp(minLeft, math.max(minLeft, maxLeft))
              .toDouble();
        case FlexiyoContextMenuAlign.auto:
          left = anchor.position.dx
              .clamp(minLeft, math.max(minLeft, maxLeft))
              .toDouble();
      }
    }

    var top = anchor.position.dy + target + _MenuMetrics.verticalGap;
    var flippedAbove = false;
    final keyboard = media.viewInsets.bottom;
    final topLimit = bounds == null
        ? insets.top + _MenuMetrics.safeTop
        : math.max(insets.top + _MenuMetrics.safeTop, bounds.top + margin);
    final bottomLimit = bounds == null
        ? screen.height - keyboard - insets.bottom - margin
        : math.min(
            screen.height - keyboard - insets.bottom - margin,
            bounds.bottom - margin,
          );
    if (top + estimatedHeight > bottomLimit) {
      if (keyboard > 0) {
        top = bottomLimit - estimatedHeight;
      } else {
        flippedAbove = true;
        top = anchor.position.dy - estimatedHeight - _MenuMetrics.verticalGap;
      }
    }
    top = top
        .clamp(topLimit, math.max(topLimit, bottomLimit - estimatedHeight))
        .toDouble();

    final openToRight = widget.align == FlexiyoContextMenuAlign.right ||
        (widget.align == FlexiyoContextMenuAlign.auto &&
            left + menuWidth / 2 > anchor.position.dx);
    final horizontal = openToRight ? Alignment.topRight : Alignment.topLeft;
    final scaleOrigin = flippedAbove
        ? (openToRight ? Alignment.bottomRight : Alignment.bottomLeft)
        : horizontal;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: menuWidth,
          child: FadeTransition(
            opacity: _opacity,
            child: ScaleTransition(
              scale: _scale,
              alignment: scaleOrigin,
              child: _FlexiyoMenuSurface(
                items: widget.items,
                header: widget.header,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FlexiyoMenuSurface extends StatelessWidget {
  const _FlexiyoMenuSurface({required this.items, this.header});

  final List<FlexiyoContextMenuItem> items;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF171A1F) : const Color(0xFFF1F5F9);
    final borderColor =
        isDark ? const Color(0x1AFFFFFF) : const Color(0x1F0F172A);
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.45)
        : Colors.black.withValues(alpha: 0.14);

    return DecoratedBox(
      key: const ValueKey('flexiyo-context-menu-surface'),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(_MenuMetrics.radius),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            offset: const Offset(0, 10),
            blurRadius: 24,
            spreadRadius: 0,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_MenuMetrics.radius),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    _MenuMetrics.horizontalPadding,
                    12 + _MenuMetrics.edgeInset,
                    _MenuMetrics.horizontalPadding,
                    8,
                  ),
                  child: header,
                ),
              for (var index = 0; index < items.length; index++)
                _FlexiyoMenuItemRow(
                  item: items[index],
                  topInset:
                      header == null && index == 0 ? _MenuMetrics.edgeInset : 0,
                  bottomInset:
                      index == items.length - 1 ? _MenuMetrics.edgeInset : 0,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlexiyoMenuItemRow extends StatelessWidget {
  const _FlexiyoMenuItemRow({
    required this.item,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  final FlexiyoContextMenuItem item;
  final double topInset;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final mutedColor =
        isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
    final errorColor =
        isDark ? const Color(0xFFFF453A) : const Color(0xFFDC2626);
    final pressedOverlay = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final textColor = item.disabled
        ? mutedColor
        : item.destructive
            ? errorColor
            : primaryColor;

    final row = SizedBox(
      height: _MenuMetrics.itemHeight + topInset + bottomInset,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          _MenuMetrics.horizontalPadding,
          topInset,
          _MenuMetrics.horizontalPadding,
          bottomInset,
        ),
        child: Row(
          children: [
            if (item.icon != null) ...[
              SizedBox(
                width: _MenuMetrics.iconColumn,
                child: Center(
                  child: HugeIcon(
                    icon: item.icon!,
                    size: _MenuMetrics.iconSize,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: _MenuMetrics.iconGap),
            ],
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: TextStyle(
                  color: textColor,
                  fontSize: _MenuMetrics.fontSize,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            if (item.trailingIcon != null) ...[
              const SizedBox(width: _MenuMetrics.iconGap),
              SizedBox(
                width: _MenuMetrics.iconColumn,
                child: Center(
                  child: HugeIcon(
                    icon: item.trailingIcon!,
                    size: _MenuMetrics.iconSize,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (item.disabled) {
      return Opacity(opacity: 0.5, child: row);
    }
    return Semantics(
      button: true,
      label: item.label,
      child: InkWell(
        onTap: () => Navigator.of(context).pop(item.id),
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStatePropertyAll(
          item.focusColor ??
              (item.destructive
                  ? errorColor.withValues(alpha: 0.14)
                  : pressedOverlay),
        ),
        child: row,
      ),
    );
  }
}
