import 'dart:async';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Add people screen matching ref `1000027041.jpg` + muted Kritha AI row on top.
class GroupAddPeopleScreen extends StatefulWidget {
  const GroupAddPeopleScreen({
    super.key,
    required this.group,
    required this.groupApi,
  });

  final GroupDetail group;
  final GroupApiService groupApi;

  @override
  State<GroupAddPeopleScreen> createState() => _GroupAddPeopleScreenState();
}

class _GroupAddPeopleScreenState extends State<GroupAddPeopleScreen> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selected = {};
  List<SuggestedProfile> _results = const [];
  Timer? _debounce;
  bool _loading = true;
  bool _submitting = false;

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

  Future<void> _load(String q) async {
    setState(() => _loading = true);
    try {
      final existing = widget.group.members.map((m) => m.profileId).toSet();
      final list = await widget.groupApi.getSuggestedProfiles(query: q);
      if (!mounted) return;
      setState(() {
        _results = list.where((p) => !existing.contains(p.id)).toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (_selected.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.groupApi.addMembers(widget.group.id, _selected.toList());
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add members: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        title: Text(
          'Add people',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_selected.isNotEmpty)
            TextButton(
              onPressed: _submitting ? null : _submit,
              child: Text(
                'Add (${_selected.length})',
                style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          ListTile(
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedLink01,
              color: cs.onSurface,
              size: 22,
            ),
            title: Text(
              'Invite link',
              style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              widget.group.inviteUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            trailing: FilledButton.tonal(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: widget.group.inviteUrl));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Invite link copied')),
                );
              },
              child: const Text('Copy'),
            ),
          ),
          // Muted/disabled Kritha AI row on top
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
                style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'AI',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              trailing: const Checkbox(value: false, onChanged: null),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s16),
            child: Row(
              children: [
                Text(
                  'To:',
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: FlexiyoSpacing.s10),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) {
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 220), () => _load(v));
                    },
                    style: TextStyle(color: cs.onSurface),
                    decoration: InputDecoration(
                      hintText: 'Search',
                      hintStyle: TextStyle(color: cs.onSurfaceVariant),
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(color: cs.outlineVariant, height: 1),
          Expanded(
            child: _loading
                ? const Center(child: FlexiyoSpinner())
                : ListView.builder(
                    itemCount: _results.length,
                    itemBuilder: (context, index) {
                      final p = _results[index];
                      final checked = _selected.contains(p.id);
                      return CheckboxListTile(
                        value: checked,
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              _selected.add(p.id);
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
        ],
      ),
    );
  }
}
