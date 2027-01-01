import 'package:flexiyo/widgets/chat/chat_composer_bar.dart';
import 'package:material_ui/material_ui.dart';

class PrivateFeedReplyComposer extends StatelessWidget {
  const PrivateFeedReplyComposer({
    super.key,
    required this.controller,
    required this.onSend,
    this.focusNode,
    this.hintText = 'Reply...',
    this.isSending = false,
    this.autofocus = false,
    this.emptyTrailing,
    this.outsideTrailing,
    this.pillColor,
    this.textColor,
    this.hintColor,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final VoidCallback onSend;
  final String hintText;
  final bool isSending;
  final bool autofocus;
  final Widget? emptyTrailing;
  final Widget? outsideTrailing;
  final Color? pillColor;
  final Color? textColor;
  final Color? hintColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bg = pillColor ??
        (isDark
            ? const Color(0xFF1F2229)
            : colorScheme.surfaceContainerHighest);
    final fg = textColor ?? (isDark ? Colors.white : Colors.black);
    final hint = hintColor ?? (isDark ? Colors.white54 : Colors.black45);
    final accentPink = colorScheme.primary;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasText = value.text.trim().isNotEmpty;
        final canSend = hasText && !isSending;

        return Row(
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        autofocus: autofocus,
                        enabled: !isSending,
                        textInputAction: TextInputAction.send,
                        minLines: 1,
                        maxLines: 3,
                        style: TextStyle(color: fg, fontSize: 15),
                        onSubmitted: (_) {
                          if (canSend) onSend();
                        },
                        decoration: InputDecoration(
                          hintText: hintText,
                          hintStyle: TextStyle(color: hint, fontSize: 15),
                          filled: false,
                          fillColor: Colors.transparent,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                        ),
                      ),
                    ),
                    if (!hasText && emptyTrailing != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: emptyTrailing!,
                      )
                    else
                      ComposerSendPillButton(
                        color: canSend
                            ? colorScheme.onPrimary
                            : colorScheme.onPrimary.withValues(alpha: 0.55),
                        backgroundColor: canSend
                            ? accentPink
                            : accentPink.withValues(alpha: 0.35),
                        tooltip: 'Send',
                        onTap: canSend ? onSend : null,
                      ),
                  ],
                ),
              ),
            ),
            if (outsideTrailing != null) ...[
              const SizedBox(width: 10),
              outsideTrailing!,
            ],
          ],
        );
      },
    );
  }
}
