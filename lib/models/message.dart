import 'dart:convert';
import 'package:flexiyo/core/message_content.dart';

import 'package:flexiyo/models/calls/call_signal_message.dart';
import 'package:flexiyo/models/p2p_transfer/p2p_signal_message.dart';
import 'package:flexiyo/models/private_feed_reply.dart';
import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flutter/foundation.dart';

// Status of a message in the send pipeline.
enum MessageStatus { sending, sent, delivered, read, failed }

// Type of encrypted message envelope.
enum MessageType { signal, system }

// An end to end encrypted message in a chat.
@immutable
class Message {
  const Message({
    required this.id,
    required this.chatId,
    required this.senderId,
    this.senderLabel,
    this.senderDeviceId,
    required this.messageType,
    required this.version,
    required this.createdAt,
    required this.status,
    this.decryptedText,
    this.encryptedPayload,
    this.encryptionVersion = 2,
    this.nonce,
    this.authTag,
    this.keyEpoch,
    this.v0Content,
    this.v1Content,
    this.v2Content,
    this.isUnsent = false,
    this.isLocallyDeleted = false,
    this.isEdited = false,
    this.expiresAt,
    this.editedAt,
    this.replyToId,
    this.reaction,
    this.readAt,
    this.effectId,
    this.isForwarded = false,
    this.isPinned = false,
  });

  final String id;
  final String chatId;
  final String senderId;
  final String? senderLabel;
  final int? senderDeviceId;

  final String? decryptedText;
  final String? encryptedPayload;
  final int encryptionVersion;
  final String? nonce;
  final String? authTag;
  final int? keyEpoch;
  final String? v0Content;
  final String? v1Content;
  final String? v2Content;

  final MessageType messageType;
  final int version;
  final bool isUnsent;
  final bool isLocallyDeleted;

  final bool isEdited;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final DateTime? editedAt;
  final MessageStatus status;
  final String? replyToId;
  final String? reaction;

  // When the recipient read one of my messages; null until read.
  final DateTime? readAt;
  final String? effectId;
  final bool isForwarded;
  final bool isPinned;

  // Parses the inline media envelope (`FYMEDIA:...`) from the decrypted text.
  MediaRef? get mediaRef {
    if (decryptedText == null ||
        !decryptedText!.startsWith(MediaRef.mediaPrefix)) {
      return null;
    }
    return MediaRef.parse(decryptedText!);
  }

  MediaGroupRef? get mediaGroupRef => MediaGroupRef.parse(decryptedText);

  KlipyGif? get gifRef => KlipyGif.tryParsePayload(decryptedText);
  StickerCutoutRef? get stickerRef =>
      StickerCutoutRef.tryParsePayload(decryptedText);
  MusicTrackRef? get musicRef => MusicTrackRef.tryParsePayload(decryptedText);
  LinkMessageRef? get linkRef => LinkMessageRef.tryParsePayload(decryptedText);
  P2pSignalMessage? get p2pSignal => P2pSignalMessage.tryParse(decryptedText);
  CallSignalMessage? get callSignal =>
      CallSignalMessage.tryParse(decryptedText);
  PrivateFeedReplyPayload? get privateFeedReply =>
      PrivateFeedReplyPayload.tryParse(decryptedText);

  // True when this message carries a camera/gallery image or voice note.
  bool get isMedia => mediaRef != null || isMediaGroup;
  bool get isMediaGroup => mediaGroupRef != null;
  bool get isVoiceMedia => mediaRef?.kind == MediaKind.voice;
  bool get isGifOrSticker =>
      gifRef != null || stickerRef != null || musicRef != null;
  bool get isSpecialMessage =>
      isMedia ||
      isGifOrSticker ||
      linkRef != null ||
      p2pSignal != null ||
      callSignal != null ||
      privateFeedReply != null;

  // Plaintext that can be copied via the context menu (only text & links).
  String? get copyableText {
    if (isUnsent || isMedia || isGifOrSticker) return null;
    final feedReply = privateFeedReply;
    if (feedReply != null) {
      return feedReply.replyText.isNotEmpty ? feedReply.replyText : null;
    }
    final link = linkRef;
    if (link != null) return link.text.isNotEmpty ? link.text : link.url;
    final p2p = p2pSignal;
    if (p2p != null) return p2p.previewLabel;
    final call = callSignal;
    if (call != null) return call.previewLabel;
    final text = decryptedText;
    if (text == null || text.trim().isEmpty) return null;
    if (text.startsWith('FYGIF:') ||
        text.startsWith('FYSTK:') ||
        text.startsWith('FYMUS:') ||
        text.startsWith('FYMEDIA:') ||
        text.startsWith(kP2pFilePrefix) ||
        text.startsWith(kCallMessagePrefix) ||
        text.startsWith(kPrivateFeedReplyPrefix)) {
      return null;
    }
    return text;
  }

  // Defines which message types can be forwarded to other chats.
  bool get isForwardable {
    if (isUnsent || isLocallyDeleted) return false;
    final text = decryptedText;
    if (text == null || text.trim().isEmpty) return false;
    if (callSignal != null ||
        p2pSignal != null ||
        privateFeedReply != null ||
        text.startsWith(kCallMessagePrefix) ||
        text.startsWith(kP2pFilePrefix) ||
        text.startsWith(kPrivateFeedReplyPrefix)) {
      return false;
    }
    final group = mediaGroupRef;
    if (group != null) {
      return group.items.every((item) => item.policy == ViewPolicy.unlimited);
    }
    final media = mediaRef;
    if (media != null) {
      return media.kind == MediaKind.voice ||
          media.policy == ViewPolicy.unlimited;
    }
    return true;
  }

  // Human readable preview for quoted reply banners (never leaks raw payloads).
  String get replyPreviewLabel {
    final mediaGroup = mediaGroupRef;
    if (mediaGroup != null) return mediaGroup.label;
    final media = mediaRef;
    if (media != null) return media.label;
    final feedReply = privateFeedReply;
    if (feedReply != null) {
      if (feedReply.replyText.isNotEmpty) return feedReply.replyText;
      return feedReply.isNote ? 'Replied to a note' : 'Replied to a flick';
    }
    final music = musicRef;
    if (music != null) {
      return music.title.isNotEmpty ? 'Music • ${music.title}' : 'Music';
    }
    if (stickerRef != null) return 'Sticker';
    final gif = gifRef;
    if (gif != null) return gif.isSticker ? 'Sticker' : 'GIF';
    final link = linkRef;
    if (link != null) return link.text.isNotEmpty ? link.text : link.url;
    final p2p = p2pSignal;
    if (p2p != null) return p2p.previewLabel;
    final call = callSignal;
    if (call != null) return call.previewLabel;
    final text = decryptedText?.trim() ?? '';
    if (text.isEmpty ||
        text.startsWith('FYGIF:') ||
        text.startsWith('FYSTK:') ||
        text.startsWith('FYMUS:') ||
        text.startsWith('FYLNK:') ||
        text.startsWith(kPrivateFeedReplyPrefix) ||
        text.startsWith('{')) {
      return 'Message';
    }
    return decryptedText!;
  }

  static String? formatPreview(String? text) {
    if (text == null) return null;
    final feedReply = PrivateFeedReplyPayload.tryParse(text);
    if (feedReply != null) {
      if (feedReply.replyText.isNotEmpty) return feedReply.replyText;
      return feedReply.isNote ? 'Replied to a note' : 'Replied to a flick';
    }
    final mediaGroup = MediaGroupRef.parse(text);
    if (mediaGroup != null) return mediaGroup.label;
    final media = MediaRef.parse(text);
    if (media != null) return media.label;
    final sticker = StickerCutoutRef.tryParsePayload(text);
    if (sticker != null) return 'Sent a sticker';
    final gif = KlipyGif.tryParsePayload(text);
    if (gif != null) return gif.previewLabel;
    final music = MusicTrackRef.tryParsePayload(text);
    if (music != null) return 'Sent a song';
    final link = LinkMessageRef.tryParsePayload(text);
    if (link != null) return link.text.isNotEmpty ? link.text : link.url;
    final p2p = P2pSignalMessage.tryParse(text);
    if (p2p != null) return p2p.previewLabel;
    final call = CallSignalMessage.tryParse(text);
    if (call != null) return call.previewLabel;
    if (text.startsWith('FY_CALL:')) return 'Audio call';
    if (text.startsWith('FY_P2P_FILE:')) return 'Sent a file';
    if (text.startsWith('FY_PVT_FEED_REPLY:')) return 'Replied';
    return text;
  }

  // Returns true if the message is past its expiry time.
  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  Map<String, String> get reactionMap {
    final raw = reaction;
    if (raw == null || raw.isEmpty) return const {};
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      } catch (_) {}
    }
    return {senderId: raw};
  }

  // Returns true if the message can still be edited (within 15 minute window). Uses the original [createdAt] timestamp, not [editedAt].
  bool get isEditEligible {
    final deadline = createdAt.add(const Duration(minutes: 15));
    return DateTime.now().isBefore(deadline);
  }

  factory Message.fromJson(Map<String, dynamic> json) {
    final deliveredAt = json['deliveredAt'];
    final readAt = json['readAt'];
    final status = json['status'] ??
        (readAt != null
            ? 'read'
            : deliveredAt != null
                ? 'delivered'
                : 'sent');

    final v0Raw = json['v0Content'] as String? ?? json['v0_content'] as String?;
    final v1Raw = json['v1Content'] as String? ?? json['v1_content'] as String?;
    final v2Raw = json['v2Content'] as String? ?? json['v2_content'] as String?;
    final latest = MessageContent.parse(v2Raw) ??
        MessageContent.parse(v1Raw) ??
        MessageContent.parse(v0Raw);

    return Message(
      id: json['id'] as String,
      chatId: json['chatId'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      senderLabel:
          (json['senderLabel'] as String?) ?? (json['sender_label'] as String?),
      senderDeviceId: json['senderDeviceId'] as int?,
      encryptedPayload: latest?.ciphertext ??
          (json['ciphertext'] as String?) ??
          json['encryptedPayload'] as String?,
      encryptionVersion: (json['encryptionVersion'] as num?)?.toInt() ?? 2,
      nonce: latest?.nonce ?? json['nonce'] as String?,
      authTag: latest?.authTag ?? json['authTag'] as String?,
      keyEpoch: latest?.keyEpoch ?? (json['keyEpoch'] as num?)?.toInt(),
      v0Content: v0Raw,
      v1Content: v1Raw,
      v2Content: v2Raw,
      messageType: MessageType.values.firstWhere(
        (e) => e.name == ((json['messageType'] as String?) ?? 'signal'),
        orElse: () => MessageType.signal,
      ),
      version: (json['version'] as int?) ?? 1,
      isUnsent: json['isUnsent'] == true,
      isEdited: json['isEdited'] == true,
      createdAt: _parseTimestamp(json['createdAt']),
      expiresAt:
          json['expiresAt'] != null ? _parseTimestamp(json['expiresAt']) : null,
      editedAt:
          json['editedAt'] != null ? _parseTimestamp(json['editedAt']) : null,
      status: MessageStatus.values.firstWhere(
        (e) => e.name == (status as String? ?? 'sent'),
        orElse: () => MessageStatus.sent,
      ),
      replyToId: json['replyToId'] as String?,
      reaction: json['reaction'] as String?,
      readAt: json['readAt'] != null ? _parseTimestamp(json['readAt']) : null,
      effectId: json['effectId'] as String?,
      isForwarded: json['isForwarded'] == true || json['is_forwarded'] == 1,
      isPinned: json['isPinned'] == true || json['is_pinned'] == 1,
    );
  }

  factory Message.fromDbJson(Map<String, dynamic> json) {
    final status = json['status'] as String? ?? 'sent';
    final v0Raw = json['v0_content'] as String?;
    final v1Raw = json['v1_content'] as String?;
    final v2Raw = json['v2_content'] as String?;
    final latest = MessageContent.parse(v2Raw) ??
        MessageContent.parse(v1Raw) ??
        MessageContent.parse(v0Raw);
    return Message(
      id: json['id'] as String,
      chatId: json['chat_id'] as String,
      senderId: json['sender_id'] as String,
      senderLabel: json['sender_label'] as String?,
      senderDeviceId: json['sender_device_id'] as int?,
      decryptedText: json['decrypted_text'] as String?,
      encryptedPayload:
          latest?.ciphertext ?? json['encrypted_payload'] as String?,
      encryptionVersion: (json['encryption_version'] as int?) ?? 2,
      nonce: latest?.nonce ?? json['nonce'] as String?,
      authTag: latest?.authTag ?? json['auth_tag'] as String?,
      keyEpoch: latest?.keyEpoch ?? json['key_epoch'] as int?,
      v0Content: v0Raw,
      v1Content: v1Raw,
      v2Content: v2Raw,
      messageType: MessageType.values.firstWhere(
        (e) => e.name == (json['message_type'] as String? ?? 'signal'),
        orElse: () => MessageType.signal,
      ),
      version: (json['version'] as int?) ?? 1,
      isUnsent: (json['is_unsent'] as int? ?? 0) == 1,
      isLocallyDeleted: (json['is_locally_deleted'] as int? ?? 0) == 1,
      isEdited: (json['is_edited'] as int? ?? 0) == 1,
      createdAt: _parseTimestamp(json['created_at']),
      expiresAt: json['expires_at'] != null
          ? _parseTimestamp(json['expires_at'])
          : null,
      editedAt:
          json['edited_at'] != null ? _parseTimestamp(json['edited_at']) : null,
      status: MessageStatus.values.firstWhere(
        (e) => e.name == status,
        orElse: () => MessageStatus.sent,
      ),
      replyToId: json['reply_to_id'] as String?,
      reaction: json['reaction'] as String?,
      readAt: json['read_at'] != null ? _parseTimestamp(json['read_at']) : null,
      effectId: json['effect_id'] as String?,
      isForwarded: (json['is_forwarded'] as int? ?? 0) == 1,
      isPinned: (json['is_pinned'] as int? ?? 0) == 1,
    );
  }

  static DateTime _parseTimestamp(dynamic value) {
    if (value is int) {
      final timestamp = value > 1e12 ? value : value * 1000;
      return DateTime.fromMillisecondsSinceEpoch(timestamp.toInt());
    }
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'chat_id': chatId,
        'sender_id': senderId,
        if (senderLabel != null) 'sender_label': senderLabel,
        if (senderDeviceId != null) 'sender_device_id': senderDeviceId,
        if (decryptedText != null) 'decrypted_text': decryptedText,
        if (encryptedPayload != null) 'encrypted_payload': encryptedPayload,
        'encryption_version': encryptionVersion,
        if (nonce != null) 'nonce': nonce,
        if (authTag != null) 'auth_tag': authTag,
        if (keyEpoch != null) 'key_epoch': keyEpoch,
        if (v0Content != null) 'v0_content': v0Content,
        if (v1Content != null) 'v1_content': v1Content,
        if (v2Content != null) 'v2_content': v2Content,
        'message_type': messageType.name,
        'version': version,
        'is_unsent': isUnsent ? 1 : 0,
        'is_locally_deleted': isLocallyDeleted ? 1 : 0,
        'is_edited': isEdited ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
        if (expiresAt != null) 'expires_at': expiresAt!.millisecondsSinceEpoch,
        if (editedAt != null) 'edited_at': editedAt!.millisecondsSinceEpoch,
        'status': status.name,
        if (replyToId != null) 'reply_to_id': replyToId,
        if (reaction != null) 'reaction': reaction,
        if (readAt != null) 'read_at': readAt!.millisecondsSinceEpoch,
        if (effectId != null) 'effect_id': effectId,
        'is_forwarded': isForwarded ? 1 : 0,
        'is_pinned': isPinned ? 1 : 0,
      };

  Message copyWith({
    String? id,
    String? chatId,
    String? senderId,
    String? senderLabel,
    int? senderDeviceId,
    String? decryptedText,
    String? encryptedPayload,
    int? encryptionVersion,
    String? nonce,
    String? authTag,
    int? keyEpoch,
    String? v0Content,
    String? v1Content,
    String? v2Content,
    MessageType? messageType,
    int? version,
    bool? isUnsent,
    bool? isLocallyDeleted,
    bool? isEdited,
    DateTime? createdAt,
    DateTime? expiresAt,
    DateTime? editedAt,
    MessageStatus? status,
    bool clearDecryptedText = false,
    String? replyToId,
    bool clearReplyToId = false,
    String? reaction,
    bool clearReaction = false,
    bool clearExpiresAt = false,
    DateTime? readAt,
    String? effectId,
    bool clearEffectId = false,
    bool? isForwarded,
    bool? isPinned,
  }) {
    return Message(
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      senderId: senderId ?? this.senderId,
      senderLabel: senderLabel ?? this.senderLabel,
      senderDeviceId: senderDeviceId ?? this.senderDeviceId,
      decryptedText:
          clearDecryptedText ? null : (decryptedText ?? this.decryptedText),
      encryptedPayload: encryptedPayload ?? this.encryptedPayload,
      encryptionVersion: encryptionVersion ?? this.encryptionVersion,
      nonce: nonce ?? this.nonce,
      authTag: authTag ?? this.authTag,
      keyEpoch: keyEpoch ?? this.keyEpoch,
      v0Content: v0Content ?? this.v0Content,
      v1Content: v1Content ?? this.v1Content,
      v2Content: v2Content ?? this.v2Content,
      messageType: messageType ?? this.messageType,
      version: version ?? this.version,
      isUnsent: isUnsent ?? this.isUnsent,
      isLocallyDeleted: isLocallyDeleted ?? this.isLocallyDeleted,
      isEdited: isEdited ?? this.isEdited,
      createdAt: createdAt ?? this.createdAt,
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
      editedAt: editedAt ?? this.editedAt,
      status: status ?? this.status,
      replyToId: clearReplyToId ? null : (replyToId ?? this.replyToId),
      reaction: clearReaction ? null : (reaction ?? this.reaction),
      readAt: readAt ?? this.readAt,
      effectId: clearEffectId ? null : (effectId ?? this.effectId),
      isForwarded: isForwarded ?? this.isForwarded,
      isPinned: isPinned ?? this.isPinned,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Message && other.id == id);

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Message(id: $id, senderId: $senderId, status: ${status.name})';
}
