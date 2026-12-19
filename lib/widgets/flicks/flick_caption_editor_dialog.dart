import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const int _kCaptionMaxChars = 30;
const int _kCaptionMaxWords = 15;

Future<String?> showFlickCaptionEditor(
  BuildContext context, {
  String initialCaption = '',
}) {
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close caption editor',
    barrierColor: Colors.black.withValues(alpha: 0.80),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, __, ___) => _FlickCaptionEditorDialog(
      initialCaption: initialCaption,
    ),
  );
}

class _FlickCaptionEditorDialog extends StatefulWidget {
  const _FlickCaptionEditorDialog({required this.initialCaption});

  final String initialCaption;

  @override
  State<_FlickCaptionEditorDialog> createState() =>
      _FlickCaptionEditorDialogState();
}

class _FlickCaptionEditorDialogState extends State<_FlickCaptionEditorDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialCaption);
  }

  @override
  void dispose() {
    // Disposed here rather than after showGeneralDialog resolves so the exit
    // transition finishes before TextField detaches from the controller.
    _controller.dispose();
    super.dispose();
  }

  void _submit([String? value]) {
    final text = (value ?? _controller.text).trim().toUpperCase();
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final accentBlue = colorScheme.primary;
    final cancelGrey = colorScheme.onSurfaceVariant;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _submit,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned(
                top: 10,
                left: 14,
                right: 14,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(null),
                      child: Text(
                        'Cancel',
                        style: TextStyle(
                          color: cancelGrey,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _submit,
                      child: Text(
                        'Done',
                        style: TextStyle(
                          color: accentBlue,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: GestureDetector(
                    onTap: () {},
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      textAlign: TextAlign.center,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      maxLength: _kCaptionMaxChars,
                      maxLines: 1,
                      cursorColor: Colors.white,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                      inputFormatters: const [
                        _UppercaseWordLimitFormatter(
                          maxChars: _kCaptionMaxChars,
                          maxWords: _kCaptionMaxWords,
                        ),
                      ],
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        counterText: '',
                        hintText: 'ADD CAPTION',
                        hintStyle: TextStyle(
                          color: Colors.white38,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                      onSubmitted: _submit,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UppercaseWordLimitFormatter extends TextInputFormatter {
  const _UppercaseWordLimitFormatter({
    required this.maxChars,
    required this.maxWords,
  });

  final int maxChars;
  final int maxWords;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll('\n', ' ').toUpperCase();
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.length > maxWords) {
      return oldValue;
    }
    if (text.length > maxChars) {
      text = text.substring(0, maxChars);
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: newValue.selection.baseOffset.clamp(0, text.length),
      ),
    );
  }
}
