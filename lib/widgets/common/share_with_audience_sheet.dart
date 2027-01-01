import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class ShareWithAudienceResult {
  const ShareWithAudienceResult({
    required this.audience,
    this.closeFriendsEdited = false,
  });

  final String audience;
  final bool closeFriendsEdited;
}

class ShareWithAudienceSheet extends ConsumerStatefulWidget {
  const ShareWithAudienceSheet({
    super.key,
    required this.initialAudience,
  });

  final String initialAudience;

  static Future<ShareWithAudienceResult?> show(
    BuildContext context, {
    required String initialAudience,
  }) {
    return showModalBottomSheet<ShareWithAudienceResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1C22),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => ShareWithAudienceSheet(initialAudience: initialAudience),
    );
  }

  @override
  ConsumerState<ShareWithAudienceSheet> createState() =>
      _ShareWithAudienceSheetState();
}

class _ShareWithAudienceSheetState
    extends ConsumerState<ShareWithAudienceSheet> {
  late String _selected;
  List<CloseFriendCandidate>? _candidates;
  bool _closeFriendsEdited = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialAudience;
    _loadCloseFriends();
  }

  Future<void> _loadCloseFriends() async {
    try {
      final list = await ref.read(apiServiceProvider).getCloseFriends();
      if (!mounted) return;
      setState(() => _candidates = list);
    } catch (_) {}
  }

  int get _closeFriendCount =>
      (_candidates ?? const []).where((c) => c.isCloseFriend).length;

  Future<void> _openCloseFriendsEditor() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var candidates = _candidates;
    if (candidates == null) {
      try {
        candidates = await ref.read(apiServiceProvider).getCloseFriends();
        if (!mounted) return;
        setState(() => _candidates = candidates);
      } catch (e) {
        messenger?.showSnackBar(
          SnackBar(content: Text('Could not load mutual followers: $e')),
        );
        return;
      }
    }
    if (!mounted) return;

    final selectedIds = {
      for (final c in candidates)
        if (c.isCloseFriend) c.profileId,
    };

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1C22),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(ctx).height * 0.65,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                      child: Row(
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(sheetCtx).pop(false),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              overlayColor:
                                  Colors.white.withValues(alpha: 0.12),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                            child: const Text(
                              'Cancel',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15.5,
                              ),
                            ),
                          ),
                          const Expanded(
                            child: Text(
                              'Close Friends',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(sheetCtx).pop(true),
                            style: TextButton.styleFrom(
                              foregroundColor:
                                  Theme.of(sheetCtx).colorScheme.primary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              'Done',
                              style: TextStyle(
                                color: Theme.of(sheetCtx).colorScheme.primary,
                                fontWeight: FontWeight.w700,
                                fontSize: 15.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white12, height: 1),
                    Expanded(
                      child: candidates!.isEmpty
                          ? const Center(
                              child: Text(
                                'No mutual followers yet',
                                style: TextStyle(color: Colors.white54),
                              ),
                            )
                          : ListView.builder(
                              itemCount: candidates.length,
                              itemBuilder: (_, index) {
                                final friend = candidates![index];
                                final checked =
                                    selectedIds.contains(friend.profileId);
                                return InkWell(
                                  onTap: () {
                                    setModalState(() {
                                      if (checked) {
                                        selectedIds.remove(friend.profileId);
                                      } else {
                                        selectedIds.add(friend.profileId);
                                      }
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        UserAvatar(
                                          username: friend.username,
                                          avatarUrl: friend.avatarUrl,
                                          radius: 22,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                friend.displayName,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              Text(
                                                '@${friend.username}',
                                                style: const TextStyle(
                                                  color: Colors.white54,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        _WhiteRadioIndicator(selected: checked),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (!mounted || saved != true) return;
    try {
      await ref.read(apiServiceProvider).setCloseFriends(selectedIds.toList());
      setState(() {
        _candidates = candidates!
            .map(
              (c) => CloseFriendCandidate(
                profileId: c.profileId,
                username: c.username,
                name: c.name,
                avatarUrl: c.avatarUrl,
                isCloseFriend: selectedIds.contains(c.profileId),
              ),
            )
            .toList();
        _selected = 'close_friends';
        _closeFriendsEdited = true;
      });
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not update Close Friends: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtitleLabel = _candidates == null
        ? 'Manage people'
        : '$_closeFriendCount ${_closeFriendCount == 1 ? 'person' : 'people'}';

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 0, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white30,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      overlayColor: Colors.white.withValues(alpha: 0.12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const Expanded(
                    child: Text(
                      'Share with',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(
                      ShareWithAudienceResult(
                        audience: _selected,
                        closeFriendsEdited: _closeFriendsEdited,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.primary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      'Done',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            InkWell(
              onTap: () => setState(() => _selected = 'friends'),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white70, width: 1.5),
                      ),
                      child: const Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedUserGroup,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Friends',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Followers you follow back',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _WhiteRadioIndicator(selected: _selected == 'friends'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: () => setState(() => _selected = 'close_friends'),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: Color(0xFF22C55E),
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedStar,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: GestureDetector(
                          onTap: _openCloseFriendsEditor,
                          behavior: HitTestBehavior.opaque,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Close Friends',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    subtitleLabel,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  const HugeIcon(
                                    icon: HugeIcons.strokeRoundedChevronDown,
                                    color: Colors.white54,
                                    size: 18,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    _WhiteRadioIndicator(
                      selected: _selected == 'close_friends',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhiteRadioIndicator extends StatelessWidget {
  const _WhiteRadioIndicator({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? Colors.white : Colors.white54,
          width: 2,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            )
          : null,
    );
  }
}
