import 'package:flexiyo/features/key_vault/vault_screens.dart';
import 'package:flexiyo/features/time_machine/time_machine_screen.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/screens/auth/login_screen.dart';
import 'package:flexiyo/screens/auth/register_screen.dart';
import 'package:flexiyo/screens/chats/chat_info_screen.dart';
import 'package:flexiyo/screens/chats/chat_state_lists_screen.dart';
import 'package:flexiyo/screens/chats/message_requests_screen.dart';
import 'package:flexiyo/screens/notifications/notifications_screen.dart';
import 'package:flexiyo/screens/profile/follow_requests_screen.dart';
import 'package:flexiyo/screens/profile/profile_screen.dart';
import 'package:flexiyo/screens/settings/account_data_screen.dart';
import 'package:flexiyo/screens/settings/app_theme_screen.dart';
import 'package:flexiyo/screens/settings/flexiyo_accounts_screen.dart';
import 'package:flexiyo/screens/settings/linked_devices_screen.dart';
import 'package:flexiyo/screens/settings/pair_device_screen.dart';
import 'package:flexiyo/screens/settings/scan_pairing_screen.dart';
import 'package:flexiyo/screens/settings/settings_screen.dart';
import 'package:flexiyo/screens/settings/verify_email_screen.dart';
import 'package:flexiyo/screens/shell/main_shell.dart';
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
            previous?.isInitialized != next.isInitialized) {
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
    final isAuthRoute = location == '/login' || location == '/register';
    final isPublicSettingsRoute = location == '/settings' ||
        location == '/settings/devices/scan' ||
        location == '/settings/devices/pair' ||
        location == '/settings/time-machine';
    final segments = Uri.parse(location).pathSegments;
    const reservedRoots = {
      'chats',
      'search',
      'notifications',
      'settings',
      'follow-requests',
      'login',
      'register',
    };
    final isPublicProfileRoute =
        segments.length == 1 && !reservedRoots.contains(segments.first);

    // Normalize custom scheme deep links like flexiyo://chats/123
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
      if (location != '/login' && location != '/register' && location != '/') {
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
        return '/chats';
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
      if (auth.isOnboarding && location == '/register') {
        return null;
      }
      final target = _pendingDeepLink;
      _pendingDeepLink = null;
      if (target != null &&
          target != '/' &&
          !target.startsWith('/login') &&
          !target.startsWith('/register')) {
        return target;
      }
      return '/chats';
    }
    return null;
  }
}

final routerNotifierProvider = Provider<AppRouterNotifier>((ref) {
  final notifier = AppRouterNotifier(ref);
  ref.onDispose(notifier.dispose);
  return notifier;
});

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ref.watch(routerNotifierProvider);
  final hasSession = ref.watch(initialSessionProvider);

  return GoRouter(
    initialLocation: hasSession ? '/chats' : '/login',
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
            return hasSession ? '/chats' : '/login';
          }
          return auth.isAuthenticated ? '/chats' : '/login';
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
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: '/chats',
        name: 'chats',
        builder: (context, state) => const MainShell(initialTab: 0),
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
            path: ':chatId',
            name: 'chat',
            builder: (context, state) {
              final chatId = state.pathParameters['chatId']!;
              return MainShell(
                initialTab: 0,
                chatId: chatId,
                isMessageRequest:
                    state.uri.queryParameters['request'] == 'true',
                browseMode: state.uri.queryParameters['browse'],
              );
            },
            routes: [
              GoRoute(
                path: 'info',
                name: 'chat-info',
                builder: (context, state) => ChatInfoScreen(
                  chatId: state.pathParameters['chatId']!,
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/search',
        name: 'search',
        builder: (context, state) => const MainShell(initialTab: 1),
      ),
      GoRoute(
        path: '/notifications',
        name: 'notifications',
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => const SettingsScreen(),
        routes: [
          GoRoute(
            path: 'app-theme',
            name: 'app-theme',
            builder: (context, state) => const AppThemeScreen(),
          ),
          GoRoute(
            path: 'vault/setup',
            name: 'vault-setup',
            builder: (context, state) => const InitializeVaultScreen(),
          ),
          GoRoute(
            path: 'vault/unlock',
            name: 'vault-unlock',
            builder: (context, state) => const UnlockVaultScreen(),
          ),
          GoRoute(
            path: 'vault/passphrase',
            name: 'vault-passphrase',
            builder: (context, state) => const ChangePassphraseScreen(),
          ),
          GoRoute(
            path: 'account-data',
            name: 'account-data',
            builder: (context, state) => const AccountDataScreen(),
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
          ),
          GoRoute(
            path: 'verify-email',
            name: 'verify-email',
            builder: (context, state) => const VerifyEmailScreen(),
          ),
          GoRoute(
            path: 'devices',
            name: 'linked-devices',
            builder: (context, state) => const LinkedDevicesScreen(),
            routes: [
              GoRoute(
                path: 'pair',
                name: 'pair-device',
                builder: (context, state) => const PairDeviceScreen(),
              ),
              GoRoute(
                path: 'scan',
                name: 'scan-pairing',
                builder: (context, state) => const ScanPairingScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/follow-requests',
        name: 'follow-requests',
        builder: (context, state) => const FollowRequestsScreen(),
      ),
      GoRoute(
        path: '/:username',
        name: 'user-profile',
        builder: (context, state) {
          final handle = state.pathParameters['username'];
          return ProfileScreen(
            profileId: (handle == null || handle == 'me') ? null : handle,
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
