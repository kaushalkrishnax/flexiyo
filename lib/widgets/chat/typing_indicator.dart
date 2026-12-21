import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:material_ui/material_ui.dart';

class TypingIndicator extends StatefulWidget {
  const TypingIndicator({
    super.key,
    this.avatarUrl,
    this.fallbackText = '?',
  });

  final String? avatarUrl;
  final String fallbackText;

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const _dotCount = 3;
  static const _cycleDuration = Duration(milliseconds: 900);
  static const _dotSize = 7.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _cycleDuration)
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleBg =
        isDark ? const Color(0xFF191D28) : const Color(0xFFF1F2F4);
    final activeDotColor = isDark ? Colors.white : const Color(0xFF000B13);
    final inactiveDotColor = isDark
        ? Colors.white.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.28);

    return Padding(
      padding: const EdgeInsets.only(top: 5.5, bottom: 5.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          CachedAvatar(
            url: widget.avatarUrl,
            size: 28,
            fallbackText: widget.fallbackText,
          ),
          const SizedBox(width: 8),
          Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: bubbleBg,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomRight: Radius.circular(20),
                bottomLeft: Radius.circular(4),
              ),
            ),
            child: Center(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final activeDot = (_controller.value * _dotCount)
                      .floor()
                      .clamp(0, _dotCount - 1);
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List.generate(_dotCount, (i) {
                      return Padding(
                        padding: EdgeInsets.only(
                          right: i < _dotCount - 1 ? 4 : 0,
                        ),
                        child: Container(
                          width: _dotSize,
                          height: _dotSize,
                          decoration: BoxDecoration(
                            color: i == activeDot
                                ? activeDotColor
                                : inactiveDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
