import 'package:flexiyo/providers/update_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class WebAndroidDownloadButton extends ConsumerWidget {
  const WebAndroidDownloadButton({super.key});

  bool get _visible =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_visible) return const SizedBox.shrink();
    final state = ref.watch(updateControllerProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showBadge = state.hasUpdateBadge;

    return IconButton(
      onPressed: () {
        ref.read(updateControllerProvider.notifier).openUnifiedDialog();
      },
      tooltip: kIsWeb ? 'Download Android app' : 'Check for updates',
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedDownloadCircle01,
            size: 24,
            color: isDark ? Colors.white : Colors.black,
          ),
          if (showBadge)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFFFF3040),
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
