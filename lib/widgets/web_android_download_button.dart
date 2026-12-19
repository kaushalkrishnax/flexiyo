import 'package:flexiyo/services/api_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class WebAndroidDownloadButton extends ConsumerStatefulWidget {
  const WebAndroidDownloadButton({super.key});

  @override
  ConsumerState<WebAndroidDownloadButton> createState() =>
      _WebAndroidDownloadButtonState();
}

class _WebAndroidDownloadButtonState
    extends ConsumerState<WebAndroidDownloadButton> {
  static const String _dismissKey = 'android_web_download_badge_dismissed';
  bool _showBadge = true;

  bool get _visible => kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_visible) {
      _loadBadgeState();
    }
  }

  Future<void> _loadBadgeState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dismissed = prefs.getBool(_dismissKey) ?? false;
      if (mounted && dismissed) {
        setState(() => _showBadge = false);
      }
    } catch (_) {}
  }

  Future<void> _dismissBadge() async {
    if (!_showBadge) return;
    setState(() => _showBadge = false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_dismissKey, true);
    } catch (_) {}
  }

  Future<void> _openDialog() async {
    await _dismissBadge();
    if (!mounted) return;
    final api = ref.read(apiServiceProvider);
    await showDialog<void>(
      context: context,
      builder: (ctx) => _StableDownloadDialog(api: api),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      onPressed: _openDialog,
      tooltip: 'Download Android app',
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedDownload04,
            size: 24,
            color: isDark ? Colors.white : Colors.black,
          ),
          if (_showBadge)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFFFF3040),
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StableDownloadDialog extends StatefulWidget {
  const _StableDownloadDialog({required this.api});

  final ApiService api;

  @override
  State<_StableDownloadDialog> createState() => _StableDownloadDialogState();
}

class _StableDownloadDialogState extends State<_StableDownloadDialog> {
  bool _loading = true;
  String? _version;
  String? _sizeLabel;
  String? _downloadUrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchLatest();
  }

  Future<void> _fetchLatest() async {
    try {
      final data = await widget.api.getLatestStableRelease();
      final url = (data['apkUrl'] ?? data['releaseUrl']) as String?;
      final apk = data['apk'] is Map<String, dynamic>
          ? data['apk'] as Map<String, dynamic>
          : null;
      if (!mounted) return;
      setState(() {
        _version = data['version'] as String?;
        _sizeLabel = apk?['sizeFormatted'] as String?;
        _downloadUrl = url;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not fetch the latest stable release right now.';
        _loading = false;
      });
    }
  }

  Future<void> _download() async {
    final url = _downloadUrl;
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Get Flexiyo for Android'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Install the Flexiyo Android app for faster performance, reliable push notifications, and smoother messaging.',
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Checking latest stable release...'),
              ],
            )
          else if (_error != null)
            Text(_error!, style: TextStyle(color: cs.error, fontSize: 13))
          else if (_version != null)
            Text(
              _sizeLabel != null
                  ? 'Latest stable: v$_version ($_sizeLabel)'
                  : 'Latest stable: v$_version',
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: (_loading || _downloadUrl == null) ? null : _download,
          child: const Text('Download APK'),
        ),
      ],
    );
  }
}
