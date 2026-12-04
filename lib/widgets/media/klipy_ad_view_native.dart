import 'package:flexiyo/services/klipy_service.dart';
import 'package:flutter/material.dart';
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
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted);
      try {
        controller.setBackgroundColor(Colors.transparent);
      } catch (_) {}
      controller.loadHtmlString(_wrapHtml(widget.ad.html));
      _controller = controller;
    } catch (_) {
      _controller = null;
    }
  }

  String _wrapHtml(String body) {
    if (body.toLowerCase().contains('<html')) return body;
    return '<!DOCTYPE html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">'
        '<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;display:flex;align-items:center;justify-content:center;}</style>'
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
