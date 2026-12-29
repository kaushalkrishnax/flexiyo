import 'dart:async';

import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/models/pending_request.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class FollowRequestsScreen extends ConsumerStatefulWidget {
  const FollowRequestsScreen({super.key});

  @override
  ConsumerState<FollowRequestsScreen> createState() =>
      _FollowRequestsScreenState();
}

class _FollowRequestsScreenState extends ConsumerState<FollowRequestsScreen> {
  List<PendingRequest> _requests = [];
  final Set<String> _busyIds = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = _requests.isEmpty;
      _error = null;
    });
    try {
      final list =
          await ref.read(apiServiceProvider).getPendingRequests(type: 'follow');
      if (!mounted) return;
      setState(() {
        _requests = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _respond(PendingRequest request, bool accept) async {
    if (_busyIds.contains(request.id)) return;
    setState(() => _busyIds.add(request.id));
    try {
      await ref
          .read(apiServiceProvider)
          .respondToPendingRequest(request.id, accept: accept);
      if (!mounted) return;
      setState(() {
        _requests.removeWhere((r) => r.id == request.id);
        _busyIds.remove(request.id);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyIds.remove(request.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  String _relativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return '${diff.inSeconds.clamp(1, 59)}s';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${diff.inDays ~/ 7}w';
  }

  List<_RequestSection> _groupByDate(List<PendingRequest> items) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));

    final today = <PendingRequest>[];
    final yesterday = <PendingRequest>[];
    final earlier = <PendingRequest>[];

    for (final item in items) {
      if (!item.createdAt.isBefore(todayStart)) {
        today.add(item);
      } else if (!item.createdAt.isBefore(yesterdayStart)) {
        yesterday.add(item);
      } else {
        earlier.add(item);
      }
    }

    return [
      if (today.isNotEmpty) _RequestSection('Today', today),
      if (yesterday.isNotEmpty) _RequestSection('Yesterday', yesterday),
      if (earlier.isNotEmpty) _RequestSection('Earlier', earlier),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sections = _groupByDate(_requests);

    return Scaffold(
      appBar: AppBar(title: const Text('Follow requests')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, style: TextStyle(color: cs.error)),
                      const SizedBox(height: FlexiyoSpacing.s12),
                      FilledButton(
                          onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                )
              : sections.isEmpty
                  ? Center(
                      child: Text(
                        'No follow requests',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ResponsiveCenter(
                      maxWidth: 720,
                      child: RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          padding: const EdgeInsets.symmetric(
                            vertical: FlexiyoSpacing.s8,
                          ),
                          children: [
                            for (final section in sections) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  FlexiyoSpacing.s16,
                                  FlexiyoSpacing.s12,
                                  FlexiyoSpacing.s16,
                                  FlexiyoSpacing.s6,
                                ),
                                child: Text(
                                  section.title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              for (final req in section.items)
                                _FollowRequestRow(
                                  request: req,
                                  timeText: _relativeTime(req.createdAt),
                                  busy: _busyIds.contains(req.id),
                                  onTapProfile: () =>
                                      context.push('/${req.sender.username}'),
                                  onAccept: () => _respond(req, true),
                                  onDecline: () => _respond(req, false),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
    );
  }
}

class _RequestSection {
  const _RequestSection(this.title, this.items);

  final String title;
  final List<PendingRequest> items;
}

class _FollowRequestRow extends StatelessWidget {
  const _FollowRequestRow({
    required this.request,
    required this.timeText,
    required this.busy,
    required this.onTapProfile,
    required this.onAccept,
    required this.onDecline,
  });

  final PendingRequest request;
  final String timeText;
  final bool busy;
  final VoidCallback onTapProfile;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final declineBg = cs.surfaceContainerHigh;

    return InkWell(
      onTap: onTapProfile,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s16,
          vertical: FlexiyoSpacing.s10,
        ),
        child: Row(
          children: [
            UserAvatar(
              username: request.sender.username,
              avatarUrl: request.sender.avatarUrl,
              radius: 22,
            ),
            const SizedBox(width: FlexiyoSpacing.s12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: request.sender.username,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                        fontSize: 14,
                      ),
                    ),
                    TextSpan(
                      text: ' requested to follow you. ',
                      style: TextStyle(color: cs.onSurface, fontSize: 14),
                    ),
                    TextSpan(
                      text: timeText,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: FlexiyoSpacing.s8),
            SizedBox(
              height: 32,
              child: TextButton(
                onPressed: busy ? null : onDecline,
                style: TextButton.styleFrom(
                  backgroundColor: declineBg,
                  foregroundColor: cs.onSurface,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FlexiyoRadius.sm),
                  ),
                ),
                child: const Text(
                  'Decline',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: FlexiyoSpacing.s6),
            SizedBox(
              height: 32,
              child: FilledButton(
                onPressed: busy ? null : onAccept,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FlexiyoRadius.sm),
                  ),
                ),
                child: const Text(
                  'Accept',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
