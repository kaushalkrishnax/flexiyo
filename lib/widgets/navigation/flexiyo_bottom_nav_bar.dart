import 'dart:ui';

import 'package:flexiyo/screens/flicks/flicks_overlay_screen.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hugeicons/hugeicons.dart';

class FlexiyoBottomNavBar extends StatelessWidget {
  const FlexiyoBottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onSelectTab,
    this.onOpenFlicks,
    this.avatarUrl,
    this.username = 'User',
    this.unreadChatsCount = 0,
  });

  final int currentIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback? onOpenFlicks;
  final String? avatarUrl;
  final String username;
  final int unreadChatsCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    const double barHeight = 66.0;
    const double iconSize = 28.0;

    final glassColor = isDark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.56)
        : const Color(0xFFF7F7FA).withValues(alpha: 0.64);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.75);
    final outerStrokeColor = isDark
        ? Colors.black.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.06);
    final activePillColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.07);
    final activeColor = isDark ? Colors.white : Colors.black;
    final inactiveColor = isDark
        ? Colors.white.withValues(alpha: 0.56)
        : Colors.black.withValues(alpha: 0.52);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        0,
        18,
        bottomPadding > 0 ? bottomPadding : 12,
      ),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Container(
            height: barHeight,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(34),
              border: Border.all(color: outerStrokeColor, width: 0.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(34),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: glassColor,
                    borderRadius: BorderRadius.circular(34),
                    border: Border.all(color: borderColor, width: 1),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _IosGlassNavItem(
                            tooltip: 'Chats',
                            selected: currentIndex == 0,
                            activePillColor: activePillColor,
                            onTap: () => onSelectTab(0),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedChat01,
                                  size: iconSize,
                                  strokeWidth: currentIndex == 0 ? 2.4 : 1.7,
                                  color: currentIndex == 0
                                      ? activeColor
                                      : inactiveColor,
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
                        Expanded(
                          child: _IosGlassNavItem(
                            tooltip: 'Search',
                            selected: currentIndex == 1,
                            activePillColor: activePillColor,
                            onTap: () => onSelectTab(1),
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedSearch01,
                              size: iconSize,
                              strokeWidth: currentIndex == 1 ? 2.4 : 1.7,
                              color: currentIndex == 1
                                  ? activeColor
                                  : inactiveColor,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _IosGlassNavItem(
                            tooltip: 'Flicks',
                            selected: false,
                            activePillColor: activePillColor,
                            onTap: onOpenFlicks ??
                                () => FlicksOverlayScreen.show(context),
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedCamera01,
                              size: iconSize,
                              strokeWidth: 1.7,
                              color: inactiveColor,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _IosGlassNavItem(
                            tooltip: 'Profile',
                            selected: currentIndex == 2,
                            activePillColor: activePillColor,
                            onTap: () => onSelectTab(2),
                            child: CachedAvatar(
                              url: avatarUrl,
                              size: 34,
                              fallbackText: username,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IosGlassNavItem extends StatelessWidget {
  const _IosGlassNavItem({
    required this.tooltip,
    required this.selected,
    required this.activePillColor,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final bool selected;
  final Color activePillColor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected ? activePillColor : Colors.transparent,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}
