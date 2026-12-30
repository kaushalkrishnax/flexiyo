import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Forward sheet matching ref `1000027042.jpg`:
/// - Input placeholder: `Send a message...`
/// - 1 selected: only primary `Send`
/// - >1 selected: primary `Send separately` + secondary outlined `Send to new group chat (N)` with overlapping avatars.
class ForwardSheet extends StatefulWidget {
  const ForwardSheet({
    super.key,
    required this.recipients,
    required this.onSendSeparately,
    required this.onSendToNewGroup,
  });

  final List<SuggestedProfile> recipients;
  final Future<void> Function(List<SuggestedProfile> targets, String message)
      onSendSeparately;
  final Future<void> Function(List<SuggestedProfile> targets, String message)
      onSendToNewGroup;

  static Future<void> show(
    BuildContext context, {
    required List<SuggestedProfile> recipients,
    required Future<void> Function(List<SuggestedProfile> targets, String message)
        onSendSeparately,
    required Future<void> Function(List<SuggestedProfile> targets, String message)
        onSendToNewGroup,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ForwardSheet(
        recipients: recipients,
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
    final filtered = widget.recipients.where((p) {
      if (query.isEmpty) return true;
      return p.username.toLowerCase().contains(query) ||
          p.displayName.toLowerCase().contains(query);
    }).toList();
    final selectedList = _selected.values.toList();

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.78,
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
              child: TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                style: TextStyle(color: cs.onSurface),
                decoration: InputDecoration(
                  prefixIcon: Padding(
                    padding: const EdgeInsets.all(12),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedSearch01,
                      color: cs.onSurfaceVariant,
                      size: 20,
                    ),
                  ),
                  hintText: 'Search',
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(FlexiyoRadius.full),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: FlexiyoSpacing.s14,
                  crossAxisSpacing: FlexiyoSpacing.s10,
                  childAspectRatio: 0.85,
                ),
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final p = filtered[index];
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
                            UserAvatar(
                              username: p.username,
                              avatarUrl: p.avatarUrl,
                              radius: 31,
                            ),
                            if (isSelected)
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: CircleAvatar(
                                  radius: 11,
                                  backgroundColor: cs.primary,
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedTick02,
                                    size: 14,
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
                child: TextField(
                  controller: _msgCtrl,
                  style: TextStyle(color: cs.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Send a message...',
                    hintStyle: TextStyle(color: cs.onSurfaceVariant),
                    border: InputBorder.none,
                    isDense: true,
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
                          borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                        ),
                      ),
                      child: Text(
                        selectedList.length == 1 ? 'Send' : 'Send separately',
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
                            borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 24 + (selectedList.take(3).length - 1) * 14.0,
                              height: 24,
                              child: Stack(
                                children: [
                                  for (var i = 0; i < selectedList.take(3).length; i++)
                                    Positioned(
                                      left: i * 14.0,
                                      child: UserAvatar(
                                        username: selectedList[i].username,
                                        avatarUrl: selectedList[i].avatarUrl,
                                        radius: 12,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: FlexiyoSpacing.s8),
                            Text(
                              'Send to new group chat (${selectedList.length})',
                              style: const TextStyle(fontWeight: FontWeight.w700),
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
    );
  }
}
