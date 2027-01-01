import 'dart:ui';

import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/widgets/chat/message_effects.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';

class ChatComposerBar extends ConsumerWidget {
  const ChatComposerBar({
    super.key,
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
    this.onPickFileTap,
    this.pendingFilePreview,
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
  final VoidCallback? onPickFileTap;
  final Widget? pendingFilePreview;
  final VoidCallback onCancelReply;
  final VoidCallback onCancelEdit;

  Future<void> _showMoreMenu(BuildContext btnContext) async {
    final selected = await showFlexiyoContextMenu(
      context: btnContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(btnContext),
      align: FlexiyoContextMenuAlign.right,
      items: const <FlexiyoContextMenuItem>[
        FlexiyoContextMenuItem(
          id: 'p2p',
          label: 'Share a File',
          icon: HugeIcons.strokeRoundedPeerToPeer02,
        ),
        FlexiyoContextMenuItem(
          id: 'draw',
          label: 'Draw',
          icon: HugeIcons.strokeRoundedCanvas,
          disabled: true,
        ),
      ],
    );
    if (selected == 'p2p') {
      onPickFileTap?.call();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bottomGapColor = Theme.of(context).scaffoldBackgroundColor;
    final glassFill = isDark
        ? const Color(0xFF1A1C22).withValues(alpha: 0.72)
        : Colors.white.withValues(alpha: 0.78);
    final glassBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);

    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: MediaQuery.paddingOf(context).bottom + 10,
          child: ColoredBox(color: bottomGapColor),
        ),
        SafeArea(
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
              if (pendingFilePreview != null) pendingFilePreview!,
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final hasText = value.text.trim().isNotEmpty;
                    final isUnchangedEdit = editDraft != null &&
                        value.text == (editDraft!.message.decryptedText ?? '');
                    final canSend = hasText && !isUnchangedEdit;
                    final isMultiline =
                        value.text.contains('\n') || value.text.length > 40;
                    final accentPink = colorScheme.primary;

                    return Row(
                      crossAxisAlignment: isMultiline
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                              child: Container(
                                constraints:
                                    const BoxConstraints(minHeight: 52),
                                decoration: BoxDecoration(
                                  color: glassFill,
                                  border: Border.all(color: glassBorder),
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
                                        tooltip: hasText
                                            ? 'Message effects'
                                            : 'Camera',
                                        onTap: hasText
                                            ? onEffectsTap
                                            : onCameraTap,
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
                                            focusedErrorBorder:
                                                InputBorder.none,
                                          ),
                                        ),
                                        child: TextField(
                                          controller: controller,
                                          focusNode: focusNode,
                                          onChanged: onChanged,
                                          onSubmitted: (_) => onSend(),
                                          minLines: 1,
                                          maxLines: 5,
                                          textInputAction:
                                              TextInputAction.newline,
                                          keyboardType: TextInputType.multiline,
                                          style: TextStyle(
                                            fontSize: 16,
                                            color: isDark
                                                ? Colors.white
                                                : Colors.black,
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
                                            focusedErrorBorder:
                                                InputBorder.none,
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
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black,
                                        tooltip: 'Voice note',
                                        onTap: onMicTap,
                                      ),
                                      const SizedBox(width: 4),
                                      _ComposerIconButton(
                                        icon: HugeIcons.strokeRoundedImage01,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black,
                                        tooltip: 'Gallery',
                                        onTap: onGalleryTap,
                                      ),
                                      const SizedBox(width: 4),
                                      _ComposerIconButton(
                                        icon: HugeIcons.strokeRoundedSticker,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black,
                                        extraRight:
                                            onPickFileTap == null ? 8 : 0,
                                        tooltip: 'Stickers & GIFs',
                                        onTap: onStickerTap,
                                      ),
                                      if (onPickFileTap != null) ...[
                                        const SizedBox(width: 4),
                                        Builder(
                                          builder: (btnContext) =>
                                              _ComposerIconButton(
                                            icon: HugeIcons
                                                .strokeRoundedPlusSignCircle,
                                            color: isDark
                                                ? Colors.white
                                                : Colors.black,
                                            extraRight: 8,
                                            tooltip: 'More',
                                            onTap: () =>
                                                _showMoreMenu(btnContext),
                                          ),
                                        ),
                                      ],
                                    ] else ...[
                                      ComposerSendPillButton(
                                        color: canSend
                                            ? Colors.white
                                            : Colors.white54,
                                        backgroundColor: canSend
                                            ? accentPink
                                            : accentPink.withValues(
                                                alpha: 0.35),
                                        tooltip: editDraft != null
                                            ? 'Update'
                                            : 'Send',
                                        onTap: canSend ? onSend : null,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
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
      ],
    );
  }
}

class ComposerSendPillButton extends StatelessWidget {
  const ComposerSendPillButton({
    super.key,
    required this.color,
    required this.backgroundColor,
    required this.tooltip,
    required this.onTap,
  });

  final Color color;
  final Color backgroundColor;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 5, right: 6, top: 4, bottom: 4),
      child: Material(
        color: backgroundColor,
        shape: const StadiumBorder(),
        child: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedSendHorizontal,
            size: 22,
            color: color,
          ),
          padding: EdgeInsets.zero,
          tooltip: tooltip,
          style: IconButton.styleFrom(
            splashFactory: NoSplash.splashFactory,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          constraints: const BoxConstraints(
            minWidth: 54,
            minHeight: 38,
          ),
          onPressed: onTap,
        ),
      ),
    );
  }
}

// Icon button inside the composer capsule.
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
    // Tight gaps between composer icons, per the reference layout; the padded material tap target is dropped so the 30x38 boxes keep their spacing.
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
