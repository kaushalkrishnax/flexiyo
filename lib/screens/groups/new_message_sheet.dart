import 'dart:async';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/screens/groups/new_group_chat_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// New Message sheet matching reference layout:
/// - Header: `New message`, `To: Search`
/// - Quick actions: `Group chat`, `AI chats`
/// - `Suggested`: muted/disabled `Kritha AI` pinned at top, mutual friends below,
///   search capped at 10 results with public non-friend backfill.
class NewMessageSheet extends StatefulWidget {
  const NewMessageSheet({
    super.key,
    required this.groupApi,
    required this.onSelectProfile,
    required this.onGroupCreated,
  });

  final GroupApiService groupApi;
  final void Function(SuggestedProfile profile) onSelectProfile;
  final void Function(GroupDetail group) onGroupCreated;

  static Future<void> show(
    BuildContext context, {
    required GroupApiService groupApi,
    required void Function(SuggestedProfile profile) onSelectProfile,
    required void Function(GroupDetail group) onGroupCreated,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NewMessageSheet(
        groupApi: groupApi,
        onSelectProfile: onSelectProfile,
        onGroupCreated: onGroupCreated,
      ),
    );
  }

  @override
  State<NewMessageSheet> createState() => _NewMessageSheetState();
}

class _NewMessageSheetState extends State<NewMessageSheet> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  List<SuggestedProfile> _profiles = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load(String query) async {
    setState(() => _loading = true);
    try {
      final list = await widget.groupApi.getSuggestedProfiles(query: query);
      if (!mounted) return;
      setState(() {
        _profiles = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () => _load(value));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.88;

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(FlexiyoRadius.xl),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: FlexiyoSpacing.s10),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(FlexiyoRadius.full),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s14,
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s10,
              ),
              child: Text(
                'New message',
                style: TextStyle(
                  fontSize: FlexiyoText.sizeLg,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s16),
              child: Row(
                children: [
                  Text(
                    'To:',
                    style: TextStyle(
                      fontSize: FlexiyoText.sizeSm,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: FlexiyoSpacing.s10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: _onSearchChanged,
                      style: TextStyle(color: cs.onSurface),
                      decoration: InputDecoration(
                        hintText: 'Search',
                        hintStyle: TextStyle(color: cs.onSurfaceVariant),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(color: cs.outlineVariant, height: 1),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: cs.surfaceContainerHighest,
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedUserGroup,
                  color: cs.onSurface,
                  size: 20,
                ),
              ),
              title: Text(
                'Group chat',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NewGroupChatScreen(
                      groupApi: widget.groupApi,
                      onGroupCreated: widget.onGroupCreated,
                    ),
                  ),
                );
              },
            ),
            ListTile(
              enabled: false,
              leading: CircleAvatar(
                backgroundColor: cs.surfaceContainerHighest,
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedSparkles,
                  color: cs.onSurfaceVariant,
                  size: 20,
                ),
              ),
              title: Text(
                'AI chats',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s10,
                FlexiyoSpacing.s16,
                FlexiyoSpacing.s6,
              ),
              child: Text(
                'Suggested',
                style: TextStyle(
                  fontSize: FlexiyoText.sizeSm,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
            // Kritha AI pinned at top in disabled/muted visual state
            Opacity(
              opacity: 0.45,
              child: ListTile(
                enabled: false,
                leading: CircleAvatar(
                  backgroundColor: cs.primaryContainer,
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedAiChat02,
                    color: cs.onPrimaryContainer,
                    size: 20,
                  ),
                ),
                title: Text(
                  'Kritha AI',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                subtitle: Text(
                  'AI',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: FlexiyoSpinner())
                  : ListView.builder(
                      itemCount: _profiles.length,
                      itemBuilder: (context, index) {
                        final p = _profiles[index];
                        return ListTile(
                          leading: UserAvatar(
                            username: p.username,
                            avatarUrl: p.avatarUrl,
                            radius: 22,
                          ),
                          title: Text(
                            p.displayName,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                          subtitle: Text(
                            p.username,
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onSelectProfile(p);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
