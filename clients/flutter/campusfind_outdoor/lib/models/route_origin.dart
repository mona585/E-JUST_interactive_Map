import 'package:google_maps_flutter/google_maps_flutter.dart';

/// How the user specified the routing origin for a request.
enum RouteOriginMode {
  /// The latest valid GPS fix captured at request time.
  myLocation,

  /// An explicitly selected building/POI/point chosen by the user.
  manual,
}

/// Immutable origin snapshot captured for a single route request.
///
/// For [RouteOriginMode.myLocation] the point must come from a valid GPS fix
/// captured at the moment the request is initiated and must remain stable for
/// the lifetime of that asynchronous route calculation. For
/// [RouteOriginMode.manual] the point is the exact user-selected coordinate and
/// must never be replaced by GPS.
class RouteOrigin {
  final LatLng point;
  final RouteOriginMode mode;
  final DateTime capturedAt;
  final double? accuracyMeters;

  /// Stable identity for route-reuse comparisons. For manual origins this
  /// should identify the selected entity (e.g. `space:<buid>`, `poi:<puid>`).
  /// For My Location it should be `my_location`.
  final String? sourceId;

  const RouteOrigin({
    required this.point,
    required this.mode,
    required this.capturedAt,
    this.accuracyMeters,
    this.sourceId,
  });

  bool get isMyLocation => mode == RouteOriginMode.myLocation;
  bool get isManual => mode == RouteOriginMode.manual;

  String get identityKey =>
      sourceId ??
      (mode == RouteOriginMode.myLocation
          ? 'my_location'
          : 'manual:${point.latitude},${point.longitude}');

  @override
  String toString() =>
      'RouteOrigin(${mode.name}, ${point.latitude}, ${point.longitude}, $identityKey)';
}
