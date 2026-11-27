import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:anyplace_campusfind/models/navigation_route_model.dart';
import 'package:anyplace_campusfind/models/navigation_route_progress.dart';
import 'package:anyplace_campusfind/models/route_segment.dart';
import 'package:anyplace_campusfind/models/user_location.dart';
import 'package:anyplace_campusfind/services/navigation_active_route_progress_tracker.dart';
import 'package:anyplace_campusfind/services/navigation_engine.dart';
import 'package:anyplace_campusfind/utils/navigation_display.dart';

UserLocation _loc(double lat, double lng, {DateTime? ts, double accuracy = 5}) {
  return UserLocation(
    latitude: lat,
    longitude: lng,
    accuracy: accuracy,
    timestamp: ts ?? DateTime(2026, 1, 1, 12, 0, 0),
  );
}

NavigationRouteModel _segmentedRoute(List<List<LatLng>> segments) {
  return NavigationRouteModel.fromSegments(
    segments: [
      for (final pts in segments)
        RouteSegment.outdoor(
          points: pts,
          buildingId: 'b1',
          instruction: 'walk',
          distance: 0,
        ),
    ],
    status: RouteModelStatus.ready,
  );
}

NavigationRouteModel _legacyRoute(List<NavigationRoutePoint> points) {
  return NavigationRouteModel(points: points);
}

NavigationRouteProgress _progress({
  String sessionId = 's1',
  int routeRevision = 0,
  int segmentIndex = 0,
  int pointIndex = 0,
  double segmentProgress = 0.5,
  LatLng snappedPosition = const LatLng(0, 0.0005),
  double distanceFromRouteMeters = 1,
  double distanceTraveledMeters = 50,
  double totalRouteLengthMeters = 200,
  bool isOnRoute = true,
}) {
  return NavigationRouteProgress(
    sessionId: sessionId,
    routeRevision: routeRevision,
    segmentIndex: segmentIndex,
    pointIndex: pointIndex,
    segmentProgress: segmentProgress,
    snappedPosition: snappedPosition,
    distanceFromRouteMeters: distanceFromRouteMeters,
    distanceTraveledMeters: distanceTraveledMeters,
    totalRouteLengthMeters: totalRouteLengthMeters,
    isOnRoute: isOnRoute,
    timestamp: DateTime(2026, 1, 1),
  );
}

void main() {
  group('NavigationEngine.projectOntoSegment', () {
    test('projects point on segment and returns t/projection/distance', () {
      final p = NavigationEngine.projectOntoSegment(
        const LatLng(0, 0.0005),
        const LatLng(0, 0),
        const LatLng(0, 0.001),
      );
      expect(p.t, closeTo(0.5, 0.05));
      expect(p.point.longitude, closeTo(0.0005, 0.0001));
      expect(p.distanceMeters, lessThan(5));
    });

    test('clamps projection to segment endpoints', () {
      final before = NavigationEngine.projectOntoSegment(
        const LatLng(0, -0.001),
        const LatLng(0, 0),
        const LatLng(0, 0.001),
      );
      expect(before.t, closeTo(0.0, 0.001));
      final after = NavigationEngine.projectOntoSegment(
        const LatLng(0, 0.002),
        const LatLng(0, 0),
        const LatLng(0, 0.001),
      );
      expect(after.t, closeTo(1.0, 0.001));
    });
  });

  group('NavigationActiveRouteProgressTracker', () {
    late NavigationActiveRouteProgressTracker tracker;
    late NavigationRouteModel route;

    setUp(() {
      tracker = NavigationActiveRouteProgressTracker();
      route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
    });

    test('progress increases as user walks forward', () {
      final p1 = tracker.update(
        location: _loc(0, 0.0002),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.0012),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(
        p2!.distanceTraveledMeters,
        greaterThan(p1!.distanceTraveledMeters),
      );
      expect(p2.isOnRoute, isTrue);
    });

    test('small backward GPS noise does not move progress backward', () {
      final p1 = tracker.update(
        location: _loc(0, 0.0012),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.00115),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(
        p2!.distanceTraveledMeters,
        greaterThanOrEqualTo(p1!.distanceTraveledMeters - 2.0),
      );
    });

    test('failed/poor match retains last valid progress', () {
      final p1 = tracker.update(
        location: _loc(0, 0.0010),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(1.0, 1.0),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(
        p2!.distanceTraveledMeters,
        closeTo(p1!.distanceTraveledMeters, 2.0),
      );
    });

    test('new session resets progress', () {
      tracker.update(
        location: _loc(0, 0.0015),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.0001),
        route: route,
        sessionId: 's2',
        routeRevision: 0,
      );
      expect(p2, isNotNull);
      expect(p2!.sessionId, 's2');
      expect(p2.distanceTraveledMeters, lessThan(30));
    });

    test('route revision change resets progress', () {
      tracker.update(
        location: _loc(0, 0.0015),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.0001),
        route: route,
        sessionId: 's1',
        routeRevision: 1,
      );
      expect(p2, isNotNull);
      expect(p2!.routeRevision, 1);
      expect(p2.distanceTraveledMeters, lessThan(30));
    });

    test('empty/invalid route yields no progress', () {
      final empty = NavigationRouteModel(points: const []);
      final p = tracker.update(
        location: _loc(0, 0),
        route: empty,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p, isNull);
    });

    test('point beyond segment endpoint clamps to end', () {
      final p = tracker.update(
        location: _loc(0, 0.0022), // slightly beyond end, still on-route
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p, isNotNull);
      expect(p!.segmentProgress, lessThanOrEqualTo(1.0));
      expect(
        p.distanceTraveledMeters,
        lessThanOrEqualTo(p.totalRouteLengthMeters),
      );
    });

    test('multiple connected segments advance across boundary', () {
      final multi = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final p1 = tracker.update(
        location: _loc(0, 0.0005),
        route: multi,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.0015),
        route: multi,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(
        p2!.distanceTraveledMeters,
        greaterThan(p1!.distanceTraveledMeters),
      );
    });

    test('clear removes progress', () {
      tracker.update(
        location: _loc(0, 0.0010),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(tracker.progress, isNotNull);
      tracker.clear();
      expect(tracker.progress, isNull);
    });

    test('does not initialize progress from off-route first fix', () {
      final p = tracker.update(
        location: _loc(1.0, 1.0),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p, isNull);
    });

    test('repeated identical fixes do not advance progress', () {
      final p1 = tracker.update(
        location: _loc(0, 0.0010),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0, 0.0010),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(
        p2!.distanceTraveledMeters,
        closeTo(p1!.distanceTraveledMeters, 0.5),
      );
    });

    test(
      'parallel nearby road does not steal progress when far off threshold',
      () {
        final parallel = _segmentedRoute([
          const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
          const [
            LatLng(0.0005, 0),
            LatLng(0.0005, 0.001),
            LatLng(0.0005, 0.002),
          ],
        ]);
        final p1 = tracker.update(
          location: _loc(0, 0.0005),
          route: parallel,
          sessionId: 's1',
          routeRevision: 0,
        );
        final p2 = tracker.update(
          location: _loc(0.0005, 0.0006),
          route: parallel,
          sessionId: 's1',
          routeRevision: 0,
        );
        expect(p1, isNotNull);
        expect(p2, isNotNull);
        expect(
          p2!.distanceTraveledMeters,
          greaterThanOrEqualTo(p1!.distanceTraveledMeters - 2.0),
        );
      },
    );
  });

  group('routePolylineSpecs with activeRouteProgress', () {
    test('segmented route trims traveled segment prefix', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          snappedPosition: const LatLng(0, 0.0005),
          segmentProgress: 0.5,
        ),
      );
      expect(specs, isNotEmpty);
      final pts = specs.first.points;
      expect(pts.first.longitude, closeTo(0.0005, 1e-6));
      expect(pts.last.longitude, closeTo(0.002, 1e-6));
    });

    test('fully traveled earlier segments are removed', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          segmentIndex: 1,
          pointIndex: 0,
          segmentProgress: 0.0,
          snappedPosition: const LatLng(0, 0.001),
        ),
      );
      expect(specs.length, 1);
      expect(specs.first.id, 'route_segment_1');
    });

    test('future segments remain visible', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0, 0.001), LatLng(0, 0.002)],
        const [LatLng(0, 0.002), LatLng(0, 0.003)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          segmentIndex: 0,
          pointIndex: 0,
          segmentProgress: 0.5,
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(
        specs.map((s) => s.id),
        containsAll(['route_segment_0', 'route_segment_1', 'route_segment_2']),
      );
    });

    test('legacy route trims from progress point', () {
      final route = _legacyRoute(const [
        NavigationRoutePoint(
          latitude: 0,
          longitude: 0,
          puid: 'p0',
          buid: 'b1',
          floorNumber: '0',
          poisType: 'outdoor',
          isOutdoor: true,
        ),
        NavigationRoutePoint(
          latitude: 0,
          longitude: 0.001,
          puid: 'p1',
          buid: 'b1',
          floorNumber: '0',
          poisType: 'outdoor',
          isOutdoor: true,
        ),
        NavigationRoutePoint(
          latitude: 0,
          longitude: 0.002,
          puid: 'p2',
          buid: 'b1',
          floorNumber: '0',
          poisType: 'outdoor',
          isOutdoor: true,
        ),
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      final outdoor = specs.firstWhere((s) => s.id == 'route_outdoor');
      expect(outdoor.points.first.longitude, closeTo(0.0005, 1e-6));
      expect(outdoor.points.last.longitude, closeTo(0.002, 1e-6));
    });

    test('no progress returns full route', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
      );
      expect(specs.first.points.length, 3);
    });

    test('original route model is not mutated', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final originalFirst = route.segments.first.points.first;
      routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(route.segments.first.points.first, originalFirst);
      expect(route.segments.first.points.length, 3);
    });

    test('indoor/outdoor segment styling preserved after trim', () {
      final route = NavigationRouteModel.fromSegments(
        segments: [
          RouteSegment.outdoor(
            points: const [LatLng(0, 0), LatLng(0, 0.001)],
            buildingId: 'b1',
            instruction: 'walk',
            distance: 0,
          ),
          RouteSegment.indoor(
            points: const [LatLng(0, 0.001), LatLng(0, 0.002)],
            buildingId: 'b1',
            instruction: 'indoor',
            distance: 0,
            floorNumber: '1',
            pointFloors: const ['1', '1'],
          ),
        ],
        status: RouteModelStatus.ready,
      );
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: '1',
        indoorEmphasis: true,
        activeRouteProgress: _progress(
          segmentIndex: 0,
          pointIndex: 0,
          segmentProgress: 0.5,
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(specs.any((s) => s.id == 'route_segment_0'), isTrue);
      expect(specs.any((s) => s.id == 'route_segment_1'), isTrue);
    });

    test(
      'off-route progress still keeps last trimmed geometry (no snap-back)',
      () {
        final route = _segmentedRoute([
          const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
        ]);
        final specs = routePolylineSpecs(
          route: route,
          displayedFloor: null,
          indoorEmphasis: false,
          activeRouteProgress: _progress(
            snappedPosition: const LatLng(0, 0.0005),
            isOnRoute: false,
          ),
        );
        expect(specs.first.points.first.longitude, closeTo(0.0005, 1e-6));
      },
    );

    test('stale session progress is ignored', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        expectedSessionId: 's2',
        expectedRouteRevision: 0,
        activeRouteProgress: _progress(
          sessionId: 's1',
          routeRevision: 0,
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(specs.first.points.length, 3);
    });

    test('stale route revision progress is ignored', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        expectedSessionId: 's1',
        expectedRouteRevision: 2,
        activeRouteProgress: _progress(
          sessionId: 's1',
          routeRevision: 1,
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(specs.first.points.length, 3);
    });

    test('incompatible progress indices are ignored safely', () {
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final specs = routePolylineSpecs(
        route: route,
        displayedFloor: null,
        indoorEmphasis: false,
        activeRouteProgress: _progress(
          segmentIndex: 99,
          pointIndex: 99,
          snappedPosition: const LatLng(0, 0.0005),
        ),
      );
      expect(specs.first.points.length, 3);
    });
  });

  group('Phantom segment boundary handling', () {
    test('contiguous segments keep normal progress', () {
      final tracker = NavigationActiveRouteProgressTracker();
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0, 0.001), LatLng(0, 0.002)],
      ]);
      final p = tracker.update(
        location: _loc(0, 0.0015),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p, isNotNull);
      expect(p!.segmentIndex, 1);
      expect(p.distanceTraveledMeters, greaterThan(100));
    });

    test('disconnected segments do not create phantom progress across gap', () {
      final tracker = NavigationActiveRouteProgressTracker();
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0.01, 0.01), LatLng(0.01, 0.011)],
      ]);
      final p = tracker.update(
        location: _loc(0.005, 0.005), // near gap, far from actual edges
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p, isNull);
    });

    test('progress stays on actual route edge, not disconnected boundary', () {
      final tracker = NavigationActiveRouteProgressTracker();
      final route = _segmentedRoute([
        const [LatLng(0, 0), LatLng(0, 0.001)],
        const [LatLng(0.01, 0.01), LatLng(0.01, 0.011)],
      ]);
      final p1 = tracker.update(
        location: _loc(0, 0.0008),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      final p2 = tracker.update(
        location: _loc(0.005, 0.005),
        route: route,
        sessionId: 's1',
        routeRevision: 0,
      );
      expect(p1, isNotNull);
      expect(p2, isNotNull);
      expect(p2!.segmentIndex, 0);
      expect(
        p2.distanceTraveledMeters,
        closeTo(p1!.distanceTraveledMeters, 2.0),
      );
    });
  });
}
