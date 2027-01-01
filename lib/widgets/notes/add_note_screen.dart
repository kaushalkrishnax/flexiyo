import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/share_with_audience_sheet.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/media/music_browser_view.dart';
import 'package:flexiyo/widgets/notes/note_media_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

const List<List<String>> _kBubbleColorGroups = [
  ['#B892FF', '#7B42F6', '#4C14B8', '#FF99F5', '#D904B5', '#8C0B7A'],
  ['#93C5FD', '#3B82F6', '#1D4ED8', '#67E8F9', '#06B6D4', '#0E7490'],
  ['#86EFAC', '#22C55E', '#15803D', '#BEF264', '#84CC16', '#4D7C0F'],
  ['#FDE047', '#FACC15', '#CA8A04', '#FDBA74', '#F97316', '#C2410C'],
  ['#FCA5A5', '#EF4444', '#B91C1C', '#F9A8D4', '#EC4899', '#BE185D'],
  [kNoteDefaultColorHex, '#3A3D47', '#525663', '#6E7382', '#9CA0AC', '#E5E7EB'],
];

class AddNoteScreen extends ConsumerStatefulWidget {
  const AddNoteScreen({
    super.key,
    this.initialPlaceholder,
  });

  final String? initialPlaceholder;

  static Future<bool> show(
    BuildContext context, {
    String? initialPlaceholder,
  }) async {
    final result = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (_) => AddNoteScreen(initialPlaceholder: initialPlaceholder),
      ),
    );
    return result == true;
  }

  @override
  ConsumerState<AddNoteScreen> createState() => _AddNoteScreenState();
}

class _AddNoteScreenState extends ConsumerState<AddNoteScreen> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final PageController _colorPageController = PageController(initialPage: 0);
  final _playback = MusicPlaybackController.instance;

  MusicTrackRef? _selectedMusic;
  String? _selectedColor;
  String? _draftColor;
  int _colorPage = 0;
  bool _isBubbleEditor = false;
  NoteAudience _audience = NoteAudience.friends;
  bool _submitting = false;
  late final String _emptyPlaceholder =
      widget.initialPlaceholder ?? pickRandomNotePlaceholder();
  String _songPlaceholder = pickRandomNotePlaceholder(hasSong: true);

  bool get _canShare =>
      _textController.text.trim().isNotEmpty || _selectedMusic != null;

  bool get _hasEdits =>
      _textController.text.trim().isNotEmpty ||
      _selectedMusic != null ||
      _selectedColor != null;

  void _refocusText() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isBubbleEditor) {
        _focusNode.requestFocus();
      }
    });
  }

  Future<void> _handleClose() async {
    if (_isBubbleEditor) {
      _cancelBubbleEditor();
      return;
    }
    if (!_hasEdits) {
      Navigator.of(context).pop(false);
      return;
    }
    _focusNode.unfocus();
    final discard = await ConfirmPopup.show(
      context,
      title: 'Discard note?',
      message: 'Your changes will be lost if you leave now.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
      destructive: true,
    );
    if (!mounted) return;
    if (discard) {
      Navigator.of(context).pop(false);
    } else {
      _refocusText();
    }
  }

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isBubbleEditor) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _playback.stop();
    _textController.dispose();
    _focusNode.dispose();
    _colorPageController.dispose();
    super.dispose();
  }

  int _findGroupIndex(String? hex) {
    if (hex == null) return 0;
    final normalized = hex.toUpperCase();
    for (var i = 0; i < _kBubbleColorGroups.length; i++) {
      if (_kBubbleColorGroups[i].any((c) => c.toUpperCase() == normalized)) {
        return i;
      }
    }
    return 0;
  }

  void _enterBubbleEditor() {
    _focusNode.unfocus();
    final page = _findGroupIndex(_selectedColor);
    setState(() {
      _draftColor = _selectedColor;
      _colorPage = page;
      _isBubbleEditor = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_colorPageController.hasClients) {
        _colorPageController.jumpToPage(page);
      }
    });
  }

  void _applyBubbleColorAndEditText() {
    setState(() {
      _selectedColor = _draftColor == kNoteDefaultColorHex ? null : _draftColor;
      _isBubbleEditor = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _clearBubbleColor() {
    setState(() {
      _selectedColor = null;
      _draftColor = null;
      _isBubbleEditor = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _cancelBubbleEditor() {
    setState(() {
      _draftColor = _selectedColor;
      _isBubbleEditor = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _openMusicPicker() async {
    _focusNode.unfocus();
    final picked = await showModalBottomSheet<MusicTrackRef>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return SizedBox(
          height: MediaQuery.sizeOf(sheetCtx).height,
          child: Column(
            children: [
              const SizedBox(height: 10),
              const NoteSheetHandle(),
              const SizedBox(height: 8),
              Expanded(
                child: MusicBrowserView(
                  onBack: () => Navigator.of(sheetCtx).pop(),
                  onSend: (track) {
                    Navigator.of(sheetCtx).pop(track);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedMusic = picked;
        _songPlaceholder = pickRandomNotePlaceholder(hasSong: true);
      });
      await _playback.playOrRestart(picked, loop: true);
    }
    _refocusText();
  }

  void _removeMusic() {
    _playback.stop();
    setState(() => _selectedMusic = null);
    _refocusText();
  }

  Future<void> _openAudienceSheet() async {
    _focusNode.unfocus();
    final result = await ShareWithAudienceSheet.show(
      context,
      initialAudience: _audience.apiValue,
    );
    if (!mounted) return;
    if (result != null) {
      setState(() {
        _audience = NoteAudience.fromApi(result.audience);
      });
    }
    _refocusText();
  }

  Future<void> _submit() async {
    if (!_canShare || _submitting) return;
    setState(() => _submitting = true);
    try {
      await ref.read(notesProvider.notifier).createOrReplace(
            text: _textController.text,
            color: _selectedColor,
            music: _selectedMusic,
            audience: _audience,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not share note: $e')),
      );
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final profile = ref.watch(authProvider).activeProfile;
    final activeColor = _isBubbleEditor ? _draftColor : _selectedColor;
    final bubbleBg = resolveNoteColor(activeColor, isDark: isDark);
    final bubbleFg = resolveNoteTextColor(bubbleBg);
    final artistFg = bubbleFg.withValues(alpha: 0.62);
    final accentPink = cs.primary;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleClose();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 52,
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _handleClose,
                      icon: _isBubbleEditor
                          ? HugeIcon(
                              icon: HugeIcons.strokeRoundedChevronLeft,
                              size: 28,
                              color: cs.onSurface,
                            )
                          : HugeIcon(
                              icon: HugeIcons.strokeRoundedCancel01,
                              size: 26,
                              color: cs.onSurface,
                            ),
                    ),
                    if (_isBubbleEditor)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 48),
                          child: Text(
                            'Bubble Editor',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: _isBubbleEditor ? 0 : (bottomInset * 0.45),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            Positioned(
                              bottom: 0,
                              child: Stack(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      right: 6,
                                      bottom: 2,
                                    ),
                                    child: UserAvatar(
                                      username: profile?.username ?? 'You',
                                      avatarUrl: profile?.avatarUrl,
                                      radius: 54,
                                    ),
                                  ),
                                  if (!_isBubbleEditor)
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: GestureDetector(
                                        onTap: _enterBubbleEditor,
                                        behavior: HitTestBehavior.opaque,
                                        child: Container(
                                          width: 30,
                                          height: 30,
                                          decoration: BoxDecoration(
                                            color: cs.surfaceContainerHighest,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: cs.surface,
                                              width: 2.5,
                                            ),
                                          ),
                                          child: Center(
                                            child: HugeIcon(
                                              icon: HugeIcons
                                                  .strokeRoundedPalette,
                                              size: 16,
                                              color: accentPink,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 84),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Stack(
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: 6,
                                          right: 6,
                                          left: 6,
                                        ),
                                        child: GestureDetector(
                                          onTap: _isBubbleEditor
                                              ? _applyBubbleColorAndEditText
                                              : () => _focusNode.requestFocus(),
                                          child: Container(
                                            width: _selectedMusic != null
                                                ? 120
                                                : null,
                                            constraints: const BoxConstraints(
                                              minWidth: 96,
                                              maxWidth: 120,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 9,
                                            ),
                                            decoration: BoxDecoration(
                                              color: bubbleBg,
                                              borderRadius:
                                                  BorderRadius.circular(24),
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (_selectedMusic != null) ...[
                                                  Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .center,
                                                    children: [
                                                      ValueListenableBuilder<
                                                          MusicPlaybackState>(
                                                        valueListenable:
                                                            _playback.state,
                                                        builder: (context,
                                                            pbState, _) {
                                                          final isPlaying = pbState
                                                                      .trackId ==
                                                                  _selectedMusic!
                                                                      .trackId &&
                                                              pbState.isActive;
                                                          return ValueListenableBuilder<
                                                              double>(
                                                            valueListenable:
                                                                _playback
                                                                    .progress,
                                                            builder: (context,
                                                                prog, _) {
                                                              return NoteProgressPlayButton(
                                                                isPlaying:
                                                                    isPlaying,
                                                                progress: pbState
                                                                            .trackId ==
                                                                        _selectedMusic!
                                                                            .trackId
                                                                    ? prog
                                                                    : 0.0,
                                                                size: 18,
                                                                iconColor:
                                                                    bubbleFg,
                                                                onTap: () =>
                                                                    _playback
                                                                        .togglePlay(
                                                                  _selectedMusic!,
                                                                ),
                                                              );
                                                            },
                                                          );
                                                        },
                                                      ),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Column(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .start,
                                                          children: [
                                                            NoteMarqueeText(
                                                              text:
                                                                  _selectedMusic!
                                                                      .title,
                                                              style: TextStyle(
                                                                color: bubbleFg,
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                              ),
                                                            ),
                                                            if (_selectedMusic!
                                                                .artist
                                                                .isNotEmpty) ...[
                                                              const SizedBox(
                                                                  height: 1),
                                                              Text(
                                                                _selectedMusic!
                                                                    .artist,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style:
                                                                    TextStyle(
                                                                  color:
                                                                      artistFg,
                                                                  fontSize:
                                                                      10.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                              ),
                                                            ],
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 4),
                                                ],
                                                IgnorePointer(
                                                  ignoring: _isBubbleEditor,
                                                  child: TextField(
                                                    controller: _textController,
                                                    focusNode: _focusNode,
                                                    autofocus: !_isBubbleEditor,
                                                    maxLength: 100,
                                                    minLines: 1,
                                                    maxLines: 4,
                                                    scrollPhysics:
                                                        const BouncingScrollPhysics(),
                                                    textAlign: TextAlign.center,
                                                    cursorColor: bubbleFg,
                                                    style: TextStyle(
                                                      color: bubbleFg,
                                                      fontSize: 16,
                                                      height: 1.22,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                    decoration: InputDecoration(
                                                      counterText: '',
                                                      isDense: true,
                                                      isCollapsed: true,
                                                      contentPadding:
                                                          EdgeInsets.zero,
                                                      border: InputBorder.none,
                                                      enabledBorder:
                                                          InputBorder.none,
                                                      focusedBorder:
                                                          InputBorder.none,
                                                      filled: false,
                                                      hintText: _selectedMusic !=
                                                              null
                                                          ? _songPlaceholder
                                                          : _emptyPlaceholder,
                                                      hintStyle: TextStyle(
                                                        color:
                                                            bubbleFg.withValues(
                                                          alpha: 0.55,
                                                        ),
                                                        fontSize: 16,
                                                        height: 1.22,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (_selectedMusic != null &&
                                          !_isBubbleEditor)
                                        Positioned(
                                          top: 0,
                                          right: 0,
                                          child: GestureDetector(
                                            onTap: _removeMusic,
                                            behavior: HitTestBehavior.opaque,
                                            child: Container(
                                              width: 24,
                                              height: 24,
                                              alignment: Alignment.center,
                                              child: Container(
                                                width: 20,
                                                height: 20,
                                                decoration: const BoxDecoration(
                                                  color: Colors.white,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Center(
                                                  child: HugeIcon(
                                                    icon: HugeIcons
                                                        .strokeRoundedCancel01,
                                                    size: 12,
                                                    color: Colors.black,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  ThoughtBubbleTail(
                                    color: bubbleBg,
                                    lumpSize: 13,
                                    dotSize: 6.5,
                                    gap: 3,
                                    offsetX: -28,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (!_isBubbleEditor) ...[
                          const SizedBox(height: 20),
                          Material(
                            color: _selectedMusic != null
                                ? accentPink.withValues(alpha: 0.16)
                                : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: InkWell(
                              onTap: _openMusicPicker,
                              borderRadius: BorderRadius.circular(14),
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedMusic02,
                                    color: accentPink,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (_isBubbleEditor)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 52,
                        child: PageView.builder(
                          controller: _colorPageController,
                          itemCount: _kBubbleColorGroups.length,
                          onPageChanged: (page) =>
                              setState(() => _colorPage = page),
                          itemBuilder: (context, groupIndex) {
                            final group = _kBubbleColorGroups[groupIndex];
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                for (final hex in group)
                                  _BubbleSwatch(
                                    hex: hex,
                                    selected: ((_draftColor == null &&
                                            hex == kNoteDefaultColorHex) ||
                                        (_draftColor?.toUpperCase() ==
                                            hex.toUpperCase())),
                                    onTap: () =>
                                        setState(() => _draftColor = hex),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < _kBubbleColorGroups.length; i++)
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == _colorPage
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.3),
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _applyBubbleColorAndEditText,
                          style: FilledButton.styleFrom(
                            backgroundColor: accentPink,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Apply',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _clearBubbleColor,
                        child: Text(
                          'Clear',
                          style: TextStyle(
                            color: accentPink,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 14 + bottomInset),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: _openAudienceSheet,
                        behavior: HitTestBehavior.opaque,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            HugeIcon(
                              icon: _audience == NoteAudience.closeFriends
                                  ? HugeIcons.strokeRoundedStar
                                  : HugeIcons.strokeRoundedUserGroup,
                              size: 18,
                              color: _audience == NoteAudience.closeFriends
                                  ? const Color(0xFF22C55E)
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Share with ${_audience.label}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurface,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedChevronRight,
                              size: 18,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: _canShare && !_submitting ? _submit : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: accentPink,
                          disabledBackgroundColor:
                              accentPink.withValues(alpha: 0.35),
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white54,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 11,
                          ),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Share',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleSwatch extends StatelessWidget {
  const _BubbleSwatch({
    required this.hex,
    required this.selected,
    required this.onTap,
  });

  final String hex;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = resolveNoteColor(hex, isDark: isDark);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? cs.onSurface : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    );
  }
}
