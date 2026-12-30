import 'dart:async';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/screens/flicks/flicks_overlay_screen.dart';
import 'package:flexiyo/screens/flicks/your_flicks_screen.dart';
import 'package:flexiyo/widgets/notes/owner_note_sheet.dart';
import 'package:flexiyo/widgets/notes/view_note_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class NotificationRouter {
  NotificationRouter._();

  static void open({
    required BuildContext context,
    required WidgetRef ref,
    required Map<String, dynamic> data,
  }) {
    final notifType =
        (data['notifType'] ?? data['type'])?.toString().trim() ?? '';
    final entityId = data['entityId']?.toString().trim();
    final actorId = data['actorId']?.toString().trim();
    final fallbackRoute = data['route']?.toString().trim();

    switch (notifType) {
      case 'flick_shared':
        unawaited(
          FlicksOverlayScreen.show(
            context,
            initialFlickId: (entityId != null && entityId.isNotEmpty)
                ? entityId
                : null,
          ),
        );
        return;

      case 'flick_reacted':
        unawaited(
          Navigator.of(context, rootNavigator: true).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => YourFlicksScreen(
                initialFlickId: (entityId != null && entityId.isNotEmpty)
                    ? entityId
                    : null,
              ),
            ),
          ),
        );
        return;

      case 'note_liked':
        context.go('/chats');
        final activeId = ref.read(authProvider).activeProfile?.id ??
            ref.read(authProvider).user?.id;
        final notes = ref.read(notesProvider).notes;
        final match = notes.where((n) {
          if (entityId != null && entityId.isNotEmpty && n.id == entityId) {
            return true;
          }
          return activeId != null && activeId.isNotEmpty && n.userId == activeId;
        }).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            unawaited(OwnerNoteSheet.show(context, match));
          });
        }
        return;

      case 'note_shared':
        context.go('/chats');
        final notes = ref.read(notesProvider).notes;
        final match = notes.where((n) {
          if (entityId != null && entityId.isNotEmpty && n.id == entityId) {
            return true;
          }
          if (actorId != null &&
              actorId.isNotEmpty &&
              n.userId == actorId) {
            return true;
          }
          return false;
        }).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            unawaited(ViewNoteSheet.show(context, match));
          });
        }
        return;

      default:
        final target = (fallbackRoute != null && fallbackRoute.startsWith('/'))
            ? fallbackRoute
            : '/notifications';
        if (ref.read(authProvider).isAuthenticated) {
          context.go(target);
        }
        return;
    }
  }
}
