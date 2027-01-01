import 'dart:convert';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Encrypted chat update caption payload stored inside normal E2EE message text
/// under the `FYCHATUPD:` prefix (so the server never sees update captions in plaintext).
class ChatUpdateCaption {
  const ChatUpdateCaption({
    this.v = 1,
    required this.kind,
    required this.actor,
    this.target,
    this.value,
    this.updateAction,
  });

  static const String prefix = 'FYCHATUPD:';

  /// Kinds that render an inline "Update" action button.
  static const Set<String> updateKinds = {
    'nickname_self',
    'nickname_other',
    'name',
    'image',
  };

  final int v;
  final String kind;
  final String actor;
  final String? target;
  final String? value;

  /// When not null, an inline "Update" action is offered for this caption.
  final String? updateAction;

  String toEnvelopeString() => '$prefix${jsonEncode({
            'v': v,
            'kind': kind,
            'actor': actor,
            if (target != null) 'target': target,
            if (value != null) 'value': value,
            if (updateAction != null) 'updateAction': updateAction,
          })}';

  static ChatUpdateCaption? tryParse(String? raw) {
    if (raw == null || !raw.startsWith(prefix)) return null;
    try {
      final map = jsonDecode(raw.substring(prefix.length));
      if (map is! Map<String, dynamic>) return null;
      final kind = (map['kind'] as String?) ?? '';
      final actor = (map['actor'] as String?) ?? '';
      if (kind.isEmpty || actor.isEmpty) return null;
      return ChatUpdateCaption(
        v: (map['v'] as num?)?.toInt() ?? 1,
        kind: kind,
        actor: actor,
        target: map['target'] as String?,
        value: map['value'] as String?,
        updateAction: map['updateAction'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  bool get hasUpdateAction =>
      updateKinds.contains(kind) && updateAction != null;

  /// Builds the caption as a list of `(text, isUsername)` segments so the widget
  /// can style usernames in the primary theme preset color and make them tappable.
  /// `[viewerUsername]` renders as "You" when it refers to the viewer.
  List<({String text, bool isUsername})> segments(String viewerUsername) {
    final isMe = actor.toLowerCase() == viewerUsername.toLowerCase();
    final actorLabel = isMe ? 'You' : actor;
    final targetIsMe =
        target != null && target!.toLowerCase() == viewerUsername.toLowerCase();
    final targetLabel = targetIsMe ? 'you' : (target ?? '');
    final valueText = value ?? '';

    switch (kind) {
      case 'created':
        return [
          (text: actorLabel, isUsername: !isMe),
          const (text: ' created this group chat.', isUsername: false),
        ];
      case 'nickname_self':
        if (valueText.isEmpty) {
          return isMe
              ? [const (text: 'You removed your nickname.', isUsername: false)]
              : [
                  (text: actorLabel, isUsername: true),
                  const (text: ' removed their nickname.', isUsername: false),
                ];
        }
        return isMe
            ? [
                const (text: 'You set your nickname to ', isUsername: false),
                (text: valueText, isUsername: false),
                const (text: '.', isUsername: false),
              ]
            : [
                (text: actorLabel, isUsername: true),
                const (text: ' set their nickname to ', isUsername: false),
                (text: valueText, isUsername: false),
                const (text: '.', isUsername: false),
              ];
      case 'nickname_other':
        if (valueText.isEmpty) {
          return [
            (text: actorLabel, isUsername: true),
            const (text: ' removed ', isUsername: false),
            (text: targetLabel, isUsername: targetIsMe),
            const (text: '\'s nickname.', isUsername: false),
          ];
        }
        return [
          (text: actorLabel, isUsername: true),
          const (text: ' set ', isUsername: false),
          (text: targetLabel, isUsername: targetIsMe),
          const (text: '\'s nickname to ', isUsername: false),
          (text: valueText, isUsername: false),
          const (text: '.', isUsername: false),
        ];
      case 'name':
        return isMe
            ? [
                const (text: 'You named this group ', isUsername: false),
                (text: valueText, isUsername: false),
              ]
            : [
                (text: actorLabel, isUsername: true),
                const (text: ' named this group ', isUsername: false),
                (text: valueText, isUsername: false),
              ];
      case 'image':
        return [
          (text: actorLabel, isUsername: !isMe),
          const (text: ' changed the group image.', isUsername: false),
        ];
      case 'added':
        return [
          (text: actorLabel, isUsername: true),
          const (text: ' added ', isUsername: false),
          (text: targetLabel, isUsername: targetIsMe),
        ];
      case 'removed':
        return [
          (text: actorLabel, isUsername: true),
          const (text: ' removed ', isUsername: false),
          (text: targetLabel, isUsername: targetIsMe),
        ];
      case 'joined':
        return isMe
            ? [const (text: 'You joined this group.', isUsername: false)]
            : [
                (text: actorLabel, isUsername: true),
                const (text: ' joined this group.', isUsername: false),
              ];
      case 'left':
        return isMe
            ? [const (text: 'You left this group.', isUsername: false)]
            : [
                (text: actorLabel, isUsername: true),
                const (text: ' left this group.', isUsername: false),
              ];
      default:
        return [
          (text: actorLabel, isUsername: true),
          const (text: ' updated the chat', isUsername: false),
        ];
    }
  }

  /// Plain text rendering (used for previews / fallbacks).
  String format(String viewerUsername) {
    return segments(viewerUsername).map((s) => s.text).join();
  }
}

/// Renders one or more consecutive `FYCHATUPD:` captions.
/// When [collapseInitially] is true (e.g., on chat reopen) and there are two
/// or more consecutive updates, collapses into a tappable `"See n updates"` label.
class ChatUpdateGroupWidget extends StatefulWidget {
  const ChatUpdateGroupWidget({
    super.key,
    required this.updates,
    required this.viewerUsername,
    this.collapseInitially = false,
    this.onUsernameTap,
    this.onUpdateAction,
  });

  final List<ChatUpdateCaption> updates;
  final String viewerUsername;
  final bool collapseInitially;

  /// Invoked when a styled username is tapped, with the username to navigate to.
  final void Function(String username)? onUsernameTap;

  /// Invoked when an inline "Update" button is tapped, receives the caption.
  final void Function(ChatUpdateCaption caption)? onUpdateAction;

  @override
  State<ChatUpdateGroupWidget> createState() => _ChatUpdateGroupWidgetState();
}

class _ChatUpdateGroupWidgetState extends State<ChatUpdateGroupWidget> {
  late bool _expanded =
      !(widget.collapseInitially && widget.updates.length >= 2);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.updates.isEmpty) return const SizedBox.shrink();

    if (!_expanded && widget.updates.length >= 2) {
      return SizedBox(
        width: double.infinity,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: FlexiyoSpacing.s6),
            child: GestureDetector(
              onTap: () => setState(() => _expanded = true),
              child: Text(
                'See ${widget.updates.length} updates',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FlexiyoText.size2xs,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: FlexiyoSpacing.s6,
            horizontal: FlexiyoSpacing.s16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final u in widget.updates)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: FlexiyoSpacing.s2,
                  ),
                  child: _UpdateCaptionLine(
                    caption: u,
                    viewerUsername: widget.viewerUsername,
                    onUsernameTap: widget.onUsernameTap,
                    onUpdateAction: widget.onUpdateAction,
                  ),
                ),
              if (widget.updates.length >= 2)
                GestureDetector(
                  onTap: () => setState(() => _expanded = false),
                  child: Padding(
                    padding: const EdgeInsets.only(top: FlexiyoSpacing.s4),
                    child: Text(
                      'Hide ${widget.updates.length} updates',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: FlexiyoText.size2xs,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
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

/// A single update caption line with tappable, primary color usernames and
/// an optional inline "Update" action button.
class _UpdateCaptionLine extends StatelessWidget {
  const _UpdateCaptionLine({
    required this.caption,
    required this.viewerUsername,
    this.onUsernameTap,
    this.onUpdateAction,
  });

  final ChatUpdateCaption caption;
  final String viewerUsername;
  final void Function(String username)? onUsernameTap;
  final void Function(ChatUpdateCaption caption)? onUpdateAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final usernameColor = cs.primary;
    final baseColor =
        isDark ? FlexiyoColors.textDarkMuted : FlexiyoColors.textLightMuted;

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        _CaptionSegments(
          segments: caption.segments(viewerUsername),
          usernameColor: usernameColor,
          baseColor: baseColor,
          onUsernameTap: onUsernameTap,
        ),
        if (caption.hasUpdateAction && onUpdateAction != null)
          _UpdateButton(
            caption: caption,
            onTap: () => onUpdateAction!(caption),
          ),
      ],
    );
  }
}

/// Renders caption segments, styling username tokens in the primary color and
/// making each one a tap that navigates to the username's profile route.
class _CaptionSegments extends StatelessWidget {
  const _CaptionSegments({
    required this.segments,
    required this.usernameColor,
    required this.baseColor,
    this.onUsernameTap,
  });

  final List<({String text, bool isUsername})> segments;
  final Color usernameColor;
  final Color baseColor;
  final void Function(String username)? onUsernameTap;

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    for (final seg in segments) {
      if (seg.text.isEmpty) continue;
      final isUsername = seg.isUsername;
      spans.add(TextSpan(
        text: seg.text,
        style: TextStyle(
          color: isUsername ? usernameColor : baseColor,
          fontSize: FlexiyoText.size2xs,
          fontWeight: isUsername ? FontWeight.w600 : FontWeight.normal,
        ),
        recognizer: isUsername && onUsernameTap != null
            ? (TapGestureRecognizer()
              ..onTap = () {
                final username = seg.text;
                if (username.toLowerCase() == 'you') return;
                onUsernameTap!(username);
              })
            : null,
      ));
    }
    return RichText(
      text: TextSpan(children: spans),
      textAlign: TextAlign.center,
      softWrap: true,
    );
  }
}

class _UpdateButton extends StatelessWidget {
  const _UpdateButton({
    required this.caption,
    required this.onTap,
  });

  final ChatUpdateCaption caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = caption.updateAction ?? 'Update';
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(
            color: Theme.of(context).colorScheme.primary,
            width: 1,
          ),
          borderRadius: BorderRadius.circular(FlexiyoRadius.xs),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontSize: FlexiyoText.size2xs,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
