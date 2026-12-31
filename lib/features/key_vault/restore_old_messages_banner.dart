import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

class RestoreOldMessagesButton extends StatelessWidget {
  const RestoreOldMessagesButton({
    super.key,
    this.label = 'Restore old messages',
    this.onUnlocked,
  });

  final String label;
  final VoidCallback? onUnlocked;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Center(
        child: OutlinedButton.icon(
          icon: const Icon(Icons.lock_open_rounded, size: 18),
          label: Text(label),
          onPressed: () async {
            await context.push('/settings/vault');
            onUnlocked?.call();
          },
        ),
      ),
    );
  }
}
