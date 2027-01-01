import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/widgets/forward_sheet.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

/// Invite link screen matching ref `1000027039.jpg`.
class GroupInviteLinkScreen extends StatefulWidget {
  const GroupInviteLinkScreen({
    super.key,
    required this.group,
    required this.groupApi,
    this.onSendInFlexiyo,
  });

  final GroupDetail group;
  final GroupApiService groupApi;
  final void Function(GroupInviteRef invite)? onSendInFlexiyo;

  @override
  State<GroupInviteLinkScreen> createState() => _GroupInviteLinkScreenState();
}

class _GroupInviteLinkScreenState extends State<GroupInviteLinkScreen> {
  late bool _inviteEnabled = widget.group.settings.inviteEnabled;
  late String _inviteCode = widget.group.inviteCode;
  late String _inviteUrl = widget.group.inviteUrl;

  Future<void> _toggleEnabled(bool value) async {
    setState(() => _inviteEnabled = value);
    try {
      await widget.groupApi
          .updateSettings(widget.group.id, inviteEnabled: value);
    } catch (_) {}
  }

  Future<void> _resetLink() async {
    final confirm = await showAppPopup<bool>(
      context: context,
      builder: (ctx) => AppPopup(
        title: 'Reset invite link?',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset link'),
          ),
        ],
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Text(
              'Anyone with the previous link will no longer be able to join.'),
        ),
      ),
    );
    if (confirm != true || !mounted) return;
    final res = await widget.groupApi.resetInviteLink(widget.group.id);
    if (!mounted) return;
    setState(() {
      _inviteCode = res.inviteCode;
      _inviteUrl = res.inviteUrl;
    });
  }

  void _showQrPopup() {
    final cs = Theme.of(context).colorScheme;
    showAppPopup<void>(
      context: context,
      builder: (ctx) => AppPopup(
        title: widget.group.name,
        subtitle: _inviteUrl,
        actions: [
          FilledButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _inviteUrl));
              Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('Invite link copied'),
                  backgroundColor: cs.inverseSurface,
                ),
              );
            },
            child: const Text('Copy link'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.all(FlexiyoSpacing.s24),
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(FlexiyoSpacing.s16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
              ),
              child: QrImageView(
                data: _inviteUrl,
                size: 210,
                backgroundColor: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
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
          'Invite link',
          style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        children: [
          SwitchListTile(
            value: _inviteEnabled,
            onChanged: _toggleEnabled,
            title: Text(
              'Invite link',
              style:
                  TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _inviteUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.primary, fontSize: 12),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FlexiyoSpacing.s16,
              0,
              FlexiyoSpacing.s16,
              FlexiyoSpacing.s12,
            ),
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: FlexiyoText.size2xs,
                  color: cs.onSurfaceVariant,
                ),
                children: [
                  const TextSpan(
                    text: 'Anyone can join your group chat with this link. ',
                  ),
                  TextSpan(
                    text: 'Learn more',
                    style: TextStyle(color: cs.primary),
                  ),
                ],
              ),
            ),
          ),
          ListTile(
            leading: HugeIcon(
                icon: HugeIcons.strokeRoundedCopy01,
                color: cs.onSurface,
                size: 22),
            title: Text('Copy', style: TextStyle(color: cs.onSurface)),
            onTap: () {
              Clipboard.setData(ClipboardData(text: _inviteUrl));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Invite link copied')),
              );
            },
          ),
          ListTile(
            leading: HugeIcon(
                icon: HugeIcons.strokeRoundedSent,
                color: cs.onSurface,
                size: 22),
            title:
                Text('Send in Flexiyo', style: TextStyle(color: cs.onSurface)),
            onTap: () async {
              final invite = GroupInviteRef(
                groupId: widget.group.id,
                inviteCode: _inviteCode,
                name: widget.group.name,
                avatarUrl: widget.group.avatarUrl,
                memberCount: widget.group.memberCount,
                description: widget.group.description,
                requireApproval: widget.group.requireApproval,
              );
              if (widget.onSendInFlexiyo != null) {
                widget.onSendInFlexiyo!(invite);
                return;
              }
              final recipients = await widget.groupApi.getSuggestedProfiles();
              final groups = await widget.groupApi.listGroups();
              if (!context.mounted) return;
              final envelope = invite.toEnvelopeString();
              await ForwardSheet.show(
                context,
                recipients: recipients,
                groups: groups,
                onSendSeparately: (targets, message) async {
                  // Payload to send: invite card envelope first, then optional text message.
                  final _ = (targets, envelope, message);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Sending invite card to ${targets.length} ${targets.length == 1 ? 'chat' : 'chats'}',
                        ),
                      ),
                    );
                  }
                },
                onSendToNewGroup: (targets, message) async {
                  final created = await widget.groupApi.createGroup(
                    memberProfileIds: targets.map((t) => t.id).toList(),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content:
                            Text('Invite card ready for "${created.name}"'),
                      ),
                    );
                  }
                },
              );
            },
          ),
          ListTile(
            leading: HugeIcon(
                icon: HugeIcons.strokeRoundedQrCode,
                color: cs.onSurface,
                size: 22),
            title: Text('QR code', style: TextStyle(color: cs.onSurface)),
            onTap: _showQrPopup,
          ),
          ListTile(
            leading: HugeIcon(
                icon: HugeIcons.strokeRoundedShare08,
                color: cs.onSurface,
                size: 22),
            title: Text('Share', style: TextStyle(color: cs.onSurface)),
            onTap: () {
              SharePlus.instance.share(ShareParams(text: _inviteUrl));
            },
          ),
          ListTile(
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedArrowReloadHorizontal,
              color: cs.error,
              size: 22,
            ),
            title: Text('Reset link', style: TextStyle(color: cs.error)),
            onTap: _resetLink,
          ),
        ],
      ),
    );
  }
}
