import 'package:flutter/foundation.dart';

import '../models/floor_model.dart';
import '../models/poi_model.dart';
import '../models/space_model.dart';
import '../utils/category_deriver.dart';

/// Unified search result across spaces, floors, and POIs.
class SearchResult {
  const SearchResult({
    required this.name,
    required this.subtitle,
    required this.category,
    required this.score,
    required this.entityType,
    this.space,
    this.floor,
    this.poi,
  });

  final String name;
  final String subtitle;
  final EntityCategory category;
  final int score;
  final String entityType; // 'space', 'floor', 'poi'
  final SpaceModel? space;
  final FloorModel? floor;
  final PoiModel? poi;

  String get puid => poi?.puid ?? '';
}

/// Internal index entry wrapping a searchable entity.
class _SearchableItem {
  const _SearchableItem({
    required this.name,
    this.description,
    this.subtitle,
    this.code,
    this.address,
    required this.entityType,
    required this.category,
    this.buid,
    this.space,
    this.floor,
    this.poi,
  });

  final String name;
  final String? description;
  final String? subtitle;
  final String? code;
  final String? address;
  final String entityType;
  final EntityCategory category;
  final String? buid;
  final SpaceModel? space;
  final FloorModel? floor;
  final PoiModel? poi;
}

/// Core search engine with progressive indexing and ranked full-text search.
///
/// Deliberately NOT a [ChangeNotifier] (service-layer rule): consumers that
/// must react to index growth subscribe via [addIndexListener] /
/// [removeIndexListener]; a monotonically increasing [revision] lets derived
/// providers cheaply detect "something was indexed" without carrying a
/// notifier around.
class SearchService {
  final List<_SearchableItem> _items = [];
  final List<VoidCallback> _indexListeners = [];
  int _revision = 0;
  bool _isSyncing = false;
  int _syncedBuildings = 0;
  int _totalBuildings = 0;

  /// Bumped once per index mutation; consumers use it to retrigger derived
  /// state without a ChangeNotifier dependency.
  int get revision => _revision;

  bool get isSyncing => _isSyncing;
  int get syncedBuildings => _syncedBuildings;
  int get totalBuildings => _totalBuildings;
  int get itemCount => _items.length;

  void addIndexListener(VoidCallback listener) {
    if (!_indexListeners.contains(listener)) {
      _indexListeners.add(listener);
    }
  }

  void removeIndexListener(VoidCallback listener) {
    _indexListeners.remove(listener);
  }

  void _notifyIndexChanged() {
    _revision++;
    final snapshot = List<VoidCallback>.of(_indexListeners);
    for (final listener in snapshot) {
      listener();
    }
  }

  /// Releases index listeners on teardown.
  void dispose() {
    _indexListeners.clear();
  }

  // ---- Index methods ----

  /// Index all spaces (buildings) immediately — zero network cost.
  /// Deduplicates by buid to prevent double-indexing on retries.
  void addSpaces(List<SpaceModel> spaces) {
    final existingBuids = _items
        .where((i) => i.entityType == 'space')
        .map((i) => i.space!.buid)
        .toSet();
    for (final space in spaces) {
      if (existingBuids.contains(space.buid)) continue;
      _items.add(_SearchableItem(
        name: space.name,
        description: space.description,
        subtitle: space.spaceType,
        code: space.bucode,
        address: space.address,
        entityType: 'space',
        category: CategoryDeriver.fromSpaceType(space.spaceType),
        buid: space.buid,
        space: space,
      ));
    }
    _notifyIndexChanged();
  }

  /// Index floors for a building. Deduplicates by buid+floorNumber.
  void addFloors(String buid, List<FloorModel> floors) {
    final existingKeys = _items
        .where((i) => i.entityType == 'floor')
        .map((i) => '${i.floor!.buid}_${i.floor!.floorNumber}')
        .toSet();
    for (final floor in floors) {
      final key = '${buid}_${floor.floorNumber}';
      if (existingKeys.contains(key)) continue;
      _items.add(_SearchableItem(
        name: floor.displayName,
        description: floor.description.isNotEmpty ? floor.description : null,
        subtitle: 'Floor ${floor.floorNumber}',
        entityType: 'floor',
        category: EntityCategory.floor,
        buid: buid,
        floor: floor,
      ));
    }
    _notifyIndexChanged();
  }

  /// Index POIs for a specific floor. Deduplicates by puid.
  void addPois(String buid, String floorNumber, List<PoiModel> pois) {
    final existingPuids = _items
        .where((i) => i.entityType == 'poi')
        .map((i) => i.poi!.puid)
        .toSet();
    for (final poi in pois) {
      if (existingPuids.contains(poi.puid)) continue;
      _items.add(_SearchableItem(
        name: poi.name,
        description: poi.description,
        subtitle: poi.poisType,
        entityType: 'poi',
        category: CategoryDeriver.fromPoiType(poi.poisType),
        buid: poi.buid,
        poi: poi,
      ));
    }
    _notifyIndexChanged();
  }

  void markSyncStarted(int totalBuildings) {
    _isSyncing = true;
    _totalBuildings = totalBuildings;
    _syncedBuildings = 0;
    _notifyIndexChanged();
  }

  void markSyncProgress(int synced) {
    _syncedBuildings = synced;
    _notifyIndexChanged();
  }

  void markSyncComplete() {
    _isSyncing = false;
    _notifyIndexChanged();
  }

  // ---- Query ----

  /// Searches the index with multi-field matching and relevance ranking.
  ///
  /// By default only POI results are returned — buildings and floors are
  /// excluded (legacy directory behavior, unchanged).
  ///
  /// [includeSpacesAndFloors] — when true, building (space) and floor entries
  /// are also eligible. UI/UX REDESIGN PHASE 2: used by the From/To search
  /// overlay so buildings/floors can appear as suggestions; the default keeps
  /// every existing caller byte-identical.
  ///
  /// [buid] — when non-null, restricts results to POIs belonging to this building.
  /// [category] — when non-null, restricts results to POIs matching this category.
  /// Both filters are applied with AND logic.
  ///
  /// [spacesOnly] — when true, restricts results to buildings (space entities)
  /// only. Outdoor-only search scope: rooms, floors, Indoor POIs and services
  /// are never returned.
  ///
  /// [includeSpacesAndPois] — when true, returns buildings and POIs but excludes
  /// floors. Used by the From/To search overlay so users can select supported
  /// building/POI endpoints while keeping floor entities out of routing search.
  List<SearchResult> query(
    String rawQuery, {
    EntityCategory? category,
    String? buid,
    int limit = 15,
    bool includeSpacesAndFloors = false,
    bool spacesOnly = false,
    bool includeSpacesAndPois = false,
  }) {
    final q = rawQuery.toLowerCase().trim();
    final scored = <(_SearchableItem, int)>[];

    for (final item in _items) {
      if (spacesOnly) {
        if (item.entityType != 'space') continue;
      } else if (includeSpacesAndPois) {
        if (item.entityType != 'space' && item.entityType != 'poi') continue;
      } else if (item.entityType != 'poi' && !includeSpacesAndFloors) {
        continue;
      }
      final score = _scoreItem(item, q);
      if (score > 0) {
        scored.add((item, score));
      }
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));

    var results = scored
        .take(limit)
        .map((e) => SearchResult(
              name: e.$1.name,
              subtitle: _buildSubtitle(e.$1),
              category: e.$1.category,
              score: e.$2,
              entityType: e.$1.entityType,
              space: e.$1.space,
              floor: e.$1.floor,
              poi: e.$1.poi,
            ))
        .toList();

    if (category != null) {
      results = results.where((r) => r.category == category).toList();
    }

    if (buid != null) {
      results = results.where((r) => r.poi?.buid == buid).toList();
    }

    return results;
  }

  /// Resolves a full [PoiModel] by its `puid` from the search index.
  ///
  /// Used to enrich/navigate Quick Access POI items whose building/floor may
  /// not be currently loaded. Returns null when the POI has not been indexed
  /// yet (e.g. its building/floor sync is still pending).
  PoiModel? findPoiByPuid(String puid) {
    for (final item in _items) {
      if (item.entityType == 'poi' && item.poi?.puid == puid) {
        return item.poi;
      }
    }
    return null;
  }

  /// All POIs currently indexed (UI/UX REDESIGN PHASE 5).
  ///
  /// Additive accessor used by service scoping so Services can run over the
  /// same progressive campus index the directory search already uses.
  List<PoiModel> allIndexedPois() {
    return [
      for (final item in _items)
        if (item.entityType == 'poi' && item.poi != null) item.poi!,
    ];
  }

  /// Discovers all unique building buid+name pairs currently indexed.
  ///
  /// Returns a sorted list of `(buid, displayName)` tuples.
  /// Buildings are keyed by buid; duplicate buids are deduplicated.
  List<({String buid, String name})> discoverBuids() {
    final seen = <String, String>{};
    for (final item in _items) {
      if (item.space != null) {
        final s = item.space!;
        seen.putIfAbsent(s.buid, () => s.name);
      } else if (item.buid != null && item.buid!.isNotEmpty) {
        seen.putIfAbsent(item.buid!, () => item.name);
      }
    }
    final entries = seen.entries.map((e) => (buid: e.key, name: e.value)).toList();
    entries.sort((a, b) => a.name.compareTo(b.name));
    return entries;
  }

  /// Discovers all unique POI categories currently indexed.
  List<EntityCategory> discoverCategoriesFromIndex() {
    final seen = <EntityCategory>{};
    for (final item in _items) {
      if (item.entityType == 'poi') {
        seen.add(item.category);
      }
    }
    seen.remove(EntityCategory.other);
    seen.remove(EntityCategory.floor);
    final list = seen.toList();
    list.sort((a, b) => a.label.compareTo(b.label));
    return list;
  }

  /// Scores a single item against the query. Returns 0 if no match.
  int _scoreItem(_SearchableItem item, String q) {
    if (q.isEmpty) return 1; // Return all items for empty query

    int score = 0;
    final name = item.name.toLowerCase();
    final desc = item.description?.toLowerCase() ?? '';
    final code = item.code?.toLowerCase() ?? '';
    final addr = item.address?.toLowerCase() ?? '';
    final sub = item.subtitle?.toLowerCase() ?? '';

    // Name matching (highest weight)
    if (name == q) {
      score += 100;
    } else if (name.startsWith(q)) {
      score += 80;
    } else if (name.contains(q)) {
      score += 60;
    }

    // Code matching (building codes like "FST02")
    if (code.isNotEmpty) {
      if (code == q) {
        score += 70;
      } else if (code.contains(q)) {
        score += 50;
      }
    }

    // Subtitle/type matching
    if (sub.contains(q)) {
      score += 40;
    }

    // Description matching
    if (desc.contains(q)) {
      score += 30;
    }

    // Address matching
    if (addr.contains(q)) {
      score += 20;
    }

    return score;
  }

  String _buildSubtitle(_SearchableItem item) {
    final parts = <String>[];
    if (item.subtitle != null && item.subtitle!.isNotEmpty) {
      parts.add(item.subtitle!);
    }
    if (item.code != null && item.code!.isNotEmpty) {
      parts.add(item.code!);
    }
    if (item.entityType == 'poi' && item.space != null) {
      // Don't add — space isn't stored on poi items
    }
    if (item.entityType == 'floor' && item.floor != null) {
      // Show parent building context if available
    }
    return parts.isNotEmpty ? parts.join(' · ') : 'Tap for details';
  }
}
