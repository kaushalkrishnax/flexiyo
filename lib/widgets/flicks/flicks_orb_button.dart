import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

class FlicksOrbButton extends StatelessWidget {
  const FlicksOrbButton({
    super.key,
    required this.onTap,
    this.size = 72,
    this.hasUnviewedFlicks = false,
    this.semanticLabel = 'Open Flexiyo Flicks',
  });

  final VoidCallback onTap;
  final double size;
  final bool hasUnviewedFlicks;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceColor =
        isDark ? const Color(0xFF1A1F26) : const Color(0xFF262B34);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.18);

    return Semantics(
      button: true,
      label: semanticLabel,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: borderColor, width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.5 : 0.18),
                      blurRadius: 18,
                      spreadRadius: 1,
                      offset: const Offset(0, 6),
                    ),
                    BoxShadow(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.18),
                      blurRadius: 14,
                      spreadRadius: 0,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                padding: EdgeInsets.all(size * 0.16),
                child: Center(
                  child: SvgPicture.asset(
                    'assets/themes/icons/default/flexiyo_icon.svg',
                    width: size * 0.64,
                    height: size * 0.64,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
          if (hasUnviewedFlicks)
            Positioned(
              top: 2,
              right: 2,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: FlexiyoColors.primary,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    width: 2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
