import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:anyplace_campusfind/datasources/anyplace_api_client.dart';
import 'package:anyplace_campusfind/models/custom_route_model.dart';
import 'package:anyplace_campusfind/models/floor_model.dart';
import 'package:anyplace_campusfind/models/navigation_route_model.dart';
import 'package:anyplace_campusfind/models/poi_model.dart';
import 'package:anyplace_campusfind/models/route_origin.dart';
import 'package:anyplace_campusfind/models/route_segment.dart';
import 'package:anyplace_campusfind/models/space_model.dart';
import 'package:anyplace_campusfind/providers/directions_provider.dart';
import 'package:anyplace_campusfind/repositories/cross_building_router.dart';
import 'package:anyplace_campusfind/repositories/custom_route_graph.dart';
import 'package:anyplace_campusfind/repositories/custom_route_repository.dart';
import 'package:anyplace_campusfind/repositories/navigation_repository.dart';
import 'package:anyplace_campusfind/services/outdoor_route_planner.dart';
import 'package:anyplace_campusfind/services/routing_service.dart';
import 'package:anyplace_campusfind/utils/navigation_display.dart';
import 'package:anyplace_campusfind/viewmodels/space_view_model.dart';

// ---------------------------------------------------------------------------
// Deterministic fixtures / fakes
// ---------------------------------------------------------------------------

class _FakeNavigationRepository implements NavigationRepository {
  _FakeNavigationRepository({this.osrmPath});

  /// If provided, returned as-is (legacy fixed-path mode).
  List<LatLng>? osrmPath;

  List<LatLng> _path(double fromLat, double fromLon, double toLat, double toLon) {
    if (osrmPath != null) return osrmPath!;
    final from = LatLng(fromLat, fromLon);
    final to = LatLng(toLat, toLon);
    if ((from.latitude - to.latitude).abs() < 1e-12 &&
        (from.longitude - to.longitude).abs() < 1e-12) {
      return [from, to];
    }
    final mid = LatLng(
      (from.latitude + to.latitude) / 2,
      (from.longitude + to.longitude) / 2,
    );
    return [from, mid, to];
  }

  @override
  Future<List<LatLng>> getOutdoorWalkingRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async =>
      _path(fromLat, fromLon, toLat, toLon);

  @override
  Future<OsrmRouteResult?> getOutdoorWalkingRouteWithMetadata({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async {
    final pts = _path(fromLat, fromLon, toLat, toLon);
    if (pts.length < 2) return null;
    return OsrmRouteResult(
      points: pts,
      distanceMeters: 100.0,
      durationSeconds: 60.0,
      finalBearingDegrees: 0.0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ThrowingNavigationRepository implements NavigationRepository {
  @override
  Future<List<LatLng>> getOutdoorWalkingRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async =>
      throw Exception('OSRM unavailable');

  @override
  Future<OsrmRouteResult?> getOutdoorWalkingRouteWithMetadata({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async =>
      null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingSpaceViewModel extends SpaceViewModel {
  RouteOrigin? lastPoiOrigin;
  RouteOrigin? lastBuildingOrigin;
  int poiCalls = 0;
  int buildingCalls = 0;
  RouteOrigin? capturedMyLocation = RouteOrigin(
    point: const LatLng(30.859000, 29.564000),
    mode: RouteOriginMode.myLocation,
    capturedAt: DateTime.utc(2026, 1, 1),
    accuracyMeters: 6.0,
  );

  @override
  RouteOrigin? captureMyLocationOrigin() => capturedMyLocation;

  @override
  Future<bool> navigateToPoi(PoiModel targetPoi) async {
    // Simulate async destination loading work.
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return true;
  }

  @override
  Future<void> requestRouteToSelectedPoi({
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    poiCalls++;
    lastPoiOrigin = routeOrigin;
  }

  @override
  Future<void> requestRouteToBuilding(
    SpaceModel targetSpace, {
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    buildingCalls++;
    lastBuildingOrigin = routeOrigin;
  }
}

CustomRoute _route(String name, List<LatLng> pts) =>
    CustomRoute(name: name, vertices: pts);

void main() {
  group('A. GPS origin consistency', () {
    test('executeDirections captures My Location snapshot before async POI nav',
        () async {
      final fake = _RecordingSpaceViewModel();
      final captured = RouteOrigin(
        point: const LatLng(30.861111, 29.562222),
        mode: RouteOriginMode.myLocation,
        capturedAt: DateTime.utc(2026, 2, 1),
        accuracyMeters: 4.0,
      );
      fake.capturedMyLocation = captured;
      final poi = PoiModel(
        puid: 'p1',
        buid: 'b1',
        floorNumber: '0',
        name: 'Lab',
        poisType: 'room',
        latitude: 30.8620,
        longitude: 29.5630,
      );

      await executeDirections(
        spaceProvider: fake,
        origin: const TripEndpoint.myLocation(),
        destination: TripEndpoint.poi(poi),
      );

      expect(fake.poiCalls, 1);
      expect(fake.lastPoiOrigin, isNotNull);
      expect(fake.lastPoiOrigin!.mode, RouteOriginMode.myLocation);
      expect(fake.lastPoiOrigin!.point.latitude, closeTo(30.861111, 1e-9));
      expect(fake.lastPoiOrigin!.point.longitude, closeTo(29.562222, 1e-9));
      expect(identical(fake.lastPoiOrigin, captured), isTrue);
    });

    test('manual origin remains the exact selected building coordinate',
        () async {
      final fake = _RecordingSpaceViewModel();
      final originBuilding = SpaceModel(
        buid: 'b-origin',
        name: 'Origin Hall',
        latitude: 30.8605,
        longitude: 29.5615,
        spaceType: 'building',
      );
      final destBuilding = SpaceModel(
        buid: 'b-dest',
        name: 'Dest Hall',
        latitude: 30.8630,
        longitude: 29.5650,
        spaceType: 'building',
      );

      await executeDirections(
        spaceProvider: fake,
        origin: TripEndpoint.space(originBuilding),
        destination: TripEndpoint.space(destBuilding),
      );

      expect(fake.buildingCalls, 1);
      expect(fake.lastBuildingOrigin, isNotNull);
      expect(fake.lastBuildingOrigin!.mode, RouteOriginMode.manual);
      expect(fake.lastBuildingOrigin!.point.latitude, closeTo(30.8605, 1e-9));
      expect(fake.lastBuildingOrigin!.point.longitude, closeTo(29.5615, 1e-9));
    });
  });

  group('B. Building entrance handling (CrossBuildingRouter)', () {
    late CrossBuildingRouter router;
    late SpaceModel userBuilding;
    late SpaceModel destBuilding;

    setUp(() {
      userBuilding = SpaceModel(
        buid: 'B_USER',
        name: 'User Building',
        latitude: 30.8600,
        longitude: 29.5600,
        spaceType: 'building',
      );
      destBuilding = SpaceModel(
        buid: 'B_DEST',
        name: 'Dest Building',
        latitude: 30.8610,
        longitude: 29.5615,
        spaceType: 'building',
      );

      final floors = [
        FloorModel(
          buid: 'B_USER',
          floorNumber: '0',
          floorName: 'Ground',
          bottomLeftLat: 30.8598,
          bottomLeftLng: 29.5598,
          topRightLat: 30.8602,
          topRightLng: 29.5602,
        ),
      ];
      final destFloors = [
        FloorModel(
          buid: 'B_DEST',
          floorNumber: '0',
          floorName: 'Ground',
          bottomLeftLat: 30.8608,
          bottomLeftLng: 29.5613,
          topRightLat: 30.8612,
          topRightLng: 29.5617,
        ),
      ];
      final userEntrance = PoiModel(
        puid: 'u-exit',
        buid: 'B_USER',
        floorNumber: '0',
        name: 'User Exit',
        poisType: 'entrance',
        latitude: 30.8602,
        longitude: 29.5600,
      );
      final destEntrance = PoiModel(
        puid: 'd-ent',
        buid: 'B_DEST',
        floorNumber: '0',
        name: 'Dest Entrance',
        poisType: 'entrance',
        latitude: 30.8608,
        longitude: 29.5615,
      );

      final nav = _FakeNavigationRepository();

      router = CrossBuildingRouter(
        loadFloorsForBuilding: (buid) async {
          if (buid == 'B_USER') return floors;
          if (buid == 'B_DEST') return destFloors;
          return const <FloorModel>[];
        },
        loadPois: (buid, floor) async {
          if (buid == 'B_USER') return [userEntrance];
          if (buid == 'B_DEST') return [destEntrance];
          return const <PoiModel>[];
        },
        loadFloorNumbers: (buid) async => ['0'],
        navigationRepository: nav,
      );
    });

    test('My Location inside building preserves GPS as logical route start '
        'with explicit connector to entrance', () async {
      const gpsInside = LatLng(30.86005, 29.56005);
      final route = await router.composeRoute(
        userLocation: gpsInside,
        originMode: RouteOriginMode.myLocation,
        targetSpace: destBuilding,
        allBuildings: [userBuilding, destBuilding],
      );

      expect(route.hasRenderablePath, isTrue);
      expect(route.status, RouteModelStatus.ready);
      // First point of the full route must be the actual GPS position.
      expect(route.points.first.latitude, closeTo(gpsInside.latitude, 1e-9));
      expect(route.points.first.longitude, closeTo(gpsInside.longitude, 1e-9));
      // Explicit connector segment should exist.
      expect(route.segments, isNotEmpty);
      expect(route.segments.first.type, RouteSegmentType.outdoorWalking);
      expect(route.segments.first.points.first.latitude,
          closeTo(gpsInside.latitude, 1e-9));
      expect(route.segments.first.points.last.latitude, closeTo(30.8602, 1e-9));
      expect(route.points.every((p) => p.isOutdoor), isTrue);
    });

    test('manual origin is never relocated to a building entrance', () async {
      // Manual point intentionally inside user building bounds.
      const manualInside = LatLng(30.86005, 29.56005);
      final route = await router.composeRoute(
        userLocation: manualInside,
        originMode: RouteOriginMode.manual,
        targetSpace: destBuilding,
        allBuildings: [userBuilding, destBuilding],
      );

      expect(route.hasRenderablePath, isTrue);
      expect(route.points.first.latitude, closeTo(manualInside.latitude, 1e-9));
      expect(route.points.first.longitude, closeTo(manualInside.longitude, 1e-9));
      // No automatic connector should be prepended for manual origin.
      expect(
        route.segments.first.points.first.latitude,
        closeTo(manualInside.latitude, 1e-9),
      );
      expect(
        route.segments.first.points.first.longitude,
        closeTo(manualInside.longitude, 1e-9),
      );
    });

    test('My Location inside building with no valid entrance fails clearly',
        () async {
      final noEntranceRouter = CrossBuildingRouter(
        loadFloorsForBuilding: (buid) async => buid == 'B_USER'
            ? [
                FloorModel(
                  buid: 'B_USER',
                  floorNumber: '0',
                  floorName: 'Ground',
                  bottomLeftLat: 30.8598,
                  bottomLeftLng: 29.5598,
                  topRightLat: 30.8602,
                  topRightLng: 29.5602,
                )
              ]
            : <FloorModel>[],
        loadPois: (buid, floor) async => const <PoiModel>[],
        loadFloorNumbers: (buid) async => ['0'],
        navigationRepository: _FakeNavigationRepository(),
      );

      expect(
        () => noEntranceRouter.composeRoute(
          userLocation: const LatLng(30.86005, 29.56005),
          originMode: RouteOriginMode.myLocation,
          targetSpace: destBuilding,
          allBuildings: [userBuilding, destBuilding],
        ),
        throwsA(isA<OutdoorRouteException>()),
      );
    });
  });

  group('C. Graph attachment (edge-aware)', () {
    test('routeBetweenEdges attaches points near edge but far from vertices',
        () {
      final graph = CustomRouteGraph();
      graph.build([
        _route('r1', const [
          LatLng(30.8600, 29.5600),
          LatLng(30.8600, 29.5610),
          LatLng(30.8600, 29.5620),
        ]),
      ]);
      // Midpoint along middle of first segment (~50m from vertices, very close to edge)
      final from = const LatLng(30.86008, 29.5605);
      final to = const LatLng(30.86008, 29.5615);
      final path = graph.routeBetweenEdges(from, to, snapThreshold: 100.0);
      expect(path, isNotNull);
      expect(path!.length, greaterThanOrEqualTo(2));
      // Preserves projected attachment geometry (includes from/to endpoints).
      expect(path.first.latitude, closeTo(from.latitude, 1e-9));
      expect(path.last.latitude, closeTo(to.latitude, 1e-9));
    });

    test('routeBetweenEdges returns null when no edge within snap distance', () {
      final graph = CustomRouteGraph();
      graph.build([
        _route('r1', const [
          LatLng(30.8600, 29.5600),
          LatLng(30.8600, 29.5610),
        ]),
      ]);
      final far = const LatLng(30.8650, 29.5650);
      final path = graph.routeBetweenEdges(far, const LatLng(30.8600, 29.5605),
          snapThreshold: 30.0);
      expect(path, isNull);
    });

    test('disconnected components do not produce a cross-component route', () {
      final graph = CustomRouteGraph();
      graph.build([
        _route('a', const [
          LatLng(30.8600, 29.5600),
          LatLng(30.8600, 29.5610),
        ]),
        _route('b', const [
          LatLng(30.8650, 29.5650),
          LatLng(30.8650, 29.5660),
        ]),
      ]);
      final path = graph.routeBetweenEdges(
        const LatLng(30.8600, 29.5605),
        const LatLng(30.8650, 29.5655),
        snapThreshold: 100.0,
      );
      expect(path, isNull);
    });
  });

  group('D. Routing source / policy', () {
    test('outside-campus journey uses external road routing labeled external',
        () async {
      final nav = _FakeNavigationRepository(
        osrmPath: const [
          LatLng(30.8500, 29.5500), // outside campus bounds
          LatLng(30.8510, 29.5510),
        ],
      );
      final planner = OutdoorRoutePlanner(
        routingService: RoutingService(nav, CustomRouteRepository()),
        customRouteRepository: CustomRouteRepository(),
        navigationRepository: nav,
      );
      final result = await planner.resolveOutdoorPathDetailed(
        from: const LatLng(30.8500, 29.5500),
        to: const LatLng(30.8510, 29.5510),
      );
      expect(result.isUnavailable, isFalse);
      expect(result.provenance, RouteProvenance.external);
      expect(result.points.length, greaterThanOrEqualTo(2));
    });

    test('unavailable result is not a renderable straight-line road route', () {
      const unavailable = PlannedOutdoorPath.unavailable('no route');
      expect(unavailable.isUnavailable, isTrue);
      expect(unavailable.points, isEmpty);
      expect(unavailable.provenance, RouteProvenance.unavailable);
    });

    test('CrossBuildingRouter never returns incomplete straight-line segment '
        'when no valid connected route exists', () async {
      final router = CrossBuildingRouter(
        loadFloorsForBuilding: (_) async => const <FloorModel>[],
        loadPois: (_, _) async => const <PoiModel>[],
        loadFloorNumbers: (_) async => const <String>[],
        navigationRepository: _ThrowingNavigationRepository(),
      );
      final target = SpaceModel(
        buid: 'B1',
        name: 'Target',
        latitude: 30.8610,
        longitude: 29.5610,
        spaceType: 'building',
      );
      expect(
        () => router.composeRoute(
          userLocation: const LatLng(30.8600, 29.5600),
          originMode: RouteOriginMode.myLocation,
          targetSpace: target,
          allBuildings: [target],
        ),
        throwsA(isA<OutdoorRouteException>()),
      );
    });
  });

  group('F. Rendering', () {
    test('rendered route starts at logical origin including connector segment',
        () {
      final route = NavigationRouteModel.fromSegments(
        segments: [
          RouteSegment.outdoor(
            points: const [LatLng(30.86005, 29.56005), LatLng(30.8602, 29.5600)],
            buildingId: 'B1',
            instruction: 'Proceed to entrance',
          ),
          RouteSegment.outdoor(
            points: const [LatLng(30.8602, 29.5600), LatLng(30.8610, 29.5610)],
            buildingId: 'B2',
          ),
        ],
        status: RouteModelStatus.ready,
        provenance: RouteProvenance.myMapHybrid,
      );

      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
      );
      expect(specs, isNotEmpty);
      // First rendered polyline point corresponds to the logical GPS origin.
      expect(specs.first.points.first.latitude, closeTo(30.86005, 1e-9));
      expect(specs.first.points.first.longitude, closeTo(29.56005, 1e-9));
    });

    test('provenance defaults are preserved and not mislabeled', () {
      final route = NavigationRouteModel.hybrid(
        outdoorPoints: [
          NavigationRoutePoint.outdoor(latitude: 30.85, longitude: 29.55),
          NavigationRoutePoint.outdoor(latitude: 30.851, longitude: 29.551),
        ],
        provenance: RouteProvenance.external,
      );
      expect(route.provenance, RouteProvenance.external);
    });
  });
}

// (helpers above)
