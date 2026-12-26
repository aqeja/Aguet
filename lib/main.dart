import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/models/app_preferences.dart';
import 'core/storage/home_snapshot_cache.dart';
import 'features/live/streaming/live_snapshot_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    MediaKit.ensureInitialized();
  }
  final sharedPreferences = await SharedPreferences.getInstance();

  // Pre-warm the active server's last-known camera frames from disk so frame 0
  // paints real preview imagery immediately with zero cold-start gray flash.
  final activeId = sharedPreferences.getString('aguet.active_server_id');
  if (activeId != null && activeId.isNotEmpty) {
    final cached = HomeSnapshotCacheStore(sharedPreferences).read(activeId);
    if (cached != null && cached.hasCameras) {
      try {
        await CameraLastFrameCache.warmForProfile(
          activeId,
          cached.cameras.map((c) => c.name),
        ).timeout(const Duration(milliseconds: 120));
      } catch (_) {
        // Non-blocking: disk warmup continues best-effort.
      }
    }
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
      ],
      child: const AguetApp(),
    ),
  );
}
