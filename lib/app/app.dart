import 'dart:async';

import 'package:flexiyo/app/router.dart';
import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/features/backup/backup_provider.dart';
import 'package:flexiyo/features/key_vault/vault_screens.dart'
    show showNewPassphraseModal;
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/providers/calls/call_provider.dart';
import 'package:flexiyo/screens/calls/call_screen.dart';
import 'package:flexiyo/providers/app_theme_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/notification_settings_provider.dart';
import 'package:flexiyo/providers/theme_provider.dart';
import 'package:flexiyo/providers/update_provider.dart';
import 'package:flexiyo/services/background_message_handler.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flexiyo/services/notification_router.dart';
import 'package:flexiyo/services/os_share_service.dart';
import 'package:flexiyo/services/push_service.dart';
import 'package:flexiyo/widgets/app_update_dialog.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/share_with_audience_sheet.dart';
import 'package:flexiyo/widgets/settings/app_lock_gate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class FlexiyoApp extends ConsumerStatefulWidget {
  const FlexiyoApp({super.key});

  @override
  ConsumerState<FlexiyoApp> createState() => _FlexiyoAppState();
}

class _FlexiyoAppState extends ConsumerState<FlexiyoApp> {
  ({
    String chatId,
    String title,
    String body,
    String? username,
    String? avatarUrl,
  })? _banner;
  final Map<String, int> _fgUnreadByConv = {};
  Timer? _bannerTimer;
  String? _lastBannerKey;
  DateTime? _lastBannerAt;
  bool _showingPassphraseModal = false;

  @override
  void initState() {
    super.initState();
    // Notification taps open the chat the message belongs to.
    PushService.onChatOpened = _openChatFromPush;
    PushService.onSocialNotificationOpened = _openSocialFromPush;
    PushService.onForegroundMessage = _showForegroundBanner;
    PushService.onCallDataMessage = _handleForegroundCallPush;
    CallController.onOpenChatRequested = _openChatFromPush;
    LocalNotificationsService.onChatNotificationTap = _openChatFromPush;
    LocalNotificationsService.onSocialNotificationTap = _openSocialFromPush;
    LocalNotificationsService.onBackgroundActionCallback = (response) {
      unawaited(notificationActionBackgroundHandler(response));
    };
    LocalNotificationsService.onVoiceNoteNotificationTap = (chatId, _) {
      _openChatFromPush(chatId);
    };
    OsShareService.onShareReceived = _handleIncomingOsShare;
    OsShareService.attach();
    // Fire the in app update check once on launch (Android + iOS).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(updateControllerProvider.notifier).checkForUpdates();
      unawaited(ref.read(backupProvider.notifier).maybeRunScheduledBackup());
      unawaited(LocalNotificationsService.instance.checkLaunchPayload());
      unawaited(OsShareService.getInitialShare().then((payload) {
        if (payload != null && mounted) _handleIncomingOsShare(payload);
      }));
      _maybeShowPendingPassphrase(
        ref.read(authProvider).pendingGeneratedPassphrase,
      );
    });
  }

  void _maybeShowPendingPassphrase(String? phrase, {int retries = 5}) {
    if (phrase == null || phrase.isEmpty || _showingPassphraseModal) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _showingPassphraseModal) return;
      final navContext =
          ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
      if (navContext == null) {
        if (retries > 0) {
          _maybeShowPendingPassphrase(phrase, retries: retries - 1);
        }
        return;
      }
      final current = ref.read(authProvider).pendingGeneratedPassphrase;
      if (current == null || current.isEmpty) return;
      _showingPassphraseModal = true;
      try {
        await showNewPassphraseModal(navContext, mnemonic: current);
        if (mounted) {
          ref.read(authProvider.notifier).clearPendingGeneratedPassphrase();
        }
      } finally {
        _showingPassphraseModal = false;
      }
    });
  }

  Future<void> _handleIncomingOsShare(IncomingSharePayload payload) async {
    if (!mounted) return;
    if (!ref.read(authProvider).isAuthenticated) return;
    final navContext =
        ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
    if (navContext == null) return;
    await ShareWithAudienceSheet.show(
      navContext,
      initialAudience: 'friends',
    );
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    super.dispose();
  }

  String _formatStandingCount(int count) {
    if (count <= 1) return 'Sent a message';
    if (count == 2) return '2 new messages';
    if (count == 3) return '3 new messages';
    return '4+ new messages';
  }

  void _showForegroundBanner(String chatId, String title, String body) {
    if (!mounted) return;
    final notifSettings = ref.read(notificationSettingsProvider);
    if (notifSettings.receiveMode == NotificationAudience.disabled) return;

    final currentPath =
        ref.read(routerProvider).routerDelegate.currentConfiguration.uri.path;
    if (currentPath == '/c/$chatId') {
      _fgUnreadByConv.remove(chatId);
      return;
    }

    final now = DateTime.now();
    final key = '$chatId:$title:$body';
    if (_lastBannerKey == key &&
        _lastBannerAt != null &&
        now.difference(_lastBannerAt!) < const Duration(milliseconds: 800)) {
      return;
    }
    _lastBannerKey = key;
    _lastBannerAt = now;

    final nextCount = (_fgUnreadByConv[chatId] ?? 0) + 1;
    _fgUnreadByConv[chatId] = nextCount;
    final displayBody =
        notifSettings.showContentMode == NotificationAudience.disabled ||
                nextCount > 1
            ? _formatStandingCount(nextCount)
            : body;

    final chatsState = ref.read(chatsProvider);
    final senderChat =
        chatsState.chats.where((c) => c.id == chatId).firstOrNull ??
            chatsState.restrictedChats.where((c) => c.id == chatId).firstOrNull;
    final senderTitle = (senderChat?.otherName?.trim().isNotEmpty == true)
        ? senderChat!.otherName!
        : (senderChat?.otherUsername.isNotEmpty == true
            ? senderChat!.otherUsername
            : title);

    _bannerTimer?.cancel();
    setState(() {
      _banner = (
        chatId: chatId,
        title: senderTitle,
        body: displayBody,
        username: senderChat?.otherUsername,
        avatarUrl: senderChat?.otherAvatarUrl,
      );
    });
    _bannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _banner = null);
    });
  }

  void _handleForegroundCallPush(Map<String, dynamic> data) {
    if (!mounted) return;
    final type = data['type']?.toString() ?? '';
    final callId = data['callId']?.toString() ?? '';
    final chatId = data['chatId']?.toString() ?? '';
    if (type == 'call_invite' && callId.isNotEmpty && chatId.isNotEmpty) {
      final callTypeRaw = data['callType']?.toString() ?? 'voice';
      ref.read(callProvider.notifier).receiveIncomingInvite(
            callId: callId,
            chatId: chatId,
            callType: callTypeRaw == 'video'
                ? CallMediaType.video
                : CallMediaType.voice,
            callerProfileId: data['callerProfileId']?.toString() ?? '',
            callerUsername: data['callerUsername']?.toString() ?? 'Someone',
            callerDisplayName: data['callerDisplayName']?.toString(),
            callerAvatarUrl: data['callerAvatarUrl']?.toString(),
          );
      return;
    }
    if (type == 'call_cancel' || type == 'call_end' || type == 'call_decline') {
      final active = ref.read(callProvider);
      if (active != null && (callId.isEmpty || active.callId == callId)) {
        unawaited(
          ref.read(callProvider.notifier).handleRemoteCallEnd(
                callId: callId,
                reason: type == 'call_decline' ? 'declined' : 'ended',
              ),
        );
      }
    }
  }

  void _openChatFromPush(String chatId) {
    _fgUnreadByConv.remove(chatId);
    final path = '/c/$chatId';
    if (!ref.read(authProvider).isAuthenticated) {
      // Session not ready yet (cold start): let the redirect pick it up.
      ref.read(routerNotifierProvider).queueDeepLink(path);
      return;
    }
    ref.read(routerProvider).go(path);
  }

  void _openSocialFromPush(Map<String, dynamic> data) {
    if (!ref.read(authProvider).isAuthenticated) {
      final fallback = data['route']?.toString().trim();
      final target = (fallback != null && fallback.startsWith('/'))
          ? fallback
          : '/notifications';
      ref.read(routerNotifierProvider).queueDeepLink(target);
      return;
    }
    final navContext =
        ref.read(routerProvider).routerDelegate.navigatorKey.currentContext ??
            context;
    NotificationRouter.open(
      context: navContext,
      ref: ref,
      data: data,
    );
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final isAuthenticated =
        ref.watch(authProvider.select((s) => s.isAuthenticated));
    final preset = isAuthenticated
        ? ref.watch(appThemePresetProvider)
        : AppThemePreset.defaultPreset;

    ref.listen<String?>(
      authProvider.select((s) => s.pendingGeneratedPassphrase),
      (_, phrase) => _maybeShowPendingPassphrase(phrase),
    );

    return MaterialApp.router(
      title: 'Flexiyo',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildLightTheme(preset),
      darkTheme: AppTheme.buildDarkTheme(preset),
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) {
        final banner = _banner;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AppLockGate(
          child: Stack(
            children: [
              if (child != null) child,
              const AppUpdateDialog(),
              const CallOverlayHost(),
              if (banner != null)
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 8,
                  left: 12,
                  right: 12,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        _bannerTimer?.cancel();
                        setState(() => _banner = null);
                        _openChatFromPush(banner.chatId);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color:
                              isDark ? const Color(0xFF1F2128) : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            UserAvatar(
                              username: banner.username ?? banner.title,
                              avatarUrl: banner.avatarUrl,
                              radius: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    banner.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          isDark ? Colors.white : Colors.black,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    banner.body,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
