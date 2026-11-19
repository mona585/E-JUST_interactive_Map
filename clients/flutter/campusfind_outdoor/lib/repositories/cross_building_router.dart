import 'dart:math' show cos, sin, atan2, pi;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../utils/building_containment.dart';
import '../models/campus_gate.dart';
import '../models/floor_model.dart';
import '../models/navigation_route_model.dart';
import '../models/poi_model.dart';
import '../models/route_origin.dart';
import '../models/route_segment.dart';
import '../models/space_model.dart';
import '../utils/poi_classification.dart';
import '../utils/route_coverage.dart';
import 'campus_gate_repository.dart';
import 'custom_route_repository.dart';
import 'navigation_repository.dart';
import '../services/outdoor_route_planner.dart';

/// Orchestrates OUTDOOR-ONLY route composition.
///
/// Regardless of where the user (or the destination) sits relative to building
/// footprints, this class produces a single journey: an outdoor walking leg
/// (campus reverse-geocode graph / OSRM / campus road graph) that terminates at
/// the destination building's outdoor-accessible entrance.
/// ```
/// Origin (GPS, or origin building entrance) → [Outdoor Walking Route] →
/// Destination Building Entrance
/// ```
///
/// No indoor leg is ever produced. When the user's position is classified
/// inside a building footprint, the route starts at that building's nearest
/// outdoor-accessible entrance (see [composeRoute]); the interior portion is
/// never routed. Callers surface an [OutdoorRouteException] when no honest
/// outdoor route is possible.
///
/// The outdoor leg optionally honors a configured campus gate: when a
/// preferred [CampusGate] is available, the public-road (OSRM) portion ends
/// at that gate and the campus road graph carries the user to the
/// destination. The gate coordinates always come from [CampusGateRepository]
/// configuration — never from hardcoded values in this class.
class CrossBuildingRouter {
  /// Loads the [FloorModel]s (with server-real geographic bounds) for a
  /// building. Used by building-containment detection to decide which
  /// building the user is physically inside.
  final Future<List<FloorModel>> Function(String buid) loadFloorsForBuilding;

  /// Loads POIs for a building's floor.
  final Future<List<PoiModel>> Function(String buid, String floorNumber) loadPois;

  /// Loads all floors for a building.
  final Future<List<String>> Function(String buid) loadFloorNumbers;

  /// Custom route repository for outdoor walking paths (KMZ routes).
  final CustomRouteRepository? customRouteRepository;

  /// Campus gate data source + policy. When available and a preferred gate
  /// resolves, the outdoor OSRM leg is directed to that gate.
  final CampusGateRepository? campusGateRepository;

  /// Route acquisition (indoor + outdoor OSRM) behind an abstraction so this
  /// orchestrator never touches the API client directly.
  final NavigationRepository navigationRepository;

  /// Central outdoor path resolver/policy engine (preferred when available).
  final OutdoorRoutePlanner? outdoorRoutePlanner;

  CrossBuildingRouter({
    required this.loadFloorsForBuilding,
    required this.loadPois,
    required this.loadFloorNumbers,
    required this.navigationRepository,
    this.customRouteRepository,
    this.campusGateRepository,
    this.outdoorRoutePlanner,
  });

  /// Composes an OUTDOOR route from [userLocation] to [targetSpace].
  ///
  /// The logical origin is always preserved:
  /// - [RouteOriginMode.manual]: [userLocation] is the exact selected
  ///   coordinate and is never replaced by GPS or by a building entrance.
  /// - [RouteOriginMode.myLocation]: [userLocation] is the captured GPS fix at
  ///   request time. If it is classified inside a building footprint, the route
  ///   includes an explicit connector segment from that GPS position to the
  ///   resolved outdoor-accessible entrance, and outdoor routing proceeds from
  ///   the entrance. The GPS origin is never silently discarded.
  ///
  /// The outdoor leg follows the MyMap/custom road graph wherever a valid
  /// connected path exists. External road routing may be used for appropriate
  /// outside-campus/uncovered sections or hybrid boundary crossings only when a
  /// valid connection is established. Disconnected or fabricated straight-line
  /// road approximations are rejected.
  Future<NavigationRouteModel> composeRoute({
    required LatLng userLocation,
    required SpaceModel targetSpace,
    required List<SpaceModel> allBuildings,
    RouteOriginMode originMode = RouteOriginMode.myLocation,
  }) async {
    final logicalOrigin = userLocation;
    SpaceModel? userBuilding;
    PoiModel? originEntrance;

    // Detect building containment for My Location only. Manual origins must
    // remain the exact selected coordinate (never relocated to an entrance).
    if (originMode == RouteOriginMode.myLocation) {
      userBuilding = await _findBuildingAtLocation(
        logicalOrigin,
        allBuildings,
      );
    }

    LatLng outdoorStart = logicalOrigin;
    RouteSegment? originConnector;

    if (originMode == RouteOriginMode.myLocation && userBuilding != null) {
      originEntrance = await _selectExitPoi(userBuilding, logicalOrigin);
      if (originEntrance == null) {
        throw OutdoorRouteException(
          'Cannot build an outdoor route from inside ${userBuilding.name}: '
          'no outdoor-accessible entrance is available for a valid exit '
          'connection.',
        );
      }
      debugPrint(
        '[CrossBuildingRouter] Origin inside ${userBuilding.name}; '
        'explicit connector to entrance ${originEntrance.name}',
      );
      outdoorStart = originEntrance.latLng;
      if (logicalOrigin.latitude != outdoorStart.latitude ||
          logicalOrigin.longitude != outdoorStart.longitude) {
        // Explicit connector from the preserved GPS origin to the outdoor
        // entrance. Represented as outdoor geometry (not indoor routing).
        originConnector = RouteSegment.outdoor(
          points: [logicalOrigin, outdoorStart],
          buildingId: userBuilding.buid,
          instruction:
              'Proceed from your current location to ${originEntrance.name}',
        );
      }
    }

    // ── Destination entrance resolution ──
    final entranceResult = await _selectEntrancePoi(
      exitPoint: outdoorStart,
      targetSpace: targetSpace,
    );
    final entrancePoi = entranceResult.poi;

    final bool sameBuilding =
        userBuilding != null && userBuilding.buid == targetSpace.buid;
    if (sameBuilding) {
      if (entrancePoi == null) {
        throw OutdoorRouteException(
          'No outdoor entrance is available for ${targetSpace.name}. '
          'Cannot create a valid connected route to the building entrance.',
        );
      }
      // If already effectively at the destination entrance, a valid route is
      // just the explicit connector from the actual GPS origin to that entrance.
      if (originEntrance != null &&
          originEntrance.puid == entrancePoi.puid &&
          originConnector != null) {
        return NavigationRouteModel.fromSegments(
          segments: [originConnector],
          status: RouteModelStatus.ready,
          provenance: RouteProvenance.myMap,
          diagnostic: 'Explicit connector to building entrance.',
        );
      }
      if (originEntrance != null && originEntrance.puid == entrancePoi.puid) {
        throw OutdoorRouteException(
          'You are already at the ${targetSpace.name} entrance. '
          'Outdoor navigation ends at the building entrance.',
        );
      }
    }

    final entrancePoint = entrancePoi?.latLng ?? targetSpace.latLng;

    debugPrint(
      '[CrossBuildingRouter] Entrance: ${entrancePoi?.name ?? "centroid fallback"} '
      '(score: ${entranceResult.score.toStringAsFixed(1)})',
    );

    final diagnostics = <String>[];

    // ── Outdoor leg ──
    RouteSegment? outdoorSegment;
    RouteProvenance outdoorProvenance = RouteProvenance.myMap;

    final planner = outdoorRoutePlanner;
    final customRepo = customRouteRepository;
    if (planner != null && customRepo != null) {
      final fromCov = RouteCoverage.classifyPoint(outdoorStart, customRepo);
      final toCov = RouteCoverage.classifyPoint(entrancePoint, customRepo);
      final planned = await planner.resolveOutdoorPathDetailed(
        from: outdoorStart,
        to: entrancePoint,
        gateEntry: campusGateRepository?.preferredGate(),
        originCoverage: fromCov,
        destinationCoverage: toCov,
        journey: RouteCoverage.classifyJourney(
          origin: fromCov,
          destination: toCov,
        ),
      );
      if (planned.isUnavailable || planned.points.length < 2) {
        throw OutdoorRouteException(
          planned.diagnostic ??
              'No valid connected outdoor route could be generated.',
        );
      }
      outdoorSegment = RouteSegment.outdoor(
        points: planned.points,
        buildingId: targetSpace.buid,
        instruction: planned.provenance == RouteProvenance.external
            ? 'Walk to destination building (external route)'
            : planned.provenance == RouteProvenance.mixed
                ? 'Walk to destination building (campus connection)'
                : 'Walk to destination building (campus route)',
        distance: _computePathDistance(planned.points),
      );
      outdoorProvenance = planned.provenance;
      if (planned.diagnostic != null && planned.diagnostic!.isNotEmpty) {
        diagnostics.add(planned.diagnostic!);
      }
    } else {
      final warnings = <String>[];
      final legacy = await _generateOutdoorSegment(
        exitPoint: outdoorStart,
        entrancePoint: entrancePoint,
        targetBuid: targetSpace.buid,
        warnings: warnings,
        diagnostics: diagnostics,
      );
      outdoorSegment = legacy?.segment;
      if (outdoorSegment == null || outdoorSegment.isEmpty) {
        throw OutdoorRouteException(
          diagnostics.isNotEmpty
              ? diagnostics.join('; ')
              : (legacy?.diagnostic ??
                  'No valid connected outdoor route could be generated.'),
        );
      }
      // Policy: straight-line/disconnected approximations are not valid road routes.
      if (outdoorSegment.isIncomplete) {
        throw OutdoorRouteException(
          warnings.isNotEmpty
              ? warnings.join('; ')
              : 'No valid connected outdoor route could be generated.',
        );
      }
      outdoorProvenance = legacy?.provenance ?? RouteProvenance.external;
      if (legacy?.diagnostic != null && legacy!.diagnostic!.isNotEmpty) {
        diagnostics.add(legacy.diagnostic!);
      }
    }

    final segments = <RouteSegment>[
      ?originConnector,
      outdoorSegment,
    ];

    // Preserve actual road-route provenance; an explicit origin connector does
    // not turn a MyMap road leg into a different source.
    final RouteProvenance provenance;
    if (originConnector != null && outdoorProvenance == RouteProvenance.myMap) {
      provenance = RouteProvenance.myMapHybrid;
    } else if (originConnector != null &&
        outdoorProvenance == RouteProvenance.myMapHybrid) {
      provenance = RouteProvenance.myMapHybrid;
    } else {
      provenance = outdoorProvenance;
    }

    return NavigationRouteModel.fromSegments(
      segments: segments,
      status: RouteModelStatus.ready,
      provenance: provenance,
      diagnostic: diagnostics.isNotEmpty ? diagnostics.join('; ') : null,
    );
  }

  // ──────────────────────────────────────────────────────────────
  // Step 1: Building detection
  // ──────────────────────────────────────────────────────────────

  /// Finds the building containing [position] using the canonical
  /// [BuildingContainment] service over each building's server-real floor
  /// bounds.
  ///
  /// Collects every building whose real floor bounds contain [position], then
  /// resolves deterministically: the containing building with the STRICTEST
  /// (smallest) matched floor rectangle wins, with a stable buid tie-break.
  /// Never falls back to centroid/distance heuristics. Buildings with no
  /// reliable geometry are never reported as containing the point.
  Future<SpaceModel?> _findBuildingAtLocation(
    LatLng position,
    List<SpaceModel> buildings,
  ) async {
    SpaceModel? result;
    double? bestSpan;
    String? bestBuid;

    for (final building in buildings) {
      final floors = await loadFloorsForBuilding(building.buid);
      final containment = BuildingContainment.classify(position, floors);
      if (!containment.isInside || containment.containingFloor == null) {
        continue;
      }
      final span = BuildingContainment.approxSpanMeters(
        containment.containingFloor!,
      );
      final better = result == null ||
          span < bestSpan! ||
          (span == bestSpan && building.buid.compareTo(bestBuid!) < 0);
      if (better) {
        result = building;
        bestSpan = span;
        bestBuid = building.buid;
      }
    }

    return result;
  }

  /// Public seam over [_findBuildingAtLocation] used by callers that need the
  /// canonical building-containment answer without composing a full route.
  /// Deterministic and network-free (relies on the injected floor data).
  Future<SpaceModel?> detectUserBuilding(
    LatLng position,
    List<SpaceModel> buildings,
  ) {
    return _findBuildingAtLocation(position, buildings);
  }

  // ──────────────────────────────────────────────────────────────
  // Step 2: Origin entrance selection
  // ──────────────────────────────────────────────────────────────

  /// Selects the outdoor-accessible entrance that anchors the route origin
  /// when the user is classified inside [userBuilding].
  ///
  /// Returns the entrance/door POI closest to the user's CURRENT position (so
  /// the produced outdoor origin is the nearest way out), or `null` when the
  /// building exposes no usable entrance.
  Future<PoiModel?> _selectExitPoi(
    SpaceModel userBuilding,
    LatLng userLocation,
  ) async {
    final floorNumbers = await loadFloorNumbers(userBuilding.buid);
    if (floorNumbers.isEmpty) return null;

    final allPois = <PoiModel>[];
    for (final floor in floorNumbers) {
      final pois = await loadPois(userBuilding.buid, floor);
      allPois.addAll(pois);
    }

    // ONLY use entrance/door POIs — never elevators, stairs, or connectors
    final entrances = PoiClassification.getBuildingEntrances(
      allPois,
      userBuilding.buid,
    ).where((p) =>
        PoiClassification.isEntrance(p) || PoiClassification.isDoor(p),
    ).toList();

    // Prefer ground floor exits
    final groundFloor = entrances.where(
      (p) => p.floorNumber == '0' || p.floorNumber == 'G',
    );

    final candidates =
        groundFloor.isNotEmpty ? groundFloor.toList() : entrances;

    if (candidates.isEmpty) return null;

    // NAV-002 FIX: choose the exit NEAREST the user's current position so the
    // indoor walk-out is shortest — NOT the first in load order.
    PoiModel? nearest;
    double nearestDist = double.infinity;
    for (final c in candidates) {
      final d = Geolocator.distanceBetween(
        userLocation.latitude,
        userLocation.longitude,
        c.latitude,
        c.longitude,
      );
      if (d < nearestDist) {
        nearestDist = d;
        nearest = c;
      }
    }
    return nearest;
  }

  // ──────────────────────────────────────────────────────────────
  // Step 4: Entrance POI selection (two-pass)
  // ──────────────────────────────────────────────────────────────

  /// Selects the best entrance POI at the destination building using
  /// two-pass scoring: OSRM cost + approach direction bearing.
  Future<_EntranceSelectionResult> _selectEntrancePoi({
    required LatLng exitPoint,
    required SpaceModel targetSpace,
  }) async {
    final floorNumbers = await loadFloorNumbers(targetSpace.buid);
    if (floorNumbers.isEmpty) {
      return const _EntranceSelectionResult(
        poi: null,
        score: double.infinity,
        distance: 0,
        bearing: 0,
      );
    }

    final allPois = <PoiModel>[];
    for (final floor in floorNumbers) {
      final pois = await loadPois(targetSpace.buid, floor);
      allPois.addAll(pois);
    }

    // ONLY use entrance/door POIs — never elevators, stairs, or connectors
    final entrances = PoiClassification.getBuildingEntrances(
      allPois,
      targetSpace.buid,
    ).where((p) =>
        PoiClassification.isEntrance(p) || PoiClassification.isDoor(p),
    ).toList();

    // Deduplicate by puid
    final candidatesMap = <String, PoiModel>{};
    for (final p in entrances) {
      candidatesMap[p.puid] = p;
    }
    final candidates = candidatesMap.values.toList();

    if (candidates.isEmpty) {
      return const _EntranceSelectionResult(
        poi: null,
        score: double.infinity,
        distance: 0,
        bearing: 0,
      );
    }

    if (candidates.length == 1) {
      // Only one candidate — get its OSRM cost
      final result = await navigationRepository.getOutdoorWalkingRouteWithMetadata(
        fromLat: exitPoint.latitude,
        fromLon: exitPoint.longitude,
        toLat: candidates.first.latitude,
        toLon: candidates.first.longitude,
      );
      return _EntranceSelectionResult(
        poi: candidates.first,
        score: result?.distanceMeters ?? double.infinity,
        distance: result?.distanceMeters ?? 0,
        bearing: result?.finalBearingDegrees ?? 0,
      );
    }

    // Pass 1: Get OSRM cost + bearing for each candidate
    final scoredCandidates = <_ScoredEntrance>[];
    for (final candidate in candidates) {
      final result = await navigationRepository.getOutdoorWalkingRouteWithMetadata(
        fromLat: exitPoint.latitude,
        fromLon: exitPoint.longitude,
        toLat: candidate.latitude,
        toLon: candidate.longitude,
      );

      if (result == null) continue;

      scoredCandidates.add(_ScoredEntrance(
        poi: candidate,
        distance: result.distanceMeters,
        bearing: result.finalBearingDegrees,
      ));
    }

    if (scoredCandidates.isEmpty) {
      return const _EntranceSelectionResult(
        poi: null,
        score: double.infinity,
        distance: 0,
        bearing: 0,
      );
    }

    // Pass 2: Score and select.
    //
    // Walking proximity is the PRIMARY criterion: the entrance the user has to
    // walk the least to reach should normally win. The angular-alignment term
    // (how well the approach heading matches the direction the entrance faces)
    // is retained ONLY as a small tie-breaker, so a favourable approach angle
    // can never override a real distance gap.
    //
    // Weights are chosen so the angle term is bounded far below any meaningful
    // distance delta. With kAngleWeightPerDegree = 0.1 and angleDiff in
    // 0..180°, the worst-case angular contribution is 18m-equivalent — well
    // under the ~50m+ gaps that should decide entrance choice. E.g. in the B7
    // case a ~50m entrance (even at a poor angle) must beat a ~114m one (even
    // at a perfect angle).
    _ScoredEntrance? best;
    double bestScore = double.infinity;

    for (final candidate in scoredCandidates) {
      // Vector from building centroid to entrance
      final centroidToEntrance = _computeBearing(
        targetSpace.latLng,
        candidate.poi.latLng,
      );

      // Angular difference between approach bearing and centroid-to-entrance bearing
      final angleDiff = _angleDifference(candidate.bearing, centroidToEntrance);

      final score = _entranceScore(candidate.distance, angleDiff);

      debugPrint(
        '[CrossBuildingRouter] Entrance candidate: ${candidate.poi.name} '
        '(${candidate.distance.toStringAsFixed(0)}m, '
        'bearing: ${candidate.bearing.toStringAsFixed(1)}°, '
        'angle: ${angleDiff.toStringAsFixed(1)}°, '
        'score: ${score.toStringAsFixed(1)})',
      );

      if (score < bestScore) {
        bestScore = score;
        best = candidate;
      }
    }

    return _EntranceSelectionResult(
      poi: best?.poi,
      score: bestScore,
      distance: best?.distance ?? 0,
      bearing: best?.bearing ?? 0,
    );
  }

  // ──────────────────────────────────────────────────────────────
  // Step 5: Outdoor segment generation
  // ──────────────────────────────────────────────────────────────

  /// Generates an outdoor walking segment from exit to entrance.
  ///
  /// Legacy no-planner fallback. Prefers MyMap/custom graph routes and valid
  /// connected external hybrids/splices; never returns a fabricated
  /// straight-line approximation as a valid road route.
  Future<_OutdoorLegResult?> _generateOutdoorSegment({
    required LatLng exitPoint,
    required LatLng entrancePoint,
    required String targetBuid,
    required List<String> warnings,
    List<String>? diagnostics,
  }) async {
    final customRepo = customRouteRepository;

    // ── Tier 1: Pure custom/edge-aware MyMap routing ──
    if (customRepo != null && customRepo.isLoaded) {
      final customPath = customRepo.findRoute(exitPoint, entrancePoint);
      if (customPath.length >= 2) {
        debugPrint(
          '[CrossBuildingRouter] Outdoor: pure custom route (${customPath.length} points)',
        );
        return _OutdoorLegResult(
          segment: RouteSegment.outdoor(
            points: customPath,
            buildingId: targetBuid,
            instruction: 'Walk to destination building (campus route)',
            distance: _computePathDistance(customPath),
          ),
          provenance: RouteProvenance.myMap,
        );
      }
    }

    // ── Tier 2: Hybrid custom route (edge-snap) ──
    if (customRepo != null && customRepo.isLoaded) {
      final hybridPath = customRepo.findHybridRoute(
        exitPoint,
        entrancePoint,
        snapThreshold: 250.0,
      );
      if (hybridPath != null && hybridPath.length >= 2) {
        debugPrint(
          '[CrossBuildingRouter] Outdoor: hybrid custom route (${hybridPath.length} points)',
        );
        return _OutdoorLegResult(
          segment: RouteSegment.outdoor(
            points: hybridPath,
            buildingId: targetBuid,
            instruction: 'Walk to destination building (campus route)',
            distance: _computePathDistance(hybridPath),
          ),
          provenance: RouteProvenance.myMapHybrid,
        );
      }
    }

    // ── Tier 3: OSRM to valid campus entry + connected custom route ──
    if (customRepo != null && customRepo.isLoaded) {
      final gate = campusGateRepository?.preferredGate();
      final combinedPath = await _buildOsrmToCustomRoute(
        exitPoint,
        entrancePoint,
        customRepo,
        gateEntry: gate,
      );
      if (combinedPath != null && combinedPath.length >= 2) {
        debugPrint(
          '[CrossBuildingRouter] Outdoor: OSRM→Custom route '
          '(${combinedPath.length} points)',
        );
        return _OutdoorLegResult(
          segment: RouteSegment.outdoor(
            points: combinedPath,
            buildingId: targetBuid,
            instruction: 'Walk to destination building (campus connection)',
            distance: _computePathDistance(combinedPath),
          ),
          provenance: RouteProvenance.mixed,
          diagnostic: 'External routing connected to MyMap campus network.',
        );
      }
    }

    // ── Tier 4: OSRM with valid custom tail splice ──
    final osrmResult = await navigationRepository.getOutdoorWalkingRouteWithMetadata(
      fromLat: exitPoint.latitude,
      fromLon: exitPoint.longitude,
      toLat: entrancePoint.latitude,
      toLon: entrancePoint.longitude,
    );

    if (osrmResult != null && osrmResult.points.length >= 2) {
      final osrmPath = osrmResult.points;
      debugPrint(
        '[CrossBuildingRouter] Outdoor: OSRM returned ${osrmPath.length} points, '
        '${osrmResult.distanceMeters.toStringAsFixed(0)}m',
      );

      if (customRepo != null && customRepo.isLoaded) {
        final combinedPath = _spliceCustomTail(osrmPath, entrancePoint, customRepo);
        if (combinedPath != null) {
          debugPrint(
            '[CrossBuildingRouter] Outdoor: OSRM+Custom splice '
            '(${combinedPath.length} points total)',
          );
          return _OutdoorLegResult(
            segment: RouteSegment.outdoor(
              points: combinedPath,
              buildingId: targetBuid,
              instruction: 'Walk to destination building (campus connection)',
              distance: _computePathDistance(combinedPath),
            ),
            provenance: RouteProvenance.mixed,
            diagnostic: 'External routing with MyMap tail connection.',
          );
        }
      }

      // External-only road route: valid connected path but provenance must be
      // labeled as external (never MyMap). Policy appropriateness is best-effort
      // without full planner context.
      debugPrint('[CrossBuildingRouter] Outdoor: OSRM-only (${osrmPath.length} points)');
      return _OutdoorLegResult(
        segment: RouteSegment.outdoor(
          points: osrmPath,
          buildingId: targetBuid,
          instruction: 'Walk to destination building (external route)',
          distance: osrmResult.distanceMeters,
        ),
        provenance: RouteProvenance.external,
        diagnostic: 'External road routing used (no planner context).',
      );
    }

    diagnostics?.add('No valid connected outdoor route could be generated.');
    return null;
  }

  /// Builds a valid connected route: external OSRM from [userLocation] to a
  /// campus MyMap entry, then a connected MyMap path to [destination].
  ///
  /// Returns null when no valid geometric/topological connection exists.
  /// Never fabricates a straight-line road approximation.
  Future<List<LatLng>?> _buildOsrmToCustomRoute(
    LatLng userLocation,
    LatLng destination,
    CustomRouteRepository customRepo, {
    CampusGate? gateEntry,
  }) async {
    final destAttachable =
        customRepo.snapToRoute(destination, maxSnapDistance: 500.0) != null ||
            customRepo.graph.nearestVertex(destination, maxDistance: 500.0) != null;
    if (!destAttachable) {
      debugPrint('[CrossBuildingRouter] osrm→custom: destination not attachable to MyMap');
      return null;
    }

    final candidates = <LatLng>[];
    if (gateEntry != null) {
      final gatePoint = LatLng(gateEntry.latitude, gateEntry.longitude);
      final gateOk =
          customRepo.snapToRoute(gatePoint, maxSnapDistance: 750.0) != null ||
              customRepo.graph.nearestVertex(gatePoint, maxDistance: 750.0) != null;
      if (gateOk) candidates.add(gatePoint);
    }
    if (candidates.isEmpty) {
      for (final ep in customRepo.graph.getRouteEndpoints()) {
        candidates.add(ep.$2);
      }
    }
    if (candidates.isEmpty) return null;

    candidates.sort((a, b) => Geolocator.distanceBetween(
          userLocation.latitude,
          userLocation.longitude,
          a.latitude,
          a.longitude,
        ).compareTo(Geolocator.distanceBetween(
          userLocation.latitude,
          userLocation.longitude,
          b.latitude,
          b.longitude,
        )));

    for (final entryPoint in candidates) {
      final customLeg = customRepo.findHybridRoute(
        entryPoint,
        destination,
        snapThreshold: 250.0,
      );
      if (customLeg == null || customLeg.length < 2) continue;

      final osrmResult = await navigationRepository.getOutdoorWalkingRouteWithMetadata(
        fromLat: userLocation.latitude,
        fromLon: userLocation.longitude,
        toLat: entryPoint.latitude,
        toLon: entryPoint.longitude,
      );
      if (osrmResult == null || osrmResult.points.length < 2) continue;

      final combined = <LatLng>[...osrmResult.points];
      if (Geolocator.distanceBetween(
            combined.last.latitude,
            combined.last.longitude,
            customLeg.first.latitude,
            customLeg.first.longitude,
          ) <
          1.0) {
        combined.addAll(customLeg.skip(1));
      } else {
        combined.addAll(customLeg);
      }
      if (combined.length >= 2) return combined;
    }
    return null;
  }

  /// Attempts to replace the tail of the OSRM route with a custom route.
  ///
  /// Strategy:
  /// 1. Search the OSRM path backward for points near the custom graph.
  /// 2. From the found snap point, route through the custom graph to the vertex
  ///    nearest the destination.
  /// 3. Append an explicit connector to [destination] only when the destination
  ///    is reasonably close to the connected graph vertex.
  List<LatLng>? _spliceCustomTail(
    List<LatLng> osrmPath,
    LatLng destination,
    CustomRouteRepository customRepo, {
    double maxDestinationConnectorMeters = 150.0,
  }) {
    if (osrmPath.length < 2) return null;

    // Find the nearest custom graph vertex to the destination.
    final destVertex = customRepo.graph.nearestVertex(
      destination,
      maxDistance: 500.0,
    );
    if (destVertex == null) {
      debugPrint(
        '[CrossBuildingRouter] splice: no custom graph vertices within 500m of destination',
      );
      return null;
    }
    final destVertexIdx = destVertex.$1;
    final distToDest = destVertex.$2;

    debugPrint(
      '[CrossBuildingRouter] splice: dest vertex index=$destVertexIdx, '
      'dist=${distToDest.toStringAsFixed(0)}m',
    );
    if (distToDest > maxDestinationConnectorMeters) {
      debugPrint(
        '[CrossBuildingRouter] splice: destination connector too far '
        '(${distToDest.toStringAsFixed(0)}m > ${maxDestinationConnectorMeters.toStringAsFixed(0)}m)',
      );
      return null;
    }

    // Search the OSRM path backward (closest to destination first)
    for (var i = osrmPath.length - 1; i >= 0; i--) {
      final snap = customRepo.snapToRoute(
        osrmPath[i],
        maxSnapDistance: 250.0,
      );
      if (snap == null) continue;

      debugPrint(
        '[CrossBuildingRouter] splice: found connection at OSRM[$i], '
        'snap dist: ${snap.distanceMeters.toStringAsFixed(1)}m',
      );

      // Get the two vertices of the snapped edge
      final fromV = customRepo.graph.edgeFromVertex(snap.edgeIndex);
      final toV = customRepo.graph.edgeToVertex(snap.edgeIndex);
      if (fromV < 0 || toV < 0) continue;

      // Try both edge vertices as entry points
      for (final entryIdx in [fromV, toV]) {
        final path = customRepo.graph.shortestPath(entryIdx, destVertexIdx);
        if (path.isEmpty) continue;

        final combined = <LatLng>[
          ...osrmPath.sublist(0, i),
          for (final idx in path) customRepo.graph.getVertexPosition(idx),
        ];
        final destVertexPoint = customRepo.graph.getVertexPosition(destVertexIdx);
        if (Geolocator.distanceBetween(
              destVertexPoint.latitude,
              destVertexPoint.longitude,
              destination.latitude,
              destination.longitude,
            ) >
            1.0) {
          combined.add(destination);
        }

        if (combined.length < 2) continue;

        final osrmPart = osrmPath.sublist(0, i);
        final totalDist = _computePathDistance(combined);
        debugPrint(
          '[CrossBuildingRouter] splice: combined '
          '${osrmPart.length} OSRM + '
          '${path.length} custom vertices + connector = '
          '${combined.length} points, '
          '${totalDist.toStringAsFixed(0)}m total',
        );
        return combined;
      }

      debugPrint(
        '[CrossBuildingRouter] splice: no path from edge ${snap.edgeIndex} '
        '(vertices $fromV,$toV) to dest vertex $destVertexIdx',
      );
      // Continue searching for a better snap point
    }

    debugPrint('[CrossBuildingRouter] splice: no custom connection found in OSRM path');
    return null;
  }

  /// Computes total geodesic distance of a path in meters.
  static double _computePathDistance(List<LatLng> points) {
    double total = 0;
    for (var i = 0; i < points.length - 1; i++) {
      total += Geolocator.distanceBetween(
        points[i].latitude,
        points[i].longitude,
        points[i + 1].latitude,
        points[i + 1].longitude,
      );
    }
    return total;
  }

  // ──────────────────────────────────────────────────────────────
  // Bearing utilities
  // ──────────────────────────────────────────────────────────────

  /// Scores an entrance candidate for selection.
  ///
  /// [walkingDistanceMeters] is the OSRM walking-route distance to the
  /// entrance (the dominant, primary factor). [angleDiffDegrees] is the
  /// angular mismatch (0..180°) between the approach heading and the
  /// direction the entrance faces.
  ///
  /// The angle term is kept as a small tie-breaker only: its maximum
  /// contribution (at 180°) is 18m-equivalent, so it can never flip a real
  /// walking-distance gap of ~50m+. Lower is better.
  @visibleForTesting
  static double entranceScore({
    required double walkingDistanceMeters,
    required double angleDiffDegrees,
  }) {
    const double kDistanceWeight = 1.0; // dominant
    const double kAngleWeightPerDegree = 0.1; // ≤18m-equivalent max
    return walkingDistanceMeters * kDistanceWeight +
        angleDiffDegrees * kAngleWeightPerDegree;
  }

  static double _entranceScore(double walkingDistanceMeters, double angleDiffDegrees) =>
      entranceScore(
        walkingDistanceMeters: walkingDistanceMeters,
        angleDiffDegrees: angleDiffDegrees,
      );

  /// Computes the initial bearing (in degrees, 0-360) from [from] to [to].
  static double _computeBearing(LatLng from, LatLng to) {
    final dLon = _toRadians(to.longitude - from.longitude);
    final lat1 = _toRadians(from.latitude);
    final lat2 = _toRadians(to.latitude);
    final y = sin(dLon) * cos(lat2);
    final x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon);
    final bearing = atan2(y, x);
    return (_toDegrees(bearing) + 360) % 360;
  }

  /// Computes the smallest angle between two bearings (0-180 degrees).
  static double _angleDifference(double a, double b) {
    final diff = (a - b).abs() % 360;
    return diff > 180 ? 360 - diff : diff;
  }

  static double _toRadians(double degrees) => degrees * pi / 180.0;
  static double _toDegrees(double radians) => radians * 180.0 / pi;

  // ──────────────────────────────────────────────────────────────
  // Test accessors (used by remediation_crossbuilding_test.dart)
  // ──────────────────────────────────────────────────────────────

  @visibleForTesting
  Future<PoiModel?> selectExitPoiForTest(
    SpaceModel userBuilding, {
    required LatLng userLocation,
  }) =>
      _selectExitPoi(userBuilding, userLocation);
}

/// Legacy outdoor leg resolution result (segment + provenance).
class _OutdoorLegResult {
  final RouteSegment segment;
  final RouteProvenance provenance;
  final String? diagnostic;

  const _OutdoorLegResult({
    required this.segment,
    required this.provenance,
    this.diagnostic,
  });
}

/// Internal helper for scored entrance candidates.
class _ScoredEntrance {
  final PoiModel poi;
  final double distance;
  final double bearing;

  const _ScoredEntrance({
    required this.poi,
    required this.distance,
    required this.bearing,
  });
}

/// Result of entrance POI selection with scoring.
class _EntranceSelectionResult {
  final PoiModel? poi;
  final double score;
  final double distance;
  final double bearing;

  const _EntranceSelectionResult({
    required this.poi,
    required this.score,
    required this.distance,
    required this.bearing,
  });
}

/// Thrown by [CrossBuildingRouter.composeRoute] when an honest outdoor route
/// cannot be produced (e.g. the user is inside a building with no resolvable
/// outdoor entrance, or origin and destination entrances coincide).
///
/// Carries a user-facing [message] so the caller can surface a clear failure
/// instead of fabricating interior geometry.
class OutdoorRouteException implements Exception {
  final String message;

  const OutdoorRouteException(this.message);

  @override
  String toString() => 'OutdoorRouteException: $message';
}
