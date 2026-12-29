import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:material_ui/material_ui.dart';

class AccountsSkeleton extends StatelessWidget {
  const AccountsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SkeletonBox(width: 72, height: 14),
        const SizedBox(height: 14),
        for (var i = 0; i < 2; i++) ...[
          const Row(
            children: [
              SkeletonCircle(size: 32),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 130, height: 14),
                    SizedBox(height: 6),
                    SkeletonBox(width: 190, height: 11),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        SkeletonBox(height: 54, borderRadius: BorderRadius.circular(12)),
        const SizedBox(height: 12),
        SkeletonBox(height: 54, borderRadius: BorderRadius.circular(12)),
        const SizedBox(height: 24),
        const SkeletonBox(width: 128, height: 14),
        const SizedBox(height: 14),
        for (var i = 0; i < 3; i++) ...[
          const Row(
            children: [
              SkeletonCircle(size: 32),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 150, height: 14),
                    SizedBox(height: 6),
                    SkeletonBox(width: 210, height: 11),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}
