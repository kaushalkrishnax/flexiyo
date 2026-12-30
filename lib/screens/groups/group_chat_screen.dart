import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/chat_update_caption.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/screens/chats/chat_info_screen.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/screens/groups/group_edit_info_screen.dart';
import 'package:flexiyo/screens/groups/group_invite_link_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/services/group_crypto_service.dart';
import 'package:flexiyo/widgets/chat/chat_composer_bar.dart';
import 'package:flexiyo/widgets/common/compact_profile_item.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

class _GroupMsgVm {
  const _GroupMsgVm({
    required this.id,
    required this.senderId,
    required this.text,
    required this.createdAt,
    required this.isMine,
  });

  final String id;
  final String senderId;
  final String text;
  final int createdAt;
  final bool isMine;
}

/// Group chat room screen with real E2EE key epoch management, message send/fetch,
/// `ChatComposerBar`, and `GroupAvatar`.
class GroupChatScreen extends ConsumerStatefulWidget {
  const GroupChatScreen({
    super.key,
    required this.group,
    required this.myProfileId,
    required this.groupApi,
    required this.onLeftGroup,
    this.onGroupCreated,
  });

  final GroupDetail group;
  final String myProfileId;
  final GroupApiService groupApi;
  final VoidCallback onLeftGroup;
  final void Function(GroupDetail group)? onGroupCreated;

  @override
  ConsumerState<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends ConsumerState<GroupChatScreen> {
  static const _uuid = Uuid();
  late GroupDetail _group = widget.group;
  final TextEditingController _composerCtrl = TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final List<_GroupMsgVm> _messages = [];
  final Map<int, Uint8List> _epochKeys = {};
  bool _sending = false;
  bool _loading = true;
  bool _dismissNamePrompt = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadMessages());
  }

  @override
  void dispose() {
    _composerCtrl.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  Future<({Uint8List key, int epoch, String installationId, int deviceId})>
      _ensureGroupKey() async {
    final userId = ref.read(authProvider).user?.id ?? '';
    final store = ref.read(localChatKeyStoreProvider);
    final chatCrypto = ref.read(chatCryptoProvider);
    final groupCrypto = GroupCryptoService(store);

    final deviceId = await chatCrypto.ensureDeviceRegistered(userId: userId);
    final installationId = await store.getOrCreateInstallationId();
    final epochState = await widget.groupApi.getKeyEpochs(_group.id);
    final currentEpoch = (epochState['currentEpoch'] as num?)?.toInt() ?? 0;
    final rotationRequired = epochState['keyRotationRequired'] == true;

    if (currentEpoch > 0 && !rotationRequired) {
      final cached = _epochKeys[currentEpoch];
      if (cached != null) {
        return (
          key: cached,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
      final envs = await widget.groupApi.getEnvelopes(
        groupId: _group.id,
        installationId: installationId,
        epoch: currentEpoch,
      );
      if (envs.isNotEmpty) {
        final key = await groupCrypto.unwrapGroupKeyEnvelope(
          userId: userId,
          groupId: _group.id,
          epoch: currentEpoch,
          recipientDeviceId: deviceId,
          envelope: envs.first,
        );
        _epochKeys[currentEpoch] = key;
        return (
          key: key,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
    }

    // Create and publish next epoch sealed to all active devices in the group.
    final nextEpoch = currentEpoch + 1;
    final devices = await widget.groupApi.getDeviceKeys(_group.id);
    if (devices.isEmpty) {
      throw StateError('No active devices available for this group');
    }
    final newKey = groupCrypto.generateGroupKey();
    final envelopes = <Map<String, dynamic>>[];
    for (final dev in devices) {
      final devId = (dev['deviceId'] as num).toInt();
      final pub = dev['identityPublicKey'] as String;
      envelopes.add(await groupCrypto.sealGroupKeyForDevice(
        groupId: _group.id,
        epoch: nextEpoch,
        recipientDeviceId: devId,
        recipientPublicKey: pub,
        groupKey: newKey,
      ));
    }
    await widget.groupApi.publishEpoch(
      groupId: _group.id,
      installationId: installationId,
      epoch: nextEpoch,
      envelopes: envelopes,
    );
    _epochKeys[nextEpoch] = newKey;
    return (
      key: newKey,
      epoch: nextEpoch,
      installationId: installationId,
      deviceId: deviceId,
    );
  }

  Future<void> _loadMessages() async {
    try {
      final userId = ref.read(authProvider).user?.id ?? '';
      final store = ref.read(localChatKeyStoreProvider);
      final chatCrypto = ref.read(chatCryptoProvider);
      final groupCrypto = GroupCryptoService(store);
      final rawList = await widget.groupApi.listMessages(_group.id, limit: 50);
      final deviceId = await chatCrypto.ensureDeviceRegistered(userId: userId);
      final installationId = await store.getOrCreateInstallationId();

      final decoded = <_GroupMsgVm>[];
      for (final raw in rawList.reversed) {
        final msgId = (raw['id'] as String?) ?? '';
        final epoch = (raw['keyEpoch'] as num?)?.toInt() ?? 0;
        final ciphertext = raw['ciphertext'] as String?;
        final nonce = raw['nonce'] as String?;
        final authTag = raw['authTag'] as String?;
        if (ciphertext == null || nonce == null || authTag == null || epoch < 1) {
          continue;
        }
        var key = _epochKeys[epoch];
        if (key == null) {
          final envs = await widget.groupApi.getEnvelopes(
            groupId: _group.id,
            installationId: installationId,
            epoch: epoch,
          );
          if (envs.isNotEmpty) {
            key = await groupCrypto.unwrapGroupKeyEnvelope(
              userId: userId,
              groupId: _group.id,
              epoch: epoch,
              recipientDeviceId: deviceId,
              envelope: envs.first,
            );
            _epochKeys[epoch] = key;
          }
        }
        if (key == null) continue;
        try {
          final text = await groupCrypto.decryptGroupMessage(
            groupId: _group.id,
            messageId: msgId,
            keyEpoch: epoch,
            groupKey: key,
            ciphertext: ciphertext,
            nonce: nonce,
            authTag: authTag,
          );
          decoded.add(_GroupMsgVm(
            id: msgId,
            senderId: (raw['senderId'] as String?) ?? '',
            text: text,
            createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
            isMine: raw['isSentByMe'] == true,
          ));
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(decoded);
        _loading = false;
      });
      unawaited(widget.groupApi.markRead(_group.id));
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendMessage() async {
    final text = _composerCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final keyCtx = await _ensureGroupKey();
      final groupCrypto = GroupCryptoService(ref.read(localChatKeyStoreProvider));
      final msgId = _uuid.v4();
      final enc = await groupCrypto.encryptGroupMessage(
        groupId: _group.id,
        messageId: msgId,
        keyEpoch: keyCtx.epoch,
        groupKey: keyCtx.key,
        plaintext: text,
      );
      final saved = await widget.groupApi.sendMessage(
        groupId: _group.id,
        installationId: keyCtx.installationId,
        payload: {
          'id': msgId,
          ...enc,
        },
      );
      _composerCtrl.clear();
      if (!mounted) return;
      setState(() {
        _messages.add(_GroupMsgVm(
          id: msgId,
          senderId: widget.myProfileId,
          text: text,
          createdAt: (saved['createdAt'] as num?)?.toInt() ??
              (DateTime.now().millisecondsSinceEpoch ~/ 1000),
          isMine: true,
        ));
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send message: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openOverview() async {
    final updated = await Navigator.of(context).push<GroupDetail>(
      MaterialPageRoute<GroupDetail>(
        builder: (_) => ChatInfoScreen.forGroup(
          group: _group,
          myProfileId: widget.myProfileId,
          groupApi: widget.groupApi,
          onLeftGroup: () {
            Navigator.of(context).pop();
            widget.onLeftGroup();
          },
          onGroupCreated: widget.onGroupCreated,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _group = updated);
    }
  }

  Future<void> _openEditInfo() async {
    final updated = await Navigator.of(context).push<GroupDetail>(
      MaterialPageRoute<GroupDetail>(
        builder: (_) => GroupEditInfoScreen(
          group: _group,
          groupApi: widget.groupApi,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _group = updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final myUsername = _group.members
            .where((m) => m.profileId == widget.myProfileId)
            .firstOrNull
            ?.username ??
        '';
    final ownerUsername = _group.members
            .where((m) => m.profileId == _group.ownerProfileId)
            .firstOrNull
            ?.username ??
        '';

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
        titleSpacing: 0,
        title: CompactProfileItem(
          username: _group.name,
          displayName: _group.name,
          subtitle: '${_group.memberCount} members',
          leadingOverride: GroupAvatar.fromDetail(_group, size: 36),
          dense: true,
          onTap: _openOverview,
        ),
        actions: [
          IconButton(
            tooltip: 'Voice call',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Group voice calls (up to 8 people) coming soon'),
                ),
              );
            },
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedCall02,
              color: cs.onSurface,
              size: 22,
            ),
          ),
          IconButton(
            tooltip: 'Video call',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Group video calls (up to 8 people) coming soon'),
                ),
              );
            },
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedVideo01,
              color: cs.onSurface,
              size: 22,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_dismissNamePrompt && _messages.isEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(
                FlexiyoSpacing.s12,
                FlexiyoSpacing.s8,
                FlexiyoSpacing.s12,
                FlexiyoSpacing.s6,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: FlexiyoSpacing.s14,
                vertical: FlexiyoSpacing.s10,
              ),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(FlexiyoRadius.base),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: _openEditInfo,
                      child: Text(
                        'Name this group...',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: FlexiyoText.sizeSm,
                        ),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _dismissNamePrompt = true),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                      size: 18,
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: FlexiyoSpinner(size: 28))
                : _messages.isEmpty
                    ? Column(
                        children: [
                          const SizedBox(height: FlexiyoSpacing.s32),
                          GroupAvatar.fromDetail(_group, size: 96),
                          const SizedBox(height: FlexiyoSpacing.s14),
                          Text(
                            _group.name,
                            style: TextStyle(
                              fontSize: FlexiyoText.sizeLg,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: FlexiyoSpacing.s4),
                          GestureDetector(
                            onTap: _openEditInfo,
                            child: Text(
                              'Change name and image',
                              style: TextStyle(
                                fontSize: FlexiyoText.sizeXs,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: FlexiyoSpacing.s24),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FlexiyoSpacing.s24,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _EmptyAction(
                                  icon: HugeIcons.strokeRoundedLink04,
                                  label: 'Invite link',
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => GroupInviteLinkScreen(
                                        group: _group,
                                        groupApi: widget.groupApi,
                                      ),
                                    ),
                                  ),
                                ),
                                _EmptyAction(
                                  icon: HugeIcons.strokeRoundedUserAdd01,
                                  label: 'Add people',
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => GroupAddPeopleScreen(
                                          group: _group,
                                          groupApi: widget.groupApi,
                                        ),
                                      ),
                                    );
                                    final refreshed =
                                        await widget.groupApi.getGroup(_group.id);
                                    if (mounted) {
                                      setState(() => _group = refreshed);
                                    }
                                  },
                                ),
                                _EmptyAction(
                                  icon: HugeIcons.strokeRoundedSent,
                                  label: 'Share',
                                  onTap: () => SharePlus.instance.share(
                                    ShareParams(text: _group.inviteUrl),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: FlexiyoSpacing.s14,
                            ),
                            child: ChatUpdateGroupWidget(
                              viewerUsername: myUsername,
                              updates: [
                                ChatUpdateCaption(
                                  kind: 'created',
                                  actor: ownerUsername,
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(FlexiyoSpacing.s16),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final m = _messages[index];
                          final caption = ChatUpdateCaption.tryParse(m.text);
                          if (caption != null) {
                            return ChatUpdateGroupWidget(
                              viewerUsername: myUsername,
                              updates: [caption],
                            );
                          }
                          return Align(
                            alignment: m.isMine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(
                                bottom: FlexiyoSpacing.s8,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: FlexiyoSpacing.s14,
                                vertical: FlexiyoSpacing.s10,
                              ),
                              decoration: BoxDecoration(
                                color: m.isMine
                                    ? cs.primary
                                    : cs.surfaceContainerHighest,
                                borderRadius:
                                    BorderRadius.circular(FlexiyoRadius.lg),
                              ),
                              child: Text(
                                m.text,
                                style: TextStyle(
                                  color: m.isMine ? cs.onPrimary : cs.onSurface,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
          ChatComposerBar(
            controller: _composerCtrl,
            focusNode: _composerFocus,
            chatId: _group.id,
            onSend: _sendMessage,
            onChanged: (_) {},
            isSending: _sending,
            replyTo: null,
            replyToTitle: null,
            editDraft: null,
            selectedEffectId: null,
            isMediaDrawerOpen: false,
            onEffectsTap: () {},
            onStickerTap: () {},
            onMoreTap: () {},
            onCameraTap: () {},
            onGalleryTap: () {},
            onMicTap: () {},
            onCancelReply: () {},
            onCancelEdit: () {},
          ),
        ],
      ),
    );
  }
}

class _EmptyAction extends StatelessWidget {
  const _EmptyAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FlexiyoRadius.base),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FlexiyoSpacing.s8,
          vertical: FlexiyoSpacing.s6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(icon: icon, color: cs.onSurface, size: 24),
            const SizedBox(height: FlexiyoSpacing.s6),
            Text(
              label,
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                color: cs.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
