import 'package:flexiyo/services/klipy_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class KlipyAdView extends StatefulWidget {
  const KlipyAdView({
    super.key,
    required this.ad,
    this.borderRadius = 12.0,
    this.fit = BoxFit.cover,
  });

  final KlipyAd ad;
  final double borderRadius;
  final BoxFit fit;

  @override
  State<KlipyAdView> createState() => _KlipyAdViewState();
}

class _KlipyAdViewState extends State<KlipyAdView> {
  static const String _baseUrl = 'https://klipy.com';
  static const String _resetStyle =
      '<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;overscroll-behavior:none;}img,iframe{border:0;}</style>';

  WebViewController? _controller;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didUpdateWidget(covariant KlipyAdView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ad.cacheKey != widget.ad.cacheKey) {
      _hasError = false;
      _controller?.loadHtmlString(
        _wrapHtml(widget.ad.htmlContent),
        baseUrl: _baseUrl,
      );
    }
  }

  void _initController() {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..enableZoom(false)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _handleNavigationRequest,
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() => _hasError = true);
              }
            },
          ),
        );
      try {
        controller.setBackgroundColor(Colors.transparent);
      } catch (_) {}
      controller.loadHtmlString(
        _wrapHtml(widget.ad.htmlContent),
        baseUrl: _baseUrl,
      );
      _controller = controller;
    } catch (_) {
      _controller = null;
      _hasError = true;
    }
  }

  NavigationDecision _handleNavigationRequest(NavigationRequest request) {
    if (!request.isMainFrame) {
      return NavigationDecision.navigate;
    }
    final url = request.url;
    if (url.isEmpty || url == 'about:blank') {
      return NavigationDecision.navigate;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return NavigationDecision.prevent;
    }
    final scheme = uri.scheme.toLowerCase();
    final isHttp = scheme == 'http' || scheme == 'https';
    if (!isHttp) {
      return NavigationDecision.navigate;
    }
    final host = uri.host.toLowerCase();
    if (host == 'klipy.com' || host.endsWith('.klipy.com')) {
      return NavigationDecision.navigate;
    }
    launchUrl(uri, mode: LaunchMode.externalApplication);
    return NavigationDecision.prevent;
  }

  static String _wrapHtml(String rawHtml) {
    final lower = rawHtml.toLowerCase();
    if (lower.contains('<html')) {
      final headClose = lower.indexOf('</head>');
      if (headClose != -1) {
        return '${rawHtml.substring(0, headClose)}$_resetStyle${rawHtml.substring(headClose)}';
      }
      final bodyOpen = lower.indexOf('<body');
      if (bodyOpen != -1) {
        return '${rawHtml.substring(0, bodyOpen)}<head>$_resetStyle</head>${rawHtml.substring(bodyOpen)}';
      }
      return '$_resetStyle$rawHtml';
    }
    return '<!DOCTYPE html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no">'
        '$_resetStyle'
        '</head><body>$rawHtml</body></html>';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final controller = _controller;

    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = constraints.maxWidth;
        final tileHeight = constraints.maxHeight;
        final adW = widget.ad.width.toDouble();
        final adH = widget.ad.height.toDouble();

        final Widget content;
        if (_hasError || controller == null) {
          content = ColoredBox(color: cs.surfaceContainerHighest);
        } else {
          // Empty gesture recognizers let vertical drags pass through to the grid.
          content = ColoredBox(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            child: FittedBox(
              fit: widget.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: adW,
                height: adH,
                child: WebViewWidget(
                  controller: controller,
                  gestureRecognizers: const <Factory<
                      OneSequenceGestureRecognizer>>{},
                ),
              ),
            ),
          );
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: SizedBox(
            width: tileWidth.isFinite ? tileWidth : null,
            height: tileHeight.isFinite ? tileHeight : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                content,
                const Positioned(
                  top: 6,
                  right: 6,
                  child: _KlipyAdBadge(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _KlipyAdBadge extends StatelessWidget {
  const _KlipyAdBadge();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text(
          'Ad',
          style: TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}
