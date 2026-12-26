import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppLanguagePreference { system, zh, en }

@immutable
class AppPreferences {
  const AppPreferences({
    this.themeMode = ThemeMode.system,
    this.useDynamicColor = true,
    this.language = AppLanguagePreference.system,
  });

  final ThemeMode themeMode;
  final bool useDynamicColor;
  final AppLanguagePreference language;

  Locale? get locale => switch (language) {
        AppLanguagePreference.system => null,
        AppLanguagePreference.zh => const Locale('zh'),
        AppLanguagePreference.en => const Locale('en'),
      };

  AppPreferences copyWith({
    ThemeMode? themeMode,
    bool? useDynamicColor,
    AppLanguagePreference? language,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      language: language ?? this.language,
    );
  }
}

final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(
    'sharedPreferencesProvider must be overridden at app startup.',
  ),
);

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferences>(
  AppPreferencesNotifier.new,
);

class AppPreferencesNotifier extends Notifier<AppPreferences> {
  static const _themeModeKey = 'aguet.theme_mode';
  static const _dynamicColorKey = 'aguet.dynamic_color';
  static const _languageKey = 'aguet.language';

  @override
  AppPreferences build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return AppPreferences(
      themeMode: _decodeThemeMode(prefs.getString(_themeModeKey)),
      useDynamicColor: prefs.getBool(_dynamicColorKey) ?? true,
      language: _decodeLanguage(prefs.getString(_languageKey)),
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await ref.read(sharedPreferencesProvider).setString(_themeModeKey, mode.name);
  }

  Future<void> setUseDynamicColor(bool enabled) async {
    state = state.copyWith(useDynamicColor: enabled);
    await ref.read(sharedPreferencesProvider).setBool(_dynamicColorKey, enabled);
  }

  Future<void> setLanguage(AppLanguagePreference language) async {
    state = state.copyWith(language: language);
    await ref.read(sharedPreferencesProvider).setString(_languageKey, language.name);
  }

  static ThemeMode _decodeThemeMode(String? raw) {
    return ThemeMode.values.firstWhere(
      (mode) => mode.name == raw,
      orElse: () => ThemeMode.system,
    );
  }

  static AppLanguagePreference _decodeLanguage(String? raw) {
    return AppLanguagePreference.values.firstWhere(
      (lang) => lang.name == raw,
      orElse: () => AppLanguagePreference.system,
    );
  }
}
