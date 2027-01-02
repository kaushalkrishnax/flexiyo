import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/providers/calls/call_provider.dart';
import 'package:flexiyo/widgets/calls/call_chat_card.dart';
import 'package:flexiyo/core/image_picker/platform_image_picker.dart';
import 'package:flexiyo/providers/p2p_transfer/p2p_transfer_provider.dart';
import 'package:flexiyo/widgets/p2p_transfer/p2p_chat_card.dart';
import 'package:flexiyo/widgets/p2p_transfer/p2p_file_preview_strip.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/chat_update_caption.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/screens/chat/chat_info_screen.dart';
import 'package:flexiyo/widgets/forward_sheet.dart';
import 'package:flexiyo/screens/media/camera_screen.dart';
import 'package:flexiyo/screens/chat/scroll_metrics.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/chat/chat_initial_header.dart';
import 'package:flexiyo/widgets/groups/group_invite_card.dart';
import 'package:flexiyo/widgets/chat/chat_composer_bar.dart';
import 'package:flexiyo/widgets/chat/chat_misc_widgets.dart';
import 'package:flexiyo/widgets/chat/date_separator.dart';
import 'package:flexiyo/widgets/chat/emoji_reactions_drawer.dart';
import 'package:flexiyo/widgets/chat/message_context_overlay.dart';
import 'package:flexiyo/widgets/media/klipy_gif_picker_sheet.dart';
import 'package:flexiyo/widgets/media/media_gallery_sheet.dart';
import 'package:flexiyo/widgets/media/media_photo_stack.dart';
import 'package:flexiyo/widgets/chat/message_bubble.dart';
import 'package:flexiyo/widgets/chat/message_effects.dart';
import 'package:flexiyo/widgets/chat/new_messages_indicator.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/chat/typing_indicator.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/groups/group_avatar.dart';
import 'package:flexiyo/widgets/media/voice_recorder_bar.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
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
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _messageController = TextEditingController();
  final _composerFocus = FocusNode();
  final _scrollController = ScrollController();
  final GlobalKey _messagesAreaKey = GlobalKey();
  final GlobalKey<KlipyMediaDrawerState> _mediaDrawerKey =
      GlobalKey<KlipyMediaDrawerState>();
  bool _atBottom = true;
  bool _recordingVoice = false;
  bool _showMediaDrawer = false;
  bool _mediaDrawerExpanded = false;
  final Set<String> _inFlightStickerIds = <String>{};
  String? _selectedEffectId;
  PlatformFile? _pendingP2pFile;
  int _pendingP2pFileSize = 0;
  final Set<String> _unseenMessageIds = <String>{};
  bool _loadingOlderFromTop = false;
  bool _userScrolled = false;
  bool _stickToBottomOnKeyboard = false;
  int _scrollLatestSeq = 0;
  bool _initialScrollDone = false;
  bool _cancelAutoScroll = false;
  String? _targetReplyMessageId;
  final Map<String, GlobalKey> _messageKeys = {};
  final GlobalKey _centerKey = GlobalKey();
  String? _anchorMessageId;
  double _lastKeyboardInset = 0;
  late final ChatsNotifier _chatsNotifier;
  final Map<String, ({String name, String? avatarUrl})> _groupMembers =
      <String, ({String name, String? avatarUrl})>{};
  bool _groupMembersLoaded = false;

  static const double _swipeMax = kMessageSwipeMaxOffset;
  static const double _swipeReplyThreshold = 0.6;
  late final AnimationController _swipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  String? _swipingId;
  static const double _timesRevealDistance = 72;
  late final AnimationController _timesReveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _timesDragDx = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (_composerFocus.hasFocus) {
      if (_showMediaDrawer && mounted) {
        _closeMediaDrawer();
      }
      if (_isAnyOfLatestMessagesInView()) {
        _stickToBottomOnKeyboard = true;
        _scrollToBottom();
      } else {
        _stickToBottomOnKeyboard = false;
      }
    } else {
      _stickToBottomOnKeyboard = false;
    }
  }

  bool _isAnyOfLatestMessagesInView({int count = 5}) {
    if (_atBottom) return true;
    final viewportObj = _messagesAreaKey.currentContext?.findRenderObject();
    if (viewportObj is! RenderBox || !viewportObj.hasSize) return false;
    final viewportTop = viewportObj.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewportObj.size.height;

    final messages = ref
        .read(chatProvider(widget.chatId))
        .messages
        .where((m) => !m.isLocallyDeleted && !m.isExpired && !m.isUnsent)
        .toList();
    if (messages.isEmpty) return true;

    final start = (messages.length - count).clamp(0, messages.length);
    for (var i = messages.length - 1; i >= start; i--) {
      final msgObj =
          _messageKeys[messages[i].id]?.currentContext?.findRenderObject();
      if (msgObj is RenderBox && msgObj.hasSize) {
        final top = msgObj.localToGlobal(Offset.zero).dy;
        final bottom = top + msgObj.size.height;
        if (bottom > viewportTop && top < viewportBottom) {
          return true;
        }
      }
    }
    return false;
  }

  void _closeMediaDrawer() {
    if (!_showMediaDrawer && !_mediaDrawerExpanded) return;
    unawaited(MusicPlaybackController.instance.stop());
    setState(() {
      _showMediaDrawer = false;
      _mediaDrawerExpanded = false;
    });
  }

  // Runs on drag start. Horizontal bars only count travel since this frame.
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
    // Own messages slide right to left; incoming messages slide left to right.
    final delta = isMine ? -details.delta.dx : details.delta.dx;
    if (delta <= 0) return;
    _swipe.value =
        (_swipe.value + delta / _swipeMax).clamp(0.0, 1.0).toDouble();
  }

  // Pulls the keyboard up so a fresh reply only needs typing.
  void _focusComposer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _composerFocus.requestFocus();
      unawaited(
        SystemChannels.textInput
            .invokeMethod<void>('TextInput.show')
            .catchError((_) {}),
      );
    });
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!mounted || _composerFocus.hasFocus) return;
      _composerFocus.requestFocus();
      unawaited(
        SystemChannels.textInput
            .invokeMethod<void>('TextInput.show')
            .catchError((_) {}),
      );
    });
  }

  bool _isPlainTextMessage(Message m) =>
      !m.isMedia &&
      m.gifRef == null &&
      m.stickerRef == null &&
      m.musicRef == null &&
      m.linkRef == null;

  void _onMessageSwipeEnd(String messageId) {
    final id = _swipingId;
    if (id == null || id != messageId) return;

    if (_swipe.value >= _swipeReplyThreshold) {
      Message? target;
      final messages = ref.read(chatProvider(widget.chatId)).messages;
      for (final message in messages) {
        if (message.id == id) {
          target = message;
          break;
        }
      }
      if (target != null) {
        HapticFeedback.mediumImpact();
        ref.read(chatProvider(widget.chatId).notifier).setReplyTo(target);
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

  void _springBackTimes() {
    if (_timesReveal.value == 0) return;
    _timesReveal.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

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
    _loadGroupMembers();
  }

  Future<void> _loadGroupMembers() async {
    if (_groupMembersLoaded) return;
    final conv = ref.read(chatProvider(widget.chatId)).chat;
    if (conv == null || !conv.isGroup) return;
    _groupMembersLoaded = true;
    try {
      final detail = await GroupApiService(ref.read(secureKeysProvider))
          .getGroup(widget.chatId);
      if (!mounted) return;
      setState(() {
        for (final m in detail.members) {
          _groupMembers[m.profileId] = (
            name: m.displayName,
            avatarUrl: m.avatarUrl,
          );
        }
      });
    } catch (_) {}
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
        final next =
            (pos.pixels - 380).clamp(pos.minScrollExtent, pos.maxScrollExtent);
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

    // Only load older messages when the user actively scrolls upward (or auto scrolling to a parent reply).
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
    final chatState = ref.read(chatProvider(widget.chatId));
    if (chatState.hasMoreNewerMessages &&
        !chatState.isLoadingNewerMessages &&
        pos.pixels >= pos.maxScrollExtent - 180) {
      unawaited(
        ref.read(chatProvider(widget.chatId).notifier).loadNewerMessages(),
      );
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
      await ref.read(chatProvider(widget.chatId).notifier).loadOlderMessages();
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
    final seq = ++_scrollLatestSeq;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_scrollController.hasClients || seq != _scrollLatestSeq) {
      return;
    }

    final firstTarget = _scrollController.position.maxScrollExtent;
    if (animate &&
        (_scrollController.position.pixels - firstTarget).abs() > 1) {
      await _scrollController.animateTo(
        firstTarget,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(firstTarget);
    }

    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_scrollController.hasClients || seq != _scrollLatestSeq) {
      return;
    }
    final settledTarget = _scrollController.position.maxScrollExtent;
    if ((_scrollController.position.pixels - settledTarget).abs() > 1) {
      _scrollController.jumpTo(settledTarget);
    }

    if (mounted && seq == _scrollLatestSeq) {
      setState(() {
        _atBottom = true;
        _unseenMessageIds.clear();
      });
      final notifier = ref.read(chatProvider(widget.chatId).notifier);
      notifier.resetNewIncomingMessages();
      await notifier.markLatestMessagesRead();
    }
  }

  Future<void> _pickGenericFile() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final file = files.first;
    final fileSize = await file.length();
    if (fileSize == null || !mounted) return;
    setState(() {
      _pendingP2pFile = file;
      _pendingP2pFileSize = fileSize;
    });
  }

  Future<void> _sendPendingP2pFile() async {
    final file = _pendingP2pFile;
    if (file == null) return;
    final fileSize = _pendingP2pFileSize;
    final conv = ref.read(chatProvider(widget.chatId)).chat;
    final peerLabel = conv?.otherName?.isNotEmpty == true
        ? conv!.otherName!
        : '@${conv?.otherUsername ?? 'peer'}';
    setState(() {
      _pendingP2pFile = null;
      _pendingP2pFileSize = 0;
    });
    await ref.read(p2pTransferProvider.notifier).sendInvite(
          chatId: widget.chatId,
          peerLabel: peerLabel,
          openReadStream: file.readAsByteStream,
          filePath: file.path,
          fileName: file.name,
          fileSize: fileSize,
          mime: _guessP2pMime(file.extension),
        );
  }

  String _guessP2pMime(String? ext) {
    switch (ext?.toLowerCase()) {
      case 'mp4':
      case 'mov':
      case 'mkv':
        return 'video/${ext!.toLowerCase() == 'mov' ? 'quicktime' : ext.toLowerCase()}';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'pdf':
        return 'application/pdf';
      case 'zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) {
      ref.read(chatProvider(widget.chatId).notifier).onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BackDismissRegistry.instance.unregister(this);
    unawaited(MusicPlaybackController.instance.stop());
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
      unawaited(
        ref
            .read(chatProvider(widget.chatId).notifier)
            .sendMessage(trimmed, effectId: effectId),
      );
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
    if (_showMediaDrawer) {
      _closeMediaDrawer();
    } else {
      setState(() => _showMediaDrawer = true);
    }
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
        await ref.read(chatProvider(widget.chatId).notifier).sendMessage(
              gif.toMessagePayload(),
              declaredType: 'gif',
            );
        _scrollToBottom();
      case KlipyPickerCutoutBytesResult(:final pngBytes):
        final dedupeKey =
            '${pngBytes.length}:${pngBytes.take(64).fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff)}';
        if (!_inFlightStickerIds.add(dedupeKey)) return;
        try {
          final uploaded = await StickerCutoutService.instance.uploadCutout(
            pngBytes,
            dedupeKey: dedupeKey,
          );
          unawaited(
            LocalStickerStore.instance.recordCutoutRecent(uploaded.ref.id),
          );
          if (!mounted) return;
          await ref.read(chatProvider(widget.chatId).notifier).sendMessage(
                uploaded.ref.toMessagePayload(),
                declaredType: 'sticker',
              );
          _scrollToBottom();
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Could not upload sticker: ${_describe(e)}')),
          );
        } finally {
          _inFlightStickerIds.remove(dedupeKey);
        }
      case KlipyPickerCutoutRefResult(:final cutout):
        if (!_inFlightStickerIds.add(cutout.id)) return;
        try {
          await ref.read(chatProvider(widget.chatId).notifier).sendMessage(
                cutout.toMessagePayload(),
                declaredType: 'sticker',
              );
          _scrollToBottom();
        } finally {
          _inFlightStickerIds.remove(cutout.id);
        }
      case KlipyPickerMusicResult(:final track):
        await ref.read(chatProvider(widget.chatId).notifier).sendMessage(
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
    final conv = ref.read(chatProvider(widget.chatId)).chat;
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
    final result = await showMultiMediaGallerySheet(context);
    if (result == null || result.items.isEmpty || !mounted) return;

    // Send keeps the picker flow; Edit opens preview for cropping or drawing.
    if (!result.edit) {
      final batch = result.items.length > MediaPhotoStack.maxPhotosPerTurn
          ? result.items.sublist(0, MediaPhotoStack.maxPhotosPerTurn)
          : result.items;
      if (batch.length == 1) {
        _sendMediaEnvelope(batch.first, MediaKind.image);
      } else {
        unawaited(
          ref
              .read(chatProvider(widget.chatId).notifier)
              .sendMediaGroupMessage(items: batch),
        );
        _scrollToBottom();
      }
      return;
    }

    final conv = ref.read(chatProvider(widget.chatId)).chat;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          chatId: widget.chatId,
          initialImage: result.items.first,
          otherUsername: conv?.otherUsername,
        ),
      ),
    );
  }

  void _sendMediaEnvelope(
    Uint8List bytes,
    MediaKind kind, {
    ViewPolicy policy = ViewPolicy.unlimited,
    int? durationMs,
    String? mimeType,
  }) {
    unawaited(
      ref.read(chatProvider(widget.chatId).notifier).sendMediaMessage(
            bytes: bytes,
            kind: kind,
            policy: policy,
            durationMs: durationMs,
            mimeType: mimeType,
          ),
    );
    _scrollToBottom();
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
      context.go(accept ? '/c/${widget.chatId}' : '/inbox');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Could not update request: ${_describe(error)}')),
      );
    }
  }

  void _onUserTyping() {
    ref.read(chatProvider(widget.chatId).notifier).onUserTyping();
  }

  void _showContextMenu(
    BuildContext context,
    Message message,
    Offset tapPosition,
  ) {
    final myProfileId = ref.read(authProvider).activeProfileId ?? '';
    final isMine = message.senderId == myProfileId;
    final notifier = ref.read(chatProvider(widget.chatId).notifier);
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
      onForward:
          message.isForwardable ? () => _openForwardSheet(message) : null,
      onPin: () async {
        final messenger = ScaffoldMessenger.of(context);
        final wasPinned = message.isPinned;
        await notifier.togglePinMessage(message.id);
        messenger.showSnackBar(
          SnackBar(
            content: Text(wasPinned ? 'Message unpinned' : 'Message pinned'),
            duration: const Duration(seconds: 2),
          ),
        );
      },
      onUnsend: isMine ? () => notifier.unsendMessage(message.id) : null,
      onDeleteForMe: () => notifier.deleteForMe(message.id),
      onReact: (emoji) => notifier.reactToMessage(message.id, emoji),
    );
  }

  @override
  Widget build(BuildContext context) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    if (keyboardInset > _lastKeyboardInset &&
        (_atBottom || _stickToBottomOnKeyboard) &&
        !_showMediaDrawer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (pos.hasContentDimensions &&
            (pos.pixels - pos.maxScrollExtent).abs() > 1) {
          pos.jumpTo(pos.maxScrollExtent);
        }
      });
    }
    _lastKeyboardInset = keyboardInset;
    // Re initialize if auth finishes loading after direct /c/:id navigation on Web.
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

    final chatState = ref.watch(chatProvider(widget.chatId));
    final authState = ref.watch(authProvider);
    final myProfileId = authState.activeProfileId ?? '';
    final colorScheme = Theme.of(context).colorScheme;

    ref.listen<List<Message>>(
      chatProvider(widget.chatId).select((s) => s.messages),
      (previous, next) {
        if (previous == null || next.length <= previous.length) return;
        final previousIds = previous.map((message) => message.id).toSet();
        final previousLatest = previous.isEmpty ? null : previous.last;
        var hasNewOutgoing = false;
        final incoming = <Message>[];
        for (final message in next) {
          if (previousIds.contains(message.id)) continue;
          if (previousLatest != null) {
            final order = message.createdAt.compareTo(previousLatest.createdAt);
            if (order < 0 ||
                (order == 0 && message.id.compareTo(previousLatest.id) <= 0)) {
              continue;
            }
          }
          if (message.senderId == myProfileId) {
            hasNewOutgoing = true;
          } else if (previousLatest != null) {
            incoming.add(message);
          }
        }

        if (hasNewOutgoing) {
          _scrollToBottom();
        }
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

    final showFirstMessagePrompt = messages.isEmpty &&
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
          if (_mediaDrawerKey.currentState?.clearSearchForBack() ?? false) {
            return;
          }
          if (_mediaDrawerExpanded) {
            _mediaDrawerKey.currentState?.collapseForBack();
            FocusManager.instance.primaryFocus?.unfocus();
            return;
          }
          if (MediaQuery.viewInsetsOf(context).bottom > 0) {
            FocusManager.instance.primaryFocus?.unfocus();
            return;
          }
          _closeMediaDrawer();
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
            bottom: false,
            child: Column(
              children: [
                if ((chatState.pinnedMessage ??
                        messages.where((m) => m.isPinned).firstOrNull) !=
                    null)
                  Builder(
                    builder: (context) {
                      final pinned = chatState.pinnedMessage ??
                          messages.firstWhere((m) => m.isPinned);
                      return _PinnedMessageBanner(
                        message: pinned,
                        onTap: () => unawaited(
                          _jumpToPinnedMessage(pinned.id),
                        ),
                        onUnpin: () => unawaited(
                          ref
                              .read(chatProvider(widget.chatId).notifier)
                              .togglePinMessage(pinned.id),
                        ),
                      );
                    },
                  ),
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
                                  style: TextStyle(
                                      color: colorScheme.onSurfaceVariant),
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
                        Positioned.fill(
                          child: CustomScrollView(
                            slivers: [
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    ChatInitialHeader(
                                      chat: conv,
                                      api: ref.read(apiServiceProvider),
                                    ),
                                    SizedBox(
                                      height: 76 +
                                          MediaQuery.of(context)
                                              .viewPadding
                                              .bottom,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      GestureDetector(
                        onTap: () {
                          if (chatState.isSelectionMode) {
                            ref
                                .read(chatProvider(widget.chatId).notifier)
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
                                _stickToBottomOnKeyboard = false;
                                _scrollLatestSeq++;
                                _cancelReplyAutoScroll();
                              }
                              return false;
                            },
                            child:
                                NotificationListener<ScrollMetricsNotification>(
                              onNotification: _onScrollMetricsChanged,
                              child: Opacity(
                                opacity:
                                    (_initialScrollDone || messages.isEmpty)
                                        ? 1.0
                                        : 0.0,
                                child: Builder(
                                  builder: (context) {
                                    Widget buildMessageAt(int msgIndex) {
                                      final message = messages[msgIndex];
                                      final isMine =
                                          message.senderId == myProfileId;

                                      List<Message>? photoStackGroup;
                                      if (message.isMediaGroup &&
                                          !message.isUnsent) {
                                        photoStackGroup =
                                            MediaPhotoStack.expandGroupMessage(
                                          message,
                                        );
                                      } else if (message.isMedia &&
                                          !message.isVoiceMedia &&
                                          !message.isUnsent) {
                                        bool samePhotoGroup(
                                          Message a,
                                          Message b,
                                        ) =>
                                            a.isMedia &&
                                            !a.isMediaGroup &&
                                            !a.isVoiceMedia &&
                                            !a.isUnsent &&
                                            a.senderId == b.senderId &&
                                            a.createdAt
                                                    .difference(b.createdAt)
                                                    .inSeconds
                                                    .abs() <=
                                                60;

                                        var groupStart = msgIndex;
                                        while (groupStart > 0 &&
                                            samePhotoGroup(
                                              messages[groupStart - 1],
                                              message,
                                            )) {
                                          groupStart--;
                                        }
                                        var groupEnd = msgIndex;
                                        while (groupEnd < messages.length - 1 &&
                                            samePhotoGroup(
                                              messages[groupEnd + 1],
                                              message,
                                            )) {
                                          groupEnd++;
                                        }
                                        if (groupEnd > groupStart) {
                                          if (msgIndex != groupEnd) {
                                            return const SizedBox.shrink();
                                          }
                                          final rawGroup = messages.sublist(
                                            groupStart,
                                            groupEnd + 1,
                                          );
                                          photoStackGroup = rawGroup.length >
                                                  MediaPhotoStack
                                                      .maxPhotosPerTurn
                                              ? rawGroup.sublist(
                                                  0,
                                                  MediaPhotoStack
                                                      .maxPhotosPerTurn,
                                                )
                                              : rawGroup;
                                        }
                                      }

                                      final prev = msgIndex > 0
                                          ? messages[msgIndex - 1]
                                          : null;
                                      final next =
                                          msgIndex < messages.length - 1
                                              ? messages[msgIndex + 1]
                                              : null;

                                      final sameAsPrev = prev?.senderId ==
                                              message.senderId &&
                                          message.createdAt
                                                  .difference(prev!.createdAt)
                                                  .inMinutes <
                                              3;
                                      final sameAsNext = next?.senderId ==
                                              message.senderId &&
                                          next!.createdAt
                                                  .difference(message.createdAt)
                                                  .inMinutes <
                                              3;

                                      final isPlainText =
                                          _isPlainTextMessage(message);
                                      final prevIsPlainText = prev != null &&
                                          _isPlainTextMessage(prev);
                                      final nextIsPlainText = next != null &&
                                          _isPlainTextMessage(next);

                                      final consecutiveTextPrev = sameAsPrev &&
                                          isPlainText &&
                                          prevIsPlainText;
                                      final consecutiveTextNext = sameAsNext &&
                                          isPlainText &&
                                          nextIsPlainText;

                                      final isFirst = !consecutiveTextPrev;
                                      final isLast = !consecutiveTextNext;
                                      final isLatestMessage =
                                          msgIndex == messages.length - 1;
                                      final showAvatar = !isMine && !sameAsNext;

                                      final topGap = consecutiveTextPrev
                                          ? 1.0
                                          : (sameAsPrev ? 2.0 : 5.0);
                                      final bottomGap = consecutiveTextNext
                                          ? 1.0
                                          : (sameAsNext ? 2.0 : 5.0);

                                      final showSeparator = prev == null ||
                                          !_isSameDay(prev.createdAt,
                                              message.createdAt);

                                      Message? replyToMsg;
                                      if (message.replyToId != null) {
                                        try {
                                          replyToMsg = messages.firstWhere(
                                            (m) => m.id == message.replyToId,
                                          );
                                        } catch (_) {}
                                      }

                                      final isSelected = chatState
                                          .selectedMessageIds
                                          .contains(message.id);

                                      final updateCaption =
                                          ChatUpdateCaption.tryParse(
                                              message.decryptedText);
                                      if (updateCaption != null) {
                                        final allMsgs = chatState.messages;
                                        final msgPos = allMsgs.indexOf(message);
                                        if (msgPos > 0 &&
                                            ChatUpdateCaption.tryParse(
                                                    allMsgs[msgPos - 1]
                                                        .decryptedText) !=
                                                null) {
                                          return const SizedBox.shrink();
                                        }
                                        final consecutive = <ChatUpdateCaption>[
                                          updateCaption,
                                        ];
                                        if (msgPos >= 0) {
                                          for (var k = msgPos + 1;
                                              k < allMsgs.length;
                                              k += 1) {
                                            final parsed =
                                                ChatUpdateCaption.tryParse(
                                                    allMsgs[k].decryptedText);
                                            if (parsed == null) break;
                                            consecutive.add(parsed);
                                          }
                                        }
                                        final viewerUsername = ref
                                                .read(authProvider)
                                                .activeProfile
                                                ?.username ??
                                            '';
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (showSeparator)
                                              DateSeparator(
                                                  date: message.createdAt),
                                            ChatUpdateGroupWidget(
                                              updates: consecutive,
                                              viewerUsername: viewerUsername,
                                              collapseInitially: true,
                                              onUsernameTap: (username) =>
                                                  context.push('/$username'),
                                              onUpdateAction: (_) =>
                                                  context.push(
                                                '/c/${widget.chatId}/info',
                                              ),
                                            ),
                                          ],
                                        );
                                      }

                                      final swipeEnabled =
                                          !chatState.isSelectionMode;
                                      final keepAlive = message
                                              .isSpecialMessage ||
                                          (message.decryptedText != null &&
                                              LinkPreviewService.extractLinks(
                                                      message.decryptedText!)
                                                  .isNotEmpty);

                                      return ChatKeepAliveSlot(
                                        keepAlive: keepAlive,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (showSeparator)
                                              DateSeparator(
                                                  date: message.createdAt),
                                            // Swipe inward to arm reply; hold and drag left to peek timestamps.
                                            GestureDetector(
                                              behavior:
                                                  chatState.isSelectionMode
                                                      ? HitTestBehavior.opaque
                                                      : HitTestBehavior
                                                          .deferToChild,
                                              onHorizontalDragStart:
                                                  swipeEnabled
                                                      ? (_) =>
                                                          _onMessageSwipeStart(
                                                              message.id)
                                                      : null,
                                              onHorizontalDragUpdate:
                                                  swipeEnabled
                                                      ? (details) =>
                                                          _onMessageSwipeUpdate(
                                                            details,
                                                            message.id,
                                                            isMine,
                                                          )
                                                      : null,
                                              onHorizontalDragEnd: swipeEnabled
                                                  ? (_) => _onMessageSwipeEnd(
                                                      message.id)
                                                  : null,
                                              onHorizontalDragCancel:
                                                  swipeEnabled
                                                      ? () =>
                                                          _onMessageSwipeEnd(
                                                              message.id)
                                                      : null,
                                              onSecondaryTapUp: (details) {
                                                if (chatState.isSelectionMode) {
                                                  ref
                                                      .read(chatProvider(
                                                              widget.chatId)
                                                          .notifier)
                                                      .toggleSelection(
                                                          message.id);
                                                } else {
                                                  _showContextMenu(
                                                    context,
                                                    message,
                                                    details.globalPosition,
                                                  );
                                                }
                                              },
                                              onLongPressStart: (details) {
                                                if (chatState.isSelectionMode) {
                                                  ref
                                                      .read(chatProvider(
                                                              widget.chatId)
                                                          .notifier)
                                                      .toggleSelection(
                                                          message.id);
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
                                                  onDoubleTap: message.isUnsent
                                                      ? null
                                                      : () => ref
                                                          .read(chatProvider(
                                                                  widget.chatId)
                                                              .notifier)
                                                          .reactToMessage(
                                                            message.id,
                                                            '❤️',
                                                          ),
                                                  speakerAvatarUrl:
                                                      conv?.otherAvatarUrl,
                                                  senderDisplayName:
                                                      conv?.isGroup == true
                                                          ? _groupMembers[
                                                                  message
                                                                      .senderId]
                                                              ?.name
                                                          : null,
                                                  seenBy: conv?.isGroup == true
                                                      ? _groupMembers.values
                                                          .toList()
                                                      : null,
                                                  customContent: (() {
                                                    final invite =
                                                        GroupInviteRef.tryParse(
                                                      message.decryptedText,
                                                    );
                                                    if (invite != null) {
                                                      final isJoined = ref
                                                          .read(chatsProvider)
                                                          .chats
                                                          .any(
                                                            (c) =>
                                                                c.isGroup &&
                                                                c.id ==
                                                                    invite
                                                                        .groupId,
                                                          );
                                                      return GroupInviteCard(
                                                        invite: invite,
                                                        isSentByMe: isMine,
                                                        isJoined: isJoined,
                                                        onSeeChat: () =>
                                                            context.push(
                                                          '/c/${invite.groupId}',
                                                        ),
                                                        onJoinGroup: () async {
                                                          try {
                                                            final groupApi =
                                                                GroupApiService(
                                                              ref.read(
                                                                secureKeysProvider,
                                                              ),
                                                            );
                                                            final res =
                                                                await groupApi
                                                                    .joinByInvite(
                                                              invite.inviteCode,
                                                            );
                                                            if (!context
                                                                .mounted) {
                                                              return;
                                                            }
                                                            final status =
                                                                res['status']
                                                                    as String?;
                                                            final groupId =
                                                                res['groupId']
                                                                    as String;
                                                            if (status ==
                                                                'active') {
                                                              unawaited(
                                                                ref
                                                                    .read(
                                                                      chatsProvider
                                                                          .notifier,
                                                                    )
                                                                    .load(
                                                                      forceRefresh:
                                                                          true,
                                                                    ),
                                                              );
                                                              context.push(
                                                                '/c/$groupId',
                                                              );
                                                            } else {
                                                              ScaffoldMessenger
                                                                  .of(
                                                                context,
                                                              ).showSnackBar(
                                                                const SnackBar(
                                                                  content: Text(
                                                                    'Join request sent.',
                                                                  ),
                                                                ),
                                                              );
                                                            }
                                                          } catch (_) {
                                                            if (context
                                                                .mounted) {
                                                              ScaffoldMessenger
                                                                  .of(
                                                                context,
                                                              ).showSnackBar(
                                                                const SnackBar(
                                                                  content: Text(
                                                                    'Could not join group.',
                                                                  ),
                                                                ),
                                                              );
                                                            }
                                                          }
                                                        },
                                                      );
                                                    }
                                                    return message.callSignal !=
                                                            null
                                                        ? CallChatCard(
                                                            chatId:
                                                                widget.chatId,
                                                            peerProfileId:
                                                                conv?.otherProfileId ??
                                                                    '',
                                                            peerUsername:
                                                                conv?.otherUsername ??
                                                                    'peer',
                                                            peerDisplayName:
                                                                conv?.otherName,
                                                            peerAvatarUrl:
                                                                AvatarUrlResolver
                                                                    .getCached(
                                                                        conv?.otherUsername ??
                                                                            ''),
                                                            signal: message
                                                                .callSignal!,
                                                            createdAt: message
                                                                .createdAt,
                                                            isMine: isMine,
                                                          )
                                                        : message.p2pSignal !=
                                                                null
                                                            ? P2pChatCard(
                                                                chatId: widget
                                                                    .chatId,
                                                                messageId:
                                                                    message.id,
                                                                peerLabel: conv
                                                                            ?.otherName
                                                                            ?.isNotEmpty ==
                                                                        true
                                                                    ? conv!
                                                                        .otherName!
                                                                    : '@${conv?.otherUsername ?? 'peer'}',
                                                                signal: message
                                                                    .p2pSignal!,
                                                                isMine: isMine,
                                                              )
                                                            : photoStackGroup ==
                                                                    null
                                                                ? null
                                                                : MediaPhotoStack(
                                                                    messages:
                                                                        photoStackGroup,
                                                                    isMine:
                                                                        isMine,
                                                                    chatGalleryMessages: messages
                                                                        .where((m) => m.isMedia && !m.isVoiceMedia && !m.isUnsent)
                                                                        .expand(
                                                                          MediaPhotoStack
                                                                              .expandGroupMessage,
                                                                        )
                                                                        .toList(),
                                                                  );
                                                  })(),
                                                  isMine: isMine,
                                                  isFirst: isFirst,
                                                  isLast: isLast,
                                                  isLatestMessage:
                                                      isLatestMessage,
                                                  topPad: topGap,
                                                  bottomPad: bottomGap,
                                                  showAvatar: showAvatar,
                                                  otherUsername:
                                                      conv?.otherUsername ?? '',
                                                  isSelected: isSelected,
                                                  onAvatarTap: (!isMine &&
                                                          conv != null)
                                                      ? () => context.push(
                                                          '/${conv.otherUsername}')
                                                      : null,
                                                  replyToMessage: replyToMsg,
                                                  onReplyTap: message
                                                              .replyToId !=
                                                          null
                                                      ? () => unawaited(
                                                          _scrollToParentReply(
                                                              message
                                                                  .replyToId!))
                                                      : null,
                                                  onReactionTap:
                                                      message.reactionMap
                                                              .isNotEmpty
                                                          ? () {
                                                              final currentReaction =
                                                                  message.reactionMap[
                                                                      myProfileId];
                                                              ReactionsDetailSheet
                                                                  .show(
                                                                context,
                                                                reactionMap: message
                                                                    .reactionMap,
                                                                otherProfileId:
                                                                    conv?.otherProfileId ??
                                                                        '',
                                                                otherUsername:
                                                                    conv?.otherUsername ??
                                                                        '',
                                                                onRemoveOwnReaction:
                                                                    () {
                                                                  if (currentReaction !=
                                                                      null) {
                                                                    ref
                                                                        .read(chatProvider(widget.chatId)
                                                                            .notifier)
                                                                        .reactToMessage(
                                                                          message
                                                                              .id,
                                                                          currentReaction,
                                                                        );
                                                                  }
                                                                },
                                                              );
                                                            }
                                                          : null,
                                                  swipeAnimation: swipeEnabled
                                                      ? _swipe
                                                      : null,
                                                  swiping:
                                                      _swipingId == message.id,
                                                  timesReveal: _timesReveal,
                                                  onTap: chatState
                                                          .isSelectionMode
                                                      ? () => ref
                                                          .read(chatProvider(
                                                                  widget.chatId)
                                                              .notifier)
                                                          .toggleSelection(
                                                              message.id)
                                                      : (message.status ==
                                                                  MessageStatus
                                                                      .failed &&
                                                              isMine
                                                          ? () => ref
                                                              .read(
                                                                  chatProvider(widget.chatId)
                                                                      .notifier)
                                                              .retryFailedMessage(
                                                                  message.id)
                                                          : null),
                                                ),
                                                builder: (context, child) {
                                                  final t =
                                                      _swipingId == message.id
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
                                                                ? Alignment
                                                                    .centerRight
                                                                : Alignment
                                                                    .centerLeft,
                                                            child: Opacity(
                                                              opacity: t,
                                                              child: Padding(
                                                                padding:
                                                                    EdgeInsets
                                                                        .only(
                                                                  left: isMine
                                                                      ? 0
                                                                      : 44,
                                                                  right: isMine
                                                                      ? 12
                                                                      : 0,
                                                                ),
                                                                child:
                                                                    _replySwipeIcon(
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

                                    final showInitialHeader = conv != null &&
                                        !showFirstMessagePrompt &&
                                        messages.length <= 10;

                                    if (showInitialHeader) {
                                      return CustomScrollView(
                                        controller: _scrollController,
                                        dragStartBehavior:
                                            DragStartBehavior.down,
                                        slivers: [
                                          if (chatState.isLoadingOlderMessages)
                                            const SliverToBoxAdapter(
                                              child: Padding(
                                                padding: EdgeInsets.symmetric(
                                                    vertical: 20),
                                                child: Center(
                                                  child:
                                                      FlexiyoSpinner(size: 26),
                                                ),
                                              ),
                                            ),
                                          SliverFillRemaining(
                                            hasScrollBody: false,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                ChatInitialHeader(
                                                  chat: conv,
                                                  api: ref
                                                      .read(apiServiceProvider),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.fromLTRB(
                                                    12,
                                                    8,
                                                    12,
                                                    0,
                                                  ),
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .stretch,
                                                    children: [
                                                      for (var i = 0;
                                                          i < messages.length;
                                                          i++)
                                                        buildMessageAt(i),
                                                      if (chatState.isTyping)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .only(
                                                            bottom: 8,
                                                          ),
                                                          child:
                                                              TypingIndicator(
                                                            avatarUrl: conv
                                                                .otherAvatarUrl,
                                                            fallbackText: conv
                                                                .otherUsername,
                                                          ),
                                                        ),
                                                      if (widget.browseMode ==
                                                              null &&
                                                          !chatState
                                                              .isSelectionMode &&
                                                          !_recordingVoice)
                                                        SizedBox(
                                                          height: 76 +
                                                              (chatState.replyTo !=
                                                                          null ||
                                                                      chatState
                                                                              .editDraft !=
                                                                          null
                                                                  ? 52.0
                                                                  : 0.0) +
                                                              MediaQuery.of(
                                                                      context)
                                                                  .viewPadding
                                                                  .bottom,
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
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
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          bottom: 8),
                                                  child: TypingIndicator(
                                                    avatarUrl:
                                                        conv?.otherAvatarUrl,
                                                    fallbackText:
                                                        conv?.otherUsername ??
                                                            '?',
                                                  ),
                                                );
                                              }
                                              return buildMessageAt(
                                                  safeAnchor + index);
                                            },
                                          ),
                                        ),
                                        if (widget.browseMode == null &&
                                            !chatState.isSelectionMode &&
                                            !_recordingVoice)
                                          SliverToBoxAdapter(
                                            child: SizedBox(
                                              height: 76 +
                                                  (chatState.replyTo != null ||
                                                          chatState.editDraft !=
                                                              null
                                                      ? 52.0
                                                      : 0.0) +
                                                  MediaQuery.paddingOf(context)
                                                      .bottom,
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
                          bottom: 76 +
                              (chatState.replyTo != null ||
                                      chatState.editDraft != null
                                  ? 52.0
                                  : 0.0) +
                              MediaQuery.paddingOf(context).bottom,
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
                      if (widget.browseMode == null &&
                          !(chatState.chat != null &&
                              !chatState.chat!.isAvailable) &&
                          !widget.isMessageRequest &&
                          !(chatState.chat?.requestStatus == 'pending' &&
                              chatState.chat?.initiatedById == myProfileId &&
                              messages.any((m) =>
                                  !m.isUnsent &&
                                  m.status != MessageStatus.failed)) &&
                          chatState.chat?.requestStatus != 'rejected' &&
                          !chatState.isSelectionMode &&
                          !_recordingVoice)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ChatComposerBar(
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
                            onPickFileTap: _pickGenericFile,
                            pendingFilePreview: _pendingP2pFile == null
                                ? null
                                : P2pFilePreviewStrip(
                                    fileName: _pendingP2pFile!.name,
                                    fileSize: _pendingP2pFileSize,
                                    mime: _guessP2pMime(
                                      _pendingP2pFile!.extension,
                                    ),
                                    onClear: () => setState(() {
                                      _pendingP2pFile = null;
                                      _pendingP2pFileSize = 0;
                                    }),
                                    onSend: _sendPendingP2pFile,
                                    isSending: chatState.isSending,
                                  ),
                            onMicTap: () {
                              if (!_requireVerifiedEmail('voice notes')) return;
                              if (_showMediaDrawer) {
                                unawaited(
                                  MusicPlaybackController.instance.stop(),
                                );
                              }
                              setState(() {
                                _showMediaDrawer = false;
                                _mediaDrawerExpanded = false;
                                _recordingVoice = true;
                              });
                            },
                            onCancelReply: () => ref
                                .read(chatProvider(widget.chatId).notifier)
                                .clearReplyTo(),
                            onCancelEdit: () {
                              ref
                                  .read(chatProvider(widget.chatId).notifier)
                                  .clearEditDraft();
                              _messageController.clear();
                            },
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
                                _closeMediaDrawer();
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
                else if (chatState.chat != null && !chatState.chat!.isAvailable)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'This account is unavailable. You cannot send messages or make calls.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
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
                            icon: const HugeIcon(
                                icon: HugeIcons.strokeRoundedCheck),
                            label: const Text('Accept'),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (chatState.chat?.requestStatus == 'pending' &&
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
                else if (chatState.chat?.requestStatus == 'rejected')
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
                  ChatSelectionBar(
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
                      _sendMediaEnvelope(
                        bytes,
                        MediaKind.voice,
                        durationMs: durationMs,
                        mimeType: mimeType,
                      );
                    },
                  ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: _showMediaDrawer &&
                          !_mediaDrawerExpanded &&
                          ref.read(authProvider).user != null
                      ? Builder(
                          builder: (context) {
                            final viewTop =
                                MediaQuery.viewPaddingOf(context).top;
                            final padTop = MediaQuery.paddingOf(context).top;
                            final topInset =
                                viewTop > padTop ? viewTop : padTop;
                            final drawerHeight =
                                (MediaQuery.sizeOf(context).height - topInset) *
                                    0.60;
                            return SizedBox(height: drawerHeight + 12);
                          },
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
        if (_showMediaDrawer && ref.read(authProvider).user != null)
          Positioned.fill(
            child: SafeArea(
              top: true,
              bottom: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Material(
                  type: MaterialType.transparency,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: KlipyMediaDrawer(
                      key: _mediaDrawerKey,
                      userId: ref.read(authProvider).user!.id,
                      onPicked: _handleMediaDrawerPick,
                      onExpandedChanged: (expanded) =>
                          setState(() => _mediaDrawerExpanded = expanded),
                      onClose: _closeMediaDrawer,
                    ),
                  ),
                ),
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
    final otherName = conv?.otherName?.trim();
    final title = otherName == null || otherName.isEmpty
        ? conv?.otherUsername
        : otherName;

    return AppBar(
      backgroundColor: colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: !widget.embeddedInSplitPane,
      leadingWidth: widget.embeddedInSplitPane ? null : 48,
      titleSpacing: widget.embeddedInSplitPane ? null : 2,
      leading: widget.embeddedInSplitPane
          ? null
          : IconButton(
              icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowLeft02, size: 24),
              onPressed: () {
                if (_showMediaDrawer) {
                  _closeMediaDrawer();
                  return;
                }
                context.pop();
              },
              tooltip: 'Back',
            ),
      title: conv == null
          // Chat still loading: avatar + name placeholder keeps the header shape without printing throwaway text like "Chat".
          ? const Row(
              children: [
                SkeletonCircle(size: 36),
                SizedBox(width: 8),
                Expanded(child: SkeletonBox(height: 14)),
              ],
            )
          : Row(
              children: [
                GestureDetector(
                  onTap: () {
                    if (conv.isGroup) {
                      unawaited(_openGroupInfo());
                    } else {
                      context.push('/${conv.otherUsername}');
                    }
                  },
                  child: conv.isGroup
                      ? GroupAvatar(
                          groupName: conv.otherName ?? conv.otherUsername,
                          avatarUrl: conv.otherAvatarUrl,
                          size: 36,
                        )
                      : UserAvatar(username: conv.otherUsername, radius: 18),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      if (conv.isGroup) {
                        unawaited(_openGroupInfo());
                      } else {
                        context.push('/c/${widget.chatId}/info');
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title ??
                                (conv.isAvailable
                                    ? conv.otherUsername
                                    : 'Unavailable user'),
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
                          if (conv.isGroup)
                            Text(
                              conv.memberCount > 0
                                  ? '${conv.memberCount} members'
                                  : 'Group chat',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    fontSize: 11,
                                  ),
                            )
                          else if (conv.isAvailable)
                            Text(
                              '@${conv.otherUsername}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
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
        if (conv != null &&
            (ref
                    .watch(chatsProvider)
                    .chats
                    .where((c) => c.id == widget.chatId)
                    .firstOrNull
                    ?.hasActiveCall ??
                conv.hasActiveCall))
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: () {
                final liveChat = ref
                        .read(chatsProvider)
                        .chats
                        .where((c) => c.id == widget.chatId)
                        .firstOrNull ??
                    conv;
                unawaited(
                  ref.read(callProvider.notifier).joinCall(
                        chatId: widget.chatId,
                        callId: liveChat.activeCallId ?? conv.activeCallId,
                        peerProfileId: conv.otherProfileId,
                        peerUsername: conv.otherUsername,
                        peerDisplayName: conv.otherName,
                        peerAvatarUrl:
                            AvatarUrlResolver.getCached(conv.otherUsername),
                        type:
                            (liveChat.activeCallMode ?? conv.activeCallMode) ==
                                    'video'
                                ? CallMediaType.video
                                : CallMediaType.voice,
                        isGroupCall: conv.isGroup ||
                            liveChat.activeCallIsGroup ||
                            conv.activeCallIsGroup,
                        participantCount:
                            liveChat.activeCallParticipantCount > 0
                                ? liveChat.activeCallParticipantCount
                                : conv.activeCallParticipantCount,
                      ),
                );
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF34C759),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              icon: const HugeIcon(
                icon: HugeIcons.strokeRoundedCall02,
                size: 16,
                color: Colors.white,
              ),
              label: const Text(
                'Join',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          )
        else ...[
          IconButton(
            onPressed: conv == null || !conv.isAvailable
                ? null
                : () {
                    unawaited(
                      ref.read(callProvider.notifier).startCall(
                            chatId: widget.chatId,
                            peerProfileId: conv.otherProfileId,
                            peerUsername: conv.otherUsername,
                            peerDisplayName: conv.otherName,
                            peerAvatarUrl:
                                AvatarUrlResolver.getCached(conv.otherUsername),
                            type: CallMediaType.voice,
                          ),
                    );
                  },
            icon: const HugeIcon(
              icon: HugeIcons.strokeRoundedCall02,
              size: 22,
            ),
            tooltip: 'Voice call',
          ),
          IconButton(
            onPressed: conv == null || !conv.isAvailable
                ? null
                : () {
                    unawaited(
                      ref.read(callProvider.notifier).startCall(
                            chatId: widget.chatId,
                            peerProfileId: conv.otherProfileId,
                            peerUsername: conv.otherUsername,
                            peerDisplayName: conv.otherName,
                            peerAvatarUrl:
                                AvatarUrlResolver.getCached(conv.otherUsername),
                            type: CallMediaType.video,
                          ),
                    );
                  },
            icon: const HugeIcon(
              icon: HugeIcons.strokeRoundedVideo01,
              size: 22,
            ),
            tooltip: 'Video call',
          ),
        ],
      ],
    );
  }

  Future<void> _openGroupInfo() async {
    final groupApi = GroupApiService(ref.read(secureKeysProvider));
    final myProfileId = ref.read(authProvider).activeProfile?.id ?? '';
    try {
      final detail = await groupApi.getGroup(widget.chatId);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatInfoScreen.forGroup(
            group: detail,
            myProfileId: myProfileId,
            groupApi: groupApi,
            onLeftGroup: () {
              Navigator.of(context).pop();
              if (mounted) context.go('/inbox');
            },
          ),
        ),
      );
    } catch (_) {}
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  Future<void> _jumpToPinnedMessage(String messageId) async {
    final existing = ref
        .read(chatProvider(widget.chatId))
        .messages
        .any((m) => m.id == messageId);
    if (!existing) {
      final loaded = await ref
          .read(chatProvider(widget.chatId).notifier)
          .loadAroundMessage(messageId);
      if (!loaded || !mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_scrollToParentReply(messageId));
      });
      return;
    }
    await _scrollToParentReply(messageId);
  }

  Future<void> _openForwardSheet(Message message) async {
    final text = message.decryptedText;
    if (!message.isForwardable || text == null || text.isEmpty) return;
    final chats = ref
        .read(chatsProvider)
        .chats
        .where((c) => c.id != widget.chatId && c.isAvailable && !c.isGroup)
        .toList();
    if (!mounted) return;
    final byProfileId = <String, Chat>{
      for (final c in chats) c.otherProfileId: c,
    };
    final recipients = [
      for (final c in chats)
        SuggestedProfile(
          id: c.otherProfileId,
          username: c.otherUsername,
          name: c.otherName,
          avatarUrl: c.otherAvatarUrl,
        ),
    ];
    final notifier = ref.read(chatProvider(widget.chatId).notifier);
    await ForwardSheet.show(
      context,
      recipients: recipients,
      onSendSeparately: (selected, note) async {
        final targets = [
          for (final p in selected)
            if (byProfileId[p.id] != null) byProfileId[p.id]!,
        ];
        final results = await Future.wait(
          targets.map((target) async {
            try {
              await notifier.forwardMessageTo(
                targetChatId: target.id,
                recipientId: target.otherProfileId,
                text: text,
              );
              if (note.isNotEmpty) {
                await notifier.forwardMessageTo(
                  targetChatId: target.id,
                  recipientId: target.otherProfileId,
                  text: note,
                );
              }
              return true;
            } catch (_) {
              return false;
            }
          }),
        );
        final successCount = results.where((ok) => ok).length;
        final failureCount = results.length - successCount;
        if (!mounted) return;
        final msg = failureCount == 0
            ? (successCount == 1
                ? 'Forwarded to @${targets.first.otherUsername}'
                : 'Forwarded to $successCount chats')
            : 'Forwarded to $successCount, failed for $failureCount';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            duration: const Duration(seconds: 2),
          ),
        );
      },
      onSendToNewGroup: (selected, note) async {
        final groupApi = GroupApiService(ref.read(secureKeysProvider));
        final group = await groupApi.createGroup(
          memberProfileIds: [for (final p in selected) p.id],
        );
        final asChat = Chat.fromGroupDetail(group);
        unawaited(ref.read(chatsProvider.notifier).upsertChat(asChat));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Created group "${group.name}"')),
          );
        }
      },
    );
  }
}

class _PinnedMessageBanner extends StatelessWidget {
  const _PinnedMessageBanner({
    required this.message,
    required this.onTap,
    required this.onUnpin,
  });

  final Message message;
  final VoidCallback onTap;
  final VoidCallback onUnpin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bannerColor = isDark ? cs.surfaceContainerHigh : cs.surfaceContainer;
    return Material(
      color: bannerColor,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: isDark ? Colors.grey.shade800 : Colors.grey.shade300,
                width: 0.75,
              ),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: isDark ? 0.14 : 0.08),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedPin,
                  size: 16,
                  color: cs.onSurface.withValues(alpha: isDark ? 0.85 : 0.72),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message.replyPreviewLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              IconButton(
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedCancel01,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                tooltip: 'Unpin',
                visualDensity: VisualDensity.compact,
                onPressed: onUnpin,
              ),
            ],
          ),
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
