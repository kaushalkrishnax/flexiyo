import 'package:flexiyo/services/klipy_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class KlipyAdView extends StatefulWidget {
  const KlipyAdView({super.key, required this.ad});

  final KlipyAd ad;

  @override
  State<KlipyAdView> createState() => _KlipyAdViewState();
}

class _KlipyAdViewState extends State<KlipyAdView> {
  WebViewController? _controller;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didUpdateWidget(covariant KlipyAdView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ad.html != widget.ad.html) {
      _controller?.loadHtmlString(
        _wrapHtml(widget.ad.html),
        baseUrl: 'https://klipy.com',
      );
    }
  }

  void _initController() {
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final uri = Uri.tryParse(request.url);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https') &&
                  uri.host != 'klipy.com' &&
                  request.isMainFrame) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            },
          ),
        );
      try {
        controller.setBackgroundColor(Colors.transparent);
      } catch (_) {}
      controller.loadHtmlString(
        _wrapHtml(widget.ad.html),
        baseUrl: 'https://klipy.com',
      );
      _controller = controller;
    } catch (_) {
      _controller = null;
    }
  }

  String _wrapHtml(String body) {
    if (body.toLowerCase().contains('<html')) return body;
    return '<!DOCTYPE html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">'
        '<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;display:flex;align-items:center;justify-content:center;}img,iframe{max-width:100%;max-height:100%;object-fit:contain;}</style>'
        '</head><body>$body</body></html>';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const SizedBox.shrink();
    }
    return SizedBox.expand(
      child: WebViewWidget(controller: controller),
    );
  }
}
