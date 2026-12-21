import 'dart:typed_data';
import 'dart:ui';

import 'package:flexiyo/screens/flicks/flicks_overlay_screen.dart';
import 'package:flexiyo/widgets/profile/cached_profile_media.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class FlexiyoSideNavBar extends StatelessWidget {
  const FlexiyoSideNavBar({
    super.key,
    required this.currentIndex,
    required this.onSelectTab,
    this.onOpenFlicks,
    this.avatarUrl,
    this.username = 'User',
    this.unreadChatsCount = 0,
    this.flicksUnviewedCount = 0,
    this.flicksPreviewBytes,
    this.flicksHasUnseenReactions = false,
  });

  final int currentIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback? onOpenFlicks;
  final String? avatarUrl;
  final String username;
  final int unreadChatsCount;
  final int flicksUnviewedCount;
  final Uint8List? flicksPreviewBytes;
  final bool flicksHasUnseenReactions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF111419) : const Color(0xFFF8FAFC);
    final borderColor =
        isDark ? const Color(0xFF262B32) : const Color(0xFFDDE3EA);
    final activePillColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.07);
    final activeColor = isDark ? Colors.white : Colors.black;
    final inactiveColor = isDark
        ? Colors.white.withValues(alpha: 0.56)
        : Colors.black.withValues(alpha: 0.52);

    return Container(
      width: 68,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(right: BorderSide(color: borderColor, width: 1)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            children: [
              _SideNavItem(
                tooltip: 'Chats',
                selected: currentIndex == 0,
                activePillColor: activePillColor,
                onTap: () => onSelectTab(0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedChat01,
                      size: 26,
                      strokeWidth: currentIndex == 0 ? 2.4 : 1.7,
                      color: currentIndex == 0 ? activeColor : inactiveColor,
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
              const SizedBox(height: 10),
              _SideNavItem(
                tooltip: 'Search',
                selected: currentIndex == 1,
                activePillColor: activePillColor,
                onTap: () => onSelectTab(1),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedSearch01,
                  size: 26,
                  strokeWidth: currentIndex == 1 ? 2.4 : 1.7,
                  color: currentIndex == 1 ? activeColor : inactiveColor,
                ),
              ),
              const SizedBox(height: 10),
              _SideNavItem(
                tooltip: 'Flicks',
                selected: false,
                activePillColor: activePillColor,
                onTap: onOpenFlicks ?? () => FlicksOverlayScreen.show(context),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (flicksUnviewedCount > 0 && flicksPreviewBytes != null)
                      ClipOval(
                        child: SizedBox(
                          width: 32,
                          height: 32,
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: 5,
                              sigmaY: 5,
                            ),
                            child: Image.memory(
                              flicksPreviewBytes!,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      )
                    else
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedCamera01,
                        size: 26,
                        strokeWidth: 1.7,
                        color: inactiveColor,
                      ),
                    if (flicksUnviewedCount > 0)
                      Positioned(
                        top: -5,
                        right: -7,
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 18,
                            minHeight: 18,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: const BoxDecoration(
                            color: Color(0xFFFF3040),
                            borderRadius: BorderRadius.all(
                              Radius.circular(999),
                            ),
                          ),
                          child: Center(
                            child: Text(
                              flicksUnviewedCount >= 4
                                  ? '4+'
                                  : '$flicksUnviewedCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (flicksHasUnseenReactions)
                      Positioned(
                        top: -2,
                        right: -2,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFF3040),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Spacer(),
              _SideNavItem(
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
            ],
          ),
        ),
      ),
    );
  }
}

class _SideNavItem extends StatelessWidget {
  const _SideNavItem({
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
          width: 48,
          height: 48,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected ? activePillColor : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}
