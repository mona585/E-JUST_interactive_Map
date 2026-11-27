import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Immutable progress of the user along the active [NavigationRouteModel].
///
/// This is separate from [RouteProgress], which tracks progress on custom
/// KMZ routes. This model tracks progress along the primary navigation route
/// so the UI can render only the remaining geometry.
class NavigationRouteProgress {
  /// Session identity that produced this progress. Progress must never be
  /// applied to a different session.
  final String sessionId;

  /// Route revision that produced this progress. Progress must never be
  /// applied to a different route revision.
  final int routeRevision;

  /// Index of the route segment containing the matched point, in
  /// [NavigationRouteModel.segments] order. For legacy non-segmented routes,
  /// this is 0.
  final int segmentIndex;

  /// Index of the point within the matched segment's [RouteSegment.points].
  final int pointIndex;

  /// Parametric position along the current edge [pointIndex, pointIndex+1],
  /// clamped to [0.0, 1.0].
  final double segmentProgress;

  /// User position projected onto the route.
  final LatLng snappedPosition;

  /// Perpendicular distance from the raw/accepted GPS fix to [snappedPosition].
  final double distanceFromRouteMeters;

  /// Cumulative distance traveled along the full route from its start.
  final double distanceTraveledMeters;

  /// Total route length in meters.
  final double totalRouteLengthMeters;

  /// Whether the retained progress is valid for display/trimming. This may
  /// remain true when the current GPS fix is temporarily off-route, so the
  /// traveled route does not snap back; it must not be used as a reroute signal.
  final bool isOnRoute;

  /// Whether the current GPS match itself is on-route. This can be false while
  /// [isOnRoute] remains true for a retained last-valid progress point.
  final bool currentMatchIsOnRoute;

  /// Time the progress was computed.
  final DateTime timestamp;

  const NavigationRouteProgress({
    required this.sessionId,
    required this.routeRevision,
    required this.segmentIndex,
    required this.pointIndex,
    required this.segmentProgress,
    required this.snappedPosition,
    required this.distanceFromRouteMeters,
    required this.distanceTraveledMeters,
    required this.totalRouteLengthMeters,
    required this.isOnRoute,
    bool? currentMatchIsOnRoute,
    required this.timestamp,
  }) : currentMatchIsOnRoute = currentMatchIsOnRoute ?? isOnRoute;

  double get remainingDistanceMeters =>
      (totalRouteLengthMeters - distanceTraveledMeters).clamp(
        0.0,
        totalRouteLengthMeters,
      );

  double get progressFraction => totalRouteLengthMeters > 0
      ? (distanceTraveledMeters / totalRouteLengthMeters).clamp(0.0, 1.0)
      : 0.0;

  NavigationRouteProgress copyWith({
    String? sessionId,
    int? routeRevision,
    int? segmentIndex,
    int? pointIndex,
    double? segmentProgress,
    LatLng? snappedPosition,
    double? distanceFromRouteMeters,
    double? distanceTraveledMeters,
    double? totalRouteLengthMeters,
    bool? isOnRoute,
    bool? currentMatchIsOnRoute,
    DateTime? timestamp,
  }) {
    return NavigationRouteProgress(
      sessionId: sessionId ?? this.sessionId,
      routeRevision: routeRevision ?? this.routeRevision,
      segmentIndex: segmentIndex ?? this.segmentIndex,
      pointIndex: pointIndex ?? this.pointIndex,
      segmentProgress: segmentProgress ?? this.segmentProgress,
      snappedPosition: snappedPosition ?? this.snappedPosition,
      distanceFromRouteMeters:
          distanceFromRouteMeters ?? this.distanceFromRouteMeters,
      distanceTraveledMeters:
          distanceTraveledMeters ?? this.distanceTraveledMeters,
      totalRouteLengthMeters:
          totalRouteLengthMeters ?? this.totalRouteLengthMeters,
      isOnRoute: isOnRoute ?? this.isOnRoute,
      currentMatchIsOnRoute:
          currentMatchIsOnRoute ?? this.currentMatchIsOnRoute,
      timestamp: timestamp ?? this.timestamp,
    );
  }
}
