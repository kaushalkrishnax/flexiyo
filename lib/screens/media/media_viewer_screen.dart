import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:share_plus/share_plus.dart';

// Full screen image viewer; supports horizontal swiping across loaded chat photos.
class MediaViewerScreen extends StatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.message,
    this.galleryMessages,
    this.initialIndex = 0,
  });

  final Message message;
  final List<Message>? galleryMessages;
  final int initialIndex;

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  PageController? _pageController;

  @override
  void initState() {
    super.initState();
    final gallery = widget.galleryMessages;
    if (gallery != null && gallery.length > 1) {
      final safeIndex = widget.initialIndex.clamp(0, gallery.length - 1);
      _pageController = PageController(initialPage: safeIndex);
    }
  }

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gallery = widget.galleryMessages;
    final controller = _pageController;
    if (gallery == null || gallery.length <= 1 || controller == null) {
      return _MediaViewerSinglePage(message: widget.message);
    }
    return PageView.builder(
      controller: controller,
      itemCount: gallery.length,
      itemBuilder: (context, index) => _MediaViewerSinglePage(
        key: ValueKey('viewer_${gallery[index].id}'),
        message: gallery[index],
      ),
    );
  }
}

class _MediaViewerSinglePage extends ConsumerStatefulWidget {
  const _MediaViewerSinglePage({super.key, required this.message});

  final Message message;

  @override
  ConsumerState<_MediaViewerSinglePage> createState() =>
      _MediaViewerSinglePageState();
}

class _MediaViewerSinglePageState extends ConsumerState<_MediaViewerSinglePage>
    with WidgetsBindingObserver {
  Uint8List? _bytes;
  bool _loading = true;
  bool _expired = false;
  bool _viewPingSent = false;
  bool _appResumed = true;
  String? _error;
  Offset _dragOffset = Offset.zero;
  UserProfile? _senderProfile;

  final TextEditingController _replyCtrl = TextEditingController();
  bool _hasReplyText = false;

  bool get _isViewLimited {
    final policy = widget.message.mediaRef?.policy;
    return policy == ViewPolicy.once || policy == ViewPolicy.twice;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(ScreenSecurity.setSecure(true));
    _replyCtrl.addListener(() {
      final hasText = _replyCtrl.text.trim().isNotEmpty;
      if (hasText != _hasReplyText && mounted) {
        setState(() => _hasReplyText = hasText);
      }
    });
    _loadSenderProfile();
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _replyCtrl.dispose();
    unawaited(ScreenSecurity.setSecure(false));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (_appResumed) _maybeSendViewPing();
  }

  Future<void> _loadSenderProfile() async {
    final senderId = widget.message.senderId;
    try {
      final active = ref.read(authProvider).activeProfile;
      if (active != null && active.id == senderId) {
        if (mounted) setState(() => _senderProfile = active);
        return;
      }
      final row = await LocalDb.instance.getUserProfile(senderId);
      if (row != null && mounted) {
        setState(() => _senderProfile = UserProfile.fromJson(row));
        return;
      }
      final fetched = await ref.read(apiServiceProvider).getProfile(senderId);
      if (mounted) setState(() => _senderProfile = fetched);
    } catch (_) {}
  }

  void _maybeSendViewPing() {
    if (_viewPingSent || _bytes == null || !_appResumed || !mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final mediaRef = widget.message.mediaRef;
    if (mediaRef == null || mediaRef.policy == ViewPolicy.unlimited) return;
    final myProfileId = ref.read(authProvider).activeProfileId;
    if (myProfileId != null && widget.message.senderId == myProfileId) return;

    _viewPingSent = true;
    unawaited(ref.read(mediaServiceProvider).markViewed(mediaRef.id));
  }

  Future<void> _load() async {
    final mediaRef = widget.message.mediaRef;
    if (mediaRef == null) {
      setState(() {
        _loading = false;
        _error = 'Unsupported media';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _expired = false;
    });
    try {
      final bytes =
          await ref.read(mediaServiceProvider).fetchAndDecrypt(mediaRef);
      if (mounted) {
        setState(() {
          _bytes = bytes;
          _loading = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _maybeSendViewPing();
        });
      }
    } on MediaExpiredException {
      if (mounted) {
        setState(() {
          _expired = true;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _downloadMedia() async {
    if (_isViewLimited || _bytes == null) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              _bytes!,
              mimeType: 'image/jpeg',
              name: 'flexiyo_${widget.message.id}.jpg',
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not export image: $e')),
      );
    }
  }

  Future<void> _sendReply() async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty) return;
    _replyCtrl.clear();
    final notifier = ref.read(chatProvider(widget.message.chatId).notifier);
    notifier.setReplyTo(widget.message);
    await notifier.sendMessage(text);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  String _relativeTime(DateTime createdAt) {
    final diff = DateTime.now().difference(createdAt.toLocal());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return '1 day ago';
    return '${diff.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final myProfileId = auth.activeProfileId;
    final isMine =
        myProfileId != null && widget.message.senderId == myProfileId;
    final chatsState = ref.watch(chatsProvider);
    final matchingChat = chatsState.chats
        .where((c) => c.id == widget.message.chatId)
        .firstOrNull;

    final senderUsername = isMine
        ? (auth.activeProfile?.username ?? 'You')
        : (_senderProfile?.username ?? matchingChat?.otherUsername ?? 'User');
    final senderName = isMine
        ? (auth.activeProfile?.name?.isNotEmpty == true
            ? auth.activeProfile!.name!
            : senderUsername)
        : (_senderProfile?.name?.isNotEmpty == true
            ? _senderProfile!.name!
            : senderUsername);

    final canDownload = !_isViewLimited && _bytes != null;

    return Scaffold(
      backgroundColor: const Color(0xFF1A1612),
      body: SafeArea(
        child: GestureDetector(
          onVerticalDragUpdate: (d) {
            setState(() => _dragOffset += Offset(0, d.delta.dy));
          },
          onVerticalDragEnd: (d) {
            if (_dragOffset.dy.abs() > 120 ||
                d.velocity.pixelsPerSecond.dy.abs() > 700) {
              Navigator.of(context).pop();
            } else {
              setState(() => _dragOffset = Offset.zero);
            }
          },
          child: Transform.translate(
            offset: _dragOffset,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedX,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      UserAvatar(username: senderUsername, radius: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              senderName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              _relativeTime(widget.message.createdAt),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: canDownload ? _downloadMedia : null,
                        icon: HugeIcon(
                          icon: HugeIcons.strokeRoundedDownload01,
                          color: canDownload
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.30),
                          size: 24,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: _content(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      children: [
                        Opacity(
                          opacity: 0.55,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: HugeIcon(
                                icon: HugeIcons.strokeRoundedCamera01,
                                color: Color(0xFF1A1612),
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _replyCtrl,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                            ),
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendReply(),
                            decoration: InputDecoration(
                              hintText: 'Reply...',
                              hintStyle: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 15,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        if (_hasReplyText)
                          IconButton(
                            onPressed: _sendReply,
                            icon: const HugeIcon(
                              icon: HugeIcons.strokeRoundedSent,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white70),
      );
    }
    if (_expired) {
      return _placeholder(
        icon: HugeIcons.strokeRoundedEyeOff,
        title: 'Media no longer available',
        subtitle: 'This photo reached its view limit.',
      );
    }
    if (_error != null || _bytes == null) {
      return _placeholder(
        icon: HugeIcons.strokeRoundedCloudOff,
        title: 'Could not load media',
        subtitle: 'Check your connection and try again.',
        action: TextButton(
          onPressed: _load,
          child: const Text('Retry', style: TextStyle(color: Colors.white)),
        ),
      );
    }
    return Center(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: InteractiveViewer(
          maxScale: 4,
          child: Image.memory(_bytes!, fit: BoxFit.contain),
        ),
      ),
    );
  }

  Widget _placeholder({
    required List<List<dynamic>> icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          HugeIcon(icon: icon, size: 44, color: Colors.white54),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 13,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 10), action],
        ],
      ),
    );
  }
}
