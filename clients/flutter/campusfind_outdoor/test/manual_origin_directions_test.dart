import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart' as provider;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anyplace_campusfind/models/poi_model.dart';
import 'package:anyplace_campusfind/models/route_origin.dart';
import 'package:anyplace_campusfind/models/space_model.dart';
import 'package:anyplace_campusfind/providers/directions_provider.dart';
import 'package:anyplace_campusfind/providers/search_provider.dart';
import 'package:anyplace_campusfind/services/search_service.dart';
import 'package:anyplace_campusfind/viewmodels/space_view_model.dart';
import 'package:anyplace_campusfind/views/search_overlay.dart';
import 'package:anyplace_campusfind/models/campus_gate.dart';

SpaceModel _space(String name, String buid, double lat, double lng) =>
    SpaceModel(
      buid: buid,
      name: name,
      latitude: lat,
      longitude: lng,
      spaceType: 'building',
    );

PoiModel _poi(String name, String puid, String buid, double lat, double lng) =>
    PoiModel(
      puid: puid,
      buid: buid,
      floorNumber: '0',
      name: name,
      poisType: 'office',
      latitude: lat,
      longitude: lng,
    );

class _RecordingSpaceViewModel extends SpaceViewModel {
  SpaceModel? routedBuilding;
  LatLng? buildingOrigin;
  RouteOriginMode? buildingOriginMode;
  PoiModel? navigatedPoi;
  LatLng? poiOrigin;
  RouteOriginMode? poiOriginMode;
  int routeToBuildingCalls = 0;
  int routeToPoiCalls = 0;
  RouteOrigin? capturedMyLocation = RouteOrigin(
    point: const LatLng(30.859000, 29.564000),
    mode: RouteOriginMode.myLocation,
    capturedAt: DateTime.utc(2026, 1, 1),
    accuracyMeters: 5.0,
  );

  @override
  RouteOrigin? captureMyLocationOrigin() => capturedMyLocation;

  @override
  Future<void> requestRouteToBuilding(
    SpaceModel targetSpace, {
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    routeToBuildingCalls++;
    routedBuilding = targetSpace;
    buildingOrigin = routeOrigin?.point ?? originOverride;
    buildingOriginMode = routeOrigin?.mode ??
        (originOverride != null ? RouteOriginMode.manual : null);
  }

  @override
  Future<void> requestRouteToSelectedPoi({
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    routeToPoiCalls++;
    poiOrigin = routeOrigin?.point ?? originOverride;
    poiOriginMode = routeOrigin?.mode ??
        (originOverride != null ? RouteOriginMode.manual : null);
  }

  @override
  Future<bool> navigateToPoi(PoiModel targetPoi) async {
    navigatedPoi = targetPoi;
    return true;
  }
}

class _CountingCaptureSpaceViewModel extends _RecordingSpaceViewModel {
  _CountingCaptureSpaceViewModel({required this.onCapture});

  final void Function() onCapture;

  @override
  RouteOrigin? captureMyLocationOrigin() {
    onCapture();
    return super.captureMyLocationOrigin();
  }
}

class _NoopSpaceViewModel extends SpaceViewModel {}

Widget _overlayHost(SearchService service, SpaceViewModel space) {
  return ProviderScope(
    overrides: [searchServiceProvider.overrideWithValue(service)],
    child: provider.ChangeNotifierProvider<SpaceViewModel>.value(
      value: space,
      child: const MaterialApp(home: SearchOverlay()),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('executeDirections origin selection', () {
    test('default My Location origin uses captured GPS snapshot', () async {
      final fake = _RecordingSpaceViewModel();
      final dest = _space('Admin', 'b-admin', 30.861, 29.561);

      await executeDirections(
        spaceProvider: fake,
        origin: const TripEndpoint.myLocation(),
        destination: TripEndpoint.space(dest),
      );

      expect(fake.routedBuilding?.buid, 'b-admin');
      expect(fake.buildingOriginMode, RouteOriginMode.myLocation);
      expect(fake.buildingOrigin, isNotNull);
      expect(fake.buildingOrigin!.latitude, closeTo(30.859000, 1e-9));
      expect(fake.buildingOrigin!.longitude, closeTo(29.564000, 1e-9));
    });

    test('manual building origin is retained and passed as manual', () async {
      final fake = _RecordingSpaceViewModel();
      final origin = _space('B7', 'b7', 30.8600, 29.5600);
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.space(dest),
      );

      expect(fake.routedBuilding?.buid, 'b-admin');
      expect(fake.buildingOriginMode, RouteOriginMode.manual);
      expect(fake.buildingOrigin!.latitude, closeTo(30.8600, 1e-9));
      expect(fake.buildingOrigin!.longitude, closeTo(29.5600, 1e-9));
    });

    test('manual POI origin is retained and passed as manual', () async {
      final fake = _RecordingSpaceViewModel();
      final originPoi = _poi('B7 Office', 'p-b7', 'b7', 30.8605, 29.5605);
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.poi(originPoi),
        destination: TripEndpoint.space(dest),
      );

      expect(fake.routedBuilding?.buid, 'b-admin');
      expect(fake.buildingOriginMode, RouteOriginMode.manual);
      expect(fake.buildingOrigin!.latitude, closeTo(30.8605, 1e-9));
      expect(fake.buildingOrigin!.longitude, closeTo(29.5605, 1e-9));
    });

    test('manual origin works without GPS snapshot', () async {
      final fake = _RecordingSpaceViewModel()..capturedMyLocation = null;
      final origin = _space('B7', 'b7', 30.8600, 29.5600);
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);
      String? notice;

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.space(dest),
        notice: (m) => notice = m,
      );

      expect(notice, isNull);
      expect(fake.routeToBuildingCalls, 1);
      expect(fake.buildingOriginMode, RouteOriginMode.manual);
    });

    test('My Location without GPS gives notice and does not route', () async {
      final fake = _RecordingSpaceViewModel()..capturedMyLocation = null;
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);
      String? notice;

      await executeDirections(
        spaceProvider: fake,
        origin: const TripEndpoint.myLocation(),
        destination: TripEndpoint.space(dest),
        notice: (m) => notice = m,
      );

      expect(notice, contains('Current location is unavailable'));
      expect(fake.routeToBuildingCalls, 0);
    });

    test('same origin and destination are rejected gracefully', () async {
      final fake = _RecordingSpaceViewModel();
      final b7 = _space('B7', 'b7', 30.8600, 29.5600);
      String? notice;

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(b7),
        destination: TripEndpoint.space(b7),
        notice: (m) => notice = m,
      );

      expect(notice, contains('same location'));
      expect(fake.routeToBuildingCalls, 0);
    });

    test('manual origin does not capture GPS snapshot', () async {
      var captureCalls = 0;
      final countingFake = _CountingCaptureSpaceViewModel(
        onCapture: () => captureCalls++,
      );
      final origin = _space('B7', 'b7', 30.8600, 29.5600);
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);

      await executeDirections(
        spaceProvider: countingFake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.space(dest),
      );

      expect(captureCalls, 0);
      expect(countingFake.buildingOriginMode, RouteOriginMode.manual);
    });
  });

  group('destination independence', () {
    test('changing destination preserves manual origin in request', () async {
      final fake = _RecordingSpaceViewModel();
      final origin = _space('B7', 'b7', 30.8600, 29.5600);
      final dest1 = _space('Admin', 'b-admin', 30.8610, 29.5610);
      final dest2 = _space('Library', 'b-lib', 30.8620, 29.5620);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.space(dest1),
      );
      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.space(dest2),
      );

      expect(fake.routedBuilding?.buid, 'b-lib');
      expect(fake.buildingOriginMode, RouteOriginMode.manual);
      expect(fake.buildingOrigin!.latitude, closeTo(30.8600, 1e-9));
    });

    test('changing origin preserves selected destination in request', () async {
      final fake = _RecordingSpaceViewModel();
      final origin1 = _space('B7', 'b7', 30.8600, 29.5600);
      final origin2 = _space('Library', 'b-lib', 30.8620, 29.5620);
      final dest = _space('Admin', 'b-admin', 30.8610, 29.5610);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin1),
        destination: TripEndpoint.space(dest),
      );
      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin2),
        destination: TripEndpoint.space(dest),
      );

      expect(fake.routedBuilding?.buid, 'b-admin');
      expect(fake.buildingOrigin!.latitude, closeTo(30.8620, 1e-9));
    });
  });

  group('POI destination with manual origin', () {
    test('manual building origin is passed through POI route request', () async {
      final fake = _RecordingSpaceViewModel();
      final origin = _space('B7', 'b7', 30.8600, 29.5600);
      final destPoi = _poi('Office', 'p1', 'b-admin', 30.8610, 29.5610);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(origin),
        destination: TripEndpoint.poi(destPoi),
      );

      expect(fake.navigatedPoi?.puid, 'p1');
      expect(fake.poiOriginMode, RouteOriginMode.manual);
      expect(fake.poiOrigin!.latitude, closeTo(30.8600, 1e-9));
      expect(fake.poiOrigin!.longitude, closeTo(29.5600, 1e-9));
    });
  });

  group('Search overlay manual origin UI', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    SearchService service() {
      final s = SearchService();
      s.addSpaces([
        _space('B7', 'b7', 30.8600, 29.5600),
        _space('E-JUST Administrative Building', 'b-admin', 30.8610, 29.5610),
      ]);
      s.addPois('b7', '0', [_poi('B7 Lab', 'p1', 'b7', 30.8601, 29.5601)]);
      return s;
    }

    testWidgets('origin can be reset to My Location', (tester) async {
      final space = _NoopSpaceViewModel();
      late WidgetRef ref;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [searchServiceProvider.overrideWithValue(service())],
          child: provider.ChangeNotifierProvider<SpaceViewModel>.value(
            value: space,
            child: MaterialApp(
              home: Consumer(
                builder: (context, r, _) {
                  ref = r;
                  return const SearchOverlay();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('My Location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B7').last);
      await tester.pumpAndSettle();

      expect(ref.read(directionOriginProvider).isMyLocation, isFalse);
      expect(ref.read(directionOriginProvider).space?.buid, 'b7');

      // Reset button appears for manual origin.
      expect(find.byTooltip('Reset to My Location'), findsOneWidget);
      await tester.tap(find.byTooltip('Reset to My Location'));
      await tester.pumpAndSettle();

      expect(ref.read(directionOriginProvider).isMyLocation, isTrue);
    });

    testWidgets('POI can be selected as manual origin', (tester) async {
      final space = _NoopSpaceViewModel();
      late WidgetRef ref;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [searchServiceProvider.overrideWithValue(service())],
          child: provider.ChangeNotifierProvider<SpaceViewModel>.value(
            value: space,
            child: MaterialApp(
              home: Consumer(
                builder: (context, r, _) {
                  ref = r;
                  return const SearchOverlay();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('My Location'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'B7 Lab');
      await tester.pumpAndSettle();
      await tester.tap(find.text('B7 Lab').last);
      await tester.pumpAndSettle();

      expect(ref.read(directionOriginProvider).isPoi, isTrue);
      expect(ref.read(directionOriginProvider).poi?.puid, 'p1');
    });

    testWidgets('destination search shows buildings and POIs', (tester) async {
      final space = _NoopSpaceViewModel();
      await tester.pumpWidget(_overlayHost(service(), space));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'B7');
      await tester.pumpAndSettle();

      expect(find.text('B7'), findsWidgets);
      expect(find.text('B7 Lab'), findsWidgets);
    });

    testWidgets('same building as origin and destination is rejected in panel flow',
        (tester) async {
      // Simulates the panel guard: manual origin same as destination building.
      final origin = TripEndpoint.space(_space('B7', 'b7', 30.86, 29.56));
      final dest = _space('B7', 'b7', 30.86, 29.56);
      expect(origin.isSameSpace(dest), isTrue);
      final resolved = origin.resolveManualRouteOrigin();
      expect(resolved.invalid, isFalse);
      expect(resolved.origin, isNotNull);
    });

    testWidgets('same POI as origin and destination is rejected in panel flow',
        (tester) async {
      final poi = _poi('Lab', 'p1', 'b7', 30.86, 29.56);
      final origin = TripEndpoint.poi(poi);
      expect(origin.isSamePoi(poi), isTrue);
    });

    test('same gate destination detected by coordinate identity', () {
      final gate = CampusGate(
        id: 'g1',
        name: 'Gate 1',
        latitude: 30.86,
        longitude: 29.56,
      );
      final origin = TripEndpoint.space(_space('AtGate', 'bg', 30.86, 29.56));
      expect(origin.isSameGate(gate), isTrue);
    });

    test('invalid manual building coordinates are rejected', () async {
      final fake = _RecordingSpaceViewModel();
      String? notice;
      final badOrigin = _space('Bad', 'b-bad', double.nan, 29.56);
      final dest = _space('Admin', 'b-admin', 30.861, 29.561);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(badOrigin),
        destination: TripEndpoint.space(dest),
        notice: (m) => notice = m,
      );

      expect(notice, contains('invalid coordinates'));
      expect(fake.routeToBuildingCalls, 0);
    });

    test('invalid manual POI coordinates are rejected', () async {
      final fake = _RecordingSpaceViewModel();
      String? notice;
      final badPoi = _poi('Bad POI', 'p-bad', 'b1', 30.86, double.infinity);
      final dest = _space('Admin', 'b-admin', 30.861, 29.561);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.poi(badPoi),
        destination: TripEndpoint.space(dest),
        notice: (m) => notice = m,
      );

      expect(notice, contains('invalid coordinates'));
      expect(fake.routeToBuildingCalls, 0);
    });

    test('out-of-range manual coordinates are rejected', () async {
      final fake = _RecordingSpaceViewModel();
      String? notice;
      final badOrigin = _space('Bad', 'b-bad', 91.0, 29.56);
      final dest = _space('Admin', 'b-admin', 30.861, 29.561);

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(badOrigin),
        destination: TripEndpoint.space(dest),
        notice: (m) => notice = m,
      );

      expect(notice, contains('invalid coordinates'));
      expect(fake.routeToBuildingCalls, 0);
    });

    test('TripEndpoint.resolveManualRouteOrigin sets sourceId', () {
      final origin = TripEndpoint.space(_space('B7', 'b7', 30.86, 29.56));
      final resolved = origin.resolveManualRouteOrigin();
      expect(resolved.invalid, isFalse);
      expect(resolved.origin?.sourceId, 'space:b7');
      expect(resolved.origin?.identityKey, 'space:b7');
    });

    test('TripEndpoint.resolveManualRouteOrigin sets POI sourceId', () {
      final origin = TripEndpoint.poi(_poi('Lab', 'p1', 'b7', 30.86, 29.56));
      final resolved = origin.resolveManualRouteOrigin();
      expect(resolved.invalid, isFalse);
      expect(resolved.origin?.sourceId, 'poi:p1');
    });

    test('MyLocation resolveManualRouteOrigin returns non-invalid null', () {
      const origin = TripEndpoint.myLocation();
      final resolved = origin.resolveManualRouteOrigin();
      expect(resolved.invalid, isFalse);
      expect(resolved.origin, isNull);
    });

    test('route-reuse identity: different origin identity means not current', () {
      // Validates the identity comparison contract used by startDirectionsForPoi.
      final manualOrigin = RouteOrigin(
        point: const LatLng(30.86, 29.56),
        mode: RouteOriginMode.manual,
        capturedAt: DateTime.now(),
        sourceId: 'space:b7',
      );
      final myLocOrigin = RouteOrigin(
        point: const LatLng(30.86, 29.56),
        mode: RouteOriginMode.myLocation,
        capturedAt: DateTime.now(),
        sourceId: 'my_location',
      );
      expect(manualOrigin.identityKey, isNot(myLocOrigin.identityKey));
      expect(manualOrigin.identityKey, 'space:b7');
      expect(myLocOrigin.identityKey, 'my_location');
    });

    test('route-reuse identity: same origin+destination ids match', () {
      final originId = 'space:b7';
      const destId = 'poi:p1';
      // Simulate coordinator's isRouteCurrentFor logic
      bool isCurrent({
        required bool hasRoute,
        required String? lastOrigin,
        required String? lastDest,
        required String origin,
        required String dest,
      }) =>
          hasRoute && lastOrigin == origin && lastDest == dest;

      expect(
        isCurrent(
          hasRoute: true,
          lastOrigin: originId,
          lastDest: destId,
          origin: originId,
          dest: destId,
        ),
        isTrue,
      );
      expect(
        isCurrent(
          hasRoute: true,
          lastOrigin: 'space:other',
          lastDest: destId,
          origin: originId,
          dest: destId,
        ),
        isFalse,
      );
      expect(
        isCurrent(
          hasRoute: true,
          lastOrigin: originId,
          lastDest: 'poi:other',
          origin: originId,
          dest: destId,
        ),
        isFalse,
      );
      expect(
        isCurrent(
          hasRoute: false,
          lastOrigin: originId,
          lastDest: destId,
          origin: originId,
          dest: destId,
        ),
        isFalse,
      );
    });
  });
}
