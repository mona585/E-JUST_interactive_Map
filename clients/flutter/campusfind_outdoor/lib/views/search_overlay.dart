import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:provider/provider.dart' as provider;

import '../config/theme.dart';
import '../models/poi_model.dart';
import '../providers/directions_provider.dart';
import '../providers/providers.dart';
import '../providers/search_provider.dart';
import '../utils/category_deriver.dart';
import '../viewmodels/search_overlay_view_model.dart';
import '../viewmodels/space_view_model.dart';
import '../widgets/search_result_card.dart';

/// Full-screen From/To search overlay (UI/UX REDESIGN PHASE 2 + 3 polish).
///
/// Independent from the bottom dynamic content area: opening, typing, or
/// dismissing this route never mutates panel state. Selecting a `To` result
/// closes the overlay first and only then resolves the destination chain via
/// the existing SpaceViewModel features.
class SearchOverlay extends ConsumerStatefulWidget {
  const SearchOverlay({super.key});

  @override
  ConsumerState<SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends ConsumerState<SearchOverlay> {
  final _controller = TextEditingController();
  final _searchFocusNode = FocusNode();
  late final SearchOverlayViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    _viewModel = SearchOverlayViewModel(
      searchService: ref.read(searchServiceProvider),
    )..addListener(_onViewModelChanged);
  }

  @override
  void dispose() {
    _viewModel.removeListener(_onViewModelChanged);
    _viewModel.dispose();
    _searchFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (mounted) setState(() {});
  }

  void _focusSearch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _beginPickingOrigin({bool focus = true}) {
    _viewModel.beginPickingOrigin();
    if (focus) _focusSearch();
  }

  void _beginPickingDestination({bool focus = true}) {
    _viewModel.endPickingOrigin();
    if (focus) _focusSearch();
  }

  void _clearSearch() {
    _controller.clear();
    _viewModel.clearQuery();
  }

  Future<void> _chooseDestination(SearchResult result) async {
    TripEndpoint? endpoint;
    if (result.poi != null) {
      endpoint = TripEndpoint.poi(result.poi!);
    } else if (result.space != null) {
      endpoint = TripEndpoint.space(result.space!);
    } else if (result.floor != null) {
      final space = provider.Provider.of<SpaceViewModel>(
        context,
        listen: false,
      ).spaces.where((s) => s.buid == result.floor!.buid).firstOrNull;
      if (space != null) endpoint = TripEndpoint.space(space);
    }
    if (endpoint == null) return;

    ref.read(directionDestinationProvider.notifier).state = endpoint;

    final spaceProvider = provider.Provider.of<SpaceViewModel>(
      context,
      listen: false,
    );
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    navigator.pop();

    await executeDirections(
      spaceProvider: spaceProvider,
      origin: ref.read(directionOriginProvider),
      destination: endpoint,
      notice: (message) => messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message))),
    );
  }

  void _chooseOrigin(TripEndpoint endpoint) {
    ref.read(directionOriginProvider.notifier).state = endpoint;
    _viewModel.endPickingOrigin();
    _clearSearch();
    _focusSearch();
  }

  void _swapEndpoints() {
    final origin = ref.read(directionOriginProvider);
    final destination = ref.read(directionDestinationProvider);
    if (origin.isMyLocation || destination == null) return;
    ref.read(directionOriginProvider.notifier).state = destination;
    ref.read(directionDestinationProvider.notifier).state = origin;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final vm = _viewModel;
    final origin = ref.watch(directionOriginProvider);
    final destination = ref.watch(directionDestinationProvider);
    final activeIsOrigin = vm.pickingFrom;
    final canSwap = !origin.isMyLocation && destination != null;

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () {
            if (vm.pickingFrom) {
              vm.endPickingOrigin();
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
        title: Text(
          vm.pickingFrom ? 'Choose origin' : 'Where to?',
          style: TextStyle(fontSize: 18),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        origin.isMyLocation
                            ? Icons.my_location
                            : Icons.trip_origin,
                        size: 18,
                        color: activeIsOrigin
                            ? AppTheme.primary
                            : context.appColors.textTertiary,
                      ),
                      Container(
                        width: 1.5,
                        height: 34,
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: context.appColors.cardBorder.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Icon(
                        Icons.place_rounded,
                        size: 20,
                        color: !activeIsOrigin
                            ? AppTheme.primary
                            : context.appColors.textTertiary,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _EndpointField(
                        label: 'Start point',
                        value: origin.label,
                        active: activeIsOrigin,
                        isPlaceholder: false,
                        isManual: !origin.isMyLocation,
                        onTap: _beginPickingOrigin,
                        controller: activeIsOrigin ? _controller : null,
                        focusNode: activeIsOrigin ? _searchFocusNode : null,
                        onChanged: activeIsOrigin ? vm.setQuery : null,
                        hintText: 'Search buildings or places for origin…',
                        onClearQuery: activeIsOrigin ? _clearSearch : null,
                        trailing: activeIsOrigin
                            ? TextButton(
                                onPressed: vm.endPickingOrigin,
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  minimumSize: const Size(0, 36),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text('Cancel'),
                              )
                            : (!origin.isMyLocation
                                  ? IconButton(
                                      tooltip: 'Reset to My Location',
                                      icon: Icon(
                                        Icons.close,
                                        size: 20,
                                        color: context.appColors.textTertiary,
                                      ),
                                      onPressed: () => _chooseOrigin(
                                        const TripEndpoint.myLocation(),
                                      ),
                                    )
                                  : Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                      color: context.appColors.textTertiary,
                                    )),
                      ),
                      const SizedBox(height: 10),
                      _EndpointField(
                        label: 'Destination',
                        value: destination?.label ?? 'Select destination',
                        active: !activeIsOrigin,
                        isPlaceholder: destination == null,
                        isManual:
                            destination != null && !destination.isMyLocation,
                        onTap: _beginPickingDestination,
                        controller: !activeIsOrigin ? _controller : null,
                        focusNode: !activeIsOrigin ? _searchFocusNode : null,
                        onChanged: !activeIsOrigin ? vm.setQuery : null,
                        hintText: 'Search buildings or places…',
                        onClearQuery: !activeIsOrigin ? _clearSearch : null,
                        trailing: destination != null
                            ? IconButton(
                                tooltip: 'Clear destination',
                                icon: Icon(
                                  Icons.close,
                                  size: 20,
                                  color: context.appColors.textTertiary,
                                ),
                                onPressed: () => ref
                                    .read(
                                      directionDestinationProvider.notifier,
                                    )
                                    .state = null,
                              )
                            : Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: context.appColors.textTertiary,
                              ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4),
                  child: IconButton(
                    tooltip: 'Swap From and To',
                    onPressed: canSwap ? _swapEndpoints : null,
                    style: IconButton.styleFrom(
                      backgroundColor: canSwap
                          ? AppTheme.primary.withValues(alpha: 0.08)
                          : Colors.transparent,
                    ),
                    icon: Icon(
                      Icons.swap_vert_rounded,
                      color:
                          canSwap ? AppTheme.primary : context.appColors.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 4),
          Expanded(child: _buildResults(origin)),
        ],
      ),
    );
  }

  Widget _buildResults(TripEndpoint origin) {
    final vm = _viewModel;
    if (vm.pickingFrom) return _buildOriginPicker();

    final results = vm.destinationResults;

    if (results.isEmpty) {
      return _EmptySearchState(
        icon: Icons.search_off,
        message: vm.query.isNotEmpty
            ? 'No results match your search'
            : vm.searchService.isSyncing
                ? 'Loading places…'
                : 'Type a place or pick a suggestion',
      );
    }

    if (vm.query.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          _RecentSection(onPick: _chooseDestination),
          const SizedBox(height: 16),
          Text(
            'Suggestions',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: context.appColors.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          for (final r in results.take(SearchOverlayViewModel.suggestionLimit))
            SearchResultCard(result: r, onTap: () => _chooseDestination(r)),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      itemCount: results.length,
      itemBuilder: (context, i) => SearchResultCard(
        result: results[i],
        onTap: () => _chooseDestination(results[i]),
      ),
    );
  }

  Widget _buildOriginPicker() {
    final vm = _viewModel;
    final results = vm.originResults;
    final origin = ref.watch(directionOriginProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        _EndpointTile(
          icon: Icons.my_location,
          title: 'My Location',
          subtitle: 'Use current device location',
          selected: origin.isMyLocation,
          onTap: () => _chooseOrigin(const TripEndpoint.myLocation()),
        ),
        const SizedBox(height: 8),
        if (results.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              vm.query.isEmpty
                  ? vm.searchService.isSyncing
                        ? 'Loading places…'
                        : 'Type a building or place name to use as your start point'
                  : 'No matching building or place found',
              style: TextStyle(
                color: context.appColors.textTertiary,
                fontSize: 13,
              ),
            ),
          )
        else
          for (final r in results)
            if (r.space != null)
              _EndpointTile(
                icon: Icons.apartment,
                title: r.name,
                subtitle: r.subtitle,
                selected: origin.space?.buid == r.space!.buid,
                onTap: () => _chooseOrigin(TripEndpoint.space(r.space!)),
              )
            else if (r.poi != null)
              _EndpointTile(
                icon: Icons.place,
                title: r.name,
                subtitle: r.subtitle,
                selected: origin.poi?.puid == r.poi!.puid,
                onTap: () => _chooseOrigin(TripEndpoint.poi(r.poi!)),
              ),
      ],
    );
  }
}

class _EndpointField extends StatelessWidget {
  const _EndpointField({
    required this.label,
    required this.value,
    required this.active,
    required this.isPlaceholder,
    required this.isManual,
    required this.onTap,
    required this.trailing,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.hintText,
    this.onClearQuery,
  });

  final String label;
  final String value;
  final bool active;
  final bool isPlaceholder;
  final bool isManual;
  final VoidCallback onTap;
  final Widget trailing;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final String? hintText;
  final VoidCallback? onClearQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = active
        ? AppTheme.primary
        : context.appColors.cardBorder.withValues(alpha: 0.7);
    final bgColor = active
        ? AppTheme.primary.withValues(alpha: 0.07)
        : theme.colorScheme.surfaceContainerLowest.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.35 : 0.9,
          );
    final editing = active && controller != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 6, 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: borderColor,
            width: active ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: active ? AppTheme.primary : context.appColors.textTertiary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (editing)
                    TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: onChanged,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: context.appColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        hintText: hintText,
                        hintStyle: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: context.appColors.textTertiary,
                        ),
                        suffixIcon: controller!.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.close,
                                  size: 18,
                                  color: context.appColors.textTertiary,
                                ),
                                onPressed: onClearQuery,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                tooltip: 'Clear search',
                              )
                            : null,
                        suffixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                    )
                  else
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isPlaceholder
                            ? context.appColors.textTertiary
                            : (isManual ? AppTheme.primary : context.appColors.textPrimary),
                      ),
                    ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _EmptySearchState extends StatelessWidget {
  const _EmptySearchState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 48,
            color: context.appColors.textTertiary.withValues(alpha: 0.3),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: TextStyle(color: context.appColors.textTertiary, fontSize: 14),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _RecentSection extends ConsumerWidget {
  const _RecentSection({required this.onPick});

  final void Function(SearchResult) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cache = ref.watch(cacheServiceProvider);
    ref.watch(cacheVersionProvider);
    final spaceProvider = provider.Provider.of<SpaceViewModel>(context);

    return FutureBuilder<List<String>>(
      future: cache.getRecentWaypoints(),
      builder: (context, snapshot) {
        final puids = snapshot.data ?? const <String>[];
        final recents = puids
            .map(
              (p) =>
                  spaceProvider.pois.where((poi) => poi.puid == p).firstOrNull,
            )
            .whereType<PoiModel>()
            .take(5)
            .toList();
        if (recents.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recents',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.appColors.textTertiary,
              ),
            ),
            const SizedBox(height: 8),
            for (final poi in recents)
              SearchResultCard(
                result: SearchResult(
                  name: poi.name,
                  subtitle: poi.poisType,
                  category: CategoryDeriver.fromPoiType(poi.poisType),
                  score: 100,
                  entityType: 'poi',
                  poi: poi,
                ),
                onTap: () {
                  final space = spaceProvider.spaces
                      .where((s) => s.buid == poi.buid)
                      .firstOrNull;
                  if (space != null && !spaceProvider.isLoading) {
                    onPick(
                      SearchResult(
                        name: poi.name,
                        subtitle: poi.poisType,
                        category: CategoryDeriver.fromPoiType(poi.poisType),
                        score: 100,
                        entityType: 'poi',
                        poi: poi,
                        space: space,
                      ),
                    );
                  } else {
                    onPick(
                      SearchResult(
                        name: poi.name,
                        subtitle: poi.poisType,
                        category: CategoryDeriver.fromPoiType(poi.poisType),
                        score: 100,
                        entityType: 'poi',
                        poi: poi,
                      ),
                    );
                  }
                },
              ),
          ],
        );
      },
    );
  }
}

class _EndpointTile extends StatelessWidget {
  const _EndpointTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected ? AppTheme.primary : context.appColors.cardBorder;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? AppTheme.primary.withValues(alpha: 0.06)
            : context.appColors.cardBackground,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor, width: selected ? 1.4 : 1),
        ),
        child: ListTile(
          leading: Icon(icon, size: 20, color: AppTheme.primary),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 15,
              color: selected ? AppTheme.primary : context.appColors.textPrimary,
            ),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: context.appColors.textTertiary),
          ),
          trailing: Icon(
            selected ? Icons.check_circle : Icons.chevron_right,
            size: 18,
            color: selected ? AppTheme.primary : context.appColors.textTertiary,
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
