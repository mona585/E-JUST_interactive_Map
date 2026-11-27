import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart' as provider;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anyplace_campusfind/config/navigation_config.dart';
import 'package:anyplace_campusfind/datasources/location_service.dart';
import 'package:anyplace_campusfind/models/floor_model.dart';
import 'package:anyplace_campusfind/models/floorplan_model.dart';
import 'package:anyplace_campusfind/models/navigation_route_model.dart';
import 'package:anyplace_campusfind/models/poi_model.dart';
import 'package:anyplace_campusfind/models/space_model.dart';
import 'package:anyplace_campusfind/models/user_location.dart';
import 'package:anyplace_campusfind/providers/panel_provider.dart';
import 'package:anyplace_campusfind/providers/providers.dart';
import 'package:anyplace_campusfind/repositories/custom_route_repository.dart';
import 'package:anyplace_campusfind/services/cache_service.dart';
import 'package:anyplace_campusfind/services/navigation_route_scope.dart';
import 'package:anyplace_campusfind/viewmodels/location_view_model.dart';
import 'package:anyplace_campusfind/viewmodels/navigation_view_model.dart';
import 'package:anyplace_campusfind/viewmodels/space_view_model.dart';
import 'package:anyplace_campusfind/views/main_shell.dart';

import 'helpers/fake_google_maps_platform.dart';

class _StreamLocationService implements LocationService {
  final _controller = StreamController<UserLocation>.broadcast();
  UserLocation? _current;

  void emit(UserLocation loc) {
    _current = loc;
    _controller.add(loc);
  }

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.granted;

  @override
  Future<LocationPermissionStatus> requestPermission() async =>
      LocationPermissionStatus.granted;

  @override
  Future<UserLocation?> getCurrentPosition() async => _current;

  @override
  Stream<UserLocation> getPositionStream({double distanceFilter = 0.3}) =>
      _controller.stream;

  Future<void> dispose() => _controller.close();
}

class _TestSpaceScope extends ChangeNotifier implements NavigationRouteScope {
  @override
  bool get isLastRouteManualOrigin => false;
  @override
  NavigationRouteModel? activeNavigationRoute;
  @override
  FloorModel? selectedFloor;
  @override
  SpaceModel? selectedSpace;
  @override
  final List<FloorModel> floors = const [];
  @override
  final List<PoiModel> pois = const [];
  @override
  bool get hasPois => false;
  @override
  FloorplanModel? get activeFloorplan => null;
  @override
  final CustomRouteRepository customRouteRepository = CustomRouteRepository();

  @override
  void selectSpace(SpaceModel space) {
    selectedSpace = space;
    notifyListeners();
  }

  @override
  void selectFloor(FloorModel floor) {
    selectedFloor = floor;
    notifyListeners();
  }

  @override
  void clearSelection() {
    selectedSpace = null;
    selectedFloor = null;
    activeNavigationRoute = null;
    notifyListeners();
  }

  @override
  void selectFloorForNavigation(FloorModel floor) {
    selectedFloor = floor;
    notifyListeners();
  }

  @override
  void selectSpaceForNavigation(SpaceModel space) {
    selectedSpace = space;
    notifyListeners();
  }

  @override
  void releaseIndoorContextForNavigation() {}

  @override
  void adoptNavigatedRoute(NavigationRouteModel route) {
    activeNavigationRoute = route;
    notifyListeners();
  }

  @override
  Future<bool> requestRouteForRetarget(PoiModel poi) async => true;

  @override
  void clearNavigationRoute() {
    activeNavigationRoute = null;
    notifyListeners();
  }
}

class _NoSyncSpaceViewModel extends SpaceViewModel {
  NavigationRouteModel? _testRoute;

  @override
  NavigationRouteModel? get activeNavigationRoute => _testRoute;

  @override
  bool get hasActiveNavigationRoute =>
      _testRoute != null && _testRoute!.hasRenderablePath;

  @override
  Future<void> loadSpaces({bool forceReload = false}) async {}

  @override
  Future<void> loadAllFloorsAndPois(dynamic searchService) async {}

  @override
  void adoptNavigatedRoute(NavigationRouteModel route) {
    _testRoute = route;
    notifyListeners();
  }

  @override
  void clearNavigationRoute() {
    _testRoute = null;
    notifyListeners();
  }

  void setTestRoute(NavigationRouteModel? route) {
    _testRoute = route;
    notifyListeners();
  }
}

UserLocation _gps(double lat, double lng,
    {double accuracy = 8, double speed = 1.2, double heading = 0}) {
  return UserLocation(
    latitude: lat,
    longitude: lng,
    accuracy: accuracy,
    speed: speed,
    heading: heading,
    timestamp: DateTime.now(),
  );
}

NavigationRouteModel _route() => NavigationRouteModel(points: [
      NavigationRoutePoint.outdoor(latitude: 30.8650, longitude: 29.5828),
      NavigationRoutePoint.outdoor(latitude: 30.8660, longitude: 29.5828),
      NavigationRoutePoint.outdoor(latitude: 30.8670, longitude: 29.5828),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NavigationViewModel follow mode', () {
    test('resume/exit follow mode toggles and notifies', () {
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);
      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _TestSpaceScope();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);

      var notifications = 0;
      nav.addListener(() => notifications++);

      expect(nav.followMode, isTrue);
      nav.exitFollowMode();
      expect(nav.followMode, isFalse);
      expect(notifications, 1);

      nav.exitFollowMode(); // no-op
      expect(notifications, 1);

      nav.resumeFollowMode();
      expect(nav.followMode, isTrue);
      expect(notifications, 2);
    });
  });

  group('GPS pipeline to navigation', () {
    test('LocationViewModel updates propagate to NavigationViewModel listeners', () async {
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);
      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _TestSpaceScope();
      space.activeNavigationRoute = _route();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);

      final dest = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );
      loc.setGpsLocation(_gps(30.8650, 29.5828));
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: dest);
      nav.startActiveNavigation();
      loc.startTracking();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      var navNotifications = 0;
      nav.addListener(() => navNotifications++);

      final next = _gps(30.8652, 29.5828, speed: 1.0);
      locationService.emit(next);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(loc.currentLocation, isNotNull);
      expect(loc.currentLocation!.latitude, closeTo(30.8652, 1e-6));
      expect(navNotifications, greaterThan(0),
          reason: 'NavigationViewModel should notify on GPS updates');
    });
  });

  group('Camera follow pipeline', () {
    testWidgets('active navigation follows GPS updates with nav zoom (no route-fit override)',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = RecordingGoogleMapsPlatform.install();
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);

      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _NoSyncSpaceViewModel();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);
      addTearDown(space.dispose);

      final destination = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );

      const viewSize = Size(411, 866);
      tester.view.physicalSize = viewSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [cacheServiceProvider.overrideWithValue(CacheService())],
          child: provider.MultiProvider(
            providers: [
              provider.ChangeNotifierProvider<SpaceViewModel>.value(value: space),
              provider.ChangeNotifierProvider<LocationViewModel>.value(value: loc),
              provider.ChangeNotifierProvider<NavigationViewModel>.value(value: nav),
            ],
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      // Seed a GPS fix and start active navigation.
      final start = _gps(30.8650, 29.5828);
      loc.setGpsLocation(start);
      space.setTestRoute(_route());
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: destination);
      nav.startActiveNavigation();
      expect(nav.isActive, isTrue);
      expect(nav.followMode, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final movesBefore = platform.cameraUpdates.length;

      // Emit several GPS updates along the route.
      for (var i = 1; i <= 5; i++) {
        loc.setGpsLocation(_gps(30.8650 + i * 0.0002, 29.5828, speed: 1.4));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(platform.cameraUpdates.length, greaterThan(movesBefore),
          reason: 'Camera should follow GPS updates during active navigation');

      // Verify last follow camera used navigation zoom (outdoor follow zoom).
      final lastPos = platform.lastCameraPosition;
      expect(lastPos, isNotNull);
      expect(lastPos!.zoom, closeTo(NavigationConfig.outdoorFollowZoom, 0.5));

      // Route-fit should be ignored while active follow is on.
      final movesAfterFollow = platform.cameraUpdates.length;
      final fitter = provider.Provider.of<SpaceViewModel>(
        tester.element(find.byType(MainShell)),
        listen: false,
      );
      // Trigger fitRouteBounds via the registered fitter if present.
      // The fitter is registered by MapScreen; invoking it should be ignored.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MainShell)),
      );
      final fit = container.read(routeBoundsFitterProvider);
      fit?.call(fitter);
      await tester.pump();
      expect(platform.cameraUpdates.length, movesAfterFollow,
          reason: 'fitRouteBounds must not override active follow mode');
    });

    testWidgets('recenter after manual pan forces camera even when GPS unchanged',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = RecordingGoogleMapsPlatform.install();
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);

      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _NoSyncSpaceViewModel();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);
      addTearDown(space.dispose);

      final destination = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );

      const viewSize = Size(411, 866);
      tester.view.physicalSize = viewSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [cacheServiceProvider.overrideWithValue(CacheService())],
          child: provider.MultiProvider(
            providers: [
              provider.ChangeNotifierProvider<SpaceViewModel>.value(value: space),
              provider.ChangeNotifierProvider<LocationViewModel>.value(value: loc),
              provider.ChangeNotifierProvider<NavigationViewModel>.value(value: nav),
            ],
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      final fix = _gps(30.8650, 29.5828);
      loc.setGpsLocation(fix);
      locationService.emit(fix); // seed service for requestAndCenter
      space.setTestRoute(_route());
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: destination);
      nav.startActiveNavigation();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Simulate manual pan: exit follow. Settle any programmatic tail first.
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      map.onCameraIdle!();
      await tester.pump();
      map.onCameraMove!(const CameraPosition(target: LatLng(30.9, 29.6), zoom: 14));
      await tester.pump();
      expect(nav.followMode, isFalse);

      final movesBeforeRecenter = platform.cameraUpdates.length;
      // Tap recenter control. GPS position is unchanged.
      await tester.tap(find.byIcon(Icons.near_me));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(nav.followMode, isTrue, reason: 'Recenter should resume follow');
      expect(platform.cameraUpdates.length, greaterThan(movesBeforeRecenter),
          reason: 'Recenter must force camera move even when GPS unchanged');
    });

    testWidgets('zoom buttons preserve follow mode during active navigation',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      RecordingGoogleMapsPlatform.install();
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);

      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _NoSyncSpaceViewModel();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);
      addTearDown(space.dispose);

      final destination = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );

      tester.view.physicalSize = const Size(411, 866);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [cacheServiceProvider.overrideWithValue(CacheService())],
          child: provider.MultiProvider(
            providers: [
              provider.ChangeNotifierProvider<SpaceViewModel>.value(value: space),
              provider.ChangeNotifierProvider<LocationViewModel>.value(value: loc),
              provider.ChangeNotifierProvider<NavigationViewModel>.value(value: nav),
            ],
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      loc.setGpsLocation(_gps(30.8650, 29.5828));
      space.setTestRoute(_route());
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: destination);
      nav.startActiveNavigation();
      await tester.pump();

      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      // Programmatic zoom movement/inertia should not exit follow.
      map.onCameraMove!(
          const CameraPosition(target: LatLng(30.8650, 29.5828), zoom: 18));
      await tester.pump();
      expect(nav.followMode, isTrue);

      // Simulate idle settling the tail, then a genuine pan exits follow.
      map.onCameraIdle!();
      await tester.pump();
      map.onCameraMove!(
          const CameraPosition(target: LatLng(30.9, 29.6), zoom: 18));
      await tester.pump();
      expect(nav.followMode, isFalse);
    });

    testWidgets('missed onCameraIdle does not permanently block manual pan exit',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      RecordingGoogleMapsPlatform.install();
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);

      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _NoSyncSpaceViewModel();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);
      addTearDown(space.dispose);

      final destination = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );

      tester.view.physicalSize = const Size(411, 866);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [cacheServiceProvider.overrideWithValue(CacheService())],
          child: provider.MultiProvider(
            providers: [
              provider.ChangeNotifierProvider<SpaceViewModel>.value(value: space),
              provider.ChangeNotifierProvider<LocationViewModel>.value(value: loc),
              provider.ChangeNotifierProvider<NavigationViewModel>.value(value: nav),
            ],
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      loc.setGpsLocation(_gps(30.8650, 29.5828));
      space.setTestRoute(_route());
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: destination);
      nav.startActiveNavigation();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Trigger programmatic follow update; do not fire onCameraIdle.
      loc.setGpsLocation(_gps(30.8652, 29.5828, speed: 1.4));
      await tester.pump();

      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      // First move is consumed as possible inertia/tail fallback.
      map.onCameraMove!(
          const CameraPosition(target: LatLng(30.8652, 29.5828), zoom: 18));
      await tester.pump();
      expect(nav.followMode, isTrue,
          reason: 'First post-tail move may be inertia; do not exit yet');

      // Continued genuine pan should exit follow.
      map.onCameraMove!(
          const CameraPosition(target: LatLng(30.9, 29.6), zoom: 18));
      await tester.pump();
      expect(nav.followMode, isFalse,
          reason: 'Genuine continued pan must eventually exit follow');
    });

    testWidgets('route fit is blocked if follow becomes active before deferred callback',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = RecordingGoogleMapsPlatform.install();
      final locationService = _StreamLocationService();
      addTearDown(locationService.dispose);

      final loc = LocationViewModel(locationService: locationService);
      addTearDown(loc.dispose);
      final space = _NoSyncSpaceViewModel();
      final nav = NavigationViewModel(spaceProvider: space, locationProvider: loc);
      addTearDown(nav.dispose);
      addTearDown(space.dispose);

      final destination = SpaceModel(
        buid: 'b1',
        name: 'Dest',
        latitude: 30.8670,
        longitude: 29.5828,
        spaceType: 'building',
      );

      tester.view.physicalSize = const Size(411, 866);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [cacheServiceProvider.overrideWithValue(CacheService())],
          child: provider.MultiProvider(
            providers: [
              provider.ChangeNotifierProvider<SpaceViewModel>.value(value: space),
              provider.ChangeNotifierProvider<LocationViewModel>.value(value: loc),
              provider.ChangeNotifierProvider<NavigationViewModel>.value(value: nav),
            ],
            child: const MaterialApp(home: MainShell()),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      loc.setGpsLocation(_gps(30.8650, 29.5828));
      space.setTestRoute(_route());

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MainShell)),
      );
      final fit = container.read(routeBoundsFitterProvider);
      expect(fit, isNotNull);

      fit!.call(space); // schedules post-frame callback

      // Become active+follow before the deferred callback executes.
      nav.startRoutePreview(destinationPuid: 'p1', destinationSpace: destination);
      nav.startActiveNavigation();
      expect(nav.isActive, isTrue);
      expect(nav.followMode, isTrue);

      final movesBeforeCallback = platform.cameraUpdates.length;
      await tester.pump(); // flush post-frame callback
      await tester.pump(const Duration(milliseconds: 100));

      expect(platform.cameraUpdates.length, movesBeforeCallback,
          reason: 'Deferred route-fit must recheck active follow before animating');
    });
  });

  group('Release diagnostics safety', () {
    test('new GPS/camera coordinate debug prints are guarded by kDebugMode', () {
      final gpsService = File('lib/datasources/gps_location_service.dart')
          .readAsStringSync();
      final mapScreen =
          File('lib/views/map_screen.dart').readAsStringSync();

      expect(gpsService, contains('if (kDebugMode) {'));
      expect(gpsService, contains('[GpsLocationService] stream fix:'));
      // Ensure the coordinate log is inside a kDebugMode guard.
      final gpsIdx = gpsService.indexOf('[GpsLocationService] stream fix:');
      final gpsGuardIdx = gpsService.lastIndexOf('if (kDebugMode) {', gpsIdx);
      expect(gpsGuardIdx, isNonNegative,
          reason: 'GPS stream coordinate log must be guarded by kDebugMode');

      final mapIdx = mapScreen.indexOf('[MapScreen] follow camera ->');
      final mapGuardIdx = mapScreen.lastIndexOf('if (kDebugMode) {', mapIdx);
      expect(mapGuardIdx, isNonNegative,
          reason: 'Follow camera coordinate log must be guarded by kDebugMode');
    });
  });
}
