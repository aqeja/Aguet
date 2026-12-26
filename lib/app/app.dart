import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_preferences.dart';
import '../core/network/connection_controller.dart';
import '../core/system/app_lifecycle.dart';
import '../l10n/app_localizations.dart';
import 'router.dart';
import 'theme/app_theme.dart';

class AguetApp extends ConsumerStatefulWidget {
  const AguetApp({super.key});

  @override
  ConsumerState<AguetApp> createState() => _AguetAppState();
}

class _AguetAppState extends ConsumerState<AguetApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextForeground = resolveAppForegroundFromLifecycle(state);
    if (nextForeground == null) return;
    final wasForeground = ref.read(appForegroundProvider);
    if (nextForeground == wasForeground) return;
    ref.read(appForegroundProvider.notifier).state = nextForeground;
    if (nextForeground) {
      unawaited(ref.read(connectionControllerProvider.notifier).onAppResumed());
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final router = ref.watch(appRouterProvider);

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        final lightScheme = prefs.useDynamicColor ? lightDynamic : null;
        final darkScheme = prefs.useDynamicColor ? darkDynamic : null;

        return MaterialApp.router(
          title: 'Aguet',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(dynamicScheme: lightScheme),
          darkTheme: AppTheme.dark(dynamicScheme: darkScheme),
          themeMode: prefs.themeMode,
          locale: prefs.locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          routerConfig: router,
        );
      },
    );
  }
}
