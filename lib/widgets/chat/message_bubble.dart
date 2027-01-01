import 'dart:math' as math;
import 'dart:async';
import 'dart:ui';

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/core/seen_status.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/chat/chat_misc_widgets.dart';
import 'package:flexiyo/widgets/chat/link_preview_card.dart';
import 'package:flexiyo/widgets/chat/message_effects.dart';
import 'package:flexiyo/widgets/chat/private_feed_reply_bubble.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/media/media_image_bubble.dart';
import 'package:flexiyo/widgets/media/media_voice_bubble.dart';
import 'package:flexiyo/widgets/media/vinyl_music_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

// Distance (logical px) a bubble slides when fully swiped for a reply.
const double kMessageSwipeMaxOffset = 96;

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.isFirst,
    required this.isLast,
    this.isLatestMessage = false,
    this.topPad,
    this.bottomPad,
    required this.showAvatar,
    required this.otherUsername,
    this.senderDisplayName,
    this.seenBy,
    this.onLongPress,
    this.onLongPressStart,
    this.onSecondaryTapUp,
    this.onDoubleTap,
    this.onTap,
    this.speakerAvatarUrl,
    this.onReactionTap,
    this.onAvatarTap,
    required this.isSelected,
    this.replyToMessage,
    this.onReplyTap,
    this.swipeAnimation,
    this.swiping = false,
    this.timesReveal,
    this.customContent,
  });

  final Widget? customContent;

  // The message to display.
  final Message message;

  // Optional callback when reaction pill is tapped.
  final VoidCallback? onReactionTap;

  // Optional callback when the incoming user avatar is tapped.
  final VoidCallback? onAvatarTap;

  // Whether this message was sent by the current user.
  final bool isMine;

  // First message in a consecutive group from the same sender.
  final bool isFirst;
  final bool isLast;
  final bool isLatestMessage;
  final double? topPad;
  final double? bottomPad;
  final bool showAvatar;

  // Group chat sender display name (nickname > name > username) shown above
  // received bubbles. Null hides the label (1:1 chats).
  final String? senderDisplayName;

  // Group "Seen by" members shown as an avatar row (right aligned) in place of
  // the plain seen text for own read messages. Null keeps the plain text.
  final List<({String name, String? avatarUrl})>? seenBy;

  // Username of the other participant (used for avatar + reply labels).
  final String otherUsername;

  final VoidCallback? onLongPress;
  final ValueChanged<LongPressStartDetails>? onLongPressStart;
  final GestureTapUpCallback? onSecondaryTapUp;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onTap;
  final String? speakerAvatarUrl;

  // Whether this bubble is currently selected (multi select mode).
  final bool isSelected;

  // If non null, a quote of the replied to message is shown above the content.
  final Message? replyToMessage;

  final VoidCallback? onReplyTap;

  // Drives the per message reply swipe: the bubble (not the avatar) slides with it. Null disables the offset entirely.
  final Animation<double>? swipeAnimation;

  // Whether this bubble is the one currently under the reply swipe.
  final bool swiping;

  // Drives the chat wide timestamp peek: message rows slide left and their timestamps appear in a shared right aligned lane. Null disables it.
  final Animation<double>? timesReveal;

  BorderRadius _bubbleRadius() {
    const r = Radius.circular(24);
    const tail = Radius.circular(8);

    // Lone message uses full pill radius; grouped messages use smaller inner tail radius.
    if (isFirst && isLast) {
      return BorderRadius.circular(24);
    }

    if (isMine) {
      return BorderRadius.only(
        topLeft: r,
        topRight: !isFirst ? tail : r,
        bottomLeft: r,
        bottomRight: !isLast ? tail : r,
      );
    } else {
      return BorderRadius.only(
        topLeft: !isFirst ? tail : r,
        topRight: r,
        bottomLeft: !isLast ? tail : r,
        bottomRight: r,
      );
    }
  }

  // Caption above the quoted bubble, e.g. "You replied to aadha".
  String _replyLabel(Message replied) {
    // Quoted message shares sender identity when sent by the same party.
    final quotedIsMine =
        replied.senderId == message.senderId ? isMine : !isMine;

    if (isMine) {
      return quotedIsMine
          ? 'You replied to yourself'
          : 'You replied to $otherUsername';
    }
    return quotedIsMine
        ? '$otherUsername replied to you'
        : '$otherUsername replied to themselves';
  }

  // Faded copy of the quoted message, sized like a regular bubble so the reply visibly answers the real thing.
  Widget _replyParentBubble(
    BuildContext context,
    Message replied, {
    required double maxWidth,
    required bool isDark,
  }) {
    final quoteText = replied.replyPreviewLabel;
    final List<List<dynamic>>? quoteIcon;
    if (replied.musicRef != null) {
      quoteIcon = HugeIcons.strokeRoundedMusicNote01;
    } else if (replied.stickerRef != null ||
        (replied.gifRef?.isSticker ?? false)) {
      quoteIcon = HugeIcons.strokeRoundedSticker;
    } else if (replied.gifRef != null) {
      quoteIcon = HugeIcons.strokeRoundedGif01;
    } else {
      quoteIcon = null;
    }

    final quotedIsMine =
        replied.senderId == message.senderId ? isMine : !isMine;

    final cs = Theme.of(context).colorScheme;
    final quoteBg = quotedIsMine
        ? cs.primary.withValues(alpha: 0.38)
        : cs.surfaceContainer;
    final quoteTextColor = quotedIsMine
        ? cs.onPrimary.withValues(alpha: 0.85)
        : cs.onSurface.withValues(alpha: 0.7);

    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: quoteBg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: quoteIcon != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(icon: quoteIcon, size: 15, color: quoteTextColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    quoteText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(color: quoteTextColor),
                  ),
                ),
              ],
            )
          : Text(
              quoteText.isEmpty ? 'Message' : quoteText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: quoteTextColor),
            ),
    );
  }

  // Vertical pipe hugging the quoted bubble on the side the reply came from: right for my replies, left for the other person's.
  String _resolveMediaUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('/')) {
      return '${AppConstants.apiBaseUrl}$trimmed';
    }
    return trimmed;
  }

  Widget _replyPipe(bool isDark, {required bool quotedIsMine}) {
    return Builder(
      builder: (context) {
        final cs = Theme.of(context).colorScheme;
        return Container(
          key: const ValueKey('replyPipe'),
          width: 3,
          decoration: BoxDecoration(
            color: quotedIsMine
                ? cs.primary.withValues(alpha: 0.68)
                : cs.outlineVariant,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;

    final effectiveTopPad = (topPad ?? (isFirst ? 5.5 : 1.0)) +
        ((replyToMessage == null && message.privateFeedReply == null) ? 0 : 6);
    final effectiveBottomPad = bottomPad ?? (isLast ? 5.5 : 1.0);

    final isMediaMessage = message.isMedia;
    final gifRef = message.gifRef;
    final isGifMessage = gifRef != null;
    final stickerRef = message.stickerRef;
    final isStickerMessage = stickerRef != null;
    final musicRef = message.musicRef;
    final isMusicMessage = musicRef != null;
    final privateFeedReply = message.privateFeedReply;
    final linkRef = message.linkRef;
    final isTransparentVisual = customContent != null ||
        isMediaMessage ||
        isGifMessage ||
        isStickerMessage ||
        isMusicMessage;
    final bodyText = privateFeedReply?.replyText ??
        linkRef?.text ??
        message.decryptedText ??
        (!isMine && message.encryptedPayload != null
            ? 'Message could not be decrypted'
            : 'Message unavailable on this device');

    final BoxDecoration bubbleDecoration;
    if (isTransparentVisual) {
      // Media, GIF, and sticker bubbles paint their own surface.
      bubbleDecoration = BoxDecoration(
        color: Colors.transparent,
        borderRadius: _bubbleRadius(),
      );
    } else if (isMine) {
      bubbleDecoration = BoxDecoration(
        color: cs.primary,
        borderRadius: _bubbleRadius(),
      );
    } else {
      bubbleDecoration = BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: _bubbleRadius(),
      );
    }

    final textColor = isMine ? cs.onPrimary : cs.onSurface;

    // Per message times and delivery ticks are intentionally not shown in the bubble; times surface via the slide to reveal gesture instead.
    final showFailed =
        isMine && isLast && message.status == MessageStatus.failed;

    final maxBubbleWidth = math.min(
      screenWidth *
          (isMediaMessage
              ? 0.78
              : isMusicMessage
                  ? 0.8
                  : 0.7),
      640.0,
    );

    final links = (!isTransparentVisual &&
            linkRef == null &&
            message.decryptedText != null)
        ? LinkPreviewService.extractLinks(message.decryptedText!)
        : const <String>[];
    final firstLink = linkRef?.url ?? (links.isNotEmpty ? links.first : null);

    final bubbleCore = GestureDetector(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onLongPress: onLongPress,
      onLongPressStart: onLongPressStart,
      onSecondaryTapUp: onSecondaryTapUp,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: EdgeInsets.only(
              bottom: message.reactionMap.isNotEmpty ? 16.0 : 0.0,
            ),
            child: MessageEffectDecorator(
              effectId: message.effectId,
              child: Container(
                constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                padding: isTransparentVisual
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: bubbleDecoration,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (customContent != null)
                      customContent!
                    else if (isMediaMessage)
                      message.isVoiceMedia
                          ? MediaVoiceBubble(
                              message: message,
                              isMine: isMine,
                              speakerName: isMine ? 'You' : otherUsername,
                              speakerAvatarUrl: speakerAvatarUrl,
                            )
                          : MediaImageBubble(message: message, isMine: isMine)
                    else if (isMusicMessage)
                      VinylMusicCard(track: musicRef, onTapOverride: onTap)
                    else if (isStickerMessage)
                      GestureDetector(
                        onTap: onTap ??
                            () =>
                                _saveReceivedCutoutSticker(context, stickerRef),
                        child: SizedBox(
                          width: 160,
                          height: 160,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.network(
                              _resolveMediaUrl(stickerRef.url),
                              key: ValueKey('sticker_${stickerRef.url}'),
                              width: 160,
                              height: 160,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              loadingBuilder: (ctx, child, prog) => prog == null
                                  ? child
                                  : SkeletonBox(
                                      width: 160,
                                      height: 160,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                              errorBuilder: (_, __, ___) => const SizedBox(
                                width: 120,
                                height: 120,
                                child: Icon(Icons.broken_image),
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (isGifMessage)
                      Builder(
                        builder: (context) {
                          final klipySize = _klipyDisplaySize(gifRef);
                          return ClipRRect(
                            borderRadius: _bubbleRadius(),
                            child: SizedBox(
                              width: klipySize.width,
                              height: klipySize.height,
                              child: Stack(
                                children: [
                                  Image.network(
                                    _resolveMediaUrl(gifRef.url),
                                    key: ValueKey('gif_${gifRef.url}'),
                                    width: klipySize.width,
                                    height: klipySize.height,
                                    fit: gifRef.isSticker
                                        ? BoxFit.contain
                                        : BoxFit.cover,
                                    gaplessPlayback: true,
                                    loadingBuilder: (ctx, child, prog) =>
                                        prog == null
                                            ? child
                                            : SkeletonBox(
                                                width: klipySize.width,
                                                height: klipySize.height,
                                                borderRadius: _bubbleRadius(),
                                              ),
                                    errorBuilder: (_, __, ___) => Container(
                                      width: klipySize.width,
                                      height: klipySize.height,
                                      color: cs.surfaceContainerHighest,
                                      child: const Icon(Icons.broken_image),
                                    ),
                                  ),
                                  Positioned(
                                    left: 8,
                                    bottom: 6,
                                    child: IgnorePointer(
                                      child: Opacity(
                                        opacity: 0.8,
                                        child: Image.asset(
                                          'assets/images/klipy_watermark.png',
                                          height: 12,
                                          fit: BoxFit.contain,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    else
                      LinkifiedMessageText(
                        text: bodyText,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: textColor,
                              fontSize: 15.2,
                              height: 1.3,
                            ),
                      ),
                    if (message.isEdited || showFailed) ...[
                      const SizedBox(height: 4),
                      Padding(
                        padding: EdgeInsets.only(
                          left: isMediaMessage ? 8 : 0,
                          right: isMediaMessage ? 6 : 0,
                          bottom: isMediaMessage ? 2 : 0,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.isEdited)
                              Text(
                                'Edited',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: isMine || isDark
                                          ? Colors.white.withValues(alpha: 0.55)
                                          : Colors.black
                                              .withValues(alpha: 0.42),
                                    ),
                              ),
                            if (message.isEdited && showFailed)
                              const SizedBox(width: 5),
                            if (showFailed)
                              const HugeIcon(
                                icon: HugeIcons.strokeRoundedCancel01,
                                size: 12,
                                color: Colors.redAccent,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (isSelected)
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.2),
                  borderRadius: _bubbleRadius(),
                ),
              ),
            ),
          if (message.reactionMap.isNotEmpty)
            Positioned(
              bottom: 0,
              left: 6,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onReactionTap,
                child: Builder(
                  builder: (context) {
                    final rMap = message.reactionMap;
                    final counts = <String, int>{};
                    for (final emoji in rMap.values) {
                      counts[emoji] = (counts[emoji] ?? 0) + 1;
                    }
                    final sorted = counts.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value));
                    final topTwo = sorted.take(2).map((e) => e.key).join();
                    final total = rMap.length;
                    final label = total > 2 ? '$topTwo $total' : topTwo;
                    final glassBg = isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.white.withValues(alpha: 0.72);
                    final glassBorder = isDark
                        ? Colors.white.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.85);

                    return DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.30 : 0.10),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: glassBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: glassBorder,
                                width: 1.0,
                              ),
                            ),
                            child: IgnorePointer(
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.1,
                                  color: isDark ? Colors.white : Colors.black,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );

    final bubbleWithPreview = firstLink != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              BubbleLinkPreview(
                url: firstLink,
                maxWidth: maxBubbleWidth,
                initialMeta: linkRef?.toMetadata(),
              ),
              _BubbleLongPressScale(child: bubbleCore),
            ],
          )
        : _BubbleLongPressScale(child: bubbleCore);

    // Reply header renders caption, faded parent quote, and reply body.
    final bubble = replyToMessage != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                child: Text(
                  _replyLabel(replyToMessage!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey[500],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      right: isMine ? 10 : 0,
                      left: isMine ? 0 : 10,
                    ),
                    child: GestureDetector(
                      onTap: onReplyTap,
                      child: _replyParentBubble(
                        context,
                        replyToMessage!,
                        maxWidth: maxBubbleWidth,
                        isDark: isDark,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 3,
                    bottom: 3,
                    right: isMine ? 0 : null,
                    left: isMine ? null : 0,
                    child: _replyPipe(
                      isDark,
                      quotedIsMine: replyToMessage!.senderId == message.senderId
                          ? isMine
                          : !isMine,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              bubbleWithPreview,
            ],
          )
        : privateFeedReply != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment:
                    isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                    child: Text(
                      privateFeedReply.isNote
                          ? (isMine
                              ? 'You replied to a note'
                              : '$otherUsername replied to your note')
                          : (isMine
                              ? 'You replied to a flick'
                              : '$otherUsername replied to your flick'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[500],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          right: isMine ? 10 : 0,
                          left: isMine ? 0 : 10,
                        ),
                        child: PrivateFeedReplyParent(
                          payload: privateFeedReply,
                          isMine: isMine,
                          maxWidth: maxBubbleWidth,
                        ),
                      ),
                      Positioned(
                        top: 3,
                        bottom: 3,
                        right: isMine ? 0 : null,
                        left: isMine ? null : 0,
                        child: _replyPipe(isDark, quotedIsMine: !isMine),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (privateFeedReply.replyText.isNotEmpty) bubbleWithPreview,
                ],
              )
            : bubbleWithPreview;

    final bubbleWithForwardTag = message.isForwarded
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedSent,
                      size: 11,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Forwarded',
                      style: TextStyle(
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
              bubble,
            ],
          )
        : bubble;

    final showSendingIcon = isMine && message.status == MessageStatus.sending;
    final showSeenLabel =
        isMine && isLatestMessage && message.status == MessageStatus.read;

    // Group chat sender label shown directly above received bubbles.
    final showSenderLabel = !isMine && senderDisplayName != null;
    final senderLabel = showSenderLabel
        ? Padding(
            padding: const EdgeInsets.only(left: 16 , bottom: 2),
            child: Text(
              senderDisplayName!,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 12.0,
                    fontWeight: FontWeight.normal,
                    color: isDark
                        ? FlexiyoColors.textDarkSecondary
                        : FlexiyoColors.textLightSecondary,
                  ),
            ),
          )
        : null;

    final bubbleWithSending = showSendingIcon
        ? Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              bubbleWithForwardTag,
              const SizedBox(width: 5),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedSend,
                  size: 14,
                  color: isDark ? Colors.white60 : Colors.black45,
                ),
              ),
            ],
          )
        : bubbleWithForwardTag;

    final rowChild = showSeenLabel
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              bubbleWithSending,
              if (seenBy != null && seenBy!.isNotEmpty)
                SeenByAvatarsRow(members: seenBy!)
              else
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    seenStatusLabel(message.readAt),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.grey[500],
                        ),
                  ),
                ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (senderLabel != null) senderLabel,
              bubbleWithSending,
            ],
          );

    return _BubbleRow(
      isMine: isMine,
      showAvatar: showAvatar,
      otherUsername: otherUsername,
      topPad: effectiveTopPad,
      bottomPad: effectiveBottomPad,
      isSelected: isSelected,
      onAvatarTap: onAvatarTap,
      swipeAnimation: swipeAnimation,
      swiping: swiping,
      timesReveal: timesReveal,
      timesLabel: _compactTime(message.createdAt),
      child: rowChild,
    );
  }

  Future<void> _saveReceivedCutoutSticker(
    BuildContext context,
    StickerCutoutRef stickerRef,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await LocalStickerStore.instance.recordCutoutRecent(stickerRef.id);
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Added to Recents'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not save sticker'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }
}

// Lays out a bubble in a row, optionally with avatar on the left for incoming messages.
class _BubbleRow extends StatelessWidget {
  const _BubbleRow({
    required this.isMine,
    required this.showAvatar,
    required this.otherUsername,
    required this.topPad,
    required this.bottomPad,
    required this.isSelected,
    this.onAvatarTap,
    this.swipeAnimation,
    this.swiping = false,
    this.timesReveal,
    this.timesLabel,
    required this.child,
  });

  final bool isMine;
  final bool showAvatar;
  final String otherUsername;
  final double topPad;
  final double bottomPad;
  final bool isSelected;
  final VoidCallback? onAvatarTap;
  final Animation<double>? swipeAnimation;
  final bool swiping;
  final Animation<double>? timesReveal;
  final String? timesLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Only the bubble slides during reply swipe so incoming avatars stay anchored.
    Widget bubble = child;
    final swipe = swipeAnimation;
    if (swipe != null) {
      bubble = AnimatedBuilder(
        animation: swipe,
        child: child,
        builder: (context, inner) {
          final t = swiping ? swipe.value : 0.0;
          return Transform.translate(
            offset: Offset((isMine ? -1 : 1) * t * kMessageSwipeMaxOffset, 0),
            child: inner,
          );
        },
      );
    }

    final row = Row(
      mainAxisAlignment:
          isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!isMine) ...[
          if (showAvatar)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: onAvatarTap,
                child: UserAvatar(username: otherUsername, radius: 14),
              ),
            )
          else
            const SizedBox(width: 34),
        ],
        bubble,
      ],
    );

    final reveal = timesReveal;
    final label = timesLabel;
    final rowContent = reveal == null || label == null
        ? row
        : AnimatedBuilder(
            animation: reveal,
            child: row,
            builder: (context, child) {
              final progress = reveal.value;
              return Stack(
                children: [
                  Transform.translate(
                    offset: Offset(-88 * progress, 0),
                    child: child,
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 8,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: progress,
                        child: Center(
                          child: Text(
                            label,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  fontSize: 12,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      color: isSelected ? cs.primaryContainer.withValues(alpha: 0.25) : null,
      padding: EdgeInsets.only(
        left: 8,
        right: isMine ? 4 : 8,
        top: topPad,
        bottom: bottomPad,
      ),
      child: rowContent,
    );
  }
}

// Compact "5:33 pm" label shown in the right side timestamp lane.
String _compactTime(DateTime when) {
  final local = when.toLocal();
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${local.hour < 12 ? 'am' : 'pm'}';
}

Size _klipyDisplaySize(KlipyGif gif) {
  final maxDim = gif.isSticker ? 160.0 : 240.0;
  final w = gif.width;
  final h = gif.height;
  if (w == null || h == null || w <= 0 || h <= 0) {
    return gif.isSticker ? const Size(160, 160) : const Size(220, 165);
  }
  if (w <= maxDim && h <= maxDim) {
    return Size(w, h);
  }
  final scale = math.min(maxDim / w, maxDim / h);
  return Size(w * scale, h * scale);
}

class _BubbleLongPressScale extends StatefulWidget {
  const _BubbleLongPressScale({required this.child});

  final Widget child;

  @override
  State<_BubbleLongPressScale> createState() => _BubbleLongPressScaleState();
}

class _BubbleLongPressScaleState extends State<_BubbleLongPressScale> {
  static const double _pressedScale = 0.94;
  Timer? _shrinkTimer;
  Timer? _normalizeTimer;
  double _scale = 1.0;

  @override
  void dispose() {
    _shrinkTimer?.cancel();
    _normalizeTimer?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent _) {
    _shrinkTimer?.cancel();
    _normalizeTimer?.cancel();
    _shrinkTimer = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      setState(() => _scale = _pressedScale);
      _normalizeTimer = Timer(const Duration(milliseconds: 420), () {
        if (mounted && _scale != 1.0) {
          setState(() => _scale = 1.0);
        }
      });
    });
  }

  void _normalize() {
    _shrinkTimer?.cancel();
    _normalizeTimer?.cancel();
    if (mounted && _scale != 1.0) {
      setState(() => _scale = 1.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: (_) => _normalize(),
      onPointerCancel: (_) => _normalize(),
      child: AnimatedScale(
        scale: _scale,
        duration: _scale < 1.0
            ? const Duration(milliseconds: 120)
            : const Duration(milliseconds: 220),
        curve: _scale < 1.0 ? Curves.easeOutCubic : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
