import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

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
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: CircleAvatar(
                radius: 22,
                backgroundColor: cs.primaryContainer,
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedAdd01,
                  size: 20,
                  color: cs.onPrimaryContainer,
                ),
              ),
              title: Text(
                'Add another profile',
                style: TextStyle(
                  color: cs.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                'Manage profiles in Flexiyo Accounts',
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              onTap: () {
                Navigator.of(context).pop();
                context.push('/settings/accounts/profiles');
              },
            ),
          ],
        ),
      ),
    );
  }
}
