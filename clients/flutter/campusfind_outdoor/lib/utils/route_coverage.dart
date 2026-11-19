import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../config/map_config.dart';
import '../repositories/custom_route_repository.dart';

/// Lightweight geographic/coverage classification used for routing-source
/// selection.
///
/// Campus "inside/outside" is approximated with the authoritative
/// [ejustCampusBounds] (axis-aligned campus boundary rectangle). MyMap coverage
/// is judged by whether the point can be attached to the loaded campus road
/// graph within a reasonable snap distance and/or by graph reachability checks
/// performed by routing callers.
///
/// These checks are intentionally conservative: they guide policy (prefer MyMap
/// inside campus, allow external outside, require valid connections for
/// hybrids) without claiming perfect campus-polygon precision.
class RouteCoverage {
  RouteCoverage._();

  /// True when [point] lies within the campus boundary rectangle.
  static bool isInsideCampusBounds(LatLng point) {
    final sw = ejustCampusBounds.southwest;
    final ne = ejustCampusBounds.northeast;
    return point.latitude >= sw.latitude &&
        point.latitude <= ne.latitude &&
        point.longitude >= sw.longitude &&
        point.longitude <= ne.longitude;
  }

  /// True when [point] can attach to the MyMap road graph (edge or vertex)
  /// within [maxDistanceMeters]. A loaded graph is required.
  static bool isAttachableToMyMap(
    LatLng point,
    CustomRouteRepository repo, {
    double maxDistanceMeters = 250.0,
  }) {
    if (!repo.isLoaded) return false;
    final edge = repo.snapToRoute(point, maxSnapDistance: maxDistanceMeters);
    if (edge != null) return true;
    final vertex = repo.graph.nearestVertex(point, maxDistance: maxDistanceMeters);
    return vertex != null;
  }

  /// Classifies a point relative to campus/MyMap for routing policy.
  ///
  /// [onCampus] is the bounds-based campus classification.
  /// [graphCovered] indicates attachable MyMap coverage.
  static RouteCoveragePoint classifyPoint(
    LatLng point,
    CustomRouteRepository repo, {
    double maxDistanceMeters = 250.0,
  }) {
    final onCampus = isInsideCampusBounds(point);
    final graphCovered = isAttachableToMyMap(
      point,
      repo,
      maxDistanceMeters: maxDistanceMeters,
    );
    return RouteCoveragePoint(onCampus: onCampus, graphCovered: graphCovered);
  }

  /// Coarse journey classification from origin/destination coverage.
  static RouteJourneyKind classifyJourney({
    required RouteCoveragePoint origin,
    required RouteCoveragePoint destination,
  }) {
    if (origin.onCampus && destination.onCampus) {
      return RouteJourneyKind.insideCampus;
    }
    if (!origin.onCampus && !destination.onCampus) {
      // Both outside campus bounds; still may involve campus graph only in rare
      // cases, but treat as outside-campus journey by default.
      return RouteJourneyKind.outsideCampus;
    }
    return RouteJourneyKind.crossingBoundary;
  }
}

/// Coverage classification for a single point.
class RouteCoveragePoint {
  final bool onCampus;
  final bool graphCovered;

  const RouteCoveragePoint({
    required this.onCampus,
    required this.graphCovered,
  });
}

/// Coarse journey category for routing policy.
enum RouteJourneyKind { insideCampus, outsideCampus, crossingBoundary }
