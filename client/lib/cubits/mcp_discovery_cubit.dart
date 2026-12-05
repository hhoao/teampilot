import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../models/mcp_catalog_listing.dart';
import '../models/mcp_registry_source.dart';
import '../services/catalog/catalog_error_sanitizer.dart';
import '../services/catalog/catalog_sort_comparator.dart';
import '../services/discovery/discovery_refresh_policy.dart';
import '../services/mcp/mcp_discovery_disk_cache_service.dart';
import '../services/mcp/mcp_registry_browse_service.dart';
import '../services/mcp/mcp_registry_config_service.dart';
import '../services/mcp/smithery_mcp_service.dart';
import '../services/storage/home_storage.dart';
import 'discovery_settings_cubit.dart';

enum McpDiscoverySource { all, builtin, smithery, official }

class _RemoteSourceSnapshot {
  List<McpCatalogListing> items = [];
  String query = '';
  int syncedAtMs = 0;
  int smitheryPage = 1;
  int smitheryTotalPages = 1;
  String? registryCursor;
  String? registryNextCursor;
}

class McpDiscoveryState extends Equatable {
  McpDiscoveryState({
    this.source = McpDiscoverySource.all,
    this.query = '',
    this.registryConfig,
    this.remoteItems = const [],
    this.smitheryItems = const [],
    this.officialItems = const [],
    this.loading = false,
    this.errorMessage,
    this.smitheryPage = 1,
    this.smitheryTotalPages = 1,
    this.registryCursor,
    this.registryNextCursor,
    this.discoverySort = CatalogSortKey.adoption,
    List<CatalogSourceFailure> discoveryFailures = const [],
  }) : discoveryFailures = List.unmodifiable(discoveryFailures);

  final McpDiscoverySource source;
  final String query;
  final McpRegistrySourcesConfig? registryConfig;
  final List<McpCatalogListing> remoteItems;
  final List<McpCatalogListing> smitheryItems;
  final List<McpCatalogListing> officialItems;
  final bool loading;
  final String? errorMessage;
  final int smitheryPage;
  final int smitheryTotalPages;
  final String? registryCursor;
  final String? registryNextCursor;
  final CatalogSortKey discoverySort;
  final List<CatalogSourceFailure> discoveryFailures;

  McpRegistrySourceConfig? remoteSourceFor(McpDiscoverySource target) {
    final config = registryConfig;
    if (config == null) return null;
    return switch (target) {
      McpDiscoverySource.smithery => config.byKind(
        McpRegistrySourceKind.smithery,
      ),
      McpDiscoverySource.official => config.byKind(
        McpRegistrySourceKind.officialRegistry,
      ),
      McpDiscoverySource.all || McpDiscoverySource.builtin => null,
    };
  }

  McpRegistrySourceConfig? get activeRemoteSource => remoteSourceFor(source);

  bool get remoteDisabled =>
      (source == McpDiscoverySource.smithery ||
          source == McpDiscoverySource.official) &&
      (activeRemoteSource == null || !activeRemoteSource!.enabled);

  bool get hasMore => source == McpDiscoverySource.smithery
      ? smitheryPage < smitheryTotalPages
      : source == McpDiscoverySource.official
      ? (registryNextCursor != null && registryNextCursor!.isNotEmpty)
      : false;

  McpDiscoveryState copyWith({
    McpDiscoverySource? source,
    String? query,
    McpRegistrySourcesConfig? registryConfig,
    List<McpCatalogListing>? remoteItems,
    List<McpCatalogListing>? smitheryItems,
    List<McpCatalogListing>? officialItems,
    bool? loading,
    String? errorMessage,
    bool clearError = false,
    int? smitheryPage,
    int? smitheryTotalPages,
    String? registryCursor,
    String? registryNextCursor,
    bool clearRegistryCursor = false,
    CatalogSortKey? discoverySort,
    List<CatalogSourceFailure>? discoveryFailures,
  }) => McpDiscoveryState(
    source: source ?? this.source,
    query: query ?? this.query,
    registryConfig: registryConfig ?? this.registryConfig,
    remoteItems: remoteItems ?? this.remoteItems,
    smitheryItems: smitheryItems ?? this.smitheryItems,
    officialItems: officialItems ?? this.officialItems,
    loading: loading ?? this.loading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    smitheryPage: smitheryPage ?? this.smitheryPage,
    smitheryTotalPages: smitheryTotalPages ?? this.smitheryTotalPages,
    registryCursor: clearRegistryCursor
        ? null
        : (registryCursor ?? this.registryCursor),
    registryNextCursor: registryNextCursor ?? this.registryNextCursor,
    discoverySort: discoverySort ?? this.discoverySort,
    discoveryFailures: discoveryFailures ?? this.discoveryFailures,
  );

  @override
  List<Object?> get props => [
    source,
    query,
    registryConfig,
    remoteItems,
    smitheryItems,
    officialItems,
    loading,
    errorMessage,
    smitheryPage,
    smitheryTotalPages,
    registryCursor,
    registryNextCursor,
    discoverySort,
    discoveryFailures,
  ];
}

class McpDiscoveryCubit extends Cubit<McpDiscoveryState> {
  McpDiscoveryCubit({
    required HomeStorage storage,
    McpRegistryConfigService? registryConfig,
    SmitheryMcpService? smithery,
    McpRegistryBrowseService? registry,
    McpDiscoveryDiskCacheService? diskCache,
    DiscoverySettingsCubit? discoverySettings,
  }) : _registryConfig =
           registryConfig ??
           McpRegistryConfigService(
             teampilotRoot: storage.appDataRoot,
             fs: storage.fs,
           ),
       _smithery = smithery ?? SmitheryMcpService(),
       _registry = registry ?? McpRegistryBrowseService(),
       _diskCache = diskCache ?? McpDiscoveryDiskCacheService(storage: storage),
       _discoverySettings = discoverySettings,
       super(McpDiscoveryState());

  final McpRegistryConfigService _registryConfig;
  final SmitheryMcpService _smithery;
  final McpRegistryBrowseService _registry;
  final McpDiscoveryDiskCacheService _diskCache;
  final DiscoverySettingsCubit? _discoverySettings;

  bool _autoRefreshEnabled() =>
      _discoverySettings?.state.autoRefreshEnabled ?? false;

  final Map<McpDiscoverySource, _RemoteSourceSnapshot> _remoteSnapshots = {
    McpDiscoverySource.smithery: _RemoteSourceSnapshot(),
    McpDiscoverySource.official: _RemoteSourceSnapshot(),
  };

  @override
  Future<void> close() {
    _smithery.close();
    _registry.close();
    return super.close();
  }

  Future<void> initialize() async {
    final config = await _registryConfig.load();
    emit(state.copyWith(registryConfig: config, clearError: true));
    await _hydrateFromDisk();
    await _warmRemoteCaches();
  }

  /// Changes only presentation order; sorting never starts a network request.
  void setDiscoverySort(CatalogSortKey sort) {
    if (sort == state.discoverySort) return;
    for (final source in [
      McpDiscoverySource.smithery,
      McpDiscoverySource.official,
    ]) {
      final snapshot = _remoteSnapshots[source]!;
      snapshot.items = _sortItems(snapshot.items, sort);
    }
    emit(
      state.copyWith(
        discoverySort: sort,
        remoteItems: _sortItems(state.remoteItems, sort),
        smitheryItems: _sortItems(state.smitheryItems, sort),
        officialItems: _sortItems(state.officialItems, sort),
      ),
    );
  }

  void setSource(McpDiscoverySource next) {
    if (next == state.source) return;
    _persistActiveRemoteSnapshot();

    if (next == McpDiscoverySource.builtin) {
      emit(
        state.copyWith(
          source: next,
          query: '',
          remoteItems: const [],
          loading: false,
          clearError: true,
          smitheryPage: 1,
          smitheryTotalPages: 1,
          clearRegistryCursor: true,
          registryNextCursor: null,
        ),
      );
      return;
    }

    if (next == McpDiscoverySource.all) {
      emit(
        state.copyWith(
          source: next,
          remoteItems: const [],
          loading: false,
          clearError: true,
        ),
      );
      _warmRemoteCaches();
      return;
    }

    final snapshot = _remoteSnapshots[next]!;
    emit(
      state.copyWith(
        source: next,
        remoteItems: _sortItems(snapshot.items, state.discoverySort),
        smitheryPage: snapshot.smitheryPage,
        smitheryTotalPages: snapshot.smitheryTotalPages,
        registryCursor: snapshot.registryCursor,
        registryNextCursor: snapshot.registryNextCursor,
        loading: false,
        clearError: true,
      ),
    );
    if (snapshot.items.isEmpty || snapshot.query != state.query) {
      loadRemote(reset: true);
    }
  }

  Future<void> setQuery(String value) async {
    emit(state.copyWith(query: value, clearError: true));
    if (state.source == McpDiscoverySource.builtin ||
        state.source == McpDiscoverySource.all) {
      return;
    }
    final source = state.source;
    final snapshot = _remoteSnapshots[source]!;
    if (snapshot.items.isNotEmpty && snapshot.query == value) {
      emit(
        state.copyWith(
          remoteItems: _sortItems(snapshot.items, state.discoverySort),
        ),
      );
      return;
    }
    if (value.isEmpty) {
      final cacheKey = _cacheKeyFor(source);
      if (cacheKey != null) {
        await _hydrateSourceFromDisk(source, cacheKey);
        if (snapshot.items.isNotEmpty && snapshot.query.isEmpty) {
          emit(
            state.copyWith(
              remoteItems: _sortItems(snapshot.items, state.discoverySort),
              smitheryPage: snapshot.smitheryPage,
              smitheryTotalPages: snapshot.smitheryTotalPages,
              registryCursor: snapshot.registryCursor,
              registryNextCursor: snapshot.registryNextCursor,
            ),
          );
          return;
        }
      }
    }
    await loadRemote(reset: true);
  }

  Future<void> refreshRemote() async {
    switch (state.source) {
      case McpDiscoverySource.all:
        emit(state.copyWith(loading: true, clearError: true));
        await Future.wait([
          _loadRemoteSource(McpDiscoverySource.smithery, reset: true),
          _loadRemoteSource(McpDiscoverySource.official, reset: true),
        ]);
        emit(state.copyWith(loading: false));
      case McpDiscoverySource.builtin:
        return;
      case McpDiscoverySource.smithery:
      case McpDiscoverySource.official:
        await loadRemote(reset: true);
    }
  }

  Future<void> loadRemote({bool reset = true}) async {
    final source = state.source;
    if (source != McpDiscoverySource.smithery &&
        source != McpDiscoverySource.official) {
      return;
    }
    await _loadRemoteSource(source, reset: reset);
  }

  Future<void> loadMore() async {
    if (state.loading || !state.hasMore) return;
    if (state.source == McpDiscoverySource.smithery) {
      emit(state.copyWith(smitheryPage: state.smitheryPage + 1));
    } else if (state.source == McpDiscoverySource.official) {
      emit(state.copyWith(registryCursor: state.registryNextCursor));
    } else {
      return;
    }
    await loadRemote(reset: false);
  }

  Future<void> _hydrateFromDisk() async {
    await Future.wait([
      _hydrateSourceFromDisk(
        McpDiscoverySource.smithery,
        mcpDiscoveryCacheSmithery,
      ),
      _hydrateSourceFromDisk(
        McpDiscoverySource.official,
        mcpDiscoveryCacheOfficial,
      ),
    ]);
    emit(
      state.copyWith(
        smitheryItems: _sortItems(
          _remoteSnapshots[McpDiscoverySource.smithery]!.items,
          state.discoverySort,
        ),
        officialItems: _sortItems(
          _remoteSnapshots[McpDiscoverySource.official]!.items,
          state.discoverySort,
        ),
      ),
    );
  }

  Future<void> _hydrateSourceFromDisk(
    McpDiscoverySource source,
    String cacheKey,
  ) async {
    final cached = await _diskCache.read(cacheKey);
    if (cached == null || cached.query.isNotEmpty) return;
    final snapshot = _remoteSnapshots[source]!;
    snapshot
      ..items = _sortItems(cached.items, state.discoverySort)
      ..query = cached.query
      ..syncedAtMs = cached.syncedAtMs
      ..smitheryPage = cached.smitheryPage
      ..smitheryTotalPages = cached.smitheryTotalPages
      ..registryCursor = cached.registryCursor
      ..registryNextCursor = cached.registryNextCursor;
  }

  Future<void> _warmRemoteCaches() async {
    if (state.loading) return;
    final ttl = _autoRefreshEnabled() ? kDiscoveryAutoRefreshTtl : null;
    final needsSmithery = _needsWarm(McpDiscoverySource.smithery, ttl);
    final needsOfficial = _needsWarm(McpDiscoverySource.official, ttl);
    if (!needsSmithery && !needsOfficial) return;

    emit(state.copyWith(loading: true, clearError: true));
    await Future.wait([
      if (needsSmithery)
        _loadRemoteSource(McpDiscoverySource.smithery, reset: true),
      if (needsOfficial)
        _loadRemoteSource(McpDiscoverySource.official, reset: true),
    ]);
    emit(state.copyWith(loading: false));
  }

  /// 手动模式（ttl == null）：有缓存即不拉取；自动模式：缓存超过
  /// TTL 才算过期。无缓存（首次）总是拉取。
  bool _needsWarm(McpDiscoverySource source, Duration? ttl) {
    final snapshot = _remoteSnapshots[source]!;
    if (snapshot.items.isEmpty) return true;
    if (ttl == null) return false;
    return DateTime.now().millisecondsSinceEpoch - snapshot.syncedAtMs >=
        ttl.inMilliseconds;
  }

  Future<void> _loadRemoteSource(
    McpDiscoverySource source, {
    required bool reset,
  }) async {
    assert(
      source == McpDiscoverySource.smithery ||
          source == McpDiscoverySource.official,
    );

    final registrySource = state.remoteSourceFor(source);
    if (registrySource == null || !registrySource.enabled) {
      _clearRemoteSnapshot(source);
      _syncSnapshotToState(source);
      return;
    }

    final snapshot = _remoteSnapshots[source]!;
    final query = state.source == source ? state.query : snapshot.query;
    final activeView = state.source == source;

    if (activeView) {
      emit(
        state.copyWith(
          loading: true,
          clearError: true,
          // Keep the previous content visible while a refresh is in flight.
          remoteItems: state.remoteItems,
          smitheryPage: reset && source == McpDiscoverySource.smithery
              ? 1
              : state.smitheryPage,
          registryCursor: reset && source == McpDiscoverySource.official
              ? null
              : state.registryCursor,
          registryNextCursor: reset && source == McpDiscoverySource.official
              ? null
              : state.registryNextCursor,
        ),
      );
    }

    try {
      if (source == McpDiscoverySource.smithery) {
        final page = reset
            ? 1
            : (activeView ? state.smitheryPage : snapshot.smitheryPage);
        final result = await _smithery.search(
          query,
          baseUrl: registrySource.baseUrl,
          apiToken: registrySource.apiToken,
          page: page,
        );
        snapshot.items = _sortItems(
          reset ? result.items : [...snapshot.items, ...result.items],
          state.discoverySort,
        );
        snapshot.query = query;
        snapshot.smitheryPage = result.page;
        snapshot.smitheryTotalPages = result.totalPages;
        snapshot.registryCursor = null;
        snapshot.registryNextCursor = null;

        emit(
          state.copyWith(
            smitheryItems: List<McpCatalogListing>.from(snapshot.items),
            remoteItems: activeView
                ? List<McpCatalogListing>.from(snapshot.items)
                : state.remoteItems,
            smitheryPage: result.page,
            smitheryTotalPages: result.totalPages,
            loading: activeView ? false : state.loading,
            clearError: true,
          ),
        );
        _clearSourceFailure(source);
      } else {
        final cursor = reset
            ? null
            : (activeView ? state.registryCursor : snapshot.registryCursor);
        final result = await _registry.search(
          query,
          baseUrl: registrySource.baseUrl,
          cursor: cursor,
        );
        snapshot.items = _sortItems(
          reset ? result.items : [...snapshot.items, ...result.items],
          state.discoverySort,
        );
        snapshot.query = query;
        snapshot.registryCursor = cursor;
        snapshot.registryNextCursor = result.nextCursor;

        emit(
          state.copyWith(
            officialItems: List<McpCatalogListing>.from(snapshot.items),
            remoteItems: activeView
                ? List<McpCatalogListing>.from(snapshot.items)
                : state.remoteItems,
            registryCursor: cursor,
            registryNextCursor: result.nextCursor,
            loading: activeView ? false : state.loading,
            clearError: true,
          ),
        );
        _clearSourceFailure(source);
      }
      await _persistSnapshotToDisk(source);
    } catch (e) {
      _recordSourceFailure(source, e);
      if (activeView) {
        final hasItems = state.remoteItems.isNotEmpty;
        emit(
          state.copyWith(
            loading: false,
            clearError: hasItems,
            errorMessage: hasItems
                ? null
                : CatalogErrorSanitizer.sanitize(e.toString()),
          ),
        );
      }
    }
  }

  void _persistActiveRemoteSnapshot() {
    final source = state.source;
    if (source != McpDiscoverySource.smithery &&
        source != McpDiscoverySource.official) {
      return;
    }
    final snapshot = _remoteSnapshots[source]!;
    snapshot.items = _sortItems(state.remoteItems, state.discoverySort);
    snapshot.query = state.query;
    snapshot.smitheryPage = state.smitheryPage;
    snapshot.smitheryTotalPages = state.smitheryTotalPages;
    snapshot.registryCursor = state.registryCursor;
    snapshot.registryNextCursor = state.registryNextCursor;
    _syncSnapshotToState(source);
    unawaited(_persistSnapshotToDisk(source));
  }

  Future<void> _persistSnapshotToDisk(McpDiscoverySource source) async {
    final cacheKey = _cacheKeyFor(source);
    if (cacheKey == null) return;
    final snapshot = _remoteSnapshots[source]!;
    if (snapshot.query.isNotEmpty) return;
    snapshot.syncedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _diskCache.write(
      sourceKey: cacheKey,
      snapshot: McpDiscoveryDiskSnapshot(
        items: List<McpCatalogListing>.from(snapshot.items),
        query: snapshot.query,
        syncedAtMs: DateTime.now().millisecondsSinceEpoch,
        smitheryPage: snapshot.smitheryPage,
        smitheryTotalPages: snapshot.smitheryTotalPages,
        registryCursor: snapshot.registryCursor,
        registryNextCursor: snapshot.registryNextCursor,
      ),
    );
  }

  void _syncSnapshotToState(McpDiscoverySource source) {
    final snapshot = _remoteSnapshots[source]!;
    emit(
      state.copyWith(
        smitheryItems: source == McpDiscoverySource.smithery
            ? _sortItems(snapshot.items, state.discoverySort)
            : state.smitheryItems,
        officialItems: source == McpDiscoverySource.official
            ? _sortItems(snapshot.items, state.discoverySort)
            : state.officialItems,
      ),
    );
  }

  void _clearRemoteSnapshot(McpDiscoverySource source) {
    final snapshot = _remoteSnapshots[source]!;
    snapshot
      ..items = []
      ..query = ''
      ..smitheryPage = 1
      ..smitheryTotalPages = 1
      ..registryCursor = null
      ..registryNextCursor = null;
    _syncSnapshotToState(source);
    _clearSourceFailure(source);
    final cacheKey = _cacheKeyFor(source);
    if (cacheKey != null) {
      unawaited(_diskCache.delete(cacheKey));
    }
    if (state.source == source) {
      emit(
        state.copyWith(remoteItems: const [], loading: false, clearError: true),
      );
    }
  }

  String? _cacheKeyFor(McpDiscoverySource source) => switch (source) {
    McpDiscoverySource.smithery => mcpDiscoveryCacheSmithery,
    McpDiscoverySource.official => mcpDiscoveryCacheOfficial,
    McpDiscoverySource.all || McpDiscoverySource.builtin => null,
  };

  List<McpCatalogListing> _sortItems(
    Iterable<McpCatalogListing> items,
    CatalogSortKey sort,
  ) {
    final sorted = List<McpCatalogListing>.from(items);
    sorted.sort(
      (a, b) => CatalogSortComparator.compare(
        _McpCatalogEntry(a),
        _McpCatalogEntry(b),
        sort,
      ),
    );
    return sorted;
  }

  void _recordSourceFailure(McpDiscoverySource source, Object error) {
    final failure = CatalogSourceFailure(
      sourceId: _sourceId(source),
      sourceLabel: _sourceLabel(source),
      message: CatalogErrorSanitizer.sanitize(error.toString()),
    );
    final failures = [
      ...state.discoveryFailures.where(
        (item) => item.sourceId != failure.sourceId,
      ),
      failure,
    ];
    emit(state.copyWith(discoveryFailures: failures));
  }

  void _clearSourceFailure(McpDiscoverySource source) {
    final sourceId = _sourceId(source);
    final failures = state.discoveryFailures
        .where((item) => item.sourceId != sourceId)
        .toList(growable: false);
    if (failures.length == state.discoveryFailures.length) return;
    emit(state.copyWith(discoveryFailures: failures));
  }

  String _sourceId(McpDiscoverySource source) => switch (source) {
    McpDiscoverySource.smithery => 'smithery',
    McpDiscoverySource.official => 'official',
    McpDiscoverySource.all || McpDiscoverySource.builtin => source.name,
  };

  String _sourceLabel(McpDiscoverySource source) => switch (source) {
    McpDiscoverySource.smithery => 'Smithery',
    McpDiscoverySource.official => 'Official MCP Registry',
    McpDiscoverySource.all => 'All MCP catalogs',
    McpDiscoverySource.builtin => 'Built-in MCP catalog',
  };
}

class _McpCatalogEntry implements CatalogEntry {
  _McpCatalogEntry(this.listing);

  final McpCatalogListing listing;

  @override
  String get id => listing.id;

  @override
  CatalogResourceKind get kind => CatalogResourceKind.mcp;

  @override
  String get name => listing.title;

  @override
  String get description => listing.description;

  @override
  String? get sourceLabel => listing.source.name;

  @override
  String? get author => null;

  @override
  List<String> get tags => listing.tags;

  @override
  CatalogMetrics get metrics => listing.metrics;
}
