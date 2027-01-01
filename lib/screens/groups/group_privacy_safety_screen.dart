import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

/// Privacy & safety screen matching ref `1000027028.png`.
class GroupPrivacySafetyScreen extends StatefulWidget {
  const GroupPrivacySafetyScreen({
    super.key,
    required this.group,
    required this.groupApi,
    required this.onReport,
  });

  final GroupDetail group;
  final GroupApiService groupApi;
  final VoidCallback onReport;

  @override
  State<GroupPrivacySafetyScreen> createState() =>
      _GroupPrivacySafetyScreenState();
}

class _GroupPrivacySafetyScreenState extends State<GroupPrivacySafetyScreen> {
  late GroupUserState _state = widget.group.state;

  Future<void> _update({
    bool? readReceiptsEnabled,
    bool? typingIndicatorEnabled,
    bool? isRestricted,
    bool? isBlocked,
  }) async {
    setState(() {
      _state = _state.copyWith(
        readReceiptsEnabled: readReceiptsEnabled,
        typingIndicatorEnabled: typingIndicatorEnabled,
        isRestricted: isRestricted,
        isBlocked: isBlocked,
      );
    });
    try {
      final updated = await widget.groupApi.updateUserState(
        widget.group.id,
        readReceiptsEnabled: readReceiptsEnabled,
        typingIndicatorEnabled: typingIndicatorEnabled,
        isRestricted: isRestricted,
        isBlocked: isBlocked,
      );
      if (mounted) setState(() => _state = updated);
    } catch (_) {}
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
          'Privacy & safety',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        children: [
          _header(cs, 'Who can see your activity'),
          SwitchListTile(
            value: _state.readReceiptsEnabled,
            onChanged: (v) => _update(readReceiptsEnabled: v),
            title: Text(
              'Read receipts',
              style:
                  TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              "Others can see when you've read their messages.",
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
          SwitchListTile(
            value: _state.typingIndicatorEnabled,
            onChanged: (v) => _update(typingIndicatorEnabled: v),
            title: Text(
              'Typing indicator',
              style:
                  TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              "Others can see when you're typing.",
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
          _header(cs, 'Actions you can take'),
          ListTile(
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedUserBlock01,
              color: cs.onSurface,
              size: 22,
            ),
            title: Text(
              _state.isRestricted ? 'Unrestrict' : 'Restrict',
              style: TextStyle(color: cs.onSurface),
            ),
            onTap: () => _update(isRestricted: !_state.isRestricted),
          ),
          ListTile(
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedCircleSlash2,
              color: cs.onSurface,
              size: 22,
            ),
            title: Text(
              _state.isBlocked ? 'Unblock' : 'Block',
              style: TextStyle(color: cs.onSurface),
            ),
            onTap: () => _update(isBlocked: !_state.isBlocked),
          ),
          ListTile(
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedAlert02,
              color: cs.error,
              size: 22,
            ),
            title: Text('Report', style: TextStyle(color: cs.error)),
            onTap: widget.onReport,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s16,
              vertical: FlexiyoSpacing.s4,
            ),
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: FlexiyoText.size2xs,
                  color: cs.onSurfaceVariant,
                ),
                children: [
                  const TextSpan(text: 'Learn more about '),
                  TextSpan(
                      text: 'blocking', style: TextStyle(color: cs.primary)),
                  const TextSpan(text: ' and '),
                  TextSpan(
                      text: 'reporting', style: TextStyle(color: cs.primary)),
                  const TextSpan(text: ' on Flexiyo.'),
                ],
              ),
            ),
          ),
          _header(cs, 'Privacy information'),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s16,
              vertical: FlexiyoSpacing.s4,
            ),
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: FlexiyoText.sizeXs,
                  color: cs.onSurfaceVariant,
                ),
                children: [
                  const TextSpan(
                    text:
                        'You can restrict, block or report members of this group chat under People. Learn more about ',
                  ),
                  TextSpan(
                      text: 'blocking', style: TextStyle(color: cs.primary)),
                  const TextSpan(text: ' and '),
                  TextSpan(
                      text: 'reporting', style: TextStyle(color: cs.primary)),
                  const TextSpan(text: ' on Flexiyo.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(ColorScheme cs, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FlexiyoSpacing.s16,
        FlexiyoSpacing.s18,
        FlexiyoSpacing.s16,
        FlexiyoSpacing.s8,
      ),
      child: Text(
        text,
        style: TextStyle(
          color: cs.onSurface,
          fontWeight: FontWeight.w700,
          fontSize: FlexiyoText.sizeSm,
        ),
      ),
    );
  }
}
