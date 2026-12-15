import 'package:flexiyo/services/klipy_service.dart';
import 'package:material_ui/material_ui.dart';

class KlipyAdView extends StatelessWidget {
  const KlipyAdView({super.key, required this.ad});

  final KlipyAd ad;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainer,
      alignment: Alignment.center,
      child: Text(
        'Ad',
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}
