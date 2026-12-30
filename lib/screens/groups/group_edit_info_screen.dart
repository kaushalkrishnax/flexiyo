import 'dart:typed_data';

import 'package:flexiyo/core/emoji_reactions.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/media/compact_search_bar.dart';
import 'package:flexiyo/widgets/profile/image_cropper_dialog.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Exact color palette reused from `lib/widgets/notes/add_note_screen.dart` (`_kBubbleColorGroups`).
const List<List<Color>> _kGroupAvatarGradients = [
  [Color(0xFFB892FF), Color(0xFF7B42F6)],
  [Color(0xFFFF99F5), Color(0xFFD904B5)],
  [Color(0xFF93C5FD), Color(0xFF3B82F6)],
  [Color(0xFF67E8F9), Color(0xFF06B6D4)],
  [Color(0xFF86EFAC), Color(0xFF22C55E)],
  [Color(0xFFBEF264), Color(0xFF84CC16)],
  [Color(0xFFFDE047), Color(0xFFFACC15)],
  [Color(0xFFFDBA74), Color(0xFFF97316)],
  [Color(0xFFFCA5A5), Color(0xFFEF4444)],
  [Color(0xFFF9A8D4), Color(0xFFEC4899)],
  [Color(0xFF4C14B8), Color(0xFF8C0B7A)],
  [Color(0xFF1D4ED8), Color(0xFF0E7490)],
];

const List<({String emoji, int gradientIndex})> _kPrebuiltPresets = [
  (emoji: '📚', gradientIndex: 2),
  (emoji: '🔥', gradientIndex: 6),
  (emoji: '🎉', gradientIndex: 9),
  (emoji: '💎', gradientIndex: 1),
  (emoji: '🏈', gradientIndex: 4),
  (emoji: '🌮', gradientIndex: 0),
  (emoji: '😎', gradientIndex: 2),
  (emoji: '❤️', gradientIndex: 7),
  (emoji: '✨', gradientIndex: 0),
  (emoji: '👀', gradientIndex: 8),
  (emoji: '🌈', gradientIndex: 0),
  (emoji: '🦄', gradientIndex: 3),
  (emoji: '🌻', gradientIndex: 0),
  (emoji: '🎂', gradientIndex: 1),
  (emoji: '👗', gradientIndex: 8),
  (emoji: '✌️', gradientIndex: 1),
  (emoji: '🎄', gradientIndex: 5),
  (emoji: '🌶️', gradientIndex: 7),
  (emoji: '🏡', gradientIndex: 4),
  (emoji: '📣', gradientIndex: 7),
  (emoji: '💅', gradientIndex: 8),
  (emoji: '☁️', gradientIndex: 2),
];

/// Change name and image screen matching image #2.
/// Layout: 2 action circles (`+`, gallery) + 22 presets = 24 circles (6 even rows of 4, no sparkle button).
class GroupEditInfoScreen extends StatefulWidget {
  const GroupEditInfoScreen({
    super.key,
    required this.group,
    required this.groupApi,
  });

  final GroupDetail group;
  final GroupApiService groupApi;

  @override
  State<GroupEditInfoScreen> createState() => _GroupEditInfoScreenState();
}

class _GroupEditInfoScreenState extends State<GroupEditInfoScreen> {
  final ImagePicker _picker = ImagePicker();
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.group.name);
  String? _selectedEmoji;
  int _selectedGradientIndex = 2;
  Uint8List? _croppedImageBytes;
  bool _clearedAvatar = false;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    final rawBytes = await picked.readAsBytes();
    if (!mounted) return;
    final cropped = await ImageCropperDialog.show(
      context,
      imageBytes: rawBytes,
      aspectRatio: 1.0,
      title: 'Crop Avatar (1:1)',
      maxOutputWidth: 512,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _croppedImageBytes = cropped;
      _selectedEmoji = null;
      _clearedAvatar = false;
    });
  }

  Future<void> _openEmojiBuilder() async {
    final result = await showModalBottomSheet<({String emoji, int gradientIndex})>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      isDismissible: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _EmojiAvatarBuilderSheet(
        initialEmoji: _selectedEmoji ?? '😎',
        initialGradientIndex: _selectedGradientIndex,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _selectedEmoji = result.emoji;
      _selectedGradientIndex = result.gradientIndex;
      _croppedImageBytes = null;
      _clearedAvatar = false;
    });
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      String? avatarUrl = _clearedAvatar ? '' : widget.group.avatarUrl;
      if (_selectedEmoji != null) {
        avatarUrl = 'emoji:$_selectedGradientIndex:$_selectedEmoji';
      }
      final updated = await widget.groupApi.updateGroup(
        widget.group.id,
        name: name,
        avatarUrl: _croppedImageBytes != null ? avatarUrl : avatarUrl,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update group: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildPreview(ColorScheme cs) {
    if (_croppedImageBytes != null) {
      return ClipOval(
        child: Image.memory(
          _croppedImageBytes!,
          width: 96,
          height: 96,
          fit: BoxFit.cover,
        ),
      );
    }
    if (_selectedEmoji != null) {
      final colors = _kGroupAvatarGradients[
          _selectedGradientIndex % _kGroupAvatarGradients.length];
      return Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        alignment: Alignment.center,
        child: Text(_selectedEmoji!, style: const TextStyle(fontSize: 44)),
      );
    }
    return UserAvatar(
      username: widget.group.name,
      avatarUrl: _clearedAvatar ? null : widget.group.avatarUrl,
      radius: 48,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasClearableAvatar = _croppedImageBytes != null ||
        _selectedEmoji != null ||
        (!_clearedAvatar && (widget.group.avatarUrl?.isNotEmpty ?? false));

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedCancel01,
            color: cs.onSurface,
            size: 24,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: FlexiyoSpacing.s12),
            child: GestureDetector(
              onTap: _saving ? null : _save,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedTick02,
                  color: cs.onPrimary,
                  size: 22,
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s16),
        children: [
          const SizedBox(height: FlexiyoSpacing.s12),
          Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                _buildPreview(cs),
                if (hasClearableAvatar)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _croppedImageBytes = null;
                        _selectedEmoji = null;
                        _clearedAvatar = true;
                      }),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: cs.onSurface,
                          shape: BoxShape.circle,
                          border: Border.all(color: cs.surface, width: 2),
                        ),
                        alignment: Alignment.center,
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedCancel01,
                          size: 12,
                          color: cs.surface,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: FlexiyoSpacing.s24),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: FlexiyoSpacing.s16,
              vertical: FlexiyoSpacing.s10,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FlexiyoRadius.base),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Group name',
                      style: TextStyle(
                        fontSize: FlexiyoText.size2xs,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_nameCtrl.text.length}/100',
                      style: TextStyle(
                        fontSize: FlexiyoText.size2xs,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: _nameCtrl,
                  maxLength: 100,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeSm,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                  decoration: const InputDecoration(
                    counterText: '',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.only(top: 6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: FlexiyoSpacing.s24),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: FlexiyoSpacing.s16,
              crossAxisSpacing: FlexiyoSpacing.s16,
            ),
            itemCount: 2 + _kPrebuiltPresets.length,
            itemBuilder: (context, index) {
              if (index == 0) {
                return GestureDetector(
                  onTap: _openEmojiBuilder,
                  child: Container(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedAdd01,
                      color: cs.onSurface,
                      size: 28,
                    ),
                  ),
                );
              }
              if (index == 1) {
                return GestureDetector(
                  onTap: _pickImage,
                  child: Container(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedImage02,
                      color: cs.onSurface,
                      size: 26,
                    ),
                  ),
                );
              }
              final preset = _kPrebuiltPresets[index - 2];
              final colors = _kGroupAvatarGradients[
                  preset.gradientIndex % _kGroupAvatarGradients.length];
              final isSelected = _selectedEmoji == preset.emoji &&
                  _selectedGradientIndex == preset.gradientIndex;
              return GestureDetector(
                onTap: () => setState(() {
                  _selectedEmoji = preset.emoji;
                  _selectedGradientIndex = preset.gradientIndex;
                  _croppedImageBytes = null;
                  _clearedAvatar = false;
                }),
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: colors,
                    ),
                    border: isSelected
                        ? Border.all(color: cs.onSurface, width: 2.5)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    preset.emoji,
                    style: const TextStyle(fontSize: 32),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: FlexiyoSpacing.s32),
        ],
      ),
    );
  }
}

/// Full-screen emoji avatar builder matching image #1 (no handle, no drag gestures).
class _EmojiAvatarBuilderSheet extends StatefulWidget {
  const _EmojiAvatarBuilderSheet({
    required this.initialEmoji,
    required this.initialGradientIndex,
  });

  final String initialEmoji;
  final int initialGradientIndex;

  @override
  State<_EmojiAvatarBuilderSheet> createState() =>
      _EmojiAvatarBuilderSheetState();
}

class _EmojiAvatarBuilderSheetState extends State<_EmojiAvatarBuilderSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late String _emoji = widget.initialEmoji;
  late int _gradientIndex = widget.initialGradientIndex;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors =
        _kGroupAvatarGradients[_gradientIndex % _kGroupAvatarGradients.length];
    final emojis = EmojiReactionData.smileysAndPeople;

    return Container(
      height: MediaQuery.sizeOf(context).height,
      color: cs.surface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FlexiyoSpacing.s8,
                vertical: FlexiyoSpacing.s6,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'Cancel',
                      style: TextStyle(color: cs.onSurface),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop((
                      emoji: _emoji,
                      gradientIndex: _gradientIndex,
                    )),
                    child: Text(
                      'Done',
                      style: TextStyle(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s8),
            Container(
              width: 108,
              height: 108,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
              ),
              alignment: Alignment.center,
              child: Text(_emoji, style: const TextStyle(fontSize: 52)),
            ),
            const SizedBox(height: FlexiyoSpacing.s20),
            SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: FlexiyoSpacing.s16,
                ),
                itemCount: _kGroupAvatarGradients.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(width: FlexiyoSpacing.s12),
                itemBuilder: (context, idx) {
                  final grad = _kGroupAvatarGradients[idx];
                  final selected = idx == _gradientIndex;
                  return GestureDetector(
                    onTap: () => setState(() => _gradientIndex = idx),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: grad,
                        ),
                        border: selected
                            ? Border.all(color: cs.onSurface, width: 2.5)
                            : null,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s16),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FlexiyoSpacing.s16,
              ),
              child: CompactSearchBar(
                controller: _searchCtrl,
                hintText: 'Search',
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(height: FlexiyoSpacing.s12),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.symmetric(
                  horizontal: FlexiyoSpacing.s12,
                ),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 6,
                  mainAxisSpacing: FlexiyoSpacing.s8,
                  crossAxisSpacing: FlexiyoSpacing.s8,
                ),
                itemCount: emojis.length,
                itemBuilder: (context, index) {
                  final e = emojis[index];
                  final selected = e == _emoji;
                  return GestureDetector(
                    onTap: () => setState(() => _emoji = e),
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected
                            ? cs.surfaceContainerHighest
                            : Colors.transparent,
                      ),
                      alignment: Alignment.center,
                      child: Text(e, style: const TextStyle(fontSize: 30)),
                    ),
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
