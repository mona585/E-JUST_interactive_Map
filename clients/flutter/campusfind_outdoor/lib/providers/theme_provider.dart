import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/cache_service.dart';
import 'providers.dart';

/// User-selected appearance preference.
///
/// Default is [ThemeMode.system]. The initial value is loaded before
/// [runApp] and injected via [themeModeProvider.overrideWith].
class ThemeModeNotifier extends Notifier<ThemeMode> {
  ThemeModeNotifier(this._initial);

  final ThemeMode _initial;

  @override
  ThemeMode build() => _initial;

  Future<void> setMode(ThemeMode mode) async {
    if (state == mode) return;
    state = mode;
    await ref.read(cacheServiceProvider).setThemeMode(_themeModeToString(mode));
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  () => throw UnimplementedError(
    'themeModeProvider must be overridden with an initial ThemeMode',
  ),
);

ThemeMode themeModeFromString(String? value) {
  switch (value) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    case 'system':
    default:
      return ThemeMode.system;
  }
}

String _themeModeToString(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return 'light';
    case ThemeMode.dark:
      return 'dark';
    case ThemeMode.system:
      return 'system';
  }
}
