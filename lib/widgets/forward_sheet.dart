import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/widgets/common/flexiyo_sheet.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Forward sheet:
class ForwardSheet extends StatefulWidget {
  const ForwardSheet({
    super.key,
    required this.recipients,
    this.groups = const [],
    required this.onSendSeparately,
    required this.onSendToNewGroup,
  });

  final List<SuggestedProfile> recipients;
  final List<GroupSummary> groups;
  final Future<void> Function(List<SuggestedProfile> targets, String message)
      onSendSeparately;
  final Future<void> Function(List<SuggestedProfile> targets, String message)
      onSendToNewGroup;

  static Future<void> show(
    BuildContext context, {
    required List<SuggestedProfile> recipients,
    List<GroupSummary> groups = const [],
    required Future<void> Function(
            List<SuggestedProfile> targets, String message)
        onSendSeparately,
    required Future<void> Function(
            List<SuggestedProfile> targets, String message)
        onSendToNewGroup,
  }) {
    return showFlexiyoSheet<void>(
      context,
      spec: const FlexiyoSheetSpec(
        draggable: false,
        enableDrag: false,
        showHandle: false,
        backgroundColor: Colors.transparent,
      ),
      builder: (_) => ForwardSheet(
        recipients: recipients,
        groups: groups,
        onSendSeparately: onSendSeparately,
        onSendToNewGroup: onSendToNewGroup,
      ),
    );
  }

  @override
  State<ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<ForwardSheet> {
  final TextEditingController _msgCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final Map<String, SuggestedProfile> _selected = {};
  bool _sending = false;

  @override
  void dispose() {
    _msgCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _send(bool asNewGroup) async {
    if (_selected.isEmpty || _sending) return;
    setState(() => _sending = true);
    final targets = _selected.values.toList();
    final msg = _msgCtrl.text.trim();
    try {
      if (asNewGroup) {
        await widget.onSendToNewGroup(targets, msg);
      } else {
        await widget.onSendSeparately(targets, msg);
      }
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final query = _searchCtrl.text.trim().toLowerCase();
    final filteredUsers = widget.recipients.where((p) {
      if (query.isEmpty) return true;
      return p.username.toLowerCase().contains(query) ||
          p.displayName.toLowerCase().contains(query);
    }).toList();
    final filteredGroups = widget.groups.where((g) {
      if (query.isEmpty) return true;
      return g.name.toLowerCase().contains(query);
    }).toList();
    final combined = <({SuggestedProfile item, GroupSummary? group})>[
      for (final g in filteredGroups)
        (
          item: SuggestedProfile(
            id: g.id,
            username: g.name,
            name: g.name,
            avatarUrl: g.avatarUrl,
          ),
          group: g,
        ),
      for (final p in filteredUsers) (item: p, group: null),
    ];
    final selectedList = _selected.values.toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.60,
        minChildSize: 0.25,
        maxChildSize: 1.0,
        snap: true,
        snapSizes: const [0.60, 1.0],
        snapAnimationDuration: const Duration(milliseconds: 180),
        shouldCloseOnMinExtent: true,
        expand: false,
        builder: (context, scrollController) => Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(FlexiyoRadius.xl),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: FlexiyoSpacing.s10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(FlexiyoRadius.full),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(FlexiyoSpacing.s14),
                  child: CompactSearchBar(
                    controller: _searchCtrl,
                    hintText: 'Search',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: FlexiyoSpacing.s16,
                    ),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: FlexiyoSpacing.s4,
                      crossAxisSpacing: FlexiyoSpacing.s8,
                      childAspectRatio: 1.05,
                    ),
                    itemCount: combined.length,
                    itemBuilder: (context, index) {
                      final entry = combined[index];
                      final p = entry.item;
                      final g = entry.group;
                      final isSelected = _selected.containsKey(p.id);
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            if (isSelected) {
                              _selected.remove(p.id);
                            } else {
                              _selected[p.id] = p;
                            }
                          });
                        },
                        child: Column(
                          children: [
                            Stack(
                              children: [
                                if (g != null)
                                  GroupAvatar(
                                    groupName: g.name,
                                    avatarUrl: g.avatarUrl,
                                    size: 62,
                                  )
                                else
                                  UserAvatar(
                                    username: p.username,
                                    avatarUrl: p.avatarUrl,
                                    radius: 31,
                                  ),
                                if (isSelected)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        color: cs.primary,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: cs.surface,
                                          width: 2,
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: HugeIcon(
                                        icon: HugeIcons.strokeRoundedTick02,
                                        size: 13,
                                        color: cs.onPrimary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: FlexiyoSpacing.s6),
                            Text(
                              p.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: FlexiyoText.size2xs,
                                color: cs.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (selectedList.isNotEmpty) ...[
                  Divider(color: cs.outlineVariant, height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      FlexiyoSpacing.s16,
                      FlexiyoSpacing.s10,
                      FlexiyoSpacing.s16,
                      FlexiyoSpacing.s10,
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(
                        inputDecorationTheme: const InputDecorationTheme(
                          filled: false,
                          fillColor: Colors.transparent,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                        ),
                      ),
                      child: TextField(
                        controller: _msgCtrl,
                        style: TextStyle(color: cs.onSurface),
                        decoration: InputDecoration(
                          hintText: 'Send a message...',
                          hintStyle: TextStyle(color: cs.onSurfaceVariant),
                          filled: false,
                          fillColor: Colors.transparent,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      FlexiyoSpacing.s16,
                      0,
                      FlexiyoSpacing.s16,
                      FlexiyoSpacing.s14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(
                          onPressed: _sending ? null : () => _send(false),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              vertical: FlexiyoSpacing.s14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(FlexiyoRadius.base),
                            ),
                          ),
                          child: Text(
                            selectedList.length == 1
                                ? 'Send'
                                : 'Send separately',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (selectedList.length > 1) ...[
                          const SizedBox(height: FlexiyoSpacing.s10),
                          OutlinedButton(
                            onPressed: _sending ? null : () => _send(true),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                vertical: FlexiyoSpacing.s12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(FlexiyoRadius.base),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 24 +
                                      (selectedList.take(3).length - 1) * 14.0,
                                  height: 24,
                                  child: Stack(
                                    children: [
                                      for (var i = 0;
                                          i < selectedList.take(3).length;
                                          i++)
                                        Positioned(
                                          left: i * 14.0,
                                          child: UserAvatar(
                                            username: selectedList[i].username,
                                            avatarUrl:
                                                selectedList[i].avatarUrl,
                                            radius: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: FlexiyoSpacing.s8),
                                Text(
                                  'Send to new group chat (${selectedList.length})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
