import 'dart:io';
import 'dart:ui' as ui;

import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

class ProfileQrScreen extends StatefulWidget {
  const ProfileQrScreen({super.key, required this.profile});

  final UserProfile profile;

  static const Color _flexiyoPink = Color(0xFFFF0069);
  static const Color _flexiyoBlue = Color(0xFF335DE8);

  static Future<void> show(BuildContext context, UserProfile profile) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ProfileQrScreen(profile: profile),
      ),
    );
  }

  @override
  State<ProfileQrScreen> createState() => _ProfileQrScreenState();
}

class _ProfileQrScreenState extends State<ProfileQrScreen> {
  final _qrCardKey = GlobalKey();
  bool _sharing = false;

  String get _profileUrl =>
      '${AppConstants.appBaseUrl}/${widget.profile.username}';

  String get _shareMessage =>
      'Check out @${widget.profile.username} on Flexiyo: $_profileUrl';

  void _copyLink(BuildContext context) {
    Clipboard.setData(ClipboardData(text: _profileUrl));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile URL copied')),
    );
  }

  Future<void> _shareProfile() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final boundary = _qrCardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary != null) {
        final image = await boundary.toImage(pixelRatio: 3.0);
        final byteData =
            await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (byteData != null) {
          final pngBytes = byteData.buffer.asUint8List();
          final fileName = 'flexiyo_${widget.profile.username}_qr.png';
          XFile xFile;
          if (kIsWeb) {
            xFile = XFile.fromData(
              pngBytes,
              mimeType: 'image/png',
              name: fileName,
            );
          } else {
            final dir = await getTemporaryDirectory();
            final file = File('${dir.path}/$fileName');
            await file.writeAsBytes(pngBytes, flush: true);
            xFile = XFile(file.path, mimeType: 'image/png', name: fileName);
          }
          await SharePlus.instance.share(
            ShareParams(
              files: [xFile],
              text: _shareMessage,
            ),
          );
          return;
        }
      }
      await SharePlus.instance.share(ShareParams(text: _shareMessage));
    } catch (_) {
      await SharePlus.instance.share(ShareParams(text: _shareMessage));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        ProfileQrScreen._flexiyoPink,
        Color(0xFFB12AA8),
        ProfileQrScreen._flexiyoBlue,
      ],
    );

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: gradient),
        child: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      color: Colors.white,
                      size: 30,
                    ),
                    tooltip: 'Close',
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 16,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RepaintBoundary(
                            key: _qrCardKey,
                            child: Container(
                              width: double.infinity,
                              padding:
                                  const EdgeInsets.fromLTRB(24, 28, 24, 24),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(26),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 230,
                                    height: 230,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        ShaderMask(
                                          blendMode: BlendMode.srcIn,
                                          shaderCallback: (bounds) =>
                                              gradient.createShader(bounds),
                                          child: QrImageView(
                                            data: _profileUrl,
                                            version: QrVersions.auto,
                                            size: 230,
                                            gapless: false,
                                            errorCorrectionLevel:
                                                QrErrorCorrectLevel.H,
                                            backgroundColor: Colors.transparent,
                                            eyeStyle: const QrEyeStyle(
                                              eyeShape: QrEyeShape.circle,
                                              color: Colors.black,
                                            ),
                                            dataModuleStyle:
                                                const QrDataModuleStyle(
                                              dataModuleShape:
                                                  QrDataModuleShape.circle,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          width: 58,
                                          height: 58,
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(16),
                                          ),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            child: Image.asset(
                                              'assets/images/app_icon.png',
                                              fit: BoxFit.cover,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  ShaderMask(
                                    blendMode: BlendMode.srcIn,
                                    shaderCallback: (bounds) =>
                                        gradient.createShader(bounds),
                                    child: Text(
                                      '@${widget.profile.username.toUpperCase()}',
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 16,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.12),
                                  blurRadius: 18,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _QrActionButton(
                                  icon: HugeIcons.strokeRoundedShare08,
                                  label: 'Share profile',
                                  onTap: _sharing ? () {} : _shareProfile,
                                ),
                                _QrActionButton(
                                  icon: HugeIcons.strokeRoundedLink01,
                                  label: 'Copy link',
                                  onTap: () => _copyLink(context),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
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

class _QrActionButton extends StatelessWidget {
  const _QrActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final dynamic icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.12),
                ),
              ),
              child: Center(
                child: HugeIcon(
                  icon: icon,
                  color: Colors.black87,
                  size: 22,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.black87,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
