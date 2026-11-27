import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart' as provider;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anyplace_campusfind/config/theme.dart';
import 'package:anyplace_campusfind/main.dart';
import 'package:anyplace_campusfind/providers/providers.dart';
import 'package:anyplace_campusfind/providers/theme_provider.dart';
import 'package:anyplace_campusfind/services/cache_service.dart';
import 'package:anyplace_campusfind/viewmodels/location_view_model.dart';
import 'package:anyplace_campusfind/viewmodels/navigation_view_model.dart';
import 'package:anyplace_campusfind/viewmodels/space_view_model.dart';
import 'package:anyplace_campusfind/datasources/location_service.dart';
import 'package:anyplace_campusfind/models/user_location.dart';

class _FakeLocationService implements LocationService {
  @override
  Future<bool> isLocationServiceEnabled() async => false;

  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.denied;

  @override
  Future<LocationPermissionStatus> requestPermission() async =>
      LocationPermissionStatus.denied;

  @override
  Future<UserLocation?> getCurrentPosition() async => null;

  @override
  Stream<UserLocation> getPositionStream({double distanceFilter = 0.3}) =>
      const Stream.empty();
}

Widget _testApp({
  required CacheService cacheService,
  required ThemeMode initialMode,
}) {
  final locationProvider = LocationViewModel(locationService: _FakeLocationService());
  final spaceProvider = SpaceViewModel(cacheService: cacheService);
  final navigationController = NavigationViewModel(
    spaceProvider: spaceProvider,
    locationProvider: locationProvider,
  );
  spaceProvider.isNavigationSessionLive = () => navigationController.isActive;
  spaceProvider.terminateActiveSessionForRetarget = navigationController.endNavigation;

  return provider.MultiProvider(
    providers: [
      provider.ChangeNotifierProvider.value(value: locationProvider),
      provider.ChangeNotifierProvider.value(value: spaceProvider),
      provider.ChangeNotifierProvider.value(value: navigationController),
    ],
    child: ProviderScope(
      overrides: [
        cacheServiceProvider.overrideWithValue(cacheService),
        themeModeProvider.overrideWith(() => ThemeModeNotifier(initialMode)),
      ],
      child: const CampusFindApp(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppTheme definitions', () {
    test('light theme has light brightness and key palette values', () {
      final theme = AppTheme.light();
      expect(theme.brightness, Brightness.light);
      expect(theme.colorScheme.primary, const Color(0xFFD32F2F));
      expect(theme.colorScheme.surface, const Color(0xFFFFFFFF));
      expect(theme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
      final semantic = theme.extension<AppSemanticColors>();
      expect(semantic, isNotNull);
      expect(semantic!.textPrimary, const Color(0xFF1A1A1A));
      expect(semantic.textSecondary, const Color(0xFF666666));
      expect(semantic.textTertiary, const Color(0xFF999999));
      expect(semantic.cardBorder, const Color(0xFFE8E8E8));
    });

    test('dark theme has dark brightness and key palette values', () {
      final theme = AppTheme.dark();
      expect(theme.brightness, Brightness.dark);
      expect(theme.colorScheme.primary, const Color(0xFFEF5350));
      expect(theme.colorScheme.surface, const Color(0xFF1C1F24));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF14171B));
      final semantic = theme.extension<AppSemanticColors>();
      expect(semantic, isNotNull);
      expect(semantic!.textPrimary, const Color(0xFFF1F3F5));
      expect(semantic.cardBorder, const Color(0xFF3A3F47));
      expect(semantic.cardBackground, const Color(0xFF1C1F24));
    });

    test('light and dark themes are different', () {
      final light = AppTheme.light();
      final dark = AppTheme.dark();
      expect(light.brightness, isNot(dark.brightness));
      expect(light.scaffoldBackgroundColor, isNot(dark.scaffoldBackgroundColor));
      expect(
        light.extension<AppSemanticColors>()!.textPrimary,
        isNot(dark.extension<AppSemanticColors>()!.textPrimary),
      );
    });
  });

  group('ThemeMode persistence', () {
    test('themeModeFromString defaults to system', () {
      expect(themeModeFromString(null), ThemeMode.system);
      expect(themeModeFromString('unknown'), ThemeMode.system);
    });

    test('themeModeFromString parses all modes', () {
      expect(themeModeFromString('light'), ThemeMode.light);
      expect(themeModeFromString('dark'), ThemeMode.dark);
      expect(themeModeFromString('system'), ThemeMode.system);
    });

    test('CacheService persists and restores theme mode', () async {
      SharedPreferences.setMockInitialValues({});
      final cache = CacheService();
      expect(await cache.getThemeMode(), isNull);
      await cache.setThemeMode('dark');
      expect(await cache.getThemeMode(), 'dark');
      await cache.setThemeMode('light');
      expect(await cache.getThemeMode(), 'light');
    });
  });

  group('Theme runtime behavior', () {
    testWidgets('default System preference is used when no saved value', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final cache = CacheService();
      final initial = themeModeFromString(await cache.getThemeMode());
      expect(initial, ThemeMode.system);

      await tester.pumpWidget(_testApp(cacheService: cache, initialMode: initial));
      await tester.pumpAndSettle();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.system);
    });

    testWidgets('appearance selection updates theme mode immediately and persists', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final cache = CacheService();
      await tester.pumpWidget(_testApp(cacheService: cache, initialMode: ThemeMode.system));
      await tester.pumpAndSettle();

      // Navigate to profile via MapTopBar profile button
      final profileButton = find.byIcon(Icons.person_outline);
      expect(profileButton, findsOneWidget);
      await tester.tap(profileButton);
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('System Default'), findsWidgets);

      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      expect(find.text('Follow Android appearance'), findsOneWidget);

      await tester.tap(find.text('Dark').last);
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);
      expect(await cache.getThemeMode(), 'dark');
    });

    testWidgets('saved theme mode is restored on next app start', (tester) async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      final cache = CacheService();
      final initial = themeModeFromString(await cache.getThemeMode());
      expect(initial, ThemeMode.dark);

      await tester.pumpWidget(_testApp(cacheService: cache, initialMode: initial));
      await tester.pumpAndSettle();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);
    });
  });
}
