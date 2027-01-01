import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/models/chat_update_caption.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/screens/chat/chat_info_screen.dart';
import 'package:flexiyo/screens/groups/group_add_people_screen.dart';
import 'package:flexiyo/screens/groups/group_edit_info_screen.dart';
import 'package:flexiyo/screens/groups/group_invite_link_screen.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/services/group_crypto_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/widgets/chat/chat_composer_bar.dart';
import 'package:flexiyo/widgets/chat/message_bubble.dart';
import 'package:flexiyo/widgets/common/compact_profile_item.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

/// Group chat room screen with real E2EE key epoch management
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
  final List<Message> _messages = [];
  final Map<int, Uint8List> _epochKeys = {};
  bool _loading = true;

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
    final groupCrypto = GroupCryptoService(
      KeyVaultService(ref.read(secureKeysProvider)),
    );

    final deviceId = await chatCrypto.getSessionId(userId);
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
    final seenUsers = <String>{};
    for (final dev in devices) {
      final recipientUserId = dev['recipientUserId'] as String;
      if (!seenUsers.add(recipientUserId)) continue;
      final pub = dev['identityPublicKey'] as String;
      envelopes.add(await groupCrypto.sealGroupKeyForUser(
        groupId: _group.id,
        epoch: nextEpoch,
        recipientUserId: recipientUserId,
        vaultId: dev['vaultId'] as String,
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
      final groupCrypto = GroupCryptoService(
        KeyVaultService(ref.read(secureKeysProvider)),
      );
      final rawList = await widget.groupApi.listMessages(_group.id, limit: 50);
      await ref.read(chatCryptoProvider).getSessionId(userId);
      final installationId = await store.getOrCreateInstallationId();

      final decoded = <Message>[];
      for (final raw in rawList.reversed) {
        final msgId = (raw['id'] as String?) ?? '';
        final epoch = (raw['keyEpoch'] as num?)?.toInt() ?? 0;
        final ciphertext = raw['ciphertext'] as String?;
        final nonce = raw['nonce'] as String?;
        final authTag = raw['authTag'] as String?;
        if (ciphertext == null ||
            nonce == null ||
            authTag == null ||
            epoch < 1) {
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
          final rawTs = (raw['createdAt'] as num?)?.toInt() ?? 0;
          final tsMs = rawTs > 1000000000000 ? rawTs : rawTs * 1000;
          final senderId = (raw['senderId'] as String?) ?? '';
          decoded.add(Message(
            id: msgId,
            chatId: _group.id,
            senderId: senderId,
            messageType: MessageType.signal,
            version: 1,
            createdAt: DateTime.fromMillisecondsSinceEpoch(tsMs),
            status: MessageStatus.sent,
            decryptedText: text,
            encryptionVersion: 2,
            keyEpoch: epoch,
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
    if (text.isEmpty) return;
    _composerCtrl.clear();
    await _sendEncryptedText(text, showError: true);
  }

  void _updateMessageStatus(String messageId, MessageStatus status,
      {DateTime? createdAt, int? keyEpoch}) {
    if (!mounted) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx == -1) return;
      _messages[idx] = _messages[idx].copyWith(
        status: status,
        createdAt: createdAt ?? _messages[idx].createdAt,
        keyEpoch: keyEpoch ?? _messages[idx].keyEpoch,
      );
    });
  }

  Future<void> _retryMessage(Message failed) async {
    final text = failed.decryptedText;
    if (text == null || text.isEmpty) return;
    setState(() {
      _messages.removeWhere((m) => m.id == failed.id);
    });
    await _sendEncryptedText(text, showError: true);
  }

  Future<void> _sendEncryptedText(
    String text, {
    bool showError = false,
  }) async {
    final msgId = _uuid.v4();
    final optimistic = Message(
      id: msgId,
      chatId: _group.id,
      senderId: widget.myProfileId,
      messageType: MessageType.signal,
      version: 1,
      createdAt: DateTime.now(),
      status: MessageStatus.sending,
      decryptedText: text,
      encryptionVersion: 2,
    );
    if (mounted) {
      setState(() => _messages.add(optimistic));
    }

    Future<void> attempt() async {
      final keyCtx = await _ensureGroupKey();
      final groupCrypto = GroupCryptoService(
        KeyVaultService(ref.read(secureKeysProvider)),
      );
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
      final rawTs = (saved['createdAt'] as num?)?.toInt();
      final createdAt = rawTs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              rawTs > 1000000000000 ? rawTs : rawTs * 1000,
            );
      _updateMessageStatus(
        msgId,
        MessageStatus.sent,
        createdAt: createdAt,
        keyEpoch: keyCtx.epoch,
      );
    }

    try {
      try {
        await attempt();
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (status == 409) {
          _epochKeys.clear();
          await attempt();
        } else {
          rethrow;
        }
      }
    } catch (e) {
      _updateMessageStatus(msgId, MessageStatus.failed);
      if (!mounted) return;
      if (showError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send message: ${_describe(e)}')),
        );
      }
    }
  }

  Future<void> _applyGroupChanges(GroupDetail updated) async {
    final previous = _group;
    final actor = ref.read(authProvider).activeProfile?.username ?? 'You';
    final updates = <ChatUpdateCaption>[];
    if (previous.name != updated.name) {
      updates.add(ChatUpdateCaption(
        kind: 'name',
        actor: actor,
        value: updated.name,
      ));
    }
    if (previous.avatarUrl != updated.avatarUrl) {
      updates.add(ChatUpdateCaption(kind: 'image', actor: actor));
    }
    final previousMembers = {
      for (final member in previous.members) member.profileId: member,
    };
    for (final member in updated.members) {
      final oldMember = previousMembers[member.profileId];
      if (oldMember == null || oldMember.nickname == member.nickname) continue;
      updates.add(ChatUpdateCaption(
        kind: member.profileId == widget.myProfileId
            ? 'nickname_self'
            : 'nickname_other',
        actor: actor,
        target: member.profileId == widget.myProfileId ? null : member.username,
        value: member.nickname ?? '',
      ));
    }
    if (mounted) setState(() => _group = updated);
    for (final update in updates) {
      await _sendEncryptedText(update.toEnvelopeString(), showError: true);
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
    if (updated != null && mounted) await _applyGroupChanges(updated);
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
    if (updated != null && mounted) await _applyGroupChanges(updated);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final myUsername = _group.members
            .where((m) => m.profileId == widget.myProfileId)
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
            icon: HugeIcons.strokeRoundedArrowLeft02,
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
                  content:
                      Text('Group voice calls (up to 8 people) coming soon'),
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
                  content:
                      Text('Group video calls (up to 8 people) coming soon'),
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
                                    final refreshed = await widget.groupApi
                                        .getGroup(_group.id);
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
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          vertical: FlexiyoSpacing.s8,
                        ),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final m = _messages[index];
                          final caption =
                              ChatUpdateCaption.tryParse(m.decryptedText);
                          if (caption != null) {
                            final previousCaption = index > 0 &&
                                ChatUpdateCaption.tryParse(
                                      _messages[index - 1].decryptedText,
                                    ) !=
                                    null;
                            if (previousCaption) {
                              return const SizedBox.shrink();
                            }
                            final updates = <ChatUpdateCaption>[caption];
                            for (var nextIndex = index + 1;
                                nextIndex < _messages.length;
                                nextIndex += 1) {
                              final nextCaption = ChatUpdateCaption.tryParse(
                                _messages[nextIndex].decryptedText,
                              );
                              if (nextCaption == null) break;
                              updates.add(nextCaption);
                            }
                            return ChatUpdateGroupWidget(
                              viewerUsername: myUsername,
                              updates: updates,
                              collapseInitially: true,
                              onUsernameTap: (username) =>
                                  Navigator.of(context).pushNamed('/$username'),
                              onUpdateAction: (_) => _openEditInfo(),
                            );
                          }
                          final isMine = m.senderId == widget.myProfileId;
                          final prev = index > 0 ? _messages[index - 1] : null;
                          final next = index < _messages.length - 1
                              ? _messages[index + 1]
                              : null;
                          final prevIsCaption = prev != null &&
                              ChatUpdateCaption.tryParse(prev.decryptedText) !=
                                  null;
                          final nextIsCaption = next != null &&
                              ChatUpdateCaption.tryParse(next.decryptedText) !=
                                  null;
                          final isFirst = prev == null ||
                              prevIsCaption ||
                              prev.senderId != m.senderId;
                          final isLast = next == null ||
                              nextIsCaption ||
                              next.senderId != m.senderId;
                          final member =
                              _group.members.cast<GroupMember?>().firstWhere(
                                    (mem) => mem?.profileId == m.senderId,
                                    orElse: () => null,
                                  );
                          return MessageBubble(
                            message: m,
                            isMine: isMine,
                            isFirst: isFirst,
                            isLast: isLast,
                            isLatestMessage: index == _messages.length - 1,
                            showAvatar: !isMine && isLast,
                            senderDisplayName:
                                m.senderLabel ?? member?.displayName,
                            otherUsername: member?.username ?? _group.name,
                            speakerAvatarUrl: member?.avatarUrl,
                            isSelected: false,
                            onTap: m.status == MessageStatus.failed
                                ? () => unawaited(_retryMessage(m))
                                : null,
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
            isSending: false,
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

String _describe(Object error) {
  if (error is FlexiyoException) return error.message;
  final text = error.toString();
  for (final prefix in ['Exception: ', 'Bad state: ']) {
    if (text.startsWith(prefix)) return text.substring(prefix.length);
  }
  return text;
}
