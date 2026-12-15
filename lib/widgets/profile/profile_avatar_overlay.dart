import 'dart:async';
import 'dart:ui';

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/profile_qr_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;
import 'package:share_plus/share_plus.dart';

class ProfileAvatarOverlay extends StatefulWidget {
  const ProfileAvatarOverlay({
    super.key,
    required this.profile,
    required this.isOwnProfile,
    this.onEditAvatar,
    this.onToggleFollow,
  });

  final UserProfile profile;
  final bool isOwnProfile;
  final Future<void> Function()? onEditAvatar;
  final Future<void> Function()? onToggleFollow;

  static Future<void> show(
    BuildContext context, {
    required UserProfile profile,
    required bool isOwnProfile,
    Future<void> Function()? onEditAvatar,
    Future<void> Function()? onToggleFollow,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close avatar preview',
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => ProfileAvatarOverlay(
        profile: profile,
        isOwnProfile: isOwnProfile,
        onEditAvatar: onEditAvatar,
        onToggleFollow: onToggleFollow,
      ),
      transitionBuilder: (_, anim, __, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }

  @override
  State<ProfileAvatarOverlay> createState() => _ProfileAvatarOverlayState();
}

class _ProfileAvatarOverlayState extends State<ProfileAvatarOverlay> {
  Color _accentTop = const Color(0xFF2B3856);
  Color _accentBottom = const Color(0xFF1F2A3C);
  late bool _isFollowing;
  late bool _isRequested;
  bool _followBusy = false;

  @override
  void initState() {
    super.initState();
    _isFollowing = widget.profile.isFollowing;
    _isRequested = widget.profile.isRequested;
    unawaited(_extractAccents());
  }

  Future<void> _extractAccents() async {
    final url = widget.profile.avatarUrl?.trim();
    if (url == null || url.isEmpty || kIsWeb) return;
    try {
      final file = await ProfileMediaCacheManager.resolveFile(url);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return;
      final tiny = img.copyResize(decoded, width: 12, height: 12);
      var rTop = 0, gTop = 0, bTop = 0, nTop = 0;
      var rBot = 0, gBot = 0, bBot = 0, nBot = 0;
      for (var y = 0; y < tiny.height; y++) {
        for (var x = 0; x < tiny.width; x++) {
          final p = tiny.getPixel(x, y);
          if (y < tiny.height ~/ 2) {
            rTop += p.r.toInt();
            gTop += p.g.toInt();
            bTop += p.b.toInt();
            nTop++;
          } else {
            rBot += p.r.toInt();
            gBot += p.g.toInt();
            bBot += p.b.toInt();
            nBot++;
          }
        }
      }
      if (!mounted || nTop == 0 || nBot == 0) return;
      setState(() {
        _accentTop = Color.fromARGB(
          255,
          (rTop ~/ nTop).clamp(20, 220),
          (gTop ~/ nTop).clamp(20, 220),
          (bTop ~/ nTop).clamp(20, 220),
        );
        _accentBottom = Color.fromARGB(
          255,
          (rBot ~/ nBot).clamp(20, 220),
          (gBot ~/ nBot).clamp(20, 220),
          (bBot ~/ nBot).clamp(20, 220),
        );
      });
    } catch (_) {}
  }

  String get _profileUrl =>
      '${AppConstants.appBaseUrl}/${widget.profile.username}';

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: _profileUrl));
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile URL copied')),
    );
  }

  void _shareProfile() {
    Navigator.of(context).pop();
    SharePlus.instance.share(ShareParams(text: _profileUrl));
  }

  void _openQr() {
    final nav = Navigator.of(context);
    final rootCtx = nav.context;
    nav.pop();
    ProfileQrScreen.show(rootCtx, widget.profile);
  }

  Future<void> _handleFollowTap() async {
    final cb = widget.onToggleFollow;
    if (cb == null || _followBusy) return;
    setState(() {
      _followBusy = true;
      if (_isFollowing || _isRequested) {
        _isFollowing = false;
        _isRequested = false;
      } else if (widget.profile.isPrivate) {
        _isRequested = true;
      } else {
        _isFollowing = true;
      }
    });
    try {
      await cb();
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final followLabel = _isFollowing
        ? 'Following'
        : _isRequested
            ? 'Requested'
            : 'Follow';
    final followIcon = _isFollowing
        ? HugeIcons.strokeRoundedUserCheck01
        : HugeIcons.strokeRoundedUserAdd01;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.4, -0.55),
                  radius: 1.15,
                  colors: [
                    _accentTop.withValues(alpha: 0.42),
                    const Color(0xFF0B0E14).withValues(alpha: 0.88),
                  ],
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.35, 0.55),
                radius: 0.95,
                colors: [
                  _accentBottom.withValues(alpha: 0.34),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => Navigator.of(context).pop(),
            child: SafeArea(
              child: Column(
                children: [
                  const Spacer(flex: 3),
                  GestureDetector(
                    onTap: () {},
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ProfileAvatarImage(
                          username: widget.profile.username,
                          avatarUrl: widget.profile.avatarUrl,
                          radius: 112,
                        ),
                        if (widget.isOwnProfile && widget.onEditAvatar != null)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: GestureDetector(
                              onTap: () async {
                                Navigator.of(context).pop();
                                await widget.onEditAvatar!();
                              },
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1F232A),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white24,
                                    width: 1.2,
                                  ),
                                ),
                                child: const Center(
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedPencilEdit02,
                                    size: 20,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Spacer(flex: 2),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: widget.isOwnProfile
                          ? [
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedUserCircle,
                                label: 'Share profile',
                                onTap: _shareProfile,
                              ),
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedLink01,
                                label: 'Copy link',
                                onTap: _copyLink,
                              ),
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedQrCode,
                                label: 'QR code',
                                onTap: _openQr,
                              ),
                              const _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedUserAdd02,
                                label: 'Add avatar',
                                disabled: true,
                              ),
                            ]
                          : [
                              _OverlayActionButton(
                                icon: followIcon,
                                label: followLabel,
                                onTap: _handleFollowTap,
                              ),
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedUserCircle,
                                label: 'Share profile',
                                onTap: _shareProfile,
                              ),
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedLink01,
                                label: 'Copy link',
                                onTap: _copyLink,
                              ),
                              _OverlayActionButton(
                                icon: HugeIcons.strokeRoundedQrCode,
                                label: 'QR code',
                                onTap: _openQr,
                              ),
                            ],
                    ),
                  ),
                  const SizedBox(height: 36),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlayActionButton extends StatelessWidget {
  const _OverlayActionButton({
    required this.icon,
    required this.label,
    this.onTap,
    this.disabled = false,
  });

  final List<List<dynamic>> icon;
  final String label;
  final VoidCallback? onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.38 : 1.0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: disabled ? null : onTap,
        child: SizedBox(
          width: 74,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.08),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: 1.1,
                  ),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: icon,
                    size: 22,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
