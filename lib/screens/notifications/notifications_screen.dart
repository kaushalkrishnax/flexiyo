import 'dart:async';

import 'package:flexiyo/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  int _pendingFollowCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFollowRequestCount());
  }

  Future<void> _loadFollowRequestCount() async {
    try {
      final list = await ref
          .read(apiServiceProvider)
          .getPendingRequests(type: 'follow');
      if (!mounted) return;
      setState(() => _pendingFollowCount = list.length);
    } catch (_) {}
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
      appBar: AppBar(
        backgroundColor: bgColor,
        title: const Text('Notifications'),
        leading: IconButton(
          icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft02),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/chats');
            }
          },
          tooltip: 'Back',
        ),
      ),
      body: Column(
        children: [
          Material(
            color: bgColor,
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: const HugeIcon(icon: HugeIcons.strokeRoundedUserAdd01),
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
                          horizontal: 8, vertical: 3),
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
                  Icon(
                    Icons.chevron_right_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              onTap: () async {
                await context.push('/follow-requests');
                if (mounted) unawaited(_loadFollowRequestCount());
              },
            ),
          ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.4)),
          Expanded(
            child: Center(
              child: Text(
                'No notifications available',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
