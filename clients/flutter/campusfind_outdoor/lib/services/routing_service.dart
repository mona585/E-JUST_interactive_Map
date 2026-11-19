import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/campus_gate.dart';
import '../repositories/custom_route_repository.dart';
import '../repositories/navigation_repository.dart';

/// Computes route-geometry compositions for the outdoor navigation cascade.
///
/// Owns stateless, computation-only routing work shared by navigation
/// requests, including valid OSRM→MyMap hybrid connections. Returns null when
/// a valid connected route cannot be established (never fabricates a
/// straight-line road approximation).
class RoutingService {
  RoutingService(this._navigationRepository, this._customRouteRepository);

  final NavigationRepository _navigationRepository;
  final CustomRouteRepository _customRouteRepository;

  /// Builds a combined route: external road routing (OSRM) from [userLocation]
  /// to a valid campus MyMap entry, then a connected MyMap path to
  /// [destination].
  ///
  /// When [gateEntry] is provided, the external leg is routed to that gate and
  /// the MyMap network is entered at a valid connected attachment near the
  /// gate. Without a gate, connected route endpoints/attachments are tried.
  ///
  /// Returns null if no valid geometric/topological connection exists.
  Future<List<LatLng>?> buildOsrmToCustomRoute(
    LatLng userLocation,
    LatLng destination, {
    CampusGate? gateEntry,
  }) async {
    final repo = _customRouteRepository;
    if (!repo.isLoaded) return null;

    // Destination must attach to MyMap with valid coverage for the campus leg.
    final destSnap = repo.snapToRoute(destination, maxSnapDistance: 500.0);
    final destVertex = repo.graph.nearestVertex(destination, maxDistance: 500.0);
    if (destSnap == null && destVertex == null) {
      debugPrint(
        '[RoutingService] osrm→custom: destination not attachable to MyMap graph',
      );
      return null;
    }

    // Candidate external-to-MyMap entry points (must connect to destination).
    final candidates = <_EntryCandidate>[];
    if (gateEntry != null) {
      final gatePoint = LatLng(gateEntry.latitude, gateEntry.longitude);
      final gateAttachable =
          repo.snapToRoute(gatePoint, maxSnapDistance: 750.0) != null ||
              repo.graph.nearestVertex(gatePoint, maxDistance: 750.0) != null;
      if (gateAttachable) {
        candidates.add(
          _EntryCandidate(point: gatePoint, label: 'gate:${gateEntry.id}'),
        );
      }
    }

    if (candidates.isEmpty) {
      for (final ep in repo.graph.getRouteEndpoints()) {
        candidates.add(
          _EntryCandidate(point: ep.$2, label: 'endpoint:${ep.$1}'),
        );
      }
    }

    if (candidates.isEmpty) {
      debugPrint('[RoutingService] osrm→custom: no MyMap entry candidates');
      return null;
    }

    // Prefer candidates nearer to the user to reduce unnecessary external
    // travel, but accept only those with a valid connected MyMap path.
    candidates.sort(
      (a, b) => _distMeters(userLocation, a.point)
          .compareTo(_distMeters(userLocation, b.point)),
    );

    for (final c in candidates) {
      // Require a connected MyMap leg from this entry to the destination.
      final customLeg = repo.findHybridRoute(
        c.point,
        destination,
        snapThreshold: 250.0,
      );
      if (customLeg == null || customLeg.length < 2) {
        continue;
      }

      final osrmResult = await _navigationRepository.getOutdoorWalkingRouteWithMetadata(
        fromLat: userLocation.latitude,
        fromLon: userLocation.longitude,
        toLat: c.point.latitude,
        toLon: c.point.longitude,
      );
      if (osrmResult == null || osrmResult.points.length < 2) {
        continue;
      }

      final combined = _stitch(osrmResult.points, customLeg);
      if (combined.length < 2) continue;

      debugPrint(
        '[RoutingService] osrm→custom: connected via ${c.label} '
        '(${osrmResult.points.length} ext + ${customLeg.length} mymap = ${combined.length})',
      );
      return combined;
    }

    debugPrint('[RoutingService] osrm→custom: no valid connected hybrid path');
    return null;
  }

  List<LatLng> _stitch(List<LatLng> a, List<LatLng> b) {
    if (a.isEmpty) return List<LatLng>.from(b);
    if (b.isEmpty) return List<LatLng>.from(a);
    final out = <LatLng>[...a];
    if (_distMeters(out.last, b.first) < 1.0) {
      out.addAll(b.skip(1));
    } else {
      out.addAll(b);
    }
    return out;
  }

  double _distMeters(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = _toRad(b.latitude - a.latitude);
    final dLon = _toRad(b.longitude - a.longitude);
    final lat1 = _toRad(a.latitude);
    final lat2 = _toRad(b.latitude);
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  double _toRad(double d) => d * math.pi / 180.0;
}

class _EntryCandidate {
  final LatLng point;
  final String label;
  const _EntryCandidate({required this.point, required this.label});
}
