import 'dart:convert';

import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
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
  });

  static const String prefix = 'FYCHATUPD:';

  final int v;
  final String kind;
  final String actor;
  final String? target;
  final String? value;

  String toEnvelopeString() => '$prefix${jsonEncode({
        'v': v,
        'kind': kind,
        'actor': actor,
        if (target != null) 'target': target,
        if (value != null) 'value': value,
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
      );
    } catch (_) {
      return null;
    }
  }

  String format(String viewerUsername) {
    final isMe = actor.toLowerCase() == viewerUsername.toLowerCase();
    final actorLabel = isMe ? 'You' : actor;
    final targetLabel = (target != null && target!.isNotEmpty)
        ? (target!.toLowerCase() == viewerUsername.toLowerCase() ? 'you' : target!)
        : '';
    switch (kind) {
      case 'created':
        return '$actorLabel created this group chat.';
      case 'nickname_self':
        return isMe
            ? 'You changed your nickname to ${value ?? ''}'
            : '$actorLabel changed their nickname to ${value ?? ''}';
      case 'nickname_other':
        return "$actorLabel changed $targetLabel's nickname to ${value ?? ''}";
      case 'added':
        return '$actorLabel added $targetLabel';
      case 'removed':
        return '$actorLabel removed $targetLabel';
      case 'joined':
        return isMe ? 'You joined the chat' : '$actorLabel joined the chat';
      default:
        return '$actorLabel updated the chat';
    }
  }
}

/// Renders one or more consecutive `FYCHATUPD:` captions.
/// When [collapseInitially] is true (e.g., on chat reopen) and there are >= 2
/// consecutive updates, collapses into a tappable `"See n updates"` label.
class ChatUpdateGroupWidget extends StatefulWidget {
  const ChatUpdateGroupWidget({
    super.key,
    required this.updates,
    required this.viewerUsername,
    this.collapseInitially = false,
  });

  final List<ChatUpdateCaption> updates;
  final String viewerUsername;
  final bool collapseInitially;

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
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FlexiyoSpacing.s6),
          child: GestureDetector(
            onTap: () => setState(() => _expanded = true),
            child: Text(
              'See ${widget.updates.length} updates',
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                fontWeight: FontWeight.w600,
                color: cs.primary,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final u in widget.updates)
          Padding(
            padding: const EdgeInsets.symmetric(
              vertical: FlexiyoSpacing.s2,
              horizontal: FlexiyoSpacing.s16,
            ),
            child: Text(
              u.format(widget.viewerUsername),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: FlexiyoText.size2xs,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        if (widget.updates.length >= 2)
          GestureDetector(
            onTap: () => setState(() => _expanded = false),
            child: Padding(
              padding: const EdgeInsets.only(top: FlexiyoSpacing.s2),
              child: Text(
                'Hide updates',
                style: TextStyle(
                  fontSize: FlexiyoText.size2xs,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
