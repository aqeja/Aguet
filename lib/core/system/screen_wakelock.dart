import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Platform wakelock toggle function. Overridable in unit/widget tests.
typedef WakelockToggleFn = Future<void> Function(bool enabled);

Future<void> _defaultWakelockToggle(bool enabled) async {
  try {
    await WakelockPlus.toggle(enable: enabled);
  } catch (e) {
    debugPrint('[Wakelock] toggle($enabled) ignored: $e');
  }
}

final wakelockToggleProvider = Provider<WakelockToggleFn>(
  (ref) => _defaultWakelockToggle,
);

/// Tracks which bottom-navigation / rail branch is currently visible
/// (`0` = Live, `1` = Events, `2` = Settings) so `IndexedStack` children on
/// hidden tabs release screen wakelocks cleanly.
final activeShellBranchProvider = StateProvider<int>((ref) => 0);

/// Reference-counted screen wakelock controller.
///
/// Multiple live video surfaces (Live tab cards, Fullscreen player) each acquire
/// a unique token while actively playing and release it when paused, hidden, or
/// disposed. The screen stays awake as long as at least one token is active.
class ScreenWakelockController {
  ScreenWakelockController(this._toggle);

  final WakelockToggleFn _toggle;
  final Set<String> _activeTokens = <String>{};
  bool _isAwake = false;

  bool get isAwake => _isAwake;
  int get activeCount => _activeTokens.length;

  void acquire(String token) {
    if (!_activeTokens.add(token)) return;
    if (!_isAwake) {
      _isAwake = true;
      unawaited(_toggle(true));
    }
  }

  void release(String token) {
    if (!_activeTokens.remove(token)) return;
    if (_isAwake && _activeTokens.isEmpty) {
      _isAwake = false;
      unawaited(_toggle(false));
    }
  }

  void releaseAll() {
    if (_activeTokens.isEmpty && !_isAwake) return;
    _activeTokens.clear();
    _isAwake = false;
    unawaited(_toggle(false));
  }
}

final screenWakelockProvider = Provider<ScreenWakelockController>((ref) {
  final toggle = ref.watch(wakelockToggleProvider);
  final controller = ScreenWakelockController(toggle);
  ref.onDispose(controller.releaseAll);
  return controller;
});
