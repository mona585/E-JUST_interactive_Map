import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/campus_gate.dart';
import '../models/poi_model.dart';
import '../models/route_origin.dart';
import '../models/space_model.dart';
import '../viewmodels/space_view_model.dart';

/// A selectable trip endpoint for the From/To search bar
/// (UI/UX REDESIGN PHASE 2).
class TripEndpoint {
  const TripEndpoint.myLocation()
    : poi = null,
      space = null,
      isMyLocation = true;

  const TripEndpoint.poi(PoiModel this.poi)
    : space = null,
      isMyLocation = false;

  const TripEndpoint.space(SpaceModel this.space)
    : poi = null,
      isMyLocation = false;

  final PoiModel? poi;
  final SpaceModel? space;
  final bool isMyLocation;

  bool get isPoi => poi != null;
  bool get isSpace => space != null;

  String get label =>
      isMyLocation ? 'My Location' : (poi?.name ?? space?.name ?? '');

  bool isSameAs(TripEndpoint other) {
    if (isMyLocation && other.isMyLocation) return true;
    if (space != null && other.space != null) {
      return space!.buid == other.space!.buid;
    }
    if (poi != null && other.poi != null) return poi!.puid == other.poi!.puid;
    return false;
  }

  bool isSameSpace(SpaceModel other) => space?.buid == other.buid;

  bool isSamePoi(PoiModel other) => poi?.puid == other.puid;

  bool isSameGate(CampusGate other) {
    final p = _point();
    if (p == null) return false;
    // Gates are not represented as TripEndpoint types today; compare by
    // canonical gate identity when a manual point was selected at the same gate
    // coordinates is not enough. This helper is used for direct gate actions.
    return p.latitude == other.latitude && p.longitude == other.longitude;
  }

  ({double latitude, double longitude})? _point() {
    if (space != null) {
      return (latitude: space!.latitude, longitude: space!.longitude);
    }
    if (poi != null) {
      return (latitude: poi!.latitude, longitude: poi!.longitude);
    }
    return null;
  }

  String? get manualSourceId {
    if (space != null) return 'space:${space!.buid}';
    if (poi != null) return 'poi:${poi!.puid}';
    return null;
  }

  /// Resolves a manual origin to a validated [RouteOrigin].
  ///
  /// Returns `(origin: null, invalid: false)` for My Location so callers can
  /// preserve existing GPS capture behavior. Returns `invalid: true` when a
  /// manual endpoint has missing/unusable coordinates and emits [notice].
  ({RouteOrigin? origin, bool invalid}) resolveManualRouteOrigin({
    void Function(String message)? notice,
  }) {
    if (isMyLocation) return (origin: null, invalid: false);
    final p = _point();
    if (p == null ||
        !p.latitude.isFinite ||
        !p.longitude.isFinite ||
        p.latitude < -90 ||
        p.latitude > 90 ||
        p.longitude < -180 ||
        p.longitude > 180) {
      notice?.call('Selected origin has invalid coordinates.');
      return (origin: null, invalid: true);
    }
    return (
      origin: RouteOrigin(
        point: LatLng(p.latitude, p.longitude),
        mode: RouteOriginMode.manual,
        capturedAt: DateTime.now(),
        sourceId: manualSourceId,
      ),
      invalid: false,
    );
  }
}

/// The chosen origin. Defaults to My Location (spec: "From defaults to My
/// Location"). The user may instead pick a whole building as a custom start
/// point; its verified coordinates are then used as the actual outdoor routing
/// origin. Switching back to My Location restores the current-location origin.
final directionOriginProvider = StateProvider<TripEndpoint>(
  (ref) => const TripEndpoint.myLocation(),
);

/// The chosen destination (`To`). Null until the user picks a result.
final directionDestinationProvider = StateProvider<TripEndpoint?>(
  (ref) => null,
);

bool _sameEndpoint(TripEndpoint a, TripEndpoint b) => a.isSameAs(b);

/// Executes the Directions action using ONLY existing routing features.
///
/// Deliberately takes plain collaborators (not BuildContext) so callers can
/// pop the search overlay before awaiting network work.
///
/// Origin may be My Location (default), a manually selected building, or a
/// supported POI. Manual origins are passed as [RouteOriginMode.manual] and
/// must never be replaced by GPS. My Location captures a stable GPS snapshot at
/// request time.
Future<void> executeDirections({
  required SpaceViewModel spaceProvider,
  required TripEndpoint origin,
  required TripEndpoint destination,
  void Function(String message)? notice,
}) async {
  if (_sameEndpoint(origin, destination)) {
    notice?.call('Origin and destination are the same location.');
    return;
  }

  // Capture the logical origin at request time and keep it stable across any
  // asynchronous destination loading. Manual origin uses the exact selected
  // entity coordinate and is never replaced by GPS. My Location captures the
  // latest valid GPS fix snapshot now.
  final resolvedManual = origin.resolveManualRouteOrigin(notice: notice);
  if (resolvedManual.invalid) return;
  RouteOrigin? routeOrigin = resolvedManual.origin;
  if (routeOrigin == null) {
    routeOrigin = spaceProvider.captureMyLocationOrigin();
    if (routeOrigin == null) {
      notice?.call(
        'Current location is unavailable or invalid. Enable GPS and try again.',
      );
      return;
    }
  }

  // ── Destination is a whole building ──
  if (destination.space != null) {
    await spaceProvider.requestRouteToBuilding(
      destination.space!,
      routeOrigin: routeOrigin,
    );
    return;
  }

  // ── Destination is a POI ──
  final dest = destination.poi;
  if (dest == null) {
    notice?.call('Select a destination first.');
    return;
  }
  await spaceProvider.navigateToPoi(dest);
  await spaceProvider.requestRouteToSelectedPoi(
    routeOrigin: routeOrigin,
  );
}
