import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:anyplace_campusfind/datasources/anyplace_api_client.dart';
import 'package:anyplace_campusfind/datasources/location_service.dart';
import 'package:anyplace_campusfind/models/floor_model.dart';
import 'package:anyplace_campusfind/models/floorplan_model.dart';
import 'package:anyplace_campusfind/models/navigation_route_model.dart';
import 'package:anyplace_campusfind/models/poi_model.dart';
import 'package:anyplace_campusfind/models/space_model.dart';
import 'package:anyplace_campusfind/models/user_location.dart';
import 'package:anyplace_campusfind/repositories/custom_route_repository.dart';
import 'package:anyplace_campusfind/repositories/navigation_repository.dart';
import 'package:anyplace_campusfind/services/navigation_route_scope.dart';
import 'package:anyplace_campusfind/viewmodels/location_view_model.dart';
import 'package:anyplace_campusfind/viewmodels/navigation_view_model.dart';

class _FakeLocationService implements LocationService {
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.granted;
  @override
  Future<LocationPermissionStatus> requestPermission() async =>
      LocationPermissionStatus.granted;
  @override
  Future<UserLocation?> getCurrentPosition() async => null;
  @override
  Stream<UserLocation> getPositionStream({double distanceFilter = 0.3}) =>
      const Stream.empty();
}

class _StubNavRepo implements NavigationRepository {
  @override
  Future<List<LatLng>> getOutdoorWalkingRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async =>
      const [];

  @override
  Future<OsrmRouteResult?> getOutdoorWalkingRouteWithMetadata({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async =>
      null;
}

class _FakeScope extends ChangeNotifier implements NavigationRouteScope {
  _FakeScope({this.manualOrigin = false});

  final bool manualOrigin;
  @override
  NavigationRouteModel? activeNavigationRoute;
  @override
  FloorModel? selectedFloor;
  @override
  SpaceModel? selectedSpace;
  @override
  List<FloorModel> floors = const [];
  @override
  List<PoiModel> pois = const [];
  @override
  bool get hasPois => pois.isNotEmpty;
  @override
  FloorplanModel? activeFloorplan;
  @override
  final CustomRouteRepository customRouteRepository = CustomRouteRepository();
  @override
  bool get isLastRouteManualOrigin => manualOrigin;

  @override
  void selectSpace(SpaceModel space) {}
  @override
  void selectFloor(FloorModel floor) {}
  @override
  void clearSelection() {}
  @override
  void selectFloorForNavigation(FloorModel floor) {}
  @override
  void selectSpaceForNavigation(SpaceModel space) {}
  @override
  void releaseIndoorContextForNavigation() {}
  @override
  Future<bool> requestRouteForRetarget(PoiModel target) async => false;
  @override
  void adoptNavigatedRoute(NavigationRouteModel route) {}
  @override
  void clearNavigationRoute() {}
}

SpaceModel _building() => SpaceModel(
      buid: 'b1',
      name: 'B1',
      latitude: 30.86,
      longitude: 29.56,
    );

void main() {
  test('manual-origin route preview cannot start active GPS navigation', () {
    final scope = _FakeScope(manualOrigin: true);
    scope.selectedSpace = _building();
    scope.activeNavigationRoute = NavigationRouteModel(
      points: [
        NavigationRoutePoint.outdoor(latitude: 30.86, longitude: 29.56),
        NavigationRoutePoint.outdoor(latitude: 30.861, longitude: 29.561),
      ],
      status: RouteModelStatus.ready,
    );

    final locationVm = LocationViewModel(locationService: _FakeLocationService());
    final nav = NavigationViewModel(
      spaceProvider: scope,
      locationProvider: locationVm,
      navigationRepository: _StubNavRepo(),
    );

    nav.startRoutePreview(
      destinationPuid: 'p1',
      destinationSpace: _building(),
    );
    nav.startActiveNavigation();

    expect(nav.isActive, isFalse);
    expect(nav.isPreview, isTrue);

    nav.dispose();
    locationVm.dispose();
  });

  test('MyLocation route can start active GPS navigation', () {
    final scope = _FakeScope(manualOrigin: false);
    scope.selectedSpace = _building();
    scope.activeNavigationRoute = NavigationRouteModel(
      points: [
        NavigationRoutePoint.outdoor(latitude: 30.86, longitude: 29.56),
        NavigationRoutePoint.outdoor(latitude: 30.861, longitude: 29.561),
      ],
      status: RouteModelStatus.ready,
    );

    final locationVm = LocationViewModel(locationService: _FakeLocationService());
    final nav = NavigationViewModel(
      spaceProvider: scope,
      locationProvider: locationVm,
      navigationRepository: _StubNavRepo(),
    );

    nav.startRoutePreview(
      destinationPuid: 'p1',
      destinationSpace: _building(),
    );
    nav.startActiveNavigation();

    expect(nav.isActive, isTrue);

    nav.dispose();
    locationVm.dispose();
  });
}
