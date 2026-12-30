import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class CompactSearchBar extends StatefulWidget {
  const CompactSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.focusNode,
    this.onClear,
    this.showBackOnNonEmpty = false,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final VoidCallback? onClear;
  final bool showBackOnNonEmpty;

  @override
  State<CompactSearchBar> createState() => _CompactSearchBarState();
}

class _CompactSearchBarState extends State<CompactSearchBar> {
  void _clear() {
    widget.controller.clear();
    widget.onChanged('');
    widget.onClear?.call();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _syncBackHandler() {
    if (widget.controller.text.isNotEmpty) {
      BackDismissRegistry.instance.register(this, _clear);
    } else {
      BackDismissRegistry.instance.unregister(this);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncBackHandler);
    _syncBackHandler();
  }

  @override
  void didUpdateWidget(covariant CompactSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncBackHandler);
      widget.controller.addListener(_syncBackHandler);
      _syncBackHandler();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncBackHandler);
    BackDismissRegistry.instance.unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fill = cs.surfaceContainerHighest.withValues(alpha: 0.72);

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, child) => PopScope(
        canPop: value.text.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || widget.controller.text.isEmpty) return;
          _clear();
        },
        child: child!,
      ),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s14),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(FlexiyoRadius.full),
        ),
        child: Row(
          children: [
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, value, _) {
                if (widget.showBackOnNonEmpty && value.text.isNotEmpty) {
                  return GestureDetector(
                    onTap: _clear,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  );
                }
                return HugeIcon(
                  icon: HugeIcons.strokeRoundedSearch01,
                  size: 18,
                  color: cs.onSurfaceVariant,
                );
              },
            ),
            const SizedBox(width: FlexiyoSpacing.s8),
            Expanded(
              child: Theme(
                data: Theme.of(context).copyWith(
                  inputDecorationTheme: const InputDecorationTheme(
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
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  onChanged: widget.onChanged,
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeSm,
                    color: cs.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    hintStyle: TextStyle(
                      fontSize: FlexiyoText.sizeSm,
                      color: cs.onSurfaceVariant,
                    ),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, value, _) {
                if (value.text.isEmpty) return const SizedBox.shrink();
                return GestureDetector(
                  onTap: () {
                    widget.controller.clear();
                    widget.onChanged('');
                    widget.onClear?.call();
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
