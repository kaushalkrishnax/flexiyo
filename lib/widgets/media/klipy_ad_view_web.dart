import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flexiyo/services/klipy_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

class KlipyAdView extends StatefulWidget {
  const KlipyAdView({super.key, required this.ad});

  final KlipyAd ad;

  @override
  State<KlipyAdView> createState() => _KlipyAdViewState();
}

class _KlipyAdViewState extends State<KlipyAdView> {
  static int _nextId = 0;
  late final String _viewType;

  @override
  void initState() {
    super.initState();
    _viewType = 'klipy-ad-${_nextId++}';
    final html = _wrapHtml(widget.ad.html);
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final iframe =
          web.document.createElement('iframe') as web.HTMLIFrameElement;
      iframe.style.border = 'none';
      iframe.style.width = '100%';
      iframe.style.height = '100%';
      iframe.style.overflow = 'hidden';
      iframe.srcdoc = html.toJS;
      return iframe;
    });
  }

  String _wrapHtml(String body) {
    if (body.toLowerCase().contains('<html')) return body;
    return '<!DOCTYPE html><html><head>'
        '<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;display:flex;align-items:center;justify-content:center;}</style>'
        '</head><body>$body</body></html>';
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
