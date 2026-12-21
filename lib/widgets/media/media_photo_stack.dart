import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/screens/media/photo_stack_grid_screen.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class _CardPose {
  const _CardPose({
    required this.angleDeg,
    required this.dx,
    required this.dy,
  });

  final double angleDeg;
  final double dx;
  final double dy;
}

class MediaPhotoStack extends ConsumerStatefulWidget {
  const MediaPhotoStack({
    super.key,
    required this.messages,
    required this.isMine,
    this.chatGalleryMessages,
    this.onShare,
  });

  static const int maxPhotosPerTurn = 10;
  static const int maxVisibleCards = 4;

  final List<Message> messages;
  final bool isMine;
  final List<Message>? chatGalleryMessages;
  final VoidCallback? onShare;

  // Expands a single FYMEDIA_GROUP message into virtual per photo messages for stack and viewer rendering.
  static List<Message> expandGroupMessage(Message groupMessage) {
    final group = groupMessage.mediaGroupRef;
    if (group == null) return [groupMessage];
    return [
      for (var i = 0; i < group.items.length; i++)
        Message(
          id: '${groupMessage.id}_$i',
          chatId: groupMessage.chatId,
          senderId: groupMessage.senderId,
          senderDeviceId: groupMessage.senderDeviceId,
          messageType: groupMessage.messageType,
          version: groupMessage.version,
          createdAt: groupMessage.createdAt,
          status: groupMessage.status,
          decryptedText: group.items[i].toEnvelopeString(),
          encryptionVersion: groupMessage.encryptionVersion,
          replyToId: groupMessage.replyToId,
          readAt: groupMessage.readAt,
          effectId: groupMessage.effectId,
        ),
    ];
  }

  @override
  ConsumerState<MediaPhotoStack> createState() => _MediaPhotoStackState();
}

class _MediaPhotoStackState extends ConsumerState<MediaPhotoStack> {
  static const double _cardWidth = 148.0;
  static const double _minCardHeight = 104.0;
  static const double _maxCardHeight = 204.0;
  static const double _cornerRadius = 14.0;

  final Map<String, Uint8List> _loadedBytes = {};
  final Map<String, double> _aspectRatios = {};

  List<Message> get _visibleMessages {
    final count =
        math.min(widget.messages.length, MediaPhotoStack.maxVisibleCards);
    return widget.messages.sublist(0, count);
  }

  @override
  void initState() {
    super.initState();
    _primeVisibleMedia();
  }

  @override
  void didUpdateWidget(covariant MediaPhotoStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _primeVisibleMedia();
  }

  void _primeVisibleMedia() {
    final mediaService = ref.read(mediaServiceProvider);
    for (final msg in _visibleMessages) {
      final mediaRef = msg.mediaRef;
      if (mediaRef == null) continue;
      final mem = mediaService.getMemoryCachedBytes(mediaRef);
      if (mem != null && mem.isNotEmpty) {
        _loadedBytes[msg.id] = mem;
        if (!_aspectRatios.containsKey(msg.id)) {
          unawaited(_measureAspect(msg.id, mem));
        }
        continue;
      }
      if (mediaRef.id.startsWith('pending:')) continue;
      if (_loadedBytes.containsKey(msg.id)) continue;
      unawaited(_fetchBytes(msg.id, mediaRef));
    }
  }

  Future<void> _fetchBytes(String msgId, MediaRef mediaRef) async {
    final mediaService = ref.read(mediaServiceProvider);
    try {
      final bytes = await mediaService.fetchAndDecrypt(mediaRef);
      if (!mounted || bytes.isEmpty) return;
      setState(() => _loadedBytes[msgId] = bytes);
      unawaited(_measureAspect(msgId, bytes));
    } catch (_) {}
  }

  Future<void> _measureAspect(String msgId, Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width.toDouble();
      final h = frame.image.height.toDouble();
      frame.image.dispose();
      codec.dispose();
      if (w <= 0 || h <= 0 || !mounted) return;
      final ratio = h / w;
      if (_aspectRatios[msgId] != ratio) {
        setState(() => _aspectRatios[msgId] = ratio);
      }
    } catch (_) {}
  }

  double _resolvedCardHeight() {
    double maxHeight = _minCardHeight;
    for (final msg in _visibleMessages) {
      final ratio = _aspectRatios[msg.id];
      final h = ratio != null ? (_cardWidth * ratio) : 132.0;
      if (h > maxHeight) maxHeight = h;
    }
    return maxHeight.clamp(_minCardHeight, _maxCardHeight);
  }

  List<_CardPose> _posesForCount(int count) {
    if (count == 2) {
      return const [
        _CardPose(angleDeg: 4.0, dx: 8, dy: 5),
        _CardPose(angleDeg: -5.0, dx: -12, dy: -6),
      ];
    }
    if (count == 3) {
      return const [
        _CardPose(angleDeg: 4.0, dx: 8, dy: 8),
        _CardPose(angleDeg: -4.0, dx: -14, dy: -3),
        _CardPose(angleDeg: 5.5, dx: 14, dy: -10),
      ];
    }
    return const [
      _CardPose(angleDeg: 3.0, dx: 6, dy: 6),
      _CardPose(angleDeg: -4.0, dx: -14, dy: -2),
      _CardPose(angleDeg: 5.0, dx: 14, dy: -6),
      _CardPose(angleDeg: -6.0, dx: -5, dy: -12),
    ];
  }

  void _openGrid() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PhotoStackGridScreen(
          messages: widget.messages,
          chatGalleryMessages: widget.chatGalleryMessages,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visible = _visibleMessages;
    final poses = _posesForCount(visible.length);
    final cardHeight = _resolvedCardHeight();
    final total = widget.messages.length;
    final label =
        widget.isMine ? 'You sent $total photos' : 'Sent $total photos';
    final isSending = widget.isMine &&
        widget.messages.any((m) => m.status == MessageStatus.sending);
    final hasFailed = widget.isMine &&
        !isSending &&
        widget.messages.any((m) => m.status == MessageStatus.failed);

    final stackWidget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openGrid,
      child: SizedBox(
        width: _cardWidth + 34,
        height: cardHeight + 28,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            for (var i = visible.length - 1; i >= 0; i--)
              _StackedPhotoCard(
                message: visible[i],
                bytes: _loadedBytes[visible[i].id],
                width: _cardWidth,
                height: cardHeight,
                cornerRadius: _cornerRadius,
                pose: poses[i],
                surfaceColor: cs.surfaceContainerHighest,
                onTap: _openGrid,
              ),
          ],
        ),
      ),
    );

    final shareButton = widget.onShare == null
        ? null
        : Material(
            color: cs.surfaceContainerHighest,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onShare,
              child: SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedSent,
                    size: 17,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
          );

    return Align(
      alignment: widget.isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          crossAxisAlignment:
              widget.isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isSending)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, right: 4, left: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    if (hasFailed) ...[
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.error_outline,
                        size: 13,
                        color: Colors.redAccent,
                      ),
                    ],
                  ],
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.isMine && shareButton != null) ...[
                  shareButton,
                  const SizedBox(width: 10),
                ],
                stackWidget,
                if (!widget.isMine && shareButton != null) ...[
                  const SizedBox(width: 10),
                  shareButton,
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StackedPhotoCard extends StatelessWidget {
  const _StackedPhotoCard({
    required this.message,
    required this.bytes,
    required this.width,
    required this.height,
    required this.cornerRadius,
    required this.pose,
    required this.surfaceColor,
    required this.onTap,
  });

  final Message message;
  final Uint8List? bytes;
  final double width;
  final double height;
  final double cornerRadius;
  final _CardPose pose;
  final Color surfaceColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radians = pose.angleDeg * math.pi / 180.0;
    return Transform.translate(
      offset: Offset(pose.dx, pose.dy),
      child: Transform.rotate(
        angle: radians,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(cornerRadius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(cornerRadius),
              child: bytes != null
                  ? Image.memory(
                      bytes!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  : Center(
                      child: Icon(
                        Icons.photo_outlined,
                        color: Colors.white.withValues(alpha: 0.5),
                        size: 28,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
