import 'package:flexiyo/models/pending_request.dart';
import 'package:flexiyo/core/layout/breakpoints.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/app_popup_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class MessageRequestsScreen extends ConsumerStatefulWidget {
  const MessageRequestsScreen({super.key});

  @override
  ConsumerState<MessageRequestsScreen> createState() =>
      _MessageRequestsScreenState();
}

class _MessageRequestsScreenState extends ConsumerState<MessageRequestsScreen> {
  List<PendingRequest> _requests = const [];
  final Set<String> _responding = {};
  bool _loading = true;
  bool _loadInFlight = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRequests());
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadRequests() async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    setState(() {
      _loading = _requests.isEmpty;
      _error = null;
    });

    try {
      final api = ref.read(apiServiceProvider);
      final requests = await api.getPendingRequests(type: 'message');

      if (mounted) {
        setState(() => _requests = requests);
        ref.read(chatsProvider.notifier).updateRequestCount(requests.length);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _loadInFlight = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _respond(PendingRequest request, {required bool accept}) async {
    setState(() => _responding.add(request.id));
    try {
      final res = await ref.read(apiServiceProvider).respondToPendingRequest(
            request.id,
            accept: accept,
          );
      if (accept) {
        await ref.read(chatsProvider.notifier).load(forceRefresh: true);
        final chatId = res['chatId'] as String?;
        if (mounted && chatId != null && chatId.isNotEmpty) {
          context.go('/c/$chatId');
          return;
        }
      }
      await _loadRequests();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _responding.remove(request.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Message Requests'),
        actions: [
          Builder(
            builder: (buttonContext) => IconButton(
              onPressed: () {
                final box = buttonContext.findRenderObject() as RenderBox?;
                final offset = box?.localToGlobal(Offset.zero) ?? Offset.zero;
                final size = box?.size ?? Size.zero;
                showRequestsListsMenu(
                  context,
                  onRestricted: () => context.go('/inbox/requests/restricted'),
                  onBlocked: () => context.go('/inbox/requests/blocked'),
                  position: Rect.fromLTWH(
                    offset.dx,
                    offset.dy + size.height,
                    size.width,
                    0,
                  ),
                );
              },
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedMoreVertical),
            ),
          ),
          IconButton(
            onPressed: _loading ? null : _loadRequests,
            tooltip: 'Refresh requests',
            icon: const HugeIcon(icon: HugeIcons.strokeRoundedRefresh),
          ),
        ],
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: _loading && _requests.isEmpty
            ? const ChatsSkeletonList(itemCount: 4)
            : _error != null && _requests.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _loadRequests,
                          icon: const HugeIcon(
                              icon: HugeIcons.strokeRoundedRefresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : _requests.isEmpty
                    ? const Center(child: Text('No pending requests'))
                    : RefreshIndicator(
                        onRefresh: _loadRequests,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: _requests.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final request = _requests[index];
                            final busy = _responding.contains(request.id);

                            return ListTile(
                              onTap: () =>
                                  context.push('/${request.sender.username}'),
                              leading: UserAvatar(
                                username: request.sender.username,
                                avatarUrl: request.sender.avatarUrl,
                                radius: 24,
                              ),
                              title: Text(
                                request.sender.username,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                request.content?.isNotEmpty == true
                                    ? request.content!
                                    : 'Sent you a message request',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: busy
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Decline',
                                          onPressed: () =>
                                              _respond(request, accept: false),
                                          icon: HugeIcon(
                                            icon:
                                                HugeIcons.strokeRoundedCancel01,
                                            color: colorScheme.error,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Accept',
                                          onPressed: () =>
                                              _respond(request, accept: true),
                                          icon: HugeIcon(
                                            icon: HugeIcons.strokeRoundedCheck,
                                            color: colorScheme.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                            );
                          },
                        ),
                      ),
      ),
    );
  }
}
