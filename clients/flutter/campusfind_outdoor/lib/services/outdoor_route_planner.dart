import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/campus_gate.dart';
import '../models/navigation_route_model.dart';
import '../repositories/custom_route_repository.dart';
import '../repositories/navigation_repository.dart';
import '../utils/route_coverage.dart';
import 'routing_service.dart';

/// Detailed result of outdoor path resolution, including provenance and
/// diagnostics. A result is only "usable" when it represents a valid connected
/// route (never a fabricated straight-line road approximation).
class PlannedOutdoorPath {
  final List<LatLng> points;
  final RouteProvenance provenance;
  final bool partial;
  final String? warning;
  final String? diagnostic;

  const PlannedOutdoorPath._({
    required this.points,
    required this.provenance,
    this.partial = false,
    this.warning,
    this.diagnostic,
  });

  bool get isUnavailable =>
      provenance == RouteProvenance.unavailable || points.length < 2;

  const PlannedOutdoorPath.unavailable(String diagnostic)
      : this._(
          points: const [],
          provenance: RouteProvenance.unavailable,
          diagnostic: diagnostic,
        );

  const PlannedOutdoorPath.myMap(List<LatLng> points, {String? diagnostic})
      : this._(
          points: points,
          provenance: RouteProvenance.myMap,
          diagnostic: diagnostic,
        );

  const PlannedOutdoorPath.myMapHybrid(List<LatLng> points, {String? diagnostic})
      : this._(
          points: points,
          provenance: RouteProvenance.myMapHybrid,
          diagnostic: diagnostic,
        );

  const PlannedOutdoorPath.external(List<LatLng> points, {String? diagnostic})
      : this._(
          points: points,
          provenance: RouteProvenance.external,
          diagnostic: diagnostic,
        );

  const PlannedOutdoorPath.mixed(List<LatLng> points, {String? diagnostic})
      : this._(
          points: points,
          provenance: RouteProvenance.mixed,
          diagnostic: diagnostic,
        );
}

/// Resolves outdoor walking paths using MyMap (authoritative inside campus
/// coverage) and external road routing (appropriate outside campus / for
/// uncovered sections) according to journey coverage and connectivity.
///
/// No method in this class fabricates a straight-line road route. If no valid
/// connected route can be constructed, callers receive an unavailable result.
class OutdoorRoutePlanner {
  OutdoorRoutePlanner({
    required this.routingService,
    required this.customRouteRepository,
    required this.navigationRepository,
  });

  final RoutingService routingService;
  final CustomRouteRepository customRouteRepository;
  final NavigationRepository navigationRepository;

  /// Backward-compatible path-only API. Returns the resolved points or an empty
  /// list when unavailable. Prefer [resolveOutdoorPathDetailed].
  Future<List<LatLng>> resolveOutdoorPath({
    required LatLng from,
    required LatLng to,
    CampusGate? gateEntry,
  }) async {
    final detailed = await resolveOutdoorPathDetailed(
      from: from,
      to: to,
      gateEntry: gateEntry,
    );
    return detailed.isUnavailable ? const <LatLng>[] : detailed.points;
  }

  /// Resolves an outdoor path with provenance and diagnostics.
  ///
  /// Policy summary (corrected):
  /// - Prefer MyMap graph where it provides valid coverage/connectivity.
  /// - Use external routing (e.g. OSRM) for appropriate outside-campus journeys
  ///   and for uncovered sections/boundary crossings only when a valid
  ///   connection is established.
  /// - Do not silently replace a valid MyMap route with an unrelated external
  ///   route. Do not return disconnected/fabricated straight-line road routes.
  Future<PlannedOutdoorPath> resolveOutdoorPathDetailed({
    required LatLng from,
    required LatLng to,
    CampusGate? gateEntry,
    RouteCoveragePoint? originCoverage,
    RouteCoveragePoint? destinationCoverage,
    RouteJourneyKind? journey,
  }) async {
    final repo = customRouteRepository;
    final oCov = originCoverage ?? RouteCoverage.classifyPoint(from, repo);
    final dCov = destinationCoverage ?? RouteCoverage.classifyPoint(to, repo);
    final kind = journey ?? RouteCoverage.classifyJourney(
      origin: oCov,
      destination: dCov,
    );

    // 1) Try MyMap (authoritative for covered campus routing) when graph loaded.
    if (repo.isLoaded) {
      final customPath = repo.findRoute(from, to);
      if (_isValidPath(customPath)) {
        debugPrint(
          '[OutdoorRoutePlanner] MyMap route (${customPath.length} pts)',
        );
        return PlannedOutdoorPath.myMap(customPath);
      }

      final hybridPath = repo.findHybridRoute(from, to, snapThreshold: 250.0);
      if (_isValidPath(hybridPath)) {
        debugPrint(
          '[OutdoorRoutePlanner] MyMap hybrid route (${hybridPath!.length} pts)',
        );
        return PlannedOutdoorPath.myMapHybrid(hybridPath);
      }
    }

    // 2) Outside-campus journey: external road routing is appropriate as the
    // primary source (MyMap not expected to cover the whole trip).
    if (kind == RouteJourneyKind.outsideCampus) {
      final osrm = await _safeOsrm(from, to);
      if (_isValidPath(osrm)) {
        debugPrint('[OutdoorRoutePlanner] External (OSRM) route outside campus');
        return PlannedOutdoorPath.external(osrm!);
      }
      return const PlannedOutdoorPath.unavailable(
        'No valid external road route could be found outside campus.',
      );
    }

    // 3) Crossing boundary or inside-campus with incomplete direct MyMap
    // coverage: attempt a valid hybrid connection (OSRM/external to campus
    // entry + MyMap graph, or OSRM with valid custom-tail splice) when
    // connectivity is established.
    if (repo.isLoaded) {
      final osrmToCustom = await routingService.buildOsrmToCustomRoute(
        from,
        to,
        gateEntry: gateEntry,
      );
      if (_isValidPath(osrmToCustom)) {
        debugPrint('[OutdoorRoutePlanner] Mixed OSRM->MyMap route');
        return PlannedOutdoorPath.mixed(
          osrmToCustom!,
          diagnostic: 'OSRM to MyMap connection',
        );
      }

      final osrm = await _safeOsrm(from, to);
      if (_isValidPath(osrm)) {
        final spliced = repo.spliceCustomTail(
          osrm!,
          to,
          connectionThreshold: 150.0,
        );
        if (_isValidPath(spliced)) {
          debugPrint('[OutdoorRoutePlanner] Mixed OSRM+MyMap splice route');
          return PlannedOutdoorPath.mixed(spliced!, diagnostic: 'OSRM with MyMap tail connection');
        }

        // Inside campus: do not silently replace unavailable MyMap coverage with
        // an unrelated external-only route as if it were the campus route,
        // except where external routing is the only valid connected option for
        // an uncovered segment and we can justify it. If both ends are on
        // campus bounds but graph can't connect, treat as unavailable rather
        // than fabricating/guessing.
        if (kind == RouteJourneyKind.insideCampus) {
          // If neither endpoint is attachable/covered by MyMap, external may
          // still be a valid road route in the vicinity but we must not mislabel
          // as MyMap; allow as external only when clearly outside-graph
          // uncovered travel is needed.
          if (!oCov.graphCovered && !dCov.graphCovered) {
            debugPrint(
              '[OutdoorRoutePlanner] External fallback inside campus bounds (no MyMap coverage)',
            );
            return PlannedOutdoorPath.external(
              osrm,
              diagnostic: 'External road routing (MyMap coverage unavailable).',
            );
          }
          return PlannedOutdoorPath.unavailable(
            'No valid connected MyMap route found inside campus for this journey.',
          );
        }

        // Crossing boundary but no valid MyMap connection established: if OSRM
        // alone reaches destination as external road route it may be usable for
        // the external portion, but without a valid campus-network connection we
        // cannot claim a valid combined route.
        return PlannedOutdoorPath.unavailable(
          'No valid connection could be established between external roads and the MyMap campus network.',
        );
      }
    } else {
      // No MyMap graph loaded: allow external routing as best available road
      // source (cannot validate MyMap coverage). Label as external.
      final osrm = await _safeOsrm(from, to);
      if (_isValidPath(osrm)) {
        return PlannedOutdoorPath.external(
          osrm!,
          diagnostic: 'External road routing (MyMap graph unavailable).',
        );
      }
    }

    return PlannedOutdoorPath.unavailable(
      'No valid connected route could be constructed for the requested journey.',
    );
  }

  Future<List<LatLng>?> _safeOsrm(LatLng from, LatLng to) async {
    try {
      final path = await navigationRepository.getOutdoorWalkingRoute(
        fromLat: from.latitude,
        fromLon: from.longitude,
        toLat: to.latitude,
        toLon: to.longitude,
      );
      return _isValidPath(path) ? path : null;
    } catch (e) {
      debugPrint('[OutdoorRoutePlanner] OSRM request failed: $e');
      return null;
    }
  }

  bool _isValidPath(List<LatLng>? path) => path != null && path.length >= 2;
}