import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/screens/media/media_viewer_screen.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class PhotoStackGridScreen extends ConsumerStatefulWidget {
  const PhotoStackGridScreen({
    super.key,
    required this.messages,
    this.chatGalleryMessages,
  });

  final List<Message> messages;
  final List<Message>? chatGalleryMessages;

  @override
  ConsumerState<PhotoStackGridScreen> createState() =>
      _PhotoStackGridScreenState();
}

class _PhotoStackGridScreenState extends ConsumerState<PhotoStackGridScreen> {
  final Map<String, Uint8List> _bytesById = {};

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  void _loadAll() {
    final mediaService = ref.read(mediaServiceProvider);
    for (final msg in widget.messages) {
      final mediaRef = msg.mediaRef;
      if (mediaRef == null) continue;
      final mem = mediaService.getMemoryCachedBytes(mediaRef);
      if (mem != null && mem.isNotEmpty) {
        _bytesById[msg.id] = mem;
        continue;
      }
      if (mediaRef.id.startsWith('pending:')) continue;
      unawaited(_fetchOne(msg.id, mediaRef));
    }
  }

  Future<void> _fetchOne(String msgId, MediaRef mediaRef) async {
    try {
      final bytes =
          await ref.read(mediaServiceProvider).fetchAndDecrypt(mediaRef);
      if (!mounted || bytes.isEmpty) return;
      setState(() => _bytesById[msgId] = bytes);
    } catch (_) {}
  }

  void _openViewer(Message message) {
    final gallery = (widget.chatGalleryMessages != null &&
            widget.chatGalleryMessages!.isNotEmpty)
        ? widget.chatGalleryMessages!
        : widget.messages;
    final initialIndex = gallery.indexWhere((m) => m.id == message.id);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          message: message,
          galleryMessages: gallery,
          initialIndex: initialIndex >= 0 ? initialIndex : 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D10),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close, color: Colors.white, size: 28),
          tooltip: 'Close',
        ),
      ),
      body: GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.72,
        ),
        itemCount: widget.messages.length,
        itemBuilder: (context, index) {
          final msg = widget.messages[index];
          final bytes = _bytesById[msg.id];
          return GestureDetector(
            onTap: () => _openViewer(msg),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
                child: bytes != null
                    ? Image.memory(
                        bytes,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
                    : Center(
                        child: Icon(
                          Icons.photo_outlined,
                          color: Colors.white.withValues(alpha: 0.45),
                          size: 28,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
