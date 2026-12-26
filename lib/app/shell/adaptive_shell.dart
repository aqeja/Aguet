import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_info/app_updater.dart';
import '../../core/layout/window_size.dart';
import '../../core/models/connection_state.dart';
import '../../core/network/connection_controller.dart';
import '../../core/system/screen_wakelock.dart';
import '../../core/widgets/aguet_brand_icon.dart';
import '../../features/settings/presentation/widgets/app_update_dialog.dart';
import '../../features/settings/presentation/widgets/tofu_cert_dialog.dart';
import '../../l10n/app_localizations.dart';
import '../router.dart';

const _appLifecycleChannel = MethodChannel('dev.aqeja.aguet/app_lifecycle');

/// Moves the Android task cleanly to background (`moveTaskToBack(true)`) on
/// double-back instead of calling `Activity.finish()`, preventing native
/// `libmpv` / `flutter_webrtc` engine teardown-and-reinit crashes on relaunch.
Future<void> _defaultExitApp() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final moved =
          await _appLifecycleChannel.invokeMethod<bool>('moveToBackground');
      if (moved == true) return;
    } catch (_) {
      // Fallback below if platform channel is unavailable.
    }
  }
  await SystemNavigator.pop();
}

/// Overridable app-exit callback so widget tests can verify the double-back
/// exit guard without terminating the test harness.
final exitAppActionProvider = Provider<Future<void> Function()>(
  (ref) => _defaultExitApp,
);

class AguetAdaptiveShell extends ConsumerStatefulWidget {
  const AguetAdaptiveShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AguetAdaptiveShell> createState() => _AguetAdaptiveShellState();
}

class _AguetAdaptiveShellState extends ConsumerState<AguetAdaptiveShell> {
  bool _showingTofuDialog = false;
  String? _lastPromptedFingerprint;
  bool _showingUpdateSheet = false;
  String? _lastPromptedUpdateTag;
  DateTime? _lastRootBackPressAt;

  void _syncActiveBranch(int index) {
    if (ref.read(activeShellBranchProvider) == index) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(activeShellBranchProvider) != index) {
        ref.read(activeShellBranchProvider.notifier).state = index;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _syncActiveBranch(widget.navigationShell.currentIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(appUpdaterProvider.notifier).checkOnStartup();
    });
  }

  @override
  void didUpdateWidget(covariant AguetAdaptiveShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncActiveBranch(widget.navigationShell.currentIndex);
  }

  void _onDestinationSelected(int index) {
    ref.read(activeShellBranchProvider.notifier).state = index;
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  /// Unified Android system back-gesture handler:
  /// 1. Root overlays (bottom sheets, dialogs, fullscreen player) always close first.
  /// 2. Active tab's secondary pages (`/settings/servers`, `/events/detail/...`) pop next.
  /// 3. At the outermost root tab, require a second back press within 2 seconds
  ///    so accidental edge swipes never exit Aguet unexpectedly.
  Future<bool> _handleSystemBack() async {
    final keys = ref.read(appNavigatorKeysProvider);

    // 1. Pop any root-navigator modal bottom sheet, dialog, or fullscreen route
    final rootNav = keys.root.currentState;
    if (rootNav != null && rootNav.canPop()) {
      await rootNav.maybePop();
      return true;
    }

    // 2. Pop any secondary route inside the currently active bottom-nav branch
    final idx = widget.navigationShell.currentIndex;
    if (idx >= 0 && idx < keys.branches.length) {
      final branchNav = keys.branches[idx].currentState;
      if (branchNav != null && branchNav.canPop()) {
        await branchNav.maybePop();
        return true;
      }
    }

    // 3. Outermost root tab: double-back within 2s to exit
    final now = DateTime.now();
    if (_lastRootBackPressAt != null &&
        now.difference(_lastRootBackPressAt!) <= const Duration(seconds: 2)) {
      _lastRootBackPressAt = null;
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
      await ref.read(exitAppActionProvider)();
      return true;
    }

    _lastRootBackPressAt = now;
    if (mounted) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(context.l10n.pressBackAgainToExit),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return true;
  }

  Future<void> _maybePromptTofu(ActiveConnectionState next) async {
    final cert = next.pendingCert;
    if (next.authStatus != AuthStatus.untrustedCert || cert == null) {
      _lastPromptedFingerprint = null;
      return;
    }

    if (_showingTofuDialog ||
        _lastPromptedFingerprint == cert.sha256Fingerprint) {
      return;
    }

    _showingTofuDialog = true;
    _lastPromptedFingerprint = cert.sha256Fingerprint;

    try {
      if (!mounted) return;
      final approved = await showTofuCertificateDialog(
        context,
        certificate: cert,
      );
      if (approved == true && mounted) {
        await ref
            .read(connectionControllerProvider.notifier)
            .trustPendingCertificate();
      }
    } finally {
      _showingTofuDialog = false;
    }
  }

  Future<void> _maybePromptAppUpdate(AppUpdateState next) async {
    final release = next.latestRelease;
    if (!next.shouldPromptUser || release == null) return;
    if (_showingUpdateSheet || _lastPromptedUpdateTag == release.versionTag) {
      return;
    }
    _showingUpdateSheet = true;
    _lastPromptedUpdateTag = release.versionTag;
    try {
      if (!mounted) return;
      await showAppUpdateSheet(context);
    } finally {
      _showingUpdateSheet = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ActiveConnectionState>(
      connectionControllerProvider,
      (_, next) => _maybePromptTofu(next),
    );
    ref.listen<AppUpdateState>(
      appUpdaterProvider,
      (_, next) => _maybePromptAppUpdate(next),
    );

    final l10n = context.l10n;
    final sizeClass = context.windowSizeClass;
    final colorScheme = Theme.of(context).colorScheme;
    final hasAppUpdate = ref.watch(
      appUpdaterProvider.select((s) => s.hasUpdate),
    );

    final destinations = <_NavItem>[
      _NavItem(
        label: l10n.navLive,
        icon: Icons.videocam_outlined,
        selectedIcon: Icons.videocam_rounded,
      ),
      _NavItem(
        label: l10n.navEvents,
        icon: Icons.history_outlined,
        selectedIcon: Icons.history_rounded,
      ),
      _NavItem(
        label: l10n.navSettings,
        icon: Icons.tune_outlined,
        selectedIcon: Icons.tune_rounded,
        showBadge: hasAppUpdate,
      ),
    ];

    Widget buildNavIcon(IconData data, bool showBadge) {
      final icon = Icon(data);
      return showBadge ? Badge(child: icon) : icon;
    }

    final Widget scaffold;
    if (sizeClass == WindowSizeClass.compact) {
      scaffold = Scaffold(
        body: widget.navigationShell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: widget.navigationShell.currentIndex,
          onDestinationSelected: _onDestinationSelected,
          destinations: [
            for (final item in destinations)
              NavigationDestination(
                icon: buildNavIcon(item.icon, item.showBadge),
                selectedIcon: buildNavIcon(item.selectedIcon, item.showBadge),
                label: item.label,
              ),
          ],
        ),
      );
    } else {
      final extended = sizeClass == WindowSizeClass.expanded;
      scaffold = Scaffold(
        body: Row(
          children: [
            NavigationRail(
              extended: extended,
              minExtendedWidth: 220,
              selectedIndex: widget.navigationShell.currentIndex,
              onDestinationSelected: _onDestinationSelected,
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              leading: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: extended ? 16 : 8,
                  vertical: 16,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AguetBrandIcon(size: 36),
                    if (extended) ...[
                      const SizedBox(width: 12),
                      Text(
                        l10n.appName,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              destinations: [
                for (final item in destinations)
                  NavigationRailDestination(
                    icon: buildNavIcon(item.icon, item.showBadge),
                    selectedIcon:
                        buildNavIcon(item.selectedIcon, item.showBadge),
                    label: Text(item.label),
                  ),
              ],
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.4),
            ),
            Expanded(child: widget.navigationShell),
          ],
        ),
      );
    }

    return PopScope(
      canPop: false,
      child: BackButtonListener(
        onBackButtonPressed: _handleSystemBack,
        child: scaffold,
      ),
    );
  }
}

class _NavItem {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.showBadge = false,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool showBadge;
}
