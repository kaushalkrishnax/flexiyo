import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/widgets/chat/skeleton.dart';
import 'package:flexiyo/widgets/external_link_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class LinkifiedMessageText extends StatefulWidget {
  const LinkifiedMessageText({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle? style;

  @override
  State<LinkifiedMessageText> createState() => _LinkifiedMessageTextState();
}

class _LinkifiedMessageTextState extends State<LinkifiedMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();

    final matches =
        LinkPreviewService.linkRegex.allMatches(widget.text).toList();
    if (matches.isEmpty) {
      return Text(widget.text, style: widget.style);
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in matches) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, match.start)));
      }
      final rawMatch = match.group(0)!;
      var trimmed = rawMatch;
      while (trimmed.isNotEmpty &&
          '.,;:!?)]}\'"'.contains(trimmed[trimmed.length - 1])) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      final trailing = rawMatch.substring(trimmed.length);

      if (trimmed.isNotEmpty) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => confirmAndOpenExternalLink(context, trimmed);
        _recognizers.add(recognizer);
        spans.add(
          TextSpan(
            text: trimmed,
            style: widget.style?.copyWith(fontWeight: FontWeight.w700),
            recognizer: recognizer,
          ),
        );
      }
      if (trailing.isNotEmpty) {
        spans.add(TextSpan(text: trailing));
      }
      cursor = match.end;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }

    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}

class BubbleLinkPreview extends StatefulWidget {
  const BubbleLinkPreview({
    super.key,
    required this.url,
    required this.maxWidth,
    this.initialMeta,
  });

  final String url;
  final double maxWidth;
  final LinkMetadata? initialMeta;

  @override
  State<BubbleLinkPreview> createState() => _BubbleLinkPreviewState();
}

class _BubbleLinkPreviewState extends State<BubbleLinkPreview> {
  LinkMetadata? _meta;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialMeta;
    if (initial != null) {
      _meta = initial.hasPreview ? initial : null;
      _loading = false;
      return;
    }
    final cached = LinkPreviewService.instance.getCached(widget.url);
    if (cached != null) {
      _meta = cached;
      _loading = false;
    } else {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant BubbleLinkPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.initialMeta != widget.initialMeta) {
      final initial = widget.initialMeta;
      if (initial != null) {
        _meta = initial.hasPreview ? initial : null;
        _loading = false;
        return;
      }
      final cached = LinkPreviewService.instance.getCached(widget.url);
      if (cached != null) {
        _meta = cached;
        _loading = false;
      } else {
        _meta = null;
        _loading = true;
        _load();
      }
    }
  }

  Future<void> _load() async {
    final fetched = await LinkPreviewService.instance.fetchMetadata(widget.url);
    if (!mounted) return;
    setState(() {
      _meta = (fetched != null && fetched.hasPreview) ? fetched : null;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: SkeletonBox(
          width: widget.maxWidth,
          height: 140,
          borderRadius: BorderRadius.circular(18),
        ),
      );
    }

    final meta = _meta;
    if (meta == null || !meta.hasPreview) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF191D28) : const Color(0xFFF1F2F4);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final descColor = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Material(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => confirmAndOpenExternalLink(context, meta.url),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (meta.imageUrl != null && meta.imageUrl!.isNotEmpty)
                  SizedBox(
                    height: 165,
                    width: double.infinity,
                    child: Image.network(
                      meta.imageUrl!,
                      width: widget.maxWidth,
                      height: 165,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      loadingBuilder: (ctx, child, progress) =>
                          progress == null
                              ? child
                              : SkeletonBox(
                                  width: widget.maxWidth,
                                  height: 165,
                                  borderRadius: BorderRadius.zero,
                                ),
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (meta.title != null && meta.title!.isNotEmpty)
                        Text(
                          meta.title!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: titleColor,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                      if (meta.description != null &&
                          meta.description!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          meta.description!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: descColor,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
