import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hugeicons/hugeicons.dart';

class FlexiyoBottomNavBar extends StatelessWidget {
  const FlexiyoBottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onSelectTab,
    required this.onOpenFlicks,
    this.avatarUrl,
    this.username = 'User',
    this.unreadChatsCount = 0,
  });

  final int currentIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenFlicks;
  final String? avatarUrl;
  final String username;
  final int unreadChatsCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    const double barContentHeight = 46.0;
    const double iconBoxSize = 26.0;
    final double iconBottomGap =
        (barContentHeight - iconBoxSize) / 2 + bottomPadding;
    final double orbRadius =
        (barContentHeight + bottomPadding - iconBottomGap).clamp(23.0, 28.0);
    final double orbSize = orbRadius * 2;
    final double totalHeight = orbRadius + barContentHeight + bottomPadding;

    final borderColor =
        isDark ? const Color(0xFF262B32) : const Color(0xFFDDE3EA);
    final activeColor = isDark ? Colors.white : Colors.black;
    final inactiveColor = cs.onSurfaceVariant;

    return SizedBox(
      height: totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Positioned(
            top: orbRadius,
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.only(bottom: bottomPadding),
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(
                  top: BorderSide(color: borderColor, width: 1),
                ),
              ),
              child: SizedBox(
                height: barContentHeight,
                child: Row(
                  children: [
                    Expanded(
                      child: _NavIconButton(
                        tooltip: 'Chats',
                        selected: currentIndex == 0,
                        onTap: () => onSelectTab(0),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            SizedBox(
                              width: iconBoxSize,
                              height: iconBoxSize,
                              child: Center(
                                child: HugeIcon(
                                  icon: HugeIcons.strokeRoundedMessage02,
                                  size: 23,
                                  color: currentIndex == 0
                                      ? activeColor
                                      : inactiveColor,
                                ),
                              ),
                            ),
                            if (unreadChatsCount > 0)
                              Positioned(
                                right: -3,
                                top: -2,
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: cs.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: orbSize + 16),
                    Expanded(
                      child: _NavIconButton(
                        tooltip: 'Search',
                        selected: currentIndex == 1,
                        onTap: () => onSelectTab(1),
                        child: SizedBox(
                          width: iconBoxSize,
                          height: iconBoxSize,
                          child: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedSearch01,
                              size: 23,
                              color: currentIndex == 1
                                  ? activeColor
                                  : inactiveColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: _NavIconButton(
                        tooltip: 'Profile',
                        selected: currentIndex == 2,
                        onTap: () => onSelectTab(2),
                        child: SizedBox(
                          width: iconBoxSize,
                          height: iconBoxSize,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: currentIndex == 2
                                  ? Border.all(
                                      color: activeColor,
                                      width: 1.8,
                                    )
                                  : null,
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(
                                currentIndex == 2 ? 2.0 : 0.0,
                              ),
                              child: CachedAvatar(
                                url: avatarUrl,
                                size: currentIndex == 2
                                    ? iconBoxSize - 4.0
                                    : iconBoxSize,
                                fallbackText: username,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            child: Semantics(
              button: true,
              label: 'Flicks',
              child: GestureDetector(
                onTap: onOpenFlicks,
                child: Container(
                  width: orbSize,
                  height: orbSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark ? const Color(0xFF171A1F) : Colors.white,
                    border: Border.all(color: borderColor, width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: SvgPicture.asset(
                        'assets/sicons/flexiyo_icon.svg',
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Image.asset(
                          'assets/images/app_icon.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavIconButton extends StatelessWidget {
  const _NavIconButton({
    required this.tooltip,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: Center(child: child),
      ),
    );
  }
}
