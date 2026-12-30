import 'dart:async';

import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/notification_router.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  int _pendingFollowCount = 0;
  List<Map<String, dynamic>> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll());
  }

  Future<void> _loadAll() async {
    try {
      final api = ref.read(apiServiceProvider);
      final results = await Future.wait([
        api.getPendingRequests(type: 'follow'),
        api.getNotifications(limit: 40),
      ]);
      if (!mounted) return;
      final followList = results[0] as List<dynamic>;
      final page = results[1] as ({
        List<Map<String, dynamic>> items,
        bool hasMore,
        int unreadCount,
      });
      setState(() {
        _pendingFollowCount = followList.length;
        _items = page.items;
        _loading = false;
        _error = null;
      });
      if (page.unreadCount > 0) {
        unawaited(api.markNotificationsRead());
        if (followList.isEmpty) {
          ref.read(chatsProvider.notifier).clearNotificationsBadge();
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _relativeTime(int epochSec) {
    final diff = DateTime.now().millisecondsSinceEpoch ~/ 1000 - epochSec;
    if (diff < 60) return 'now';
    if (diff < 3600) return '${diff ~/ 60}m';
    if (diff < 86400) return '${diff ~/ 3600}h';
    return '${diff ~/ 86400}d';
  }

  Widget _buildNotificationTile(
    BuildContext context,
    Map<String, dynamic> item,
  ) {
    final cs = Theme.of(context).colorScheme;
    final actorUsername = item['actorUsername']?.toString() ?? 'user';
    final actorName = item['actorName']?.toString();
    final actorAvatarUrl = item['actorAvatarUrl']?.toString();
    final message = item['message']?.toString() ?? '';
    final isRead = item['isRead'] == true;
    final createdAt = (item['createdAt'] as num?)?.toInt() ?? 0;

    return Material(
      color: isRead ? cs.surface : cs.primaryContainer.withValues(alpha: 0.16),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: UserAvatar(
          username: actorName?.isNotEmpty == true ? actorName! : actorUsername,
          avatarUrl: actorAvatarUrl,
          radius: 21,
        ),
        title: Text(
          message,
          style: TextStyle(
            fontWeight: isRead ? FontWeight.w400 : FontWeight.w600,
          ),
        ),
        trailing: Text(
          _relativeTime(createdAt),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
        onTap: () {
          NotificationRouter.open(
            context: context,
            ref: ref,
            data: item,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = cs.surface;

    return PopScope(
      canPop: context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          context.go('/chats');
        }
      },
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: FlexiyoAppBar(
          title: 'Notifications',
          backgroundColor: bgColor,
        ),
        body: ResponsiveCenter(
          maxWidth: 720,
          child: RefreshIndicator(
            onRefresh: _loadAll,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Material(
                  color: bgColor,
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading:
                        const HugeIcon(icon: HugeIcons.strokeRoundedUserAdd01),
                    title: const Text(
                      'Follow Requests',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      _pendingFollowCount > 0
                          ? 'Approve or decline pending requests'
                          : 'Manage incoming follow requests',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_pendingFollowCount > 0) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '$_pendingFollowCount',
                              style: TextStyle(
                                color: cs.onPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowRight01,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                    onTap: () async {
                      await context.push('/follow-requests');
                      if (mounted) unawaited(_loadAll());
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ),
                  ),
                )
              else if (_items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No notifications available',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ),
                )
              else
                SliverList.separated(
                  itemCount: _items.length,
                  itemBuilder: (context, index) =>
                      _buildNotificationTile(context, _items[index]),
                  separatorBuilder: (context, index) => Divider(
                    height: 1,
                    color: cs.outlineVariant.withValues(alpha: 0.2),
                  ),
                ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}
