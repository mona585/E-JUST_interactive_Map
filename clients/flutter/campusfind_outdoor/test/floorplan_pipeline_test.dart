import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:anyplace_campusfind/datasources/anyplace_api_client.dart';
import 'package:anyplace_campusfind/models/campus_asset_status.dart';
import 'package:anyplace_campusfind/models/floor_model.dart';
import 'package:anyplace_campusfind/models/poi_model.dart';
import 'package:anyplace_campusfind/models/space_model.dart';
import 'package:anyplace_campusfind/repositories/poi_repository.dart';
import 'package:anyplace_campusfind/repositories/space_repository.dart';
import 'package:anyplace_campusfind/services/campus_asset_loader.dart';
import 'package:anyplace_campusfind/viewmodels/space_view_model.dart';

class _ScriptedClient extends http.BaseClient {
  _ScriptedClient(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  int calls = 0;
  Uri? lastUri;
  List<int>? lastBody;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls++;
    lastUri = request.url;
    if (request is http.Request) lastBody = request.bodyBytes;
    return handler(request);
  }
}

http.StreamedResponse _jsonResponse(String body, {int status = 200}) =>
    http.StreamedResponse(Stream.value(utf8.encode(body)), status);

class _FakeSpaceRepository implements SpaceRepository {
  List<SpaceModel> spaces = const [];
  final Map<String, List<FloorModel>> floorsByBuid = {};

  @override
  Future<List<SpaceModel>> getPublicSpaces({bool forceReload = false}) async =>
      spaces;

  @override
  Future<SpaceModel?> getSpaceByBuid(String buid) async =>
      spaces.where((s) => s.buid == buid).firstOrNull;

  @override
  Future<List<FloorModel>> getFloorsByBuid(
    String buid, {
    bool forceReload = false,
  }) async =>
      floorsByBuid[buid] ?? const <FloorModel>[];
}

class _FakePoiRepository implements PoiRepository {
  List<PoiModel> pois = const [];
  int calls = 0;

  @override
  Future<List<PoiModel>> getPoisByFloor(
    String buid,
    String floor, {
    bool forceReload = false,
  }) async {
    calls++;
    return pois;
  }

  @override
  Future<bool> isPoisCached(String buid, String floor) async => false;

  @override
  Future<void> clearPois(String buid, String floor) async {}

  @override
  Future<void> clearAll() async {}
}

SpaceModel _space({String buid = 'b1', String name = 'Building 1'}) =>
    SpaceModel(buid: buid, name: name, latitude: 30.0, longitude: 29.0);

FloorModel _floor({
  String buid = 'b1',
  String floorNumber = '0',
  double? blLat = 30.0,
  double? blLng = 29.0,
  double? trLat = 30.001,
  double? trLng = 29.001,
}) =>
    FloorModel(
      buid: buid,
      floorNumber: floorNumber,
      floorName: 'Floor $floorNumber',
      bottomLeftLat: blLat,
      bottomLeftLng: blLng,
      topRightLat: trLat,
      topRightLng: trLng,
    );

AnyplaceApiClient _api(_ScriptedClient client) =>
    AnyplaceApiClient(client: client, baseUrl: 'https://floorplan.test');

void main() {
  group('Floorplan pipeline', () {
    test('selecting a floor triggers floorplan request with correct buid/floor',
        () async {
      final client = _ScriptedClient((_) async => _jsonResponse(base64Encode([
            137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4
          ])));
      final space = _space();
      final floor = _floor();
      SpaceModel? selectedSpace = space;
      FloorModel? selectedFloor = floor;
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => selectedSpace,
        selectedFloor: () => selectedFloor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();

      expect(client.calls, 1);
      expect(client.lastUri!.path, '/api/floorplans64/b1/0');
      expect(utf8.decode(client.lastBody!), '{}');
      expect(loader.floorplanStatus, FloorplanStatus.ready);
      expect(loader.activeFloorplan, isNotNull);
      expect(loader.activeFloorplan!.buid, 'b1');
      expect(loader.activeFloorplan!.floorNumber, '0');
    });

    test('valid base64 image is decoded and associated with floor bounds',
        () async {
      final pngLike = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4, 5]);
      final client = _ScriptedClient(
        (_) async => _jsonResponse(base64Encode(pngLike)),
      );
      final floor = _floor(blLat: 30.1, blLng: 29.1, trLat: 30.2, trLng: 29.2);
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => _space(),
        selectedFloor: () => floor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();

      expect(loader.floorplanStatus, FloorplanStatus.ready);
      expect(loader.activeFloorplan!.imageBytes, pngLike);
      expect(loader.activeFloorplan!.bottomLeftLat, 30.1);
      expect(loader.activeFloorplan!.bottomLeftLng, 29.1);
      expect(loader.activeFloorplan!.topRightLat, 30.2);
      expect(loader.activeFloorplan!.topRightLng, 29.2);
      expect(loader.activeFloorplan!.hasValidBounds, isTrue);
    });

    test('invalid/empty image data is handled safely', () async {
      final client = _ScriptedClient((_) async => _jsonResponse('   '));
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => _space(),
        selectedFloor: () => _floor(),
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();

      expect(loader.floorplanStatus, FloorplanStatus.error);
      expect(loader.activeFloorplan, isNull);
      expect(loader.floorplanErrorMessage, isNotNull);
    });

    test('missing/invalid geographic metadata does not fabricate overlay',
        () async {
      final client = _ScriptedClient((_) async => _jsonResponse(base64Encode([
            1, 2, 3, 4
          ])));
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => _space(),
        selectedFloor: () => _floor(blLat: null, blLng: null, trLat: null, trLng: null),
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();

      expect(client.calls, 0);
      expect(loader.floorplanStatus, FloorplanStatus.unsupported);
      expect(loader.activeFloorplan, isNull);
    });

    test('switching floors replaces previous overlay', () async {
      final client = _ScriptedClient((request) async {
        final floor = request.url.pathSegments.last;
        return _jsonResponse(base64Encode([floor.codeUnitAt(0), 1, 2, 3]));
      });
      final space = _space();
      FloorModel selectedFloor = _floor(floorNumber: '0');
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => space,
        selectedFloor: () => selectedFloor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();
      expect(loader.activeFloorplan!.floorNumber, '0');

      selectedFloor = _floor(floorNumber: '1');
      await loader.loadFloorplanForSelectedFloor();

      expect(loader.activeFloorplan!.floorNumber, '1');
      expect(loader.activeFloorplan!.buid, 'b1');
      expect(client.calls, 2);
    });

    test('switching buildings removes previous building overlay state', () async {
      final client = _ScriptedClient((request) async {
        final buid = request.url.pathSegments[request.url.pathSegments.length - 2];
        return _jsonResponse(base64Encode([buid.codeUnitAt(0), 1, 2, 3]));
      });
      SpaceModel selectedSpace = _space(buid: 'b1');
      FloorModel selectedFloor = _floor(buid: 'b1', floorNumber: '0');
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => selectedSpace,
        selectedFloor: () => selectedFloor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();
      expect(loader.activeFloorplan!.buid, 'b1');

      selectedSpace = _space(buid: 'b2', name: 'Building 2');
      selectedFloor = _floor(buid: 'b2', floorNumber: '0');
      await loader.loadFloorplanForSelectedFloor();

      expect(loader.activeFloorplan!.buid, 'b2');
      expect(loader.activeFloorplan!.floorNumber, '0');
    });

    test('stale response from earlier floor cannot replace current floor',
        () async {
      final completer = Completer<http.StreamedResponse>();
      var call = 0;
      final client = _ScriptedClient((_) async {
        call++;
        if (call == 1) return completer.future;
        return _jsonResponse(base64Encode([9, 9, 9, 9]));
      });
      final space = _space();
      FloorModel selectedFloor = _floor(floorNumber: '0');
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => space,
        selectedFloor: () => selectedFloor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      final first = loader.loadFloorplanForSelectedFloor();
      selectedFloor = _floor(floorNumber: '1');
      await loader.loadFloorplanForSelectedFloor();
      expect(loader.activeFloorplan!.floorNumber, '1');

      completer.complete(_jsonResponse(base64Encode([1, 1, 1, 1])));
      await first;

      expect(loader.activeFloorplan!.floorNumber, '1');
      expect(loader.floorplanStatus, FloorplanStatus.ready);
    });

    test('failed loading exposes error state and does not break POI loading',
        () async {
      final client = _ScriptedClient(
        (_) async => _jsonResponse('{"status":"error","message":"nope"}', status: 404),
      );
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository()..pois = [PoiModel(puid: 'p1', buid: 'b1', floorNumber: '0', name: 'Room', poisType: 'room', latitude: 30, longitude: 29)],
        notify: () {},
        selectedSpace: () => _space(),
        selectedFloor: () => _floor(),
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();
      await loader.loadPoisForSelectedFloor();

      expect(loader.floorplanStatus, FloorplanStatus.error);
      expect(loader.activeFloorplan, isNull);
      expect(loader.poiStatus, PoiStatus.ready);
      expect(loader.pois, hasLength(1));
    });

    test('cached floorplan is reused without duplicate network request',
        () async {
      final client = _ScriptedClient(
        (_) async => _jsonResponse(base64Encode([1, 2, 3, 4])),
      );
      final space = _space();
      final floor = _floor();
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => space,
        selectedFloor: () => floor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();
      await loader.loadFloorplanForSelectedFloor();

      expect(client.calls, 1);
      expect(loader.floorplanStatus, FloorplanStatus.ready);
      expect(loader.activeFloorplan, isNotNull);
    });

    test('clearing selected floor/building removes active overlay state',
        () async {
      final client = _ScriptedClient(
        (_) async => _jsonResponse(base64Encode([1, 2, 3, 4])),
      );
      SpaceModel? selectedSpace = _space();
      FloorModel? selectedFloor = _floor();
      final loader = CampusAssetLoader(
        repository: _FakeSpaceRepository(),
        poiRepository: _FakePoiRepository(),
        notify: () {},
        selectedSpace: () => selectedSpace,
        selectedFloor: () => selectedFloor,
        onSelectedSpaceRefresh: (_) {},
        onSelectedPoiCleared: () {},
        apiClient: _api(client),
      );

      await loader.loadFloorplanForSelectedFloor();
      expect(loader.floorplanStatus, FloorplanStatus.ready);
      expect(loader.activeFloorplan, isNotNull);

      selectedFloor = null;
      loader.resetFloorplanState();

      expect(loader.floorplanStatus, FloorplanStatus.idle);
      expect(loader.activeFloorplan, isNull);
    });

    test('SpaceViewModel selectFloor triggers floorplan loading', () async {
      final client = _ScriptedClient(
        (_) async => _jsonResponse(base64Encode([7, 8, 9, 10])),
      );
      final space = _space();
      final floor = _floor();
      final repo = _FakeSpaceRepository()
        ..spaces = [space]
        ..floorsByBuid[space.buid] = [floor];
      final vm = SpaceViewModel(
        repository: repo,
        poiRepository: _FakePoiRepository(),
        apiClient: _api(client),
      );

      await vm.loadSpaces();
      vm.selectSpace(space);
      await vm.loadFloorsForSelectedSpace();
      vm.selectFloor(floor);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(client.calls, greaterThanOrEqualTo(1));
      expect(vm.activeFloorplan, isNotNull);
      expect(vm.activeFloorplan!.floorNumber, '0');
    });
  });
}
