import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flexiyo/services/klipy_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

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
  static const String _resetStyle =
      '<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent;}img,iframe{border:0;}</style>';
  static int _nextId = 0;
  late final String _viewType;

  @override
  void initState() {
    super.initState();
    _viewType = 'klipy-ad-${widget.ad.cacheKey}-${_nextId++}';
    final html = _wrapHtml(widget.ad.htmlContent);
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final iframe =
          web.document.createElement('iframe') as web.HTMLIFrameElement;
      iframe.style.border = 'none';
      iframe.style.width = '100%';
      iframe.style.height = '100%';
      iframe.style.overflow = 'hidden';
      iframe.setAttribute('scrolling', 'no');
      iframe.srcdoc = html.toJS;
      return iframe;
    });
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
    return '<!DOCTYPE html><html><head>$_resetStyle</head><body>$rawHtml</body></html>';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = constraints.maxWidth;
        final tileHeight = constraints.maxHeight;
        final adW = widget.ad.width.toDouble();
        final adH = widget.ad.height.toDouble();

        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: SizedBox(
            width: tileWidth.isFinite ? tileWidth : null,
            height: tileHeight.isFinite ? tileHeight : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                  child: FittedBox(
                    fit: widget.fit,
                    clipBehavior: Clip.hardEdge,
                    child: SizedBox(
                      width: adW,
                      height: adH,
                      child: HtmlElementView(viewType: _viewType),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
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
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
