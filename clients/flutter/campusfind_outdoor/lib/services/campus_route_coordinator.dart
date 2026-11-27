import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/campus_asset_status.dart';
import '../models/campus_gate.dart';
import '../models/floor_model.dart';
import '../models/navigation_route_model.dart';
import '../models/poi_model.dart';
import '../models/position_fix.dart';
import '../models/route_origin.dart';
import '../models/space_model.dart';
import '../models/user_location.dart';
import '../repositories/cross_building_router.dart';
import '../services/cache_service.dart';
import '../utils/route_coverage.dart';
import 'campus_route_assets.dart';

/// Owns every navigation-route REQUEST against the backend: the
/// POI/building/gate routing, outdoor-only composition, retargeting,
/// request-id fencing/deduplication, and the route store itself (status,
/// active route, error, destination puid).
///
/// OUTDOOR-ONLY: every request resolves to an outdoor walking route (campus
/// road graph / OSRM). No indoor routing service is ever consulted. When the
/// user's GPS fix lies inside a building footprint, the composed route starts
/// at that building's outdoor-accessible entrance
/// (see [CrossBuildingRouter.composeRoute]); it never draws an interior leg.
///
/// Extracted from [SpaceViewModel]. The coordinator holds NO selection or
/// browsing-asset state; selection semantics stay in the view model and are
/// driven here exclusively through the injected [selectSpaceForNavigation] /
/// [selectFloorForNavigation] / [setDestinationPoi] / loader callbacks. All
/// notifications fan out through [notify], wired to the view model's
/// [ChangeNotifier].
class CampusRouteCoordinator {
  CampusRouteCoordinator({
    required CampusRoutingAssets assets,
    required void Function() notify,
    CacheService? cacheService,
    required List<SpaceModel> Function() spaces,
    required List<FloorModel> Function() floors,
    required PoiModel? Function() selectedPoi,
    required UserLocation? Function() currentLocation,
    PositionFix? Function()? currentFix,
    required void Function(PoiModel target) setDestinationPoi,
    required void Function(SpaceModel space) selectSpaceForNavigation,
    required void Function(FloorModel floor) selectFloorForNavigation,
    required Future<void> Function() loadFloors,
  })  : _assets = assets,
        _notify = notify,
        _cacheService = cacheService,
        _spaces = spaces,
        _floors = floors,
        _selectedPoi = selectedPoi,
        _currentLocation = currentLocation,
        _currentFix = currentFix,
        _setDestinationPoi = setDestinationPoi,
        _selectSpaceForNavigation = selectSpaceForNavigation,
        _selectFloorForNavigation = selectFloorForNavigation,
        _loadFloors = loadFloors;

  final CampusRoutingAssets _assets;
  final void Function() _notify;
  final CacheService? _cacheService;
  final List<SpaceModel> Function() _spaces;
  final List<FloorModel> Function() _floors;
  final PoiModel? Function() _selectedPoi;
  final UserLocation? Function() _currentLocation;
  final PositionFix? Function()? _currentFix;
  final void Function(PoiModel target) _setDestinationPoi;
  final void Function(SpaceModel space) _selectSpaceForNavigation;
  final void Function(FloorModel floor) _selectFloorForNavigation;
  final Future<void> Function() _loadFloors;

  // Navigation Route State
  NavigationRouteStatus _navigationRouteStatus = NavigationRouteStatus.idle;
  NavigationRouteModel? _activeNavigationRoute;
  String? _navigationRouteErrorMessage;
  String? _navigationDestinationPuid;
  int _navigationRouteRequestId = 0;
  RouteOriginMode? _lastRouteOriginMode;
  String? _lastRouteOriginIdentity;
  String? _lastRouteDestinationIdentity;


  NavigationRouteStatus get navigationRouteStatus => _navigationRouteStatus;
  NavigationRouteModel? get activeNavigationRoute => _activeNavigationRoute;
  String? get navigationRouteErrorMessage => _navigationRouteErrorMessage;
  String? get navigationDestinationPuid => _navigationDestinationPuid;
  RouteOriginMode? get lastRouteOriginMode => _lastRouteOriginMode;
  String? get lastRouteOriginIdentity => _lastRouteOriginIdentity;
  String? get lastRouteDestinationIdentity => _lastRouteDestinationIdentity;
  bool get isLastRouteManualOrigin =>
      _lastRouteOriginMode == RouteOriginMode.manual;

  /// True when the current ready/renderable route was calculated for the same
  /// origin and destination identities. Used to avoid stale-route reuse after
  /// endpoint changes while allowing safe reuse when nothing changed.
  bool isRouteCurrentFor({
    required String originIdentity,
    required String destinationIdentity,
  }) {
    return hasActiveNavigationRoute &&
        _lastRouteOriginIdentity == originIdentity &&
        _lastRouteDestinationIdentity == destinationIdentity;
  }
  bool get isLoadingNavigationRoute =>
      _navigationRouteStatus == NavigationRouteStatus.loading;
  bool get hasActiveNavigationRoute =>
      _navigationRouteStatus == NavigationRouteStatus.ready &&
      _activeNavigationRoute != null &&
      _activeNavigationRoute!.hasRenderablePath;
  bool get isNavigationRouteUnsupported =>
      _navigationRouteStatus == NavigationRouteStatus.unsupported;

  /// Whether the currently stored route is a navigable-with-warning PARTIAL
  /// route (D6). The model's [RouteModelStatus.partial] is the single source of
  /// truth; this getter only reflects it — it never encodes the warning in the
  /// error field.
  bool get isNavigationRoutePartial =>
      _navigationRouteStatus == NavigationRouteStatus.ready &&
      (_activeNavigationRoute?.isPartial ?? false);

  /// The partial-route warning for the currently stored route, if any (D6).
  /// Distinct from [navigationRouteErrorMessage], which is reserved for
  /// request failures.
  String? get navigationRouteWarning =>
      _activeNavigationRoute?.partialRouteWarning;

  /// Status-field reset only (selection/browsing flows and route teardown).
  void resetRouteState() {
    _navigationRouteStatus = NavigationRouteStatus.idle;
    _activeNavigationRoute = null;
    _navigationRouteErrorMessage = null;
    _navigationDestinationPuid = null;
    _lastRouteOriginMode = null;
    _lastRouteOriginIdentity = null;
    _lastRouteDestinationIdentity = null;
  }

  /// Idempotent teardown of the route store (used by canonical termination
  /// and the browsing clear-route action).
  void clearNavigationRoute() {
    if (_navigationRouteStatus != NavigationRouteStatus.idle ||
        _activeNavigationRoute != null ||
        _navigationRouteErrorMessage != null) {
      _navigationRouteRequestId++;
      resetRouteState();
      _notify();
    }
  }

  /// Session write-through (MASTER PLAN PHASE 2, INV-1/2/6).
  ///
  /// The single route store is replaced atomically for observers: one field
  /// assignment, status ready, error cleared, ONE notification. Browsing
  /// state (radiomap/floorplan/POIs) and destination bookkeeping are never
  /// touched here — during a live session only the navigation controller
  /// calls this.
  void adoptNavigatedRoute(NavigationRouteModel route) {
    debugPrint('[SpaceViewModel] adoptNavigatedRoute (session write-through)');
    _activeNavigationRoute = route;
    _navigationRouteStatus = NavigationRouteStatus.ready;
    _navigationRouteErrorMessage = null;
    _notify();
  }

  /// Clears the navigation route-level error message.
  void clearNavigationRouteError() {
    if (_navigationRouteErrorMessage != null) {
      _navigationRouteErrorMessage = null;
      _notify();
    }
  }

  /// Opens a new route request: bumps the fence, sets loading, and records
  /// the destination. Returns the request id for later freshness checks.
  int startRouteRequest(String? destinationPuid) {
    final requestId = ++_navigationRouteRequestId;
    _navigationRouteStatus = NavigationRouteStatus.loading;
    _navigationRouteErrorMessage = null;
    _navigationDestinationPuid = destinationPuid;
    _notify();
    return requestId;
  }

  /// Whether [requestId] is still the newest route request.
  bool isCurrentRouteRequest(int requestId) =>
      requestId == _navigationRouteRequestId;

  /// Captures the latest valid My Location origin at call time.
  ///
  /// Returns null when no valid (non-stale) location is available. The returned
  /// snapshot is stable and must be reused for the lifetime of an async route
  /// request so destination loading cannot change the origin.
  RouteOrigin? captureMyLocationOrigin() {
    final fix = _currentFix?.call();
    if (fix != null &&
        fix.status != PositionFixStatus.stale &&
        fix.latitude.isFinite &&
        fix.longitude.isFinite) {
      return RouteOrigin(
        point: LatLng(fix.latitude, fix.longitude),
        mode: RouteOriginMode.myLocation,
        capturedAt: fix.timestamp,
        accuracyMeters: fix.accuracy,
        sourceId: 'my_location',
      );
    }

    // Fallback: accepted current location if available (best-effort).
    final loc = _currentLocation();
    if (loc != null) {
      // Treat as usable only when we have a timestamped position; callers that
      // require stricter quality should check fix availability explicitly.
      return RouteOrigin(
        point: loc.latLng,
        mode: RouteOriginMode.myLocation,
        capturedAt: loc.timestamp,
        accuracyMeters: loc.accuracy,
        sourceId: 'my_location',
      );
    }
    return null;
  }

  /// Captures the logical origin for a route request.
  ///
  /// [routeOrigin] takes precedence. If omitted, [originOverride] is treated as
  /// a manual/explicit start coordinate (preserving existing call sites such as
  /// "start from building" directions). If neither is provided, the latest
  /// valid current GPS fix is captured at request time as My Location.
  ///
  /// Returns null and records a user-facing error state when a My Location
  /// request cannot obtain a valid position.
  RouteOrigin? _resolveRequestOrigin({
    RouteOrigin? routeOrigin,
    LatLng? originOverride,
  }) {
    if (routeOrigin != null) {
      // A pre-captured My Location origin is trusted as the stable snapshot for
      // this request; do not replace it. Manual origins are always preserved.
      if (routeOrigin.mode == RouteOriginMode.manual) {
        final p = routeOrigin.point;
        if (!p.latitude.isFinite ||
            !p.longitude.isFinite ||
            p.latitude < -90 ||
            p.latitude > 90 ||
            p.longitude < -180 ||
            p.longitude > 180) {
          _navigationRouteStatus = NavigationRouteStatus.error;
          _navigationRouteErrorMessage =
              'Selected origin has invalid coordinates.';
          _notify();
          return null;
        }
      }
      return routeOrigin;
    }
    if (originOverride != null) {
      final p = originOverride;
      if (!p.latitude.isFinite ||
          !p.longitude.isFinite ||
          p.latitude < -90 ||
          p.latitude > 90 ||
          p.longitude < -180 ||
          p.longitude > 180) {
        _navigationRouteStatus = NavigationRouteStatus.error;
        _navigationRouteErrorMessage =
            'Selected origin has invalid coordinates.';
        _notify();
        return null;
      }
      return RouteOrigin(
        point: originOverride,
        mode: RouteOriginMode.manual,
        capturedAt: DateTime.now(),
      );
    }

    final captured = captureMyLocationOrigin();
    if (captured == null) {
      _navigationRouteStatus = NavigationRouteStatus.error;
      _navigationRouteErrorMessage =
          'Current location is unavailable or invalid. Enable GPS and try again.';
      _notify();
      return null;
    }
    return captured;
  }

  /// Requests an OUTDOOR navigation route from the captured logical origin to
  /// the selected POI.
  ///
  /// The route preserves the logical origin: for My Location this is the
  /// captured GPS fix at request time; for manual origin it is the exact
  /// selected coordinate. When My Location is classified inside a building
  /// footprint, the composed route must include an explicit connector from the
  /// actual GPS position to the resolved outdoor entrance — the GPS origin is
  /// never silently discarded. A clear failure is surfaced when no valid
  /// connected outdoor route exists.
  Future<void> requestRouteToSelectedPoi({
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    final poi = _selectedPoi();
    if (poi == null) {
      _navigationRouteStatus = NavigationRouteStatus.error;
      _navigationRouteErrorMessage = 'Select a POI first.';
      _notify();
      return;
    }

    final int requestId = ++_navigationRouteRequestId;
    _navigationRouteStatus = NavigationRouteStatus.loading;
    _navigationRouteErrorMessage = null;
    _navigationDestinationPuid = poi.puid;
    _notify();

    final resolvedOrigin = _resolveRequestOrigin(
      routeOrigin: routeOrigin,
      originOverride: originOverride,
    );
    if (resolvedOrigin == null) return;
    _lastRouteOriginMode = resolvedOrigin.mode;
    _lastRouteOriginIdentity = resolvedOrigin.identityKey;
    _lastRouteDestinationIdentity = 'poi:${poi.puid}';

    // Save to recent waypoints
    _cacheService?.addRecentWaypoint(poi.puid);

    final targetSpace = _spaces().where((s) => s.buid == poi.buid).firstOrNull;

    if (targetSpace != null) {
      debugPrint(
        '[CampusRouteCoordinator] POI outdoor route: '
        '${poi.name} in ${targetSpace.name} '
        '(origin=${resolvedOrigin.mode.name})',
      );
      try {
        final route = await _assets.crossBuildingRouter.composeRoute(
          userLocation: resolvedOrigin.point,
          originMode: resolvedOrigin.mode,
          targetSpace: targetSpace,
          allBuildings: _spaces(),
        );
        if (requestId != _navigationRouteRequestId ||
            _selectedPoi()?.puid != poi.puid) {
          return;
        }
        _adoptComposedRoute(route);
        return;
      } on OutdoorRouteException catch (e) {
        if (requestId != _navigationRouteRequestId) return;
        _navigationRouteStatus = NavigationRouteStatus.error;
        _activeNavigationRoute = null;
        _navigationRouteErrorMessage = e.message;
        _notify();
        return;
      } catch (e) {
        if (requestId != _navigationRouteRequestId) return;
        debugPrint(
          '[CampusRouteCoordinator] outdoor compose failed — direct outdoor path: $e',
        );
        // Fall through to the direct outdoor planner cascade.
      }
    }

    if (requestId != _navigationRouteRequestId) return;
    final route = await _buildDirectOutdoorRoute(
      from: resolvedOrigin,
      to: poi.latLng,
      destinationIsGate: false,
    );
    if (requestId != _navigationRouteRequestId ||
        _selectedPoi()?.puid != poi.puid) {
      return;
    }
    _adoptComposedRoute(route);
  }

  /// Requests an OUTDOOR route to [targetSpace] from the captured logical
  /// origin (My Location snapshot or manual selected coordinate).
  ///
  /// The route preserves the logical origin. When My Location is inside a
  /// building footprint, the composed route includes an explicit connector from
  /// the actual GPS position to the resolved outdoor entrance. A clear failure
  /// is surfaced when no valid connected outdoor route exists.
  Future<void> requestRouteToBuilding(
    SpaceModel targetSpace, {
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    final int requestId = ++_navigationRouteRequestId;
    _navigationRouteStatus = NavigationRouteStatus.loading;
    _navigationRouteErrorMessage = null;
    _navigationDestinationPuid = null;
    _notify();

    final resolvedOrigin = _resolveRequestOrigin(
      routeOrigin: routeOrigin,
      originOverride: originOverride,
    );
    if (resolvedOrigin == null) return;
    _lastRouteOriginMode = resolvedOrigin.mode;
    _lastRouteOriginIdentity = resolvedOrigin.identityKey;
    _lastRouteDestinationIdentity = 'space:${targetSpace.buid}';

    debugPrint(
      '[CampusRouteCoordinator] requestRouteToBuilding: ${targetSpace.name} '
      '(buid: ${targetSpace.buid}, origin=${resolvedOrigin.mode.name} '
      '${resolvedOrigin.point.latitude},${resolvedOrigin.point.longitude})',
    );

    try {
      final route = await _assets.crossBuildingRouter.composeRoute(
        userLocation: resolvedOrigin.point,
        originMode: resolvedOrigin.mode,
        targetSpace: targetSpace,
        allBuildings: _spaces(),
      );
      if (requestId != _navigationRouteRequestId) return;
      _adoptComposedRoute(route);
      return;
    } on OutdoorRouteException catch (e) {
      if (requestId != _navigationRouteRequestId) return;
      _navigationRouteStatus = NavigationRouteStatus.error;
      _activeNavigationRoute = null;
      _navigationRouteErrorMessage = e.message;
      _notify();
      return;
    } catch (e) {
      if (requestId != _navigationRouteRequestId) return;
      debugPrint(
        '[CampusRouteCoordinator] requestRouteToBuilding compose failed — '
        'direct outdoor path: $e',
      );
      // Fall through to the direct outdoor planner cascade.
    }

    if (requestId != _navigationRouteRequestId) return;
    final route = await _buildDirectOutdoorRoute(
      from: resolvedOrigin,
      to: targetSpace.latLng,
      destinationIsGate: false,
    );
    if (requestId != _navigationRouteRequestId) return;
    _adoptComposedRoute(route);
  }

  /// Routes the user to a campus gate, using the gate's EXACT coordinates
  /// (from `university gates.kmz`) as the destination.
  ///
  /// A gate is an outdoor, campus-scoped destination — no building/floor/POI
  /// layer is involved. The route starts from the captured valid My Location
  /// fix (or a manual origin if ever provided by callers). The selected [gate]
  /// is the destination and is deliberately NOT passed as a `gateEntry` to
  /// force a preferred entry gate as an intermediate point.
  Future<bool> requestRouteToGate(
    CampusGate gate, {
    LatLng? originOverride,
    RouteOrigin? routeOrigin,
  }) async {
    final int requestId = ++_navigationRouteRequestId;
    _navigationRouteStatus = NavigationRouteStatus.loading;
    _navigationRouteErrorMessage = null;
    _navigationDestinationPuid = null;
    _notify();

    final resolvedOrigin = _resolveRequestOrigin(
      routeOrigin: routeOrigin,
      originOverride: originOverride,
    );
    if (resolvedOrigin == null) return false;
    _lastRouteOriginMode = resolvedOrigin.mode;
    _lastRouteOriginIdentity = resolvedOrigin.identityKey;
    _lastRouteDestinationIdentity = 'gate:${gate.id}';

    final destLatLng = LatLng(gate.latitude, gate.longitude);
    final fromLatLng = resolvedOrigin.point;

    debugPrint(
      '[CampusRouteCoordinator] requestRouteToGate: ${gate.id} '
      '(destination: ${gate.latitude},${gate.longitude}, '
      'origin=${resolvedOrigin.mode.name} '
      '${fromLatLng.latitude},${fromLatLng.longitude})',
    );

    final route = await _buildDirectOutdoorRoute(
      from: resolvedOrigin,
      to: destLatLng,
      destinationIsGate: true,
    );
    if (requestId != _navigationRouteRequestId) return false;

    _adoptComposedRoute(route);
    if (_navigationRouteStatus != NavigationRouteStatus.ready) {
      debugPrint('[CampusRouteCoordinator] requestRouteToGate: unavailable');
      return false;
    }

    debugPrint(
      '[CampusRouteCoordinator] requestRouteToGate: '
      '${_activeNavigationRoute?.points.length ?? 0} points '
      '(${_activeNavigationRoute?.provenance.name})',
    );
    return _activeNavigationRoute?.hasRenderablePath ?? false;
  }

  /// Retarget support (MASTER PLAN PHASE 4).
  ///
  /// Selects the destination context exclusively through navigation-safe
  /// variants (never resetting navigation fields), then runs the initial
  /// route request — reusing its request-id machinery unchanged. Returns
  /// true when a renderable route for [target] is in the store afterwards.
  Future<bool> requestRouteForRetarget(PoiModel target) async {
    // Manual-origin routes are previews only; never retarget into GPS nav.
    if (_lastRouteOriginMode == RouteOriginMode.manual) {
      debugPrint(
        '[SpaceViewModel] retarget blocked: manual-origin preview cannot '
        'enter real GPS retargeting',
      );
      return false;
    }
    final building = _spaces().where((s) => s.buid == target.buid).firstOrNull;
    if (building == null) {
      debugPrint(
        '[SpaceViewModel] retarget: building ${target.buid} not loaded',
      );
      return false;
    }
    _selectSpaceForNavigation(building);
    await _loadFloors();
    final floors = _floors();
    final floor =
        floors.where((f) => f.floorNumber == target.floorNumber).firstOrNull ??
        floors.where((f) => f.floorNumber == '0').firstOrNull ??
        (floors.isEmpty
            ? null
            : floors.reduce(
                (a, b) => a.numericFloor <= b.numericFloor ? a : b,
              ));
    if (floor != null) {
      _selectFloorForNavigation(floor);
    }
    // Selecting the new target POI must not trip the legacy reset even when
    // idle-guard logic changes later; the session liveness guard already
    // covers it, this is belt-and-braces for the retarget window.
    _setDestinationPoi(target);

    await requestRouteToSelectedPoi();
    final ok =
        _navigationRouteStatus == NavigationRouteStatus.ready &&
        _activeNavigationRoute != null &&
        _activeNavigationRoute!.hasRenderablePath;
    debugPrint(
      '[SpaceViewModel] requestRouteForRetarget(${target.puid}) '
      '-> ${ok ? "ready" : "failed"}',
    );
    return ok;
  }

  /// Stores a freshly composed route, or records a truthful unavailable/error
  /// state when no valid connected route can be produced.
  void _adoptComposedRoute(NavigationRouteModel route) {
    final unusable = !route.hasRenderablePath ||
        route.status == RouteModelStatus.error ||
        route.provenance == RouteProvenance.unavailable;
    if (unusable) {
      _navigationRouteStatus = NavigationRouteStatus.unsupported;
      _activeNavigationRoute = null;
      _navigationRouteErrorMessage =
          route.diagnostic ??
          route.partialRouteWarning ??
          'No valid connected route could be found to the destination.';
      _notify();
      return;
    }

    // A "partial" route is only acceptable when it represents a valid connected
    // road route with an explicit limitation/warning (never a fabricated or
    // disconnected straight-line approximation presented as a road route).
    _navigationRouteStatus = NavigationRouteStatus.ready;
    _activeNavigationRoute = route;
    _navigationRouteErrorMessage = null;
    _notify();
  }

  /// Builds a direct outdoor route from the preserved outdoor cascade with
  /// policy-aware source selection and provenance.
  ///
  /// - Inside campus: prefer MyMap graph coverage/connections.
  /// - Outside campus: allow external road routing.
  /// - Crossing boundary: allow hybrid routing only when a valid connection
  ///   between networks exists.
  ///
  /// Never fabricates a straight-line road route. Returns an unavailable route
  /// model with diagnostics when no valid connected route can be constructed.
  Future<NavigationRouteModel> _buildDirectOutdoorRoute({
    required RouteOrigin from,
    required LatLng to,
    required bool destinationIsGate,
  }) async {
    final fromPoint = from.point;
    final repo = _assets.customRouteRepository;
    final originCov = RouteCoverage.classifyPoint(fromPoint, repo);
    final destCov = RouteCoverage.classifyPoint(to, repo);
    final journey = RouteCoverage.classifyJourney(
      origin: originCov,
      destination: destCov,
    );

    // Delegate to planner/cascade which must return a validated path+provenance
    // result (no straight-line fabrication). Gate destinations must not force a
    // preferred gate as an intermediate entry point.
    final planned = await _assets.outdoorRoutePlanner.resolveOutdoorPathDetailed(
      from: fromPoint,
      to: to,
      gateEntry: destinationIsGate ? null : _assets.preferredGate(),
      originCoverage: originCov,
      destinationCoverage: destCov,
      journey: journey,
    );

    if (planned.isUnavailable || planned.points.length < 2) {
      return NavigationRouteModel.hybrid(
        outdoorPoints: const [],
        indoorRoute: null,
        status: RouteModelStatus.error,
        provenance: RouteProvenance.unavailable,
        diagnostic: planned.diagnostic ??
            'No valid connected route could be found (${journey.name}).',
      );
    }

    return NavigationRouteModel.hybrid(
      outdoorPoints: [
        for (final pt in planned.points)
          NavigationRoutePoint.outdoor(
            latitude: pt.latitude,
            longitude: pt.longitude,
          ),
      ],
      indoorRoute: null,
      status: planned.partial
          ? RouteModelStatus.partial
          : RouteModelStatus.ready,
      partialRouteWarning: planned.warning,
      provenance: planned.provenance,
      diagnostic: planned.diagnostic,
    );
  }
}
