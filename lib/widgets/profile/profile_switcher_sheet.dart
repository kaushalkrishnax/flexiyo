import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProfileSwitcherSheet extends ConsumerWidget {
  const ProfileSwitcherSheet({super.key, this.onProfileSelected});

  final ValueChanged<UserProfile>? onProfileSelected;

  static Future<void> show(
    BuildContext context, {
    ValueChanged<UserProfile>? onProfileSelected,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) =>
          ProfileSwitcherSheet(onProfileSelected: onProfileSelected),
    );
  }

  Future<void> _showCreateProfileDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final usernameCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    String? errorText;
    bool submitting = false;

    final created = await showAppPopup<UserProfile>(
      context: context,
      maxWidth: 440,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setState) => AppPopup(
          title: 'Create Profile',
          showCloseButton: !submitting,
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final handle = usernameCtrl.text.trim();
                      if (!RegExp(r'^[a-z0-9._]{3,24}$').hasMatch(handle) ||
                          handle.startsWith('.') ||
                          handle.endsWith('.')) {
                        setState(() {
                          errorText =
                              'Use 3-24 lowercase letters, numbers, . or _ (cannot start or end with a dot)';
                        });
                        return;
                      }
                      setState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        final api = ref.read(apiServiceProvider);
                        final avail =
                            await api.checkProfileUsernameAvailable(handle);
                        if (avail['available'] != true) {
                          setState(() {
                            submitting = false;
                            errorText =
                                (avail['message'] as String?) ?? 'Unavailable';
                          });
                          return;
                        }
                        final profile = await api.createMyProfile(
                          username: handle,
                          name: nameCtrl.text.trim().isEmpty
                              ? null
                              : nameCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop(profile);
                      } catch (e) {
                        setState(() {
                          submitting = false;
                          errorText = e.toString();
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Create'),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: usernameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Username',
                    hintText: 'lowercase_handle',
                    errorText: errorText,
                  ),
                ),
                const SizedBox(height: FlexiyoSpacing.s12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Display name (optional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (created != null) {
      await ref.read(authProvider.notifier).refreshOwnProfiles();
      await ref.read(authProvider.notifier).switchProfile(created.id);
      onProfileSelected?.call(created);
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final auth = ref.watch(authProvider);
    final profiles = auth.ownProfiles;
    final activeId = auth.activeProfile?.id;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Switch Profile',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 10),
            ...profiles.map((p) {
              final isSelected = p.id == activeId;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                leading: ProfileAvatarImage(
                  username: p.username,
                  avatarUrl: p.avatarUrl,
                  radius: 22,
                ),
                title: Text(
                  p.name?.isNotEmpty == true ? p.name! : p.username,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Profile #${p.profileNumber} · @${p.username}',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
                trailing: isSelected
                    ? Icon(Icons.check_circle, color: cs.primary)
                    : null,
                onTap: () async {
                  await ref.read(authProvider.notifier).switchProfile(p.id);
                  onProfileSelected?.call(p);
                  if (context.mounted) Navigator.of(context).pop();
                },
              );
            }),
            const SizedBox(height: 4),
            ListTile(
              enabled: false,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: CircleAvatar(
                radius: 22,
                backgroundColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                child: Icon(
                  Icons.add,
                  color: cs.onSurface.withValues(alpha: 0.4),
                ),
              ),
              title: Text(
                'Create Profile',
                style: TextStyle(
                  color: cs.onSurface.withValues(alpha: 0.45),
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                'Coming soon',
                style: TextStyle(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
              onTap: null,
            ),
          ],
        ),
      ),
    );
  }
}
