import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the Aguet app is currently in the foreground (`true`) or moved to
/// the background / screen-locked (`false`).
///
/// Driven by a single [WidgetsBindingObserver] mounted at the root [AguetApp].
final appForegroundProvider = StateProvider<bool>((ref) => true);

/// Number of opaque full-screen [PageRoute]s currently pushed above the bottom
/// navigation shell on the root [Navigator] (e.g. `FullscreenCameraScreen` or
/// `_FullscreenClipPlayerPage`).
///
/// Non-opaque [PopupRoute]s such as modal bottom sheets, dialogs, and dropdown
/// menus do NOT increment this counter so opening quick controls does not tear
/// down underlying camera views.
final rootRouteOverlayCountProvider = StateProvider<int>((ref) => 0);

/// `true` whenever an opaque full-page route is covering the root navigation
/// shell (so hidden Live grid cards or Events players beneath can pause/release
/// decoders and screen wakelocks).
final shellOccludedProvider = Provider<bool>(
  (ref) => ref.watch(rootRouteOverlayCountProvider) > 0,
);

/// Shared [RouteObserver] attached to shell branch navigators so pages inside
/// a tab (e.g. `EventsScreen` / `RecordingTimelineView` / `LiveScreen`) know
/// immediately when a secondary route is pushed on top of them within the same
/// branch.
final branchRouteObserverProvider = Provider<RouteObserver<ModalRoute<void>>>(
  (ref) => RouteObserver<ModalRoute<void>>(),
);

/// Maps Flutter's [AppLifecycleState] to foreground state:
/// - `resumed` -> `true`
/// - `paused` / `hidden` / `detached` -> `false`
/// - `inactive` -> `null` (ignore transient system overlays like notification
///   shade or permission dialogs so streams do not flap unnecessarily).
bool? resolveAppForegroundFromLifecycle(AppLifecycleState state) {
  return switch (state) {
    AppLifecycleState.resumed => true,
    AppLifecycleState.paused ||
    AppLifecycleState.hidden ||
    AppLifecycleState.detached =>
      false,
    AppLifecycleState.inactive => null,
  };
}

/// Pure visibility rule determining whether a [ClipVideoPlayer] is allowed to
/// keep playing audio/video.
///
/// - Backgrounding or locking the device (`!isAppForeground`) ALWAYS pauses
///   playback, even while in fullscreen.
/// - Opening the clip's own fullscreen route (`isOwnFullscreen`) keeps playback
///   running seamlessly despite [isShellOccluded] becoming `true`.
/// - Switching away from the owning shell tab (`!isBranchActive`), opening an
///   unrelated fullscreen route (`isShellOccluded`), or pushing another page
///   above this route (`!isRouteCurrent`) immediately pauses playback.
bool shouldClipPlayerStayActive({
  required bool isAppForeground,
  required bool isBranchActive,
  required bool isShellOccluded,
  required bool isOwnFullscreen,
  required bool isRouteCurrent,
}) {
  if (!isAppForeground) return false;
  if (isOwnFullscreen) return true;
  return isBranchActive && !isShellOccluded && isRouteCurrent;
}

/// Pure visibility rule determining whether a [LiveScreen] camera card should
/// actively poll snapshots, run live decoders, and hold a screen wakelock.
bool shouldLiveCameraCardBeActive({
  required bool isAppForeground,
  required bool isLiveTabActive,
  required bool isShellOccluded,
  required bool isRouteCurrent,
}) {
  return isAppForeground &&
      isLiveTabActive &&
      !isShellOccluded &&
      isRouteCurrent;
}

/// [NavigatorObserver] attached to the root `GoRouter` to track opaque
/// full-page routes pushed above the shell route.
class ShellOcclusionRouteObserver extends NavigatorObserver {
  ShellOcclusionRouteObserver(this._onOverlayCountChanged);

  final void Function(int count) _onOverlayCountChanged;
  final Set<Route<dynamic>> _activeOverlayPages = <Route<dynamic>>{};
  int _lastReportedCount = 0;

  bool _isOpaqueOverlayPage(Route<dynamic> route, Route<dynamic>? previous) {
    return previous != null && route is PageRoute<dynamic> && route.opaque;
  }

  void _syncCount() {
    final nextCount = _activeOverlayPages.length;
    if (nextCount == _lastReportedCount) return;
    _lastReportedCount = nextCount;
    // Defer state mutation until after Navigator finishes its build/layout phase.
    Future<void>.microtask(() => _onOverlayCountChanged(nextCount));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_isOpaqueOverlayPage(route, previousRoute)) {
      _activeOverlayPages.add(route);
      _syncCount();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_activeOverlayPages.remove(route)) {
      _syncCount();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_activeOverlayPages.remove(route)) {
      _syncCount();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    var changed = false;
    if (oldRoute != null && _activeOverlayPages.remove(oldRoute)) {
      changed = true;
      if (newRoute != null &&
          newRoute is PageRoute<dynamic> &&
          newRoute.opaque) {
        _activeOverlayPages.add(newRoute);
      }
    }
    if (changed) {
      _syncCount();
    }
  }
}
