import 'package:flexiyo/services/klipy_service.dart';
import 'package:material_ui/material_ui.dart';

class KlipyAdView extends StatelessWidget {
  const KlipyAdView({
    super.key,
    required this.ad,
    this.borderRadius = 12.0,
    this.fit = BoxFit.cover,
  });

  final KlipyAd ad;
  final double borderRadius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: cs.surfaceContainerHighest),
          Positioned(
            top: 6,
            right: 6,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'Ad',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
