import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class DynamicNotificationItem {
  const DynamicNotificationItem({
    required this.text,
    this.imageUrl,
    this.metadata,
    this.route,
  });

  final String text;
  final String? imageUrl;
  final String? metadata;
  final String? route;

  factory DynamicNotificationItem.fromJson(Map<String, dynamic> json) {
    final text = (json['text'] ?? json['message'] ?? '').toString().trim();
    final image = json['image']?.toString().trim();
    final metadata = json['metadata']?.toString().trim();
    final route = json['route']?.toString().trim();
    return DynamicNotificationItem(
      text: text,
      imageUrl: (image != null && image.isNotEmpty) ? image : null,
      metadata: (metadata != null && metadata.isNotEmpty) ? metadata : null,
      route: (route != null && route.isNotEmpty) ? route : null,
    );
  }
}

class DynamicNotificationCard extends StatelessWidget {
  const DynamicNotificationCard({
    super.key,
    required this.item,
  });

  final DynamicNotificationItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final route = item.route;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: route != null ? () => context.push(route) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.imageUrl != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(
                    item.imageUrl!,
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 44,
                      height: 44,
                      color: cs.surfaceContainerHighest,
                      child: Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedNotification01,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.text,
                        style: Theme.of(context).textTheme.bodyMedium),
                    if (item.metadata != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.metadata!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              if (route != null)
                HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowRight01,
                  size: 20,
                  color: cs.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
