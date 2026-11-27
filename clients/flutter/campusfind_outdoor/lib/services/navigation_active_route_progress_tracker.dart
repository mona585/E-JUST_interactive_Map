import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/navigation_route_model.dart';
import '../models/navigation_route_progress.dart';
import '../models/route_segment.dart';
import '../models/user_location.dart';

/// Matches the user to the active [NavigationRouteModel] and produces
/// monotonic progress for remaining-route rendering.
///
/// Separate from [NavigationRouteProgressTracker], which handles custom KMZ
/// route progress only.
class NavigationActiveRouteProgressTracker {
  NavigationRouteProgress? _progress;
  String? _routeIdentity;
  List<_RoutePointRef> _refs = const [];
  List<double> _cumulativeMeters = const [];
  double _totalLengthMeters = 0;

  NavigationRouteProgress? get progress => _progress;

  /// Clears progress state (session end, manual reset).
  void clear() {
    _progress = null;
    _routeIdentity = null;
    _refs = const [];
    _cumulativeMeters = const [];
    _totalLengthMeters = 0;
  }

  /// Ensures cached route geometry matches [route]. Resets progress when the
  /// route identity changes.
  void syncRoute(NavigationRouteModel? route, {required String routeId}) {
    if (route == null || !route.hasRenderablePath) {
      clear();
      return;
    }
    if (_routeIdentity == routeId && _refs.isNotEmpty) return;

    _routeIdentity = routeId;
    _progress = null;
    _refs = _buildRefs(route);
    _buildCumulative(route);
  }

  /// Updates progress from an accepted GPS location. Returns the current
  /// progress (possibly unchanged if the fix is unusable or not a better
  /// match).
  NavigationRouteProgress? update({
    required UserLocation location,
    required NavigationRouteModel route,
    required String sessionId,
    required int routeRevision,
    double maxDistanceFromRouteMeters = 30.0,
    double minForwardMeters = 2.0,
    double maxBackwardToleranceMeters = 2.0,
    double maxForwardJumpMeters = 40.0,
  }) {
    final routeId = '$sessionId:$routeRevision';
    syncRoute(route, routeId: routeId);
    if (_refs.length < 2) return _progress;

    final raw = _findBestMatch(
      location.latLng,
      maxDistanceFromRouteMeters: maxDistanceFromRouteMeters,
    );
    if (raw == null) {
      // No reliable projection: keep last valid progress, let deviation
      // handler own off-route/reroute decisions.
      return _progress;
    }

    if (_progress == null) {
      if (!raw.isOnRoute) return null;
      _progress = raw.copyWith(
        sessionId: sessionId,
        routeRevision: routeRevision,
        currentMatchIsOnRoute: true,
        timestamp: location.timestamp,
      );
      return _progress;
    }

    // Guard against stale progress from a different session/revision.
    if (_progress!.sessionId != sessionId ||
        _progress!.routeRevision != routeRevision) {
      _progress = null;
      if (!raw.isOnRoute) return null;
      _progress = raw.copyWith(
        sessionId: sessionId,
        routeRevision: routeRevision,
        currentMatchIsOnRoute: true,
        timestamp: location.timestamp,
      );
      return _progress;
    }

    final prev = _progress!;
    final delta = raw.distanceTraveledMeters - prev.distanceTraveledMeters;

    // Monotonic guard: small backward jitter is ignored; large backward jumps
    // are rejected. Large forward jumps are rejected unless close to route and
    // plausible.
    if (delta < -maxBackwardToleranceMeters) {
      return _progress;
    }
    if (delta < minForwardMeters) {
      // Not meaningful forward movement: keep last valid progress to avoid
      // jitter/flicker, but refresh timestamp/distance diagnostics.
      _progress = prev.copyWith(
        distanceFromRouteMeters: raw.distanceFromRouteMeters,
        isOnRoute: raw.isOnRoute ? true : prev.isOnRoute,
        currentMatchIsOnRoute: raw.isOnRoute,
        timestamp: location.timestamp,
      );
      return _progress;
    }
    if (delta > maxForwardJumpMeters) {
      // Allow a large forward jump only when the match is very close to route
      // and the previous progress was far behind (e.g. first good fix after
      // tunnel). Otherwise keep last progress.
      final closeToRoute = raw.distanceFromRouteMeters <= 10.0;
      final prevWasOffRoute = !prev.isOnRoute;
      if (!closeToRoute && !prevWasOffRoute) {
        return _progress;
      }
    }

    if (!raw.isOnRoute) {
      // Keep last displayable progress to avoid snap-back, but record that the
      // current match is off-route. Rerouting remains owned by deviation handler.
      _progress = prev.copyWith(
        distanceFromRouteMeters: raw.distanceFromRouteMeters,
        isOnRoute: prev.isOnRoute,
        currentMatchIsOnRoute: false,
        timestamp: location.timestamp,
      );
      return _progress;
    }

    _progress = raw.copyWith(
      sessionId: sessionId,
      routeRevision: routeRevision,
      currentMatchIsOnRoute: true,
      timestamp: location.timestamp,
    );
    return _progress;
  }

  NavigationRouteProgress? _findBestMatch(
    LatLng point, {
    required double maxDistanceFromRouteMeters,
  }) {
    if (_refs.length < 2) return null;

    final candidates = <_MatchCandidate>[];
    final prev = _progress;

    if (prev != null) {
      final prevGlobal = _globalIndexFor(prev.segmentIndex, prev.pointIndex);
      final start = math.max(0, prevGlobal - 2);
      final prevMeters = prev.distanceTraveledMeters;
      var end = prevGlobal;
      final maxForwardMeters = 150.0;
      final maxForwardPoints = 80;
      while (end < _refs.length - 2 &&
          (end - prevGlobal) < maxForwardPoints &&
          (_cumulativeMeters[end] - prevMeters) <= maxForwardMeters) {
        end++;
      }
      end = math.min(_refs.length - 2, end);
      _collectCandidates(point, start, end, candidates);
      // If nothing plausible in window, fall back to global search.
      if (candidates.isEmpty ||
          candidates.every(
            (c) => c.distanceMeters > maxDistanceFromRouteMeters,
          )) {
        candidates.clear();
        _collectCandidates(point, 0, _refs.length - 2, candidates);
      }
    } else {
      _collectCandidates(point, 0, _refs.length - 2, candidates);
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final d = a.distanceMeters.compareTo(b.distanceMeters);
      if (d != 0) return d;
      return a.traveledMeters.compareTo(b.traveledMeters);
    });

    // Prefer a plausible candidate near previous progress when possible.
    _MatchCandidate chosen = candidates.first;
    if (prev != null) {
      final prevMeters = prev.distanceTraveledMeters;
      _MatchCandidate? plausible;
      for (final c in candidates) {
        if (c.distanceMeters > maxDistanceFromRouteMeters) continue;
        final delta = c.traveledMeters - prevMeters;
        if (delta < -2.0) continue;
        if (delta > 60.0 && c.distanceMeters > 10.0) continue;
        plausible ??= c;
        if (c.distanceMeters <= plausible.distanceMeters + 1.0 &&
            (c.traveledMeters - prevMeters).abs() <
                (plausible.traveledMeters - prevMeters).abs()) {
          plausible = c;
        }
      }
      if (plausible != null) chosen = plausible;
    }

    final ref = _refs[chosen.globalIndex];
    final onRoute = chosen.distanceMeters <= maxDistanceFromRouteMeters;
    return NavigationRouteProgress(
      sessionId: _progress?.sessionId ?? '',
      routeRevision: _progress?.routeRevision ?? 0,
      segmentIndex: ref.segmentIndex,
      pointIndex: ref.localIndex,
      segmentProgress: chosen.t,
      snappedPosition: chosen.snappedPoint,
      distanceFromRouteMeters: chosen.distanceMeters,
      distanceTraveledMeters: chosen.traveledMeters.clamp(
        0.0,
        _totalLengthMeters,
      ),
      totalRouteLengthMeters: _totalLengthMeters,
      isOnRoute: onRoute,
      timestamp: DateTime.now(),
    );
  }

  void _collectCandidates(
    LatLng point,
    int start,
    int end,
    List<_MatchCandidate> out,
  ) {
    for (var i = start; i <= end; i++) {
      final aRef = _refs[i];
      final bRef = _refs[i + 1];
      // Never create a candidate edge across unrelated/discontinuous segments.
      // Segment boundaries are represented by each segment's own points; a
      // phantom connector edge can attract GPS fixes and corrupt progress.
      if (aRef.segmentIndex != bRef.segmentIndex) continue;
      final proj = _projectOntoSegment(point, aRef.point, bRef.point);
      final base = _cumulativeMeters[i];
      final segLen = _cumulativeMeters[i + 1] - base;
      out.add(
        _MatchCandidate(
          globalIndex: i,
          t: proj.t,
          snappedPoint: proj.point,
          distanceMeters: proj.distanceMeters,
          traveledMeters: base + segLen * proj.t,
        ),
      );
    }
  }

  static _Projection _projectOntoSegment(LatLng p, LatLng a, LatLng b) {
    final abDist = _geoDistance(a, b);
    if (abDist < 0.001) {
      return _Projection(point: a, t: 0.0, distanceMeters: _geoDistance(p, a));
    }
    final apDist = _geoDistance(a, p);
    final bpDist = _geoDistance(b, p);
    final cosAngle =
        (apDist * apDist + abDist * abDist - bpDist * bpDist) /
        (2 * apDist * abDist);
    final clampedCos = cosAngle.clamp(-1.0, 1.0);
    final t = ((apDist * clampedCos) / abDist).clamp(0.0, 1.0);
    final projected = LatLng(
      a.latitude + t * (b.latitude - a.latitude),
      a.longitude + t * (b.longitude - a.longitude),
    );
    return _Projection(
      point: projected,
      t: t,
      distanceMeters: _geoDistance(p, projected),
    );
  }

  int _globalIndexFor(int segmentIndex, int pointIndex) {
    for (var i = 0; i < _refs.length; i++) {
      final r = _refs[i];
      if (r.segmentIndex == segmentIndex && r.localIndex == pointIndex) {
        return i;
      }
    }
    // Fallback: nearest segment start
    for (var i = 0; i < _refs.length; i++) {
      if (_refs[i].segmentIndex >= segmentIndex) return i;
    }
    return 0;
  }

  List<_RoutePointRef> _buildRefs(NavigationRouteModel route) {
    if (route.hasSegments) {
      final refs = <_RoutePointRef>[];
      for (var si = 0; si < route.segments.length; si++) {
        final seg = route.segments[si];
        for (var pi = 0; pi < seg.points.length; pi++) {
          refs.add(
            _RoutePointRef(
              point: seg.points[pi],
              segmentIndex: si,
              localIndex: pi,
              segmentType: seg.type,
            ),
          );
        }
      }
      return refs;
    }
    // Legacy route: single virtual segment.
    return [
      for (var i = 0; i < route.points.length; i++)
        _RoutePointRef(
          point: route.points[i].latLng,
          segmentIndex: 0,
          localIndex: i,
          segmentType: RouteSegmentType.outdoorWalking,
        ),
    ];
  }

  void _buildCumulative(NavigationRouteModel route) {
    _cumulativeMeters = List<double>.filled(_refs.length, 0.0);
    _totalLengthMeters = 0;
    if (_refs.length < 2) return;
    for (var i = 1; i < _refs.length; i++) {
      final prev = _refs[i - 1];
      final curr = _refs[i];
      // Do not count artificial gaps between unrelated segments as traveled
      // route distance. Contiguous segment boundaries have ~0 distance anyway.
      final isInterSegmentBoundary = prev.segmentIndex != curr.segmentIndex;
      final d = isInterSegmentBoundary
          ? 0.0
          : _geoDistance(prev.point, curr.point);
      _totalLengthMeters += d;
      _cumulativeMeters[i] = _totalLengthMeters;
    }
  }
}

double _geoDistance(LatLng a, LatLng b) {
  // Keep consistent with NavigationEngine/Geolocator usage.
  // Inline Haversine to avoid platform-channel dependency in unit tests.
  const r = 6371008.8;
  final dLat = _deg2rad(b.latitude - a.latitude);
  final dLon = _deg2rad(b.longitude - a.longitude);
  final lat1 = _deg2rad(a.latitude);
  final lat2 = _deg2rad(b.latitude);
  final h =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * r * math.asin(math.sqrt(h));
}

double _deg2rad(double deg) => deg * math.pi / 180.0;

class _RoutePointRef {
  final LatLng point;
  final int segmentIndex;
  final int localIndex;
  final RouteSegmentType segmentType;

  const _RoutePointRef({
    required this.point,
    required this.segmentIndex,
    required this.localIndex,
    required this.segmentType,
  });
}

class _MatchCandidate {
  final int globalIndex;
  final double t;
  final LatLng snappedPoint;
  final double distanceMeters;
  final double traveledMeters;

  const _MatchCandidate({
    required this.globalIndex,
    required this.t,
    required this.snappedPoint,
    required this.distanceMeters,
    required this.traveledMeters,
  });
}

class _Projection {
  final LatLng point;
  final double t;
  final double distanceMeters;

  const _Projection({
    required this.point,
    required this.t,
    required this.distanceMeters,
  });
}
