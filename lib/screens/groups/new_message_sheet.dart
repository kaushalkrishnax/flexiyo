import 'dart:async';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/screens/groups/new_group_chat_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen New Message screen:
/// - Transparent, borderless `To: Search` input
/// - Single scrollable list containing `Group chat`, `Suggested` header,
///   muted/disabled `Kritha AI`, and suggested profiles (mutuals + public backfill capped at 10).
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
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NewMessageSheet(
          groupApi: groupApi,
          onSelectProfile: onSelectProfile,
          onGroupCreated: onGroupCreated,
        ),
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

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: cs.onSurface,
            size: 24,
          ),
        ),
        title: Text(
          'New message',
          style: TextStyle(
            fontSize: FlexiyoText.sizeLg,
            fontWeight: FontWeight.w700,
            color: cs.onSurface,
          ),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s16,
              vertical: FlexiyoSpacing.s6,
            ),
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
                      controller: _searchController,
                      onChanged: _onSearchChanged,
                      style: TextStyle(color: cs.onSurface),
                      decoration: InputDecoration(
                        hintText: 'Search',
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
              ],
            ),
          ),
          Divider(color: cs.outlineVariant.withValues(alpha: 0.4), height: 1),
          Expanded(
            child: ListView(
              children: [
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
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(
                        builder: (_) => NewGroupChatScreen(
                          groupApi: widget.groupApi,
                          onGroupCreated: widget.onGroupCreated,
                        ),
                      ),
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FlexiyoSpacing.s16,
                    FlexiyoSpacing.s12,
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
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(FlexiyoSpacing.s24),
                    child: Center(child: FlexiyoSpinner()),
                  )
                else
                  for (final p in _profiles)
                    ListTile(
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
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
