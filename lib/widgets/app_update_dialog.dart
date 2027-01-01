import 'package:flexiyo/providers/update_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateDialog extends ConsumerStatefulWidget {
  const AppUpdateDialog({super.key});

  @override
  ConsumerState<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends ConsumerState<AppUpdateDialog> {
  Future<void> _openExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    final theme = Theme.of(context);

    if (!state.visible) return const SizedBox.shrink();

    if (!state.isAlreadySeen && state.latestVersion != null) {
      controller.markSeen();
    }

    final isWeb = kIsWeb;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isPermissionPrompt = state.isPermissionPrompt;
    final hasApk = state.apkUrl != null && state.apkUrl!.isNotEmpty;
    final canInstall = isAndroid && hasApk;
    final isBusy = state.isBusy;

    final title = isPermissionPrompt
        ? 'Permission Required'
        : isWeb
            ? 'Get Flexiyo for Android'
            : state.updateAvailable
                ? 'Update Available'
                : 'App Update';

    final statusMessage = state.downloadState == UpdateDownloadState.installing
        ? 'Opening the Android installer...'
        : isWeb
            ? 'Install the Flexiyo Android app for faster performance, reliable push notifications, and smoother messaging.'
            : state.forceUpdate
                ? 'This update is required to continue.'
                : state.updateAvailable
                    ? 'A newer version of Flexiyo is ready to install.'
                    : 'You are on the latest version. You can reinstall to fix issues.';

    final bodyText = isPermissionPrompt
        ? (state.prompt == UpdatePrompt.installPermission
            ? 'To install this update, allow installs from this app in your Android settings. Tap Continue to proceed.'
            : 'Tap Continue to resume the update.')
        : statusMessage;

    final primaryLabel = isPermissionPrompt
        ? 'Continue'
        : state.downloadState == UpdateDownloadState.downloadFailed
            ? 'Retry'
            : isWeb
                ? 'Download APK'
                : state.updateAvailable
                    ? 'Install Update'
                    : 'Reinstall Update';

    final dismissible = !state.forceUpdate && !isBusy;
    final primaryEnabled = !isBusy &&
        !state.isChecking &&
        (isPermissionPrompt ||
            canInstall ||
            hasApk ||
            state.releaseUrl != null);

    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: dismissible
                    ? () {
                        controller.setPrompt(UpdatePrompt.none);
                        controller.hideUpdate();
                      }
                    : null,
                child: const ColoredBox(color: Colors.black54),
              ),
            ),
            Center(
              child: AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                title: Text(title),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.isChecking)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('Checking latest release...'),
                            ],
                          ),
                        )
                      else if (state.latestVersion != null)
                        _LabelValue(
                          label: 'Version',
                          value: state.latestVersion!,
                        ),
                      const SizedBox(height: 8),
                      Text(bodyText, style: theme.textTheme.bodyMedium),
                      if (state.releaseNotes.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "What's new",
                                style: theme.textTheme.labelLarge,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                state.releaseNotes,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (state.downloadState ==
                              UpdateDownloadState.downloading ||
                          state.downloadState ==
                              UpdateDownloadState.installing) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: state.progress > 0 && state.progress < 1
                                ? state.progress
                                : null,
                            minHeight: 6,
                          ),
                        ),
                      ],
                      if (state.error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          state.error!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                actions: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!state.forceUpdate && !isBusy)
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            controller.setPrompt(UpdatePrompt.none);
                            controller.hideUpdate();
                          },
                          child: Text(
                            isPermissionPrompt
                                ? 'Cancel'
                                : isWeb
                                    ? 'Not now'
                                    : 'Later',
                            maxLines: 1,
                          ),
                        ),
                      if (state.releaseUrl != null &&
                          !isBusy &&
                          !isPermissionPrompt &&
                          !isWeb) ...[
                        const SizedBox(width: 4),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () =>
                              controller.openReleaseUrl(state.releaseUrl!),
                          child: const Text('View Notes', maxLines: 1),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Flexible(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: primaryEnabled
                              ? () async {
                                  if (state.prompt ==
                                      UpdatePrompt.installPermission) {
                                    controller.setPrompt(
                                      UpdatePrompt.installPermissionReturn,
                                    );
                                    controller.openInstallPermissionSettings();
                                    return;
                                  }
                                  if (isWeb) {
                                    final url =
                                        state.apkUrl ?? state.releaseUrl;
                                    if (url != null && url.isNotEmpty) {
                                      await _openExternal(url);
                                    }
                                    controller.setPrompt(UpdatePrompt.none);
                                    controller.hideUpdate();
                                    return;
                                  }
                                  if (!canInstall) {
                                    final url = state.releaseUrl;
                                    controller.setPrompt(UpdatePrompt.none);
                                    controller.hideUpdate();
                                    if (url != null) {
                                      controller.openReleaseUrl(url);
                                    }
                                    return;
                                  }
                                  controller.setPrompt(UpdatePrompt.none);
                                  controller.startDownloadAndInstall();
                                }
                              : null,
                          child: Text(
                            primaryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabelValue extends StatelessWidget {
  const _LabelValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: value, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
