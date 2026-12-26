import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/system/app_lifecycle.dart';
import '../features/cameras/presentation/cameras_screen.dart';
import '../features/events/presentation/event_detail_panel.dart';
import '../features/events/presentation/events_screen.dart';
import '../features/live/presentation/fullscreen_camera_screen.dart';
import '../features/live/presentation/live_screen.dart';
import '../features/settings/presentation/changelog_screen.dart';
import '../features/settings/presentation/config_studio_screen.dart';
import '../features/settings/presentation/notification_channels_screen.dart';
import '../features/settings/presentation/server_profiles_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/system/presentation/system_pulse_screen.dart';
import 'shell/adaptive_shell.dart';

/// Shared navigator keys owned by each `ProviderContainer` so our centralized
/// Android back-gesture handler can deterministically pop:
///   1. Root modals / bottom sheets / dialogs / fullscreen player first
///   2. Active shell branch secondary routes second
///   3. Outermost tab double-back exit guard last
class AppNavigatorKeys {
  AppNavigatorKeys()
      : root = GlobalKey<NavigatorState>(debugLabel: 'aguet_root'),
        branches = [
          GlobalKey<NavigatorState>(debugLabel: 'aguet_branch_live'),
          GlobalKey<NavigatorState>(debugLabel: 'aguet_branch_events'),
          GlobalKey<NavigatorState>(debugLabel: 'aguet_branch_settings'),
        ];

  final GlobalKey<NavigatorState> root;
  final List<GlobalKey<NavigatorState>> branches;
}

final appNavigatorKeysProvider = Provider<AppNavigatorKeys>((ref) {
  return AppNavigatorKeys();
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final keys = ref.watch(appNavigatorKeysProvider);
  final branchObserver = ref.watch(branchRouteObserverProvider);
  final shellOcclusionObserver = ShellOcclusionRouteObserver((count) {
    ref.read(rootRouteOverlayCountProvider.notifier).state = count;
  });

  return GoRouter(
    navigatorKey: keys.root,
    observers: [shellOcclusionObserver],
    initialLocation: '/live',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AguetAdaptiveShell(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            navigatorKey: keys.branches[0],
            observers: [branchObserver],
            routes: [
              GoRoute(
                path: '/live',
                builder: (context, state) => const LiveScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: keys.branches[1],
            observers: [branchObserver],
            routes: [
              GoRoute(
                path: '/events',
                builder: (context, state) => const EventsScreen(),
                routes: [
                  GoRoute(
                    path: 'detail/:eventId',
                    builder: (context, state) {
                      final eventId = Uri.decodeComponent(
                        state.pathParameters['eventId'] ?? '',
                      );
                      return EventDetailScreen(eventId: eventId);
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: keys.branches[2],
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    path: 'servers',
                    builder: (context, state) => const ServerProfilesScreen(),
                  ),
                  GoRoute(
                    path: 'cameras',
                    builder: (context, state) => const CamerasScreen(),
                  ),
                  GoRoute(
                    path: 'system',
                    builder: (context, state) => const SystemPulseScreen(),
                  ),
                  GoRoute(
                    path: 'notifications',
                    builder: (context, state) =>
                        const NotificationChannelsScreen(),
                  ),
                  GoRoute(
                    path: 'config',
                    builder: (context, state) => const ConfigStudioScreen(),
                  ),
                  GoRoute(
                    path: 'changelog',
                    builder: (context, state) => const ChangelogScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      // Fullscreen immersive camera player (outside shell so nav bar hides)
      GoRoute(
        parentNavigatorKey: keys.root,
        path: '/live/player/:cameraName',
        builder: (context, state) {
          final cameraName = Uri.decodeComponent(
            state.pathParameters['cameraName'] ?? '',
          );
          return FullscreenCameraScreen(initialCameraName: cameraName);
        },
      ),
      // Deep Link routes for external notification cards (e.g. Feishu / Webhook)
      GoRoute(
        path: '/event/:id',
        redirect: (context, state) {
          final id = state.pathParameters['id'];
          if (id == null || id.isEmpty) return '/events';
          return '/events/detail/${Uri.encodeComponent(id)}';
        },
      ),
      GoRoute(
        path: '/camera/:name',
        redirect: (context, state) {
          final name = state.pathParameters['name'];
          if (name == null || name.isEmpty) return '/live';
          return '/live/player/${Uri.encodeComponent(name)}';
        },
      ),
    ],
  );
});
