import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:material_ui/material_ui.dart';

class AccountsSkeleton extends StatelessWidget {
  const AccountsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SkeletonBox(width: 90, height: 12),
        const SizedBox(height: 12),
        SkeletonBox(height: 52, borderRadius: BorderRadius.circular(10)),
        const SizedBox(height: 12),
        SkeletonBox(height: 52, borderRadius: BorderRadius.circular(10)),
        const SizedBox(height: 12),
        SkeletonBox(height: 52, borderRadius: BorderRadius.circular(10)),
        const SizedBox(height: 24),
        const SkeletonBox(width: 130, height: 12),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++) ...[
          const Row(
            children: [
              SkeletonCircle(size: 40),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 150, height: 13),
                    SizedBox(height: 6),
                    SkeletonBox(width: 210, height: 11),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}
