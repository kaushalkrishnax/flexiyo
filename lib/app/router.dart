import 'dart:async';

import 'package:flexiyo/features/key_vault/vault_screens.dart';
import 'package:flexiyo/features/time_machine/time_machine_screen.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/screens/auth/login_screen.dart';
import 'package:flexiyo/screens/auth/register_screen.dart';
import 'package:flexiyo/models/group.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/screens/chat/chat_info_screen.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/screens/groups/new_group_chat_screen.dart';
import 'package:flexiyo/screens/groups/new_message_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/screens/inbox/chat_state_lists_screen.dart';
import 'package:flexiyo/screens/inbox/message_requests_screen.dart';
import 'package:flexiyo/screens/notifications/notifications_screen.dart';
import 'package:flexiyo/screens/profile/follow_requests_screen.dart';
import 'package:flexiyo/screens/settings/account_data_screen.dart';
import 'package:flexiyo/screens/settings/app_theme_screen.dart';
import 'package:flexiyo/screens/settings/backup_restore_screen.dart';
import 'package:flexiyo/screens/settings/change_password_screen.dart';
import 'package:flexiyo/screens/settings/flexiyo_accounts_screen.dart';
import 'package:flexiyo/screens/settings/logged_in_devices_screen.dart';
import 'package:flexiyo/screens/settings/manage_emails_screen.dart';
import 'package:flexiyo/screens/settings/manage_profiles_screen.dart';
import 'package:flexiyo/screens/settings/reports_screen.dart';
import 'package:flexiyo/screens/settings/settings_screen.dart';
import 'package:flexiyo/screens/settings/verify_email_screen.dart';
import 'package:flexiyo/screens/shell/main_shell.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final initialSessionProvider = Provider<bool>((ref) => false);

class AppRouterNotifier extends ChangeNotifier {
  AppRouterNotifier(this._ref) {
    _ref.listen<AuthState>(
      authProvider,
      (previous, next) {
        if (previous?.isAuthenticated != next.isAuthenticated ||
            previous?.isInitialized != next.isInitialized ||
            previous?.requiresVaultUnlock != next.requiresVaultUnlock) {
          notifyListeners();
        }
      },
    );
  }

  final Ref _ref;
  String? _pendingDeepLink;

  // Queued by a notification tap or an incoming link; consumed by the next redirect once the session is ready.
  String? _queuedDeepLink;

  // Routes the next redirect to [location] , used when an external event (like a notification tap) arrives before the app can navigate directly.
  void queueDeepLink(String location) {
    _queuedDeepLink = location;
    notifyListeners();
  }

  String? redirect(BuildContext context, GoRouterState state) {
    final auth = _ref.read(authProvider);
    final hasSession = _ref.read(initialSessionProvider);
    final location = state.matchedLocation;
    final uri = state.uri.toString();
    final isAuthRoute = location == '/login' ||
        location == '/register' ||
        location == '/signup' ||
        location == '/forgot-password';
    final isPublicSettingsRoute =
        location == '/settings' || location == '/settings/time-machine';
    final segments = Uri.parse(location).pathSegments;
    const reservedRoots = {
      'inbox',
      'c',
      'search',
      'notifications',
      'settings',
      'follow-requests',
      'login',
      'register',
      'signup',
      'forgot-password',
      'change-password',
      'privacy',
      'terms',
      'child-safety',
      'delete-account',
    };
    final isPublicProfileRoute =
        segments.length == 1 && !reservedRoots.contains(segments.first);

    // Normalize custom scheme deep links like flexiyo://c/123
    if (state.uri.scheme == 'flexiyo' &&
        state.uri.host.isNotEmpty &&
        state.uri.host != 'flexiyo.kkrx.dev') {
      final host = state.uri.host;
      final path = state.uri.path;
      final query = state.uri.query.isNotEmpty ? '?${state.uri.query}' : '';
      return '/$host$path$query';
    }

    // A queued deep link (notification tap) wins over the requested location as soon as a session exists.
    if (auth.isAuthenticated) {
      final queued = _queuedDeepLink;
      if (queued != null) {
        _queuedDeepLink = null;
        if (queued != location) return queued;
      }
    }

    if (!auth.isInitialized) {
      if (location != '/login' &&
          location != '/register' &&
          location != '/signup' &&
          location != '/') {
        _pendingDeepLink = uri;
      }
      return hasSession ||
              isAuthRoute ||
              isPublicSettingsRoute ||
              isPublicProfileRoute
          ? null
          : '/login';
    }

    if (location == '/') {
      if (auth.isAuthenticated) {
        final target = _pendingDeepLink;
        _pendingDeepLink = null;
        if (target != null && target != '/' && !target.startsWith('/login')) {
          return target;
        }
        return '/inbox';
      }
      return '/login';
    }

    if (!auth.isAuthenticated &&
        !isAuthRoute &&
        !isPublicSettingsRoute &&
        !isPublicProfileRoute) {
      return '/login';
    }
    if (auth.isAuthenticated && isAuthRoute) {
      if (auth.isOnboarding &&
          (location == '/register' || location == '/signup')) {
        return null;
      }
      final target = _pendingDeepLink;
      _pendingDeepLink = null;
      if (target != null &&
          target != '/' &&
          !target.startsWith('/login') &&
          !target.startsWith('/register') &&
          !target.startsWith('/signup')) {
        return target;
      }
      return '/inbox';
    }
    if (auth.isAuthenticated &&
        auth.requiresVaultUnlock &&
        !auth.isOnboarding &&
        location != '/settings/vault/unlock' &&
        location != '/settings/vault/recover') {
      return '/settings/vault/unlock';
    }
    return null;
  }
}

Page<void> _tabPage(GoRouterState state, Widget child) =>
    NoTransitionPage<void>(key: state.pageKey, child: child);

Page<void> _subPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  if (MediaQuery.sizeOf(context).width >= 740) {
    return NoTransitionPage<void>(key: state.pageKey, child: child);
  }
  return MaterialPage<void>(key: state.pageKey, child: child);
}

final routerNotifierProvider = Provider<AppRouterNotifier>((ref) {
  final notifier = AppRouterNotifier(ref);
  ref.onDispose(notifier.dispose);
  return notifier;
});

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ref.watch(routerNotifierProvider);
  final hasSession = ref.watch(initialSessionProvider);
  GoRouter.optionURLReflectsImperativeAPIs = true;

  return GoRouter(
    initialLocation: kIsWeb ? null : (hasSession ? '/inbox' : '/login'),
    refreshListenable: notifier,
    redirect: notifier.redirect,
    routes: [
      GoRoute(
        path: '/',
        name: 'root',
        redirect: (context, state) {
          final auth = ref.read(authProvider);
          if (!auth.isInitialized) {
            final hasSession = ref.read(initialSessionProvider);
            return hasSession ? '/inbox' : '/login';
          }
          return auth.isAuthenticated ? '/inbox' : '/login';
        },
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/register',
        name: 'register',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>?;
          return RegisterScreen(
            googleIdToken: extra?['googleIdToken'] as String?,
            googleEmail: extra?['email'] as String?,
            googleName: extra?['name'] as String?,
          );
        },
      ),
      GoRoute(
        path: '/signup',
        name: 'signup',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>?;
          return RegisterScreen(
            googleIdToken: extra?['googleIdToken'] as String?,
            googleEmail: extra?['email'] as String?,
            googleName: extra?['name'] as String?,
          );
        },
      ),
      GoRoute(
        path: '/change-password',
        name: 'change-password-root',
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      GoRoute(
        path: '/inbox',
        name: 'inbox',
        pageBuilder: (context, state) => _tabPage(
          state,
          const MainShell(initialTab: 0),
        ),
        routes: [
          GoRoute(
            path: 'requests',
            name: 'message-requests',
            builder: (context, state) => const MessageRequestsScreen(),
            routes: [
              GoRoute(
                path: 'restricted',
                name: 'restricted-chats',
                builder: (context, state) => const RestrictedChatsScreen(),
              ),
              GoRoute(
                path: 'blocked',
                name: 'blocked-chats',
                builder: (context, state) => const BlockedChatsScreen(),
              ),
            ],
          ),
          GoRoute(
            path: 'new',
            name: 'new-chat',
            pageBuilder: (context, state) {
              final groupApi = GroupApiService(ref.read(secureKeysProvider));
              return _subPage(
                context,
                state,
                NewMessageScreen(
                  groupApi: groupApi,
                  onSelectProfile: (p) async {
                    final conv = await ref
                        .read(apiServiceProvider)
                        .createChatWithProfile(p.id);
                    unawaited(
                        ref.read(chatsProvider.notifier).upsertChat(conv));
                    if (context.mounted) {
                      context.pushReplacement('/c/${conv.id}');
                    }
                  },
                  onGroupCreated: (group) {
                    ref
                        .read(chatsProvider.notifier)
                        .upsertChat(Chat.fromGroupDetail(group));
                    context.pushReplacement(
                      '/c/${group.id}',
                      extra: group,
                    );
                  },
                ),
              );
            },
            routes: [
              GoRoute(
                path: 'group',
                name: 'new-group-chat',
                pageBuilder: (context, state) {
                  final groupApi =
                      GroupApiService(ref.read(secureKeysProvider));
                  return _subPage(
                    context,
                    state,
                    NewGroupChatScreen(
                      groupApi: groupApi,
                      onGroupCreated: (group) {
                        ref
                            .read(chatsProvider.notifier)
                            .upsertChat(Chat.fromGroupDetail(group));
                        context.pushReplacement(
                          '/c/${group.id}',
                          extra: group,
                        );
                      },
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/c/:chatId',
        name: 'chat',
        pageBuilder: (context, state) {
          final chatId = state.pathParameters['chatId']!;
          return _subPage(
            context,
            state,
            MainShell(
              initialTab: 0,
              chatId: chatId,
              isMessageRequest: state.uri.queryParameters['request'] == 'true',
              browseMode: state.uri.queryParameters['browse'],
            ),
          );
        },
        routes: [
          GoRoute(
            path: 'info',
            name: 'chat-info',
            builder: (context, state) {
              final chatId = state.pathParameters['chatId']!;
              final extraGroup = state.extra is GroupDetail
                  ? state.extra as GroupDetail
                  : null;
              final auth = ref.read(authProvider);
              if (extraGroup != null) {
                return ChatInfoScreen.forGroup(
                  group: extraGroup,
                  myProfileId: auth.activeProfile?.id ?? '',
                  groupApi: GroupApiService(ref.read(secureKeysProvider)),
                  onLeftGroup: () => context.go('/inbox'),
                );
              }
              final knownChat = ref
                  .read(chatsProvider)
                  .chats
                  .where((c) => c.id == chatId)
                  .firstOrNull;
              if (knownChat?.isGroup == true) {
                return _GroupInfoLoaderScreen(
                  groupId: chatId,
                  myProfileId: auth.activeProfile?.id ?? '',
                  groupApi: GroupApiService(ref.read(secureKeysProvider)),
                  onLeftGroup: () => context.go('/inbox'),
                );
              }
              return ChatInfoScreen(chatId: chatId);
            },
          ),
        ],
      ),
      GoRoute(
        path: '/search',
        name: 'search',
        pageBuilder: (context, state) => _tabPage(
          state,
          const MainShell(initialTab: 1),
        ),
      ),
      GoRoute(
        path: '/notifications',
        name: 'notifications',
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => SettingsScreen(
          highlightAiPack: state.uri.queryParameters['highlight'] == 'ai-pack',
        ),
        routes: [
          GoRoute(
            path: 'app-theme',
            name: 'app-theme',
            builder: (context, state) => const AppThemeScreen(),
          ),
          GoRoute(
            path: 'reports',
            name: 'reports',
            builder: (context, state) => const ReportsScreen(),
          ),
          GoRoute(
            path: 'vault',
            name: 'vault',
            redirect: (context, state) => '/settings/vault/passphrase',
          ),
          GoRoute(
            path: 'vault/setup',
            name: 'vault-setup',
            builder: (context, state) => kIsWeb
                ? const WebVaultUnavailableScreen(
                    title: 'Set Up Key Vault',
                    feature: 'Setting up a new vault',
                  )
                : const InitializeVaultScreen(),
          ),
          GoRoute(
            path: 'vault/unlock',
            name: 'vault-unlock',
            builder: (context, state) => const UnlockKeyVaultScreen(),
          ),
          GoRoute(
            path: 'vault/passphrase',
            name: 'vault-passphrase',
            builder: (context, state) => const KeyVaultPassphraseScreen(),
          ),
          GoRoute(
            path: 'vault/change',
            name: 'vault-change',
            builder: (context, state) => kIsWeb
                ? const WebVaultUnavailableScreen(
                    title: 'Change Passphrase',
                    feature: 'Changing a passphrase',
                  )
                : const ChangePassphraseScreen(),
          ),
          GoRoute(
            path: 'vault/recover',
            name: 'vault-recover',
            builder: (context, state) => kIsWeb
                ? const WebVaultUnavailableScreen(
                    title: 'Recover or Reset Key Vault',
                    feature: 'Recovering or resetting a passphrase',
                    fallbackRoute: '/settings/vault/unlock',
                  )
                : const RecoverOrResetVaultScreen(),
          ),
          GoRoute(
            path: 'account-data',
            name: 'account-data',
            builder: (context, state) => const AccountDataScreen(),
          ),
          GoRoute(
            path: 'backup',
            name: 'backup',
            builder: (context, state) => const BackupRestoreScreen(),
          ),
          GoRoute(
            path: 'time-machine',
            name: 'time-machine',
            builder: (context, state) => const TimeMachineScreen(),
          ),
          GoRoute(
            path: 'accounts',
            name: 'flexiyo-accounts',
            builder: (context, state) => const FlexiyoAccountsScreen(),
            routes: [
              GoRoute(
                path: 'emails',
                name: 'manage-emails',
                builder: (context, state) => const ManageEmailsScreen(),
              ),
              GoRoute(
                path: 'profiles',
                name: 'manage-profiles',
                builder: (context, state) => const ManageProfilesScreen(),
              ),
            ],
          ),
          GoRoute(
            path: 'change-password',
            name: 'change-password',
            builder: (context, state) => const ChangePasswordScreen(),
          ),
          GoRoute(
            path: 'verify-email',
            name: 'verify-email',
            builder: (context, state) => const VerifyEmailScreen(),
          ),
          GoRoute(
            path: 'logged-in-devices',
            name: 'logged-in-devices',
            builder: (context, state) => const LoggedInDevicesScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/forgot-password',
        name: 'forgot-password',
        builder: (context, state) =>
            const ChangePasswordScreen(isForgotFlow: true),
      ),
      GoRoute(
        path: '/follow-requests',
        name: 'follow-requests',
        builder: (context, state) => const FollowRequestsScreen(),
      ),
      GoRoute(
        path: '/:username',
        name: 'user-profile',
        pageBuilder: (context, state) {
          final handle = state.pathParameters['username'];
          final active = ref.read(authProvider).activeProfile;
          final isOwn = handle == null ||
              (active != null &&
                  (handle.toLowerCase() == active.username.toLowerCase() ||
                      handle == active.id));
          if (isOwn) {
            return _tabPage(state, const MainShell(initialTab: 2));
          }
          return _subPage(
            context,
            state,
            MainShell(
              initialTab: 2,
              viewingProfileId: handle,
            ),
          );
        },
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Text(
          'Route not found: ${state.matchedLocation}',
          style: const TextStyle(fontSize: 16),
        ),
      ),
    ),
  );
});

class _GroupInfoLoaderScreen extends StatefulWidget {
  const _GroupInfoLoaderScreen({
    required this.groupId,
    required this.myProfileId,
    required this.groupApi,
    required this.onLeftGroup,
  });

  final String groupId;
  final String myProfileId;
  final GroupApiService groupApi;
  final VoidCallback onLeftGroup;

  @override
  State<_GroupInfoLoaderScreen> createState() => _GroupInfoLoaderScreenState();
}

class _GroupInfoLoaderScreenState extends State<_GroupInfoLoaderScreen> {
  late final Future<GroupDetail> _future =
      widget.groupApi.getGroup(widget.groupId);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<GroupDetail>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return ChatInfoScreen.forGroup(
            group: snapshot.data!,
            myProfileId: widget.myProfileId,
            groupApi: widget.groupApi,
            onLeftGroup: widget.onLeftGroup,
          );
        }
        if (snapshot.hasError) {
          return ChatInfoScreen(chatId: widget.groupId);
        }
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }
}
