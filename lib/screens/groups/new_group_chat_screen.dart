import 'dart:async';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// New group chat creation screen (requires at least 2 selected peers -> 3 total with creator).
class NewGroupChatScreen extends StatefulWidget {
  const NewGroupChatScreen({
    super.key,
    required this.groupApi,
    required this.onGroupCreated,
    this.initialSelected = const [],
  });

  final GroupApiService groupApi;
  final void Function(GroupDetail group) onGroupCreated;
  final List<SuggestedProfile> initialSelected;

  @override
  State<NewGroupChatScreen> createState() => _NewGroupChatScreenState();
}

class _NewGroupChatScreenState extends State<NewGroupChatScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final Map<String, SuggestedProfile> _selected = {};
  List<SuggestedProfile> _suggested = const [];
  Timer? _debounce;
  bool _loading = true;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    for (final p in widget.initialSelected) {
      _selected[p.id] = p;
    }
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load(String q) async {
    setState(() => _loading = true);
    try {
      final list = await widget.groupApi.getSuggestedProfiles(query: q);
      if (!mounted) return;
      setState(() {
        _suggested = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    if (_selected.length < 2 || _creating) return;
    setState(() => _creating = true);
    try {
      final group = await widget.groupApi.createGroup(
        name: _nameController.text.trim(),
        memberProfileIds: _selected.keys.toList(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onGroupCreated(group);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create group: $e')),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canCreate = _selected.length >= 2 && !_creating;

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
          'New group chat',
          style: TextStyle(
            color: cs.onSurface,
            fontWeight: FontWeight.w700,
            fontSize: FlexiyoText.sizeLg,
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FlexiyoSpacing.s16,
              FlexiyoSpacing.s8,
              FlexiyoSpacing.s16,
              FlexiyoSpacing.s10,
            ),
            child: TextField(
              controller: _nameController,
              style: TextStyle(color: cs.onSurface),
              decoration: InputDecoration(
                hintText: 'Group name (optional)',
                hintStyle: TextStyle(color: cs.onSurfaceVariant),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                  borderSide: BorderSide(color: cs.outlineVariant),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: FlexiyoSpacing.s14,
                  vertical: FlexiyoSpacing.s12,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s16),
            child: CompactSearchBar(
              controller: _searchController,
              hintText: 'Search',
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 220), () => _load(v));
              },
            ),
          ),
          if (_selected.isNotEmpty)
            SizedBox(
              height: 102,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(
                  FlexiyoSpacing.s16,
                  FlexiyoSpacing.s14,
                  FlexiyoSpacing.s16,
                  FlexiyoSpacing.s6,
                ),
                children: _selected.values.map((p) {
                  return Padding(
                    padding: const EdgeInsets.only(right: FlexiyoSpacing.s14),
                    child: SizedBox(
                      width: 68,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              UserAvatar(
                                username: p.username,
                                avatarUrl: p.avatarUrl,
                                radius: 29,
                              ),
                              const SizedBox(height: FlexiyoSpacing.s4),
                              Text(
                                p.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: FlexiyoText.size2xs,
                                  color: cs.onSurface,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                          Positioned(
                            right: 2,
                            top: 2,
                            child: GestureDetector(
                              onTap: () => setState(() => _selected.remove(p.id)),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: cs.onSurface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: cs.surface,
                                    width: 2,
                                  ),
                                ),
                                child: Center(
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedCancel01,
                                    size: 11,
                                    color: cs.surface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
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
          Expanded(
            child: _loading
                ? const Center(child: FlexiyoSpinner())
                : ListView.builder(
                    itemCount: _suggested.length,
                    itemBuilder: (context, index) {
                      final p = _suggested[index];
                      final isChecked = _selected.containsKey(p.id);
                      return CheckboxListTile(
                        value: isChecked,
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              _selected[p.id] = p;
                            } else {
                              _selected.remove(p.id);
                            }
                          });
                        },
                        secondary: UserAvatar(
                          username: p.username,
                          avatarUrl: p.avatarUrl,
                          radius: 22,
                        ),
                        title: Text(
                          p.displayName,
                          style: TextStyle(
                            color: cs.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          p.username,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(FlexiyoSpacing.s16),
              child: FilledButton(
                onPressed: canCreate ? _create : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: FlexiyoSpacing.s14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                  ),
                ),
                child: _creating
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: FlexiyoSpinner(),
                      )
                    : Text(
                        _selected.length < 2
                            ? 'Select at least 2 people'
                            : 'Create group chat',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
