import 'dart:async';

import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/core/image_picker/platform_image_picker.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/screens/media/camera_screen.dart';
import 'package:flexiyo/screens/conversation/scroll_metrics.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/chat/date_separator.dart';
import 'package:flexiyo/widgets/chat/emoji_reactions_drawer.dart';
import 'package:flexiyo/widgets/chat/message_context_overlay.dart';
import 'package:flexiyo/widgets/media/klipy_gif_picker_sheet.dart';
import 'package:flexiyo/widgets/media/media_gallery_sheet.dart';
import 'package:flexiyo/widgets/chat/message_bubble.dart';
import 'package:flexiyo/widgets/chat/message_effects.dart';
import 'package:flexiyo/widgets/chat/new_messages_indicator.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/chat/typing_indicator.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/media/voice_recorder_bar.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.chatId,
    this.isMessageRequest = false,
    this.browseMode,
    this.embeddedInSplitPane = false,
  });

  final String chatId;
  final bool isMessageRequest;
  final String? browseMode;
  final bool embeddedInSplitPane;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with SingleTickerProviderStateMixin {
  final _messageController = TextEditingController();
  final _composerFocus = FocusNode();
  final _scrollController = ScrollController();
  final GlobalKey _messagesAreaKey = GlobalKey();
  bool _atBottom = true;
  bool _recordingVoice = false;
  bool _showMediaDrawer = false;
  bool _mediaDrawerExpanded = false;
  final Set<String> _inFlightStickerIds = <String>{};
  String? _selectedEffectId;
  final Set<String> _unseenMessageIds = <String>{};
  bool _loadingOlderFromTop = false;
  bool _userScrolled = false;
  bool _initialScrollDone = false;
  bool _cancelAutoScroll = false;
  String? _targetReplyMessageId;
  final Map<String, GlobalKey> _messageKeys = {};
  final GlobalKey _centerKey = GlobalKey();
  String? _anchorMessageId;
  late final ChatsNotifier _chatsNotifier;

  /// Distance (logical px) a bubble slides at full swipe travel.
  static const double _swipeMax = kMessageSwipeMaxOffset;

  /// Fraction of the swipe travel that arms the reply action.
  static const double _swipeReplyThreshold = 0.6;

  /// 0 = at rest (icon hidden), 1 = fully swiped. Only the message under the
  /// finger moves; the reply icon fades in on the edge the bubble slides
  /// away from, and everything springs back on release.
  late final AnimationController _swipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  /// Message currently under a swipe gesture.
  String? _swipingId;

  /// Distance (logical px) of right-to-left travel that fully reveals every
  /// timestamp while a message is held.
  static const double _timesRevealDistance = 72;

  /// 0 = timestamps hidden, 1 = fully revealed. Driven by holding a message
  /// and sliding right-to-left; it clamps and springs back on release.
  late final AnimationController _timesReveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  /// Accumulated horizontal travel of an in-progress background peek drag.
  double _timesDragDx = 0;

  @override
  void initState() {
    super.initState();
    _chatsNotifier = ref.read(chatsProvider.notifier);
    _scrollController.addListener(_onScroll);
    _composerFocus.addListener(_onComposerFocusChanged);
    ref.listenManual<AuthState>(authProvider, (prev, next) {
      if ((!(prev?.isInitialized ?? false) && next.isInitialized) ||
          prev?.activeProfile?.id != next.activeProfile?.id) {
        unawaited(_initChat());
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initChat();
    });
  }

  void _onComposerFocusChanged() {
    if (_composerFocus.hasFocus && _showMediaDrawer && mounted) {
      setState(() => _showMediaDrawer = false);
    }
  }

  /// Runs on drag start. Horizontal bars only count travel since this frame.
  void _onTimesDragStart(DragStartDetails details) {
    _timesDragDx = 0;
    _timesReveal.stop();
    _timesReveal.value = 0;
  }

  void _onTimesDragUpdate(DragUpdateDetails details) {
    _timesDragDx += details.delta.dx;
    _timesReveal.value =
        (-_timesDragDx / _timesRevealDistance).clamp(0.0, 1.0).toDouble();
  }

  void _onMessageSwipeStart(String messageId) {
    if (_swipingId != null) return; // One swipe at a time.
    setState(() => _swipingId = messageId);
  }

  void _onMessageSwipeUpdate(
    DragUpdateDetails details,
    String messageId,
    bool isMine,
  ) {
    if (_swipingId != messageId) return;
    // Own messages slide right-to-left; incoming messages slide left-to-right.
    final delta = isMine ? -details.delta.dx : details.delta.dx;
    if (delta <= 0) return;
    _swipe.value =
        (_swipe.value + delta / _swipeMax).clamp(0.0, 1.0).toDouble();
  }

  /// Pulls the keyboard up so a fresh reply only needs typing.
  void _focusComposer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _composerFocus.requestFocus();
    });
  }

  void _onMessageSwipeEnd(String messageId) {
    final id = _swipingId;
    if (id == null || id != messageId) return;

    if (_swipe.value >= _swipeReplyThreshold) {
      Message? target;
      final messages =
          ref.read(chatProvider(widget.chatId)).messages;
      for (final message in messages) {
        if (message.id == id) {
          target = message;
          break;
        }
      }
      if (target != null) {
        HapticFeedback.mediumImpact();
        ref
            .read(chatProvider(widget.chatId).notifier)
            .setReplyTo(target);
        _focusComposer();
      }
    }

    if (_swipe.value == 0) {
      setState(() => _swipingId = null);
      return;
    }
    final spring = _swipe.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
    spring.whenCompleteOrCancel(() {
      if (mounted && _swipingId == id) {
        setState(() => _swipingId = null);
      }
    });
  }

  /// Hides the timestamp gutter again; called on every release.
  void _springBackTimes() {
    if (_timesReveal.value == 0) return;
    _timesReveal.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  /// Reply arrow that fades in on the edge a bubble slides away from;
  /// brightens once the swipe has travelled far enough to arm the reply.
  Widget _replySwipeIcon(BuildContext context, double t) {
    final cs = Theme.of(context).colorScheme;
    return Transform.scale(
      scale: 0.75 + 0.25 * t,
      child: HugeIcon(
        icon: HugeIcons.strokeRoundedReply,
        size: 20,
        color: t >= _swipeReplyThreshold ? cs.onSurface : cs.onSurfaceVariant,
      ),
    );
  }

  Future<void> _initChat() async {
    unawaited(ref.read(chatProvider(widget.chatId).notifier).initialize());
  }

  void _revealAtBottomIfNeeded(List<Message> messages) {
    if (_initialScrollDone || messages.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _initialScrollDone) return;
      if (!_userScrolled && _scrollController.hasClients) {
        final pos = _scrollController.position;
        if (pos.hasContentDimensions) {
          pos.jumpTo(pos.maxScrollExtent);
        }
      }
      setState(() => _initialScrollDone = true);
    });
  }

  void _cancelReplyAutoScroll() {
    if (_targetReplyMessageId != null || !_cancelAutoScroll) {
      _cancelAutoScroll = true;
      _targetReplyMessageId = null;
    }
  }

  Future<void> _scrollToParentReply(String parentId) async {
    _cancelAutoScroll = false;
    _targetReplyMessageId = parentId;

    while (mounted && !_cancelAutoScroll && _targetReplyMessageId == parentId) {
      final state = ref.read(chatProvider(widget.chatId));
      final exists = state.messages.any((m) => m.id == parentId);
      final keyCtx = _messageKeys[parentId]?.currentContext;

      if (keyCtx != null && keyCtx.mounted) {
        await Scrollable.ensureVisible(
          keyCtx,
          duration: const Duration(milliseconds: 280),
          alignment: 0.35,
          curve: Curves.easeOutCubic,
        );
        break;
      }

      if (!_scrollController.hasClients) break;
      final pos = _scrollController.position;

      if (exists) {
        // Parent is loaded offscreen above; scroll upward toward it until built.
        if (pos.pixels <= pos.minScrollExtent + 1) break;
        final next = (pos.pixels - 380).clamp(pos.minScrollExtent, pos.maxScrollExtent);
        await _scrollController.animateTo(
          next,
          duration: const Duration(milliseconds: 140),
          curve: Curves.linear,
        );
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      if (!state.hasMoreMessages) break;

      if (pos.pixels > pos.minScrollExtent + 24) {
        await _scrollController.animateTo(
          pos.minScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
        if (!mounted || _cancelAutoScroll) break;
      }
      await _loadOlderMessagesPreservingPosition();
      await WidgetsBinding.instance.endOfFrame;
    }

    if (_targetReplyMessageId == parentId) {
      _targetReplyMessageId = null;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final nowAtBottom = isAtBottom(
      pixels: pos.pixels,
      maxScrollExtent: pos.maxScrollExtent,
    );
    if (_atBottom != nowAtBottom) {
      setState(() {
        _atBottom = nowAtBottom;
        if (nowAtBottom) _unseenMessageIds.clear();
      });
      if (nowAtBottom) {
        unawaited(
          ref
              .read(chatProvider(widget.chatId).notifier)
              .markLatestMessagesRead(),
        );
      }
    }

    // Only load older messages when the user actively scrolls upward (or auto-scrolling to a parent reply).
    final scrollingUp = pos.userScrollDirection == ScrollDirection.forward ||
        _targetReplyMessageId != null;
    if ((pos.maxScrollExtent - pos.minScrollExtent) > 0 &&
        scrollingUp &&
        shouldLoadOlder(
          pixels: pos.pixels,
          minScrollExtent: pos.minScrollExtent,
        ) &&
        !_loadingOlderFromTop) {
      unawaited(_loadOlderMessagesPreservingPosition());
    }
  }

  bool _onScrollMetricsChanged(ScrollMetricsNotification notification) {
    if (!_atBottom ||
        _userScrolled ||
        _targetReplyMessageId != null ||
        !_scrollController.hasClients) {
      return false;
    }
    final position = _scrollController.position;
    if (position.userScrollDirection != ScrollDirection.idle) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_atBottom ||
          _userScrolled ||
          _targetReplyMessageId != null ||
          !_scrollController.hasClients) {
        return;
      }
      if (position.userScrollDirection != ScrollDirection.idle) return;
      if (position.hasContentDimensions &&
          (position.pixels - position.maxScrollExtent).abs() > 1) {
        position.jumpTo(position.maxScrollExtent);
      }
    });
    return false;
  }

  Future<void> _loadOlderMessagesPreservingPosition() async {
    if (_loadingOlderFromTop || !_scrollController.hasClients) return;
    final pageState = ref.read(chatProvider(widget.chatId));
    if (!pageState.hasMoreMessages ||
        pageState.isLoadingOlderMessages ||
        pageState.messages.isEmpty) {
      return;
    }

    _loadingOlderFromTop = true;
    try {
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .loadOlderMessages();
    } finally {
      _loadingOlderFromTop = false;
    }
  }

  void _scrollToBottom({bool animate = true}) {
    unawaited(_scrollToLatest(animate: animate));
  }

  Future<void> _scrollToLatest({required bool animate}) async {
    _cancelReplyAutoScroll();
    _userScrolled = false;
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (!_scrollController.hasClients || _cancelAutoScroll) return;

    final firstTarget = _scrollController.position.maxScrollExtent;
    if (animate && _scrollController.position.pixels != firstTarget) {
      await _scrollController.animateTo(
        firstTarget,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    } else {
      _scrollController.jumpTo(firstTarget);
    }

    await WidgetsBinding.instance.endOfFrame;
    if (!_scrollController.hasClients || _cancelAutoScroll) return;
    final settledTarget = _scrollController.position.maxScrollExtent;
    if ((_scrollController.position.pixels - settledTarget).abs() > 1) {
      _scrollController.jumpTo(settledTarget);
    }

    if (mounted) {
      setState(() {
        _atBottom = true;
        _unseenMessageIds.clear();
      });
      final notifier =
          ref.read(chatProvider(widget.chatId).notifier);
      notifier.resetNewIncomingMessages();
      await notifier.markLatestMessagesRead();
    }
  }

  @override
  void dispose() {
    BackDismissRegistry.instance.unregister(this);
    _chatsNotifier.clearActiveChat(widget.chatId);
    _messageController.dispose();
    _composerFocus.dispose();
    _scrollController.dispose();
    _swipe.dispose();
    _timesReveal.dispose();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final rawText = _messageController.text;
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return;

    final state = ref.read(chatProvider(widget.chatId));
    if (state.editDraft != null) {
      final originalText = state.editDraft!.message.decryptedText ?? '';
      if (rawText == originalText) return;
      _messageController.clear();
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .editMessage(state.editDraft!.message.id, rawText);
    } else {
      final effectId = _selectedEffectId;
      _messageController.clear();
      if (effectId != null) {
        setState(() => _selectedEffectId = null);
      }
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .sendMessage(trimmed, effectId: effectId);
      _scrollToBottom();
    }
  }

  bool _requireVerifiedEmail(String featureLabel) {
    final user = ref.read(authProvider).user;
    if (user != null && user.emailVerified) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Verify your email from Settings > Account to use $featureLabel.',
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Verify',
          onPressed: () => context.push('/settings/verify-email'),
        ),
      ),
    );
    return false;
  }

  void _toggleMediaDrawer() {
    if (!_requireVerifiedEmail('Stickers & GIFs')) return;
    if (_composerFocus.hasFocus) {
      _composerFocus.unfocus();
    }
    setState(() => _showMediaDrawer = !_showMediaDrawer);
  }

  Future<void> _handleMediaDrawerPick(KlipyPickerResult picked) async {
    final user = ref.read(authProvider).user;
    if (user == null) return;
    switch (picked) {
      case KlipyPickerGifResult(:final gif, :final query):
        final service = KlipyService();
        unawaited(service.trackShare(
          userId: user.id,
          slug: gif.slug,
          query: query,
          isSticker: gif.isSticker,
        ));
        await ref
            .read(chatProvider(widget.chatId).notifier)
            .sendMessage(
              gif.toMessagePayload(),
              declaredType: 'gif',
            );
        _scrollToBottom();
      case KlipyPickerCutoutBytesResult(:final pngBytes):
        final dedupeKey =
            '${pngBytes.length}:${pngBytes.take(64).fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff)}';
        if (!_inFlightStickerIds.add(dedupeKey)) return;
        if (_showMediaDrawer) {
          setState(() => _showMediaDrawer = false);
        }
        try {
          final uploaded = await StickerCutoutService.instance.uploadCutout(
            pngBytes,
            dedupeKey: dedupeKey,
          );
          unawaited(
            LocalStickerStore.instance.recordCutoutRecent(uploaded.ref.id),
          );
          if (!mounted) return;
          await ref
              .read(chatProvider(widget.chatId).notifier)
              .sendMessage(
                uploaded.ref.toMessagePayload(),
                declaredType: 'sticker',
              );
          _scrollToBottom();
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$e')),
          );
        } finally {
          _inFlightStickerIds.remove(dedupeKey);
        }
      case KlipyPickerCutoutRefResult(:final cutout):
        if (!_inFlightStickerIds.add(cutout.id)) return;
        if (_showMediaDrawer) {
          setState(() => _showMediaDrawer = false);
        }
        try {
          await ref
              .read(chatProvider(widget.chatId).notifier)
              .sendMessage(
                cutout.toMessagePayload(),
                declaredType: 'sticker',
              );
          _scrollToBottom();
        } finally {
          _inFlightStickerIds.remove(cutout.id);
        }
      case KlipyPickerMusicResult(:final track):
        await ref
            .read(chatProvider(widget.chatId).notifier)
            .sendMessage(
              track.toMessagePayload(),
              declaredType: 'music',
            );
        _scrollToBottom();
    }
  }

  Future<void> _openEffectsPicker() async {
    if (!_requireVerifiedEmail('message effects')) return;
    final picked = await MessageEffectsPickerSheet.show(
      context,
      previewText: _messageController.text,
      selectedEffectId: _selectedEffectId,
    );
    if (!mounted || picked == null) return;
    setState(() {
      _selectedEffectId = picked.isEmpty ? null : picked;
    });
  }

  Future<void> _openCamera() async {
    if (!_requireVerifiedEmail('media')) return;
    final conv =
        ref.read(chatProvider(widget.chatId)).chat;
    // Web uses file input capture to avoid repeated camera permission prompts.
    if (kIsWeb) {
      final bytes = await pickImageBytes(fromCamera: true);
      if (bytes == null || !mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CameraScreen(
            chatId: widget.chatId,
            initialImage: bytes,
            otherUsername: conv?.otherUsername,
          ),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          chatId: widget.chatId,
          otherUsername: conv?.otherUsername,
        ),
      ),
    );
  }

  Future<void> _openGallery() async {
    if (!_requireVerifiedEmail('media')) return;
    final result = await showMediaGallerySheet(context);
    if (result == null || !mounted) return;

    // Send keeps the picker flow; Edit opens preview for cropping or drawing.
    if (!result.edit) {
      await _sendMediaEnvelope(result.bytes, MediaKind.image);
      return;
    }

    final conv =
        ref.read(chatProvider(widget.chatId)).chat;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          chatId: widget.chatId,
          initialImage: result.bytes,
          otherUsername: conv?.otherUsername,
        ),
      ),
    );
  }

  Future<void> _sendMediaEnvelope(
    Uint8List bytes,
    MediaKind kind, {
    ViewPolicy policy = ViewPolicy.unlimited,
    int? durationMs,
    String? mimeType,
  }) async {
    try {
      final service = ref.read(mediaServiceProvider);
      final mediaRef = await service.encryptAndUpload(
        bytes: bytes,
        chatId: widget.chatId,
        kind: kind,
        policy: policy,
        durationMs: durationMs,
        mimeType: mimeType,
      );
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .sendMessage(mediaRef.toEnvelopeString());
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send media: $e')),
        );
      }
    }
  }

  Future<void> _respondToRequest({required bool accept}) async {
    try {
      await ref.read(apiServiceProvider).respondToMessageRequest(
            widget.chatId,
            accept: accept,
          );
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .updateRequestStatus(accept ? 'accepted' : 'rejected');
      if (accept) {
        await ref.read(chatsProvider.notifier).load(forceRefresh: true);
      }
      if (!mounted) return;
      context.go(accept ? '/chats/${widget.chatId}' : '/chats');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update request: $error')),
      );
    }
  }

  void _onUserTyping() {
    ref
        .read(chatProvider(widget.chatId).notifier)
        .onUserTyping();
  }

  void _showContextMenu(
    BuildContext context,
    Message message,
    Offset tapPosition,
  ) {
    final myProfileId = ref.read(authProvider).activeProfileId ?? '';
    final isMine = message.senderId == myProfileId;
    final notifier =
        ref.read(chatProvider(widget.chatId).notifier);
    final areaBounds =
        flexiyoContextMenuBoundsOf(_messagesAreaKey.currentContext) ??
            (Offset.zero & MediaQuery.sizeOf(context));
    final rawBubbleRect =
        flexiyoContextMenuBoundsOf(_messageKeys[message.id]?.currentContext) ??
            Rect.fromCenter(center: tapPosition, width: 160, height: 48);
    final bubbleRect = isMine
        ? rawBubbleRect
        : Rect.fromLTRB(
            rawBubbleRect.left + 38,
            rawBubbleRect.top,
            rawBubbleRect.right,
            rawBubbleRect.bottom,
          );

    MessageContextOverlay.show(
      context,
      isMine: isMine,
      message: message,
      currentReaction: message.reactionMap[myProfileId],
      bubbleRect: bubbleRect,
      messagesAreaBounds: areaBounds,
      onReply: () {
        notifier.setReplyTo(message);
        _focusComposer();
      },
      onEdit: isMine &&
              message.isEditEligible &&
              !message.isUnsent &&
              !message.isMedia &&
              !message.isGifOrSticker &&
              message.linkRef == null
          ? () {
              notifier.startEdit(message);
              final text = message.decryptedText ?? '';
              _messageController.text = text;
              _messageController.selection = TextSelection.fromPosition(
                TextPosition(offset: text.length),
              );
              _focusComposer();
            }
          : null,
      onCopy: message.copyableText == null
          ? null
          : () {
              final text = message.copyableText!;
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Copied to clipboard'),
                  duration: Duration(seconds: 1),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
      onPin: () {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pinned message')),
        );
      },
      onUnsend: isMine ? () => notifier.unsendMessage(message.id) : null,
      onDeleteForMe: () => notifier.deleteForMe(message.id),
      onReact: (emoji) => notifier.reactToMessage(message.id, emoji),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Re-initialize if auth finishes loading after direct /chats/:id navigation on Web.
    ref.listen<String?>(
      authProvider.select((a) => a.activeProfileId ?? a.user?.id),
      (prev, next) {
        if (next != null && next.isNotEmpty && next != prev) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _initChat();
          });
        }
      },
    );

    final chatState =
        ref.watch(chatProvider(widget.chatId));
    final authState = ref.watch(authProvider);
    final myProfileId = authState.activeProfileId ?? '';
    final colorScheme = Theme.of(context).colorScheme;

    ref.listen<List<Message>>(
      chatProvider(widget.chatId).select((s) => s.messages),
      (previous, next) {
        if (previous == null || next.length <= previous.length) return;
        final previousIds = previous.map((message) => message.id).toSet();
        final previousLatest = previous.isEmpty ? null : previous.last;
        final incoming = next.where((message) {
          if (previousIds.contains(message.id) ||
              message.senderId == myProfileId) {
            return false;
          }
          if (previousLatest == null) return false;
          final order = message.createdAt.compareTo(previousLatest.createdAt);
          return order > 0 ||
              (order == 0 && message.id.compareTo(previousLatest.id) > 0);
        }).toList();

        if (incoming.isEmpty) return;
        if (_atBottom) {
          _scrollToBottom();
        } else if (mounted) {
          setState(() {
            _unseenMessageIds.addAll(incoming.map((message) => message.id));
          });
        }
      },
    );

    final conv = chatState.chat;
    final messages = chatState.messages
        .where((m) => !m.isLocallyDeleted && !m.isExpired && !m.isUnsent)
        .toList();
    _revealAtBottomIfNeeded(messages);

    if (messages.isNotEmpty &&
        (_anchorMessageId == null ||
            !messages.any((m) => m.id == _anchorMessageId))) {
      _anchorMessageId = messages.first.id;
    }
    final anchorIdx = _anchorMessageId == null
        ? 0
        : messages.indexWhere((m) => m.id == _anchorMessageId);
    final safeAnchor = anchorIdx < 0 ? 0 : anchorIdx;
    final olderCount = safeAnchor;
    final newerCount = messages.length - safeAnchor;

    final showFirstMessagePrompt =
        messages.isEmpty &&
        !chatState.isLoading &&
        conv != null &&
        widget.browseMode == null &&
        !widget.isMessageRequest &&
        (conv.requestStatus == 'accepted' || conv.requestStatus.isEmpty) &&
        !chatState.isSelectionMode &&
        !_recordingVoice;

    
    final replyTo = chatState.replyTo;
    final replyToTitle = replyTo == null
        ? null
        : replyTo.senderId == myProfileId
            ? 'Replying to yourself'
            : 'Replying to ${conv?.otherUsername ?? ''}';

    final showDrawerOrSelection = _showMediaDrawer || chatState.isSelectionMode;
    if (showDrawerOrSelection) {
      BackDismissRegistry.instance.register(this, () {
        if (!mounted) return;
        if (_showMediaDrawer) {
          setState(() {
            _showMediaDrawer = false;
            _mediaDrawerExpanded = false;
          });
          return;
        }
        if (ref.read(chatProvider(widget.chatId)).isSelectionMode) {
          ref.read(chatProvider(widget.chatId).notifier).exitSelectionMode();
        }
      });
    } else {
      BackDismissRegistry.instance.unregister(this);
    }

    return Stack(
      children: [
        Scaffold(
      resizeToAvoidBottomInset: !_showMediaDrawer,
      backgroundColor: colorScheme.surface,
      appBar: _buildAppBar(context, chatState, colorScheme),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              key: _messagesAreaKey,
              child: Stack(
                children: [
                  if (chatState.isLoading && messages.isEmpty)
                    const Center(
                      child: FlexiyoSpinner(size: 28),
                    )
                  else if (chatState.error != null && messages.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              chatState.error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: colorScheme.onSurfaceVariant),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonal(
                              onPressed: _initChat,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (showFirstMessagePrompt)
                    Positioned(
                      top: 20,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: _FirstMessageState(
                          otherUsername: conv.otherUsername,
                        ),
                      ),
                    ),
                  GestureDetector(
                    onTap: () {
                      if (chatState.isSelectionMode) {
                        ref
                            .read(chatProvider(widget.chatId)
                                .notifier)
                            .exitSelectionMode();
                      }
                    },
                    // Horizontal drag reveals message timestamps in the right lane.
                    onHorizontalDragStart: _onTimesDragStart,
                    onHorizontalDragUpdate: _onTimesDragUpdate,
                    onHorizontalDragEnd: (_) => _springBackTimes(),
                    onHorizontalDragCancel: _springBackTimes,
                    child: Listener(
                      onPointerDown: (_) => _cancelReplyAutoScroll(),
                      child: NotificationListener<UserScrollNotification>(
                        onNotification: (n) {
                          if (n.direction != ScrollDirection.idle) {
                            _userScrolled = true;
                            _cancelReplyAutoScroll();
                          }
                          return false;
                        },
                        child: NotificationListener<ScrollMetricsNotification>(
                          onNotification: _onScrollMetricsChanged,
                          child: Opacity(
                            opacity: (_initialScrollDone || messages.isEmpty)
                                ? 1.0
                                : 0.0,
                            child: Builder(
                              builder: (context) {
                                Widget buildMessageAt(int msgIndex) {

                        final message = messages[msgIndex];
                        final isMine = message.senderId == myProfileId;

                        final prev =
                            msgIndex > 0 ? messages[msgIndex - 1] : null;
                        final next = msgIndex < messages.length - 1
                            ? messages[msgIndex + 1]
                            : null;

                        final sameAsPrev = prev?.senderId == message.senderId &&
                            message.createdAt
                                    .difference(prev!.createdAt)
                                    .inMinutes <
                                3;
                        final sameAsNext = next?.senderId == message.senderId &&
                            next!.createdAt
                                    .difference(message.createdAt)
                                    .inMinutes <
                                3;

                        final isFirst = !sameAsPrev;
                        final isLast = !sameAsNext;

                        final showSeparator = prev == null ||
                            !_isSameDay(prev.createdAt, message.createdAt);

                        Message? replyToMsg;
                        if (message.replyToId != null) {
                          try {
                            replyToMsg = messages.firstWhere(
                              (m) => m.id == message.replyToId,
                            );
                          } catch (_) {}
                        }

                        final isSelected = chatState.selectedMessageIds
                            .contains(message.id);

                        final swipeEnabled = !chatState.isSelectionMode;
                        final keepAlive = message.isSpecialMessage ||
                            (message.decryptedText != null &&
                                LinkPreviewService.extractLinks(
                                        message.decryptedText!)
                                    .isNotEmpty);

                        return _KeepAliveSlot(
                          keepAlive: keepAlive,
                          child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showSeparator)
                              DateSeparator(date: message.createdAt),
                            // Swipe inward to arm reply; hold and drag left to peek timestamps.
                            GestureDetector(
                              behavior: chatState.isSelectionMode
                                  ? HitTestBehavior.opaque
                                  : HitTestBehavior.deferToChild,
                              onHorizontalDragStart: swipeEnabled
                                  ? (_) => _onMessageSwipeStart(message.id)
                                  : null,
                              onHorizontalDragUpdate: swipeEnabled
                                  ? (details) => _onMessageSwipeUpdate(
                                        details,
                                        message.id,
                                        isMine,
                                      )
                                  : null,
                              onHorizontalDragEnd: swipeEnabled
                                  ? (_) => _onMessageSwipeEnd(message.id)
                                  : null,
                              onHorizontalDragCancel: swipeEnabled
                                  ? () => _onMessageSwipeEnd(message.id)
                                  : null,
                              onLongPressStart: (details) {
                                if (chatState.isSelectionMode) {
                                  ref
                                      .read(chatProvider(
                                              widget.chatId)
                                          .notifier)
                                      .toggleSelection(message.id);
                                } else {
                                  _showContextMenu(
                                    context,
                                    message,
                                    details.globalPosition,
                                  );
                                }
                              },
                              child: AnimatedBuilder(
                                animation: _swipe,
                                child: MessageBubble(
                                  key: _messageKeys.putIfAbsent(
                                    message.id,
                                    () => GlobalKey(),
                                  ),
                                  message: message,
                                  isMine: isMine,
                                  isFirst: isFirst,
                                  isLast: isLast,
                                  showAvatar: !isMine && isLast,
                                  otherUsername: conv?.otherUsername ?? '',
                                  isSelected: isSelected,
                                  onAvatarTap: (!isMine && conv != null)
                                      ? () => context
                                          .push('/${conv.otherUsername}')
                                      : null,
                                  replyToMessage: replyToMsg,
                                  onReplyTap: message.replyToId != null
                                      ? () => unawaited(
                                          _scrollToParentReply(message.replyToId!))
                                      : null,
                                  onReactionTap: message.reactionMap.isNotEmpty
                                      ? () {
                                          final currentReaction =
                                              message.reactionMap[myProfileId];
                                          ReactionsDetailSheet.show(
                                            context,
                                            reactionMap: message.reactionMap,
                                            otherProfileId:
                                                conv?.otherProfileId ?? '',
                                            otherUsername:
                                                conv?.otherUsername ?? '',
                                            onRemoveOwnReaction: () {
                                              if (currentReaction != null) {
                                                ref
                                                    .read(chatProvider(
                                                            widget
                                                                .chatId)
                                                        .notifier)
                                                    .reactToMessage(
                                                      message.id,
                                                      currentReaction,
                                                    );
                                              }
                                            },
                                          );
                                        }
                                      : null,
                                  swipeAnimation: swipeEnabled ? _swipe : null,
                                  swiping: _swipingId == message.id,
                                  timesReveal: _timesReveal,
                                  onTap: chatState.isSelectionMode
                                      ? () => ref
                                          .read(chatProvider(
                                                  widget.chatId)
                                              .notifier)
                                          .toggleSelection(message.id)
                                      : (message.status ==
                                                  MessageStatus.failed &&
                                              isMine
                                          ? () => ref
                                              .read(chatProvider(
                                                      widget.chatId)
                                                  .notifier)
                                              .retryFailedMessage(message.id)
                                          : null),
                                ),
                                builder: (context, child) {
                                  final t = _swipingId == message.id
                                      ? _swipe.value
                                      : 0.0;
                                  return Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      // Reply affordance fades in behind the swiped bubble.
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: Align(
                                            alignment: isMine
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                            child: Opacity(
                                              opacity: t,
                                              child: Padding(
                                                padding: EdgeInsets.only(
                                                  left: isMine ? 0 : 44,
                                                  right: isMine ? 12 : 0,
                                                ),
                                                child: _replySwipeIcon(
                                                  context,
                                                  t,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Bubble slides inside MessageBubble so incoming avatars stay anchored.
                                      child!,
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                        );
                                }
                                return CustomScrollView(
                                  controller: _scrollController,
                                  center: _centerKey,
                                  dragStartBehavior: DragStartBehavior.down,
                                  scrollCacheExtent:
                                      ScrollCacheExtent.pixels(600),
                                  slivers: [
                                    if (chatState.isLoadingOlderMessages)
                                      const SliverToBoxAdapter(
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                              vertical: 20),
                                          child: Center(
                                            child: FlexiyoSpinner(size: 26),
                                          ),
                                        ),
                                      ),
                                    if (olderCount > 0)
                                      SliverPadding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        sliver: SliverList.builder(
                                          itemCount: olderCount,
                                          itemBuilder: (context, index) =>
                                              buildMessageAt(
                                                  olderCount - 1 - index),
                                        ),
                                      ),
                                    SliverPadding(
                                      key: _centerKey,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 8),
                                      sliver: SliverList.builder(
                                        itemCount: newerCount +
                                            (chatState.isTyping ? 1 : 0),
                                        itemBuilder: (context, index) {
                                          if (chatState.isTyping &&
                                              index == newerCount) {
                                            return const Padding(
                                              padding:
                                                  EdgeInsets.only(bottom: 8),
                                              child: TypingIndicator(),
                                            );
                                          }
                                          return buildMessageAt(
                                              safeAnchor + index);
                                        },
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                    ),
                    ),
                    ),
                    ),
                  ),
                  if (_unseenMessageIds.isNotEmpty && conv != null)
                    Positioned(
                      bottom: 8,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: NewMessagesIndicator(
                          username: conv.otherUsername,
                          count: _unseenMessageIds.length,
                          onTap: _scrollToBottom,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (widget.browseMode != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                if (_showMediaDrawer) {
                  setState(() => _showMediaDrawer = false);
                  return;
                }
                context.pop();
              },
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          final notifier = ref.read(chatsProvider.notifier);
                          if (widget.browseMode == 'restricted') {
                            await notifier.unrestrict(widget.chatId);
                          } else {
                            await notifier.unblock(widget.chatId);
                          }
                          if (context.mounted) context.pop();
                        },
                        child: Text(widget.browseMode == 'restricted'
                            ? 'Unrestrict'
                            : 'Unblock'),
                      ),
                    ),
                  ],
                ),
              )
            else if (widget.isMessageRequest)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _respondToRequest(accept: false),
                        icon: const HugeIcon(
                            icon: HugeIcons.strokeRoundedDelete02),
                        label: const Text('Decline'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _respondToRequest(accept: true),
                        icon:
                            const HugeIcon(icon: HugeIcons.strokeRoundedCheck),
                        label: const Text('Accept'),
                      ),
                    ),
                  ],
                ),
              )
            else if (chatState.chat?.requestStatus ==
                    'pending' &&
                chatState.chat?.initiatedById == myProfileId &&
                messages.any(
                    (m) => !m.isUnsent && m.status != MessageStatus.failed))
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Request sent. You can message again after it is accepted.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              )
            else if (chatState.chat?.requestStatus ==
                'rejected')
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'This message request was declined.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              )
            else if (chatState.isSelectionMode)
              _SelectionBar(
                selectedCount: chatState.selectedMessageIds.length,
                onCancel: () => ref
                    .read(chatProvider(widget.chatId).notifier)
                    .exitSelectionMode(),
                onDeleteForMe: () => ref
                    .read(chatProvider(widget.chatId).notifier)
                    .deleteSelectedForMe(),
              )
            else if (_recordingVoice)
              VoiceRecorderBar(
                onCancel: () => setState(() => _recordingVoice = false),
                onSend: (bytes, durationMs, mimeType) async {
                  if (mounted) {
                    setState(() => _recordingVoice = false);
                  }
                  await _sendMediaEnvelope(
                    bytes,
                    MediaKind.voice,
                    durationMs: durationMs,
                    mimeType: mimeType,
                  );
                },
              )
            else
              _ComposerBar(
                controller: _messageController,
                focusNode: _composerFocus,
                chatId: widget.chatId,
                onSend: _sendMessage,
                onChanged: (_) => _onUserTyping(),
                isSending: chatState.isSending,
                replyTo: chatState.replyTo,
                replyToTitle: replyToTitle,
                editDraft: chatState.editDraft,
                selectedEffectId: _selectedEffectId,
                isMediaDrawerOpen: _showMediaDrawer,
                onEffectsTap: _openEffectsPicker,
                onStickerTap: _toggleMediaDrawer,
                onMoreTap: _openEffectsPicker,
                onCameraTap: _openCamera,
                onGalleryTap: _openGallery,
                onMicTap: () {
                  if (!_requireVerifiedEmail('voice notes')) return;
                  setState(() {
                    _showMediaDrawer = false;
                    _recordingVoice = true;
                  });
                },
                onCancelReply: () => ref
                    .read(chatProvider(widget.chatId).notifier)
                    .clearReplyTo(),
                onCancelEdit: () {
                  ref
                      .read(
                          chatProvider(widget.chatId).notifier)
                      .clearEditDraft();
                  _messageController.clear();
                },
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: _showMediaDrawer &&
                      !_mediaDrawerExpanded &&
                      ref.read(authProvider).user != null
                  ? SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.50,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    ),
          if (_showMediaDrawer && ref.read(authProvider).user != null)
            Positioned(
              left: 0,
              right: 0,
              top: _mediaDrawerExpanded
                  ? MediaQuery.viewPaddingOf(context).top
                  : null,
              bottom: 0,
              child: Material(
                type: MaterialType.transparency,
                child: KlipyMediaDrawer(
                  userId: ref.read(authProvider).user!.id,
                  onPicked: _handleMediaDrawerPick,
                  onExpandedChanged: (expanded) =>
                      setState(() => _mediaDrawerExpanded = expanded),
                  onClose: () => setState(() {
                    _showMediaDrawer = false;
                    _mediaDrawerExpanded = false;
                  }),
                ),
              ),
            ),
        ],
    );
  }

  AppBar _buildAppBar(
    BuildContext context,
    ChatState state,
    ColorScheme colorScheme,
  ) {
    final conv = state.chat;
    final isTyping = state.isTyping;

    return AppBar(
      backgroundColor: colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: !widget.embeddedInSplitPane,
      leadingWidth: widget.embeddedInSplitPane ? null : 40,
      leading: widget.embeddedInSplitPane
          ? null
          : IconButton(
              icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowLeft02, size: 24),
              onPressed: () {
                if (_showMediaDrawer) {
                  setState(() => _showMediaDrawer = false);
                  return;
                }
                context.pop();
              },
              tooltip: 'Back',
            ),
      title: conv == null
          // Chat still loading: avatar + name placeholder keeps the header
          // shape without printing throwaway text like "Chat".
          ? const Row(
              children: [
                SkeletonCircle(size: 36),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 14)),
              ],
            )
          : Row(
              children: [
                GestureDetector(
                  onTap: () => context.push('/${conv.otherUsername}'),
                  child: UserAvatar(username: conv.otherUsername, radius: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () =>
                        context.push('/chats/${widget.chatId}/info'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            conv.otherUsername,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            isTyping ? 'typing…' : 'Tap for more info',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: isTyping
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                  fontStyle: isTyping
                                      ? FontStyle.italic
                                      : FontStyle.normal,
                                  fontSize: 11,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
      actions: [
        IconButton(
          onPressed: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Video call not available')),
            );
          },
          icon: const HugeIcon(
            icon: HugeIcons.strokeRoundedVideo01,
            size: 22,
          ),
          tooltip: 'Video call',
        ),
        IconButton(
          onPressed: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Voice call not available')),
            );
          },
          icon: const HugeIcon(
            icon: HugeIcons.strokeRoundedCall,
            size: 22,
          ),
          tooltip: 'Voice call',
        ),
      ],
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }
}

class _ComposerBar extends ConsumerWidget {
  const _ComposerBar({
    required this.controller,
    required this.focusNode,
    required this.chatId,
    required this.onSend,
    required this.onChanged,
    required this.isSending,
    required this.replyTo,
    required this.replyToTitle,
    required this.editDraft,
    required this.selectedEffectId,
    required this.isMediaDrawerOpen,
    required this.onEffectsTap,
    required this.onStickerTap,
    required this.onMoreTap,
    required this.onCameraTap,
    required this.onGalleryTap,
    required this.onMicTap,
    required this.onCancelReply,
    required this.onCancelEdit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String chatId;
  final VoidCallback onSend;
  final ValueChanged<String> onChanged;
  final bool isSending;
  final Message? replyTo;
  final String? replyToTitle;
  final EditDraft? editDraft;
  final String? selectedEffectId;
  final bool isMediaDrawerOpen;
  final VoidCallback onEffectsTap;
  final VoidCallback onStickerTap;
  final VoidCallback onMoreTap;
  final VoidCallback onCameraTap;
  final VoidCallback onGalleryTap;
  final VoidCallback onMicTap;
  final VoidCallback onCancelReply;
  final VoidCallback onCancelEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (replyTo != null)
              _ReplyBanner(
                message: replyTo!,
                title: replyToTitle ?? 'Replying',
                onDismiss: onCancelReply,
                colorScheme: colorScheme,
              ),
            if (editDraft != null)
              _EditBanner(
                originalText: editDraft!.text,
                onDismiss: onCancelEdit,
                colorScheme: colorScheme,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                  final hasText = value.text.trim().isNotEmpty;
                  final isUnchangedEdit = editDraft != null &&
                      value.text == (editDraft!.message.decryptedText ?? '');
                  final canSend = hasText && !isUnchangedEdit && !isSending;
                  final isMultiline =
                      value.text.contains('\n') || value.text.length > 40;
                  final accentPink = colorScheme.primary;

                  return Row(
                    crossAxisAlignment: isMultiline
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 52),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainer,
                            border: Border.all(color: colorScheme.outlineVariant),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            crossAxisAlignment: isMultiline
                                ? CrossAxisAlignment.end
                                : CrossAxisAlignment.center,
                            children: [
                              if (editDraft == null)
                                _ComposerIconButton(
                                  icon: hasText
                                      ? HugeIcons.strokeRoundedWand
                                      : HugeIcons.strokeRoundedCamera01,
                                  color: Colors.white,
                                  forceBackgroundColor:
                                      selectedEffectId != null && hasText
                                          ? (MessageEffectType.fromId(
                                                      selectedEffectId)
                                                  ?.accentColor ??
                                              accentPink)
                                          : accentPink,
                                  extraRight: 6,
                                  tooltip:
                                      hasText ? 'Message effects' : 'Camera',
                                  onTap: hasText ? onEffectsTap : onCameraTap,
                                )
                              else
                                const SizedBox(width: 14),
                              Expanded(
                                child: Theme(
                                  data: Theme.of(context).copyWith(
                                    inputDecorationTheme:
                                        const InputDecorationTheme(
                                      filled: false,
                                      fillColor: Colors.transparent,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      disabledBorder: InputBorder.none,
                                      errorBorder: InputBorder.none,
                                      focusedErrorBorder: InputBorder.none,
                                    ),
                                  ),
                                  child: TextField(
                                    controller: controller,
                                    focusNode: focusNode,
                                    onChanged: onChanged,
                                    onSubmitted: (_) => onSend(),
                                    minLines: 1,
                                    maxLines: 5,
                                    textInputAction: TextInputAction.newline,
                                    keyboardType: TextInputType.multiline,
                                    style: TextStyle(
                                      fontSize: 16,
                                      color:
                                          isDark ? Colors.white : Colors.black,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: editDraft != null
                                          ? 'Edit message…'
                                          : 'Message…',
                                      hintStyle: TextStyle(
                                        fontSize: 16,
                                        color: isDark
                                            ? Colors.white38
                                            : Colors.black38,
                                      ),
                                      filled: false,
                                      fillColor: Colors.transparent,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      disabledBorder: InputBorder.none,
                                      errorBorder: InputBorder.none,
                                      focusedErrorBorder: InputBorder.none,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 14),
                                    ),
                                  ),
                                ),
                              ),

                              // Swap trailing media actions to send button while typing without losing focus.
                              if (!hasText && editDraft == null) ...[
                                _ComposerIconButton(
                                  icon: HugeIcons.strokeRoundedMic01,
                                  color: isDark ? Colors.white : Colors.black,
                                  tooltip: 'Voice note',
                                  onTap: onMicTap,
                                ),
                                const SizedBox(width: 4),
                                _ComposerIconButton(
                                  icon: HugeIcons.strokeRoundedImage01,
                                  color: isDark ? Colors.white : Colors.black,
                                  tooltip: 'Gallery',
                                  onTap: onGalleryTap,
                                ),
                                const SizedBox(width: 4),
                                _ComposerIconButton(
                                  icon: HugeIcons.strokeRoundedSticker,
                                  color: isDark ? Colors.white : Colors.black,
                                  extraRight: 8,
                                  tooltip: 'Stickers & GIFs',
                                  onTap: onStickerTap,
                                ),
                              ] else ...[
                                if (isSending) ...[
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: accentPink,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                _ComposerIconButton(
                                  icon: HugeIcons.strokeRoundedSend,
                                  color:
                                      canSend ? Colors.white : Colors.white54,
                                  forceBackgroundColor: canSend
                                      ? accentPink
                                      : accentPink.withValues(alpha: 0.35),
                                  tooltip:
                                      editDraft != null ? 'Update' : 'Send',
                                  onTap: canSend ? onSend : null,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Icon button inside the composer capsule.
class _ComposerIconButton extends StatelessWidget {
  const _ComposerIconButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
    this.forceBackgroundColor,
    this.extraRight = 0,
  });

  final List<List<dynamic>> icon;
  final Color color;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? forceBackgroundColor;
  final double extraRight;

  @override
  Widget build(BuildContext context) {
    final inline = forceBackgroundColor != null;
    // Tight gaps between composer icons, per the reference layout; the padded
    // material tap target is dropped so the 30x38 boxes keep their spacing.
    return Padding(
      padding: EdgeInsets.only(
        left: inline ? 5 : 2,
        right: (inline ? 4 : 2) + extraRight,
        top: 3,
        bottom: 3,
      ),
      child: Material(
        color: forceBackgroundColor ?? Colors.transparent,
        shape: inline ? const CircleBorder() : null,
        child: IconButton(
          icon: HugeIcon(icon: icon, size: 26, color: color),
          padding: EdgeInsets.zero,
          tooltip: tooltip,
          style: IconButton.styleFrom(
            splashFactory: NoSplash.splashFactory,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          constraints: BoxConstraints(
            minWidth: inline ? 42 : 34,
            minHeight: 46,
          ),
          onPressed: onTap,
        ),
      ),
    );
  }
}

class _ReplyBanner extends StatelessWidget {
  const _ReplyBanner({
    required this.message,
    required this.title,
    required this.onDismiss,
    required this.colorScheme,
  });

  final Message message;
  final String title;
  final VoidCallback onDismiss;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final text = message.replyPreviewLabel;
    final List<List<dynamic>>? icon;
    if (message.musicRef != null) {
      icon = HugeIcons.strokeRoundedMusicNote01;
    } else if (message.stickerRef != null ||
        (message.gifRef?.isSticker ?? false)) {
      icon = HugeIcons.strokeRoundedSticker;
    } else if (message.gifRef != null) {
      icon = HugeIcons.strokeRoundedGif01;
    } else {
      icon = null;
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Use neutral surface to avoid pink seed tint behind reply banner.
    final bannerBg = isDark ? const Color(0xFF212124) : const Color(0xFFF2F2F4);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: bannerBg,
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.white12 : Colors.black12,
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                if (icon != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HugeIcon(
                        icon: icon,
                        size: 14,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            icon:
                const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 18),
            onPressed: onDismiss,
            color: colorScheme.onSurfaceVariant,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }
}

class _EditBanner extends StatelessWidget {
  const _EditBanner({
    required this.originalText,
    required this.onDismiss,
    required this.colorScheme,
  });

  final String originalText;
  final VoidCallback onDismiss;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          left: BorderSide(color: colorScheme.tertiary, width: 3),
        ),
      ),
      child: Row(
        children: [
          HugeIcon(
              icon: HugeIcons.strokeRoundedPencilEdit02,
              size: 16,
              color: colorScheme.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Editing message',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.tertiary,
                  ),
                ),
                Text(
                  originalText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13, color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            icon:
                const HugeIcon(icon: HugeIcons.strokeRoundedCancel01, size: 16),
            onPressed: onDismiss,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.selectedCount,
    required this.onCancel,
    required this.onDeleteForMe,
  });

  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onDeleteForMe;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedCancel01),
              onPressed: onCancel,
              tooltip: 'Cancel',
            ),
            Expanded(
              child: Text(
                '$selectedCount selected',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            TextButton.icon(
              onPressed: selectedCount > 0 ? onDeleteForMe : null,
              icon: const HugeIcon(icon: HugeIcons.strokeRoundedDelete02),
              label: const Text('Delete for me'),
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Empty-state prompt: other user's avatar and name with a first-message invite, shown at top center.
class _FirstMessageState extends StatelessWidget {
  const _FirstMessageState({required this.otherUsername});

  final String otherUsername;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        UserAvatar(username: otherUsername, radius: 40),
        const SizedBox(height: 14),
        Text(
          otherUsername,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
        ),
        const SizedBox(height: 6),
        Text(
          'Say hi — this is your first message.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class _KeepAliveSlot extends StatefulWidget {
  const _KeepAliveSlot({required this.keepAlive, required this.child});

  final bool keepAlive;
  final Widget child;

  @override
  State<_KeepAliveSlot> createState() => _KeepAliveSlotState();
}

class _KeepAliveSlotState extends State<_KeepAliveSlot>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void didUpdateWidget(covariant _KeepAliveSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) {
      updateKeepAlive();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
