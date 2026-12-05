import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../models/mcp_probe_snapshot.dart';
import '../models/mcp_server.dart';
import '../repositories/mcp_repository.dart';
import '../services/mcp/mcp_dart_probe_handshake.dart';
import '../services/mcp/mcp_import_service.dart';
import '../services/mcp/mcp_oauth_service.dart';
import '../services/mcp/mcp_server_probe_service.dart';
import '../services/storage/home_storage.dart';
import '../utils/logging/logger.dart';

enum McpLoadStatus { idle, loading, ready, error }

class McpState extends Equatable {
  const McpState({
    this.servers = const [],
    this.status = McpLoadStatus.idle,
    this.errorMessage,
    this.busyIds = const {},
    this.probes = const {},
  });

  final List<McpServer> servers;
  final McpLoadStatus status;
  final String? errorMessage;
  final Set<String> busyIds;
  final Map<String, McpProbeSnapshot> probes;

  McpState copyWith({
    List<McpServer>? servers,
    McpLoadStatus? status,
    String? errorMessage,
    bool clearError = false,
    Set<String>? busyIds,
    Map<String, McpProbeSnapshot>? probes,
  }) => McpState(
    servers: servers ?? this.servers,
    status: status ?? this.status,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    busyIds: busyIds ?? this.busyIds,
    probes: probes ?? this.probes,
  );

  @override
  List<Object?> get props => [servers, status, errorMessage, busyIds, probes];
}

class McpCubit extends Cubit<McpState> {
  McpCubit(
    this._repository, {
    required HomeStorage storage,
    required McpOAuthService oauthService,

    /// Called after a catalog MCP is deleted or disabled so workspace/team
    /// bindings can be dropped. Re-enabling does not restore those bindings.
    Future<void> Function(String mcpId)? onMcpUnbound,
    McpImportService? importService,
    List<McpImportSource> importSources = const [],
    McpServerProbeService? probeService,
  }) : _onMcpUnbound = onMcpUnbound,
       _oauthService = oauthService,
       _importService =
           importService ??
           McpImportService(storage: storage, sources: importSources),
       _probe =
           probeService ??
           McpServerProbeService(
             handshake: McpDartProbeHandshake(
               storage: storage,
               oauthService: oauthService,
             ),
           ),
       super(const McpState());

  final McpRepository _repository;
  final McpOAuthService _oauthService;
  final Future<void> Function(String mcpId)? _onMcpUnbound;
  final McpImportService _importService;
  final McpServerProbeService _probe;

  McpOAuthService get oauthService => _oauthService;

  Future<void> loadAll() async {
    emit(state.copyWith(status: McpLoadStatus.loading, clearError: true));
    try {
      final servers = await _repository.loadAll();
      emit(
        state.copyWith(
          servers: servers,
          status: McpLoadStatus.ready,
          clearError: true,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(status: McpLoadStatus.error, errorMessage: e.toString()),
      );
    }
  }

  Future<void> toggleEnabled(McpServer server, bool enabled) async {
    await upsert(server.copyWith(enabled: enabled));
  }

  Future<bool> upsert(McpServer server) async {
    final busy = {...state.busyIds, server.id};
    emit(state.copyWith(busyIds: busy));
    try {
      final saved = await _repository.upsert(server);
      final list = [...state.servers.where((s) => s.id != saved.id), saved];
      emit(state.copyWith(servers: list, clearError: true));
      if (!saved.enabled) {
        _probe.cancel(saved.id);
        _clearProbe(saved.id);
        await _onMcpUnbound?.call(saved.id);
      }
      return true;
    } on McpValidationException catch (e) {
      emit(state.copyWith(errorMessage: e.errors.join('\n')));
      return false;
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      return false;
    } finally {
      final nextBusy = {...state.busyIds}..remove(server.id);
      emit(state.copyWith(busyIds: nextBusy));
    }
  }

  Future<void> delete(String id) async {
    final busy = {...state.busyIds, id};
    emit(state.copyWith(busyIds: busy));
    try {
      await _repository.deleteById(id);
      emit(
        state.copyWith(
          servers: state.servers.where((s) => s.id != id).toList(),
          clearError: true,
        ),
      );
      _probe.cancel(id);
      _clearProbe(id);
      await _onMcpUnbound?.call(id);
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
    } finally {
      final nextBusy = {...state.busyIds}..remove(id);
      emit(state.copyWith(busyIds: nextBusy));
    }
  }

  Future<McpImportPreview> previewImport() =>
      _importService.previewAgainst(state.servers);

  Future<bool> applyImport(
    McpImportPreview preview, {
    bool overwriteConflicts = false,
  }) async {
    try {
      final catalog = await _repository.catalogService();
      await _importService.applyPreview(
        preview,
        overwriteConflicts: overwriteConflicts,
        catalog: catalog,
      );
      await loadAll();
      return true;
    } catch (e) {
      emit(state.copyWith(errorMessage: e.toString()));
      return false;
    }
  }

  void clearError() => emit(state.copyWith(clearError: true));

  Future<void> probeEnabled() =>
      _probe.probeEnabled(state.servers, onSnapshot: _setProbe);

  Future<void> refreshAll() =>
      _probe.refreshAll(state.servers, onSnapshot: _setProbe);

  Future<void> probeOne(String id) async {
    final server = state.servers.where((s) => s.id == id).firstOrNull;
    if (server == null || !server.enabled) {
      _clearProbe(id);
      return;
    }
    await _probe.probeOne(server, onSnapshot: _setProbe);
  }

  void _setProbe(String id, McpProbeSnapshot snap) {
    if (isClosed) return;
    final next = Map<String, McpProbeSnapshot>.from(state.probes)..[id] = snap;
    emit(state.copyWith(probes: next));
  }

  void _clearProbe(String id) {
    if (isClosed || !state.probes.containsKey(id)) return;
    final next = Map<String, McpProbeSnapshot>.from(state.probes)..remove(id);
    emit(state.copyWith(probes: next));
  }

  @override
  Future<void> close() async {
    await super.close();
    await _probe.close();
  }

  /// TeamHub clone path: upsert one template MCP dep and refresh cubit state.
  Future<String?> installTeamDependency(McpDependencyRef ref) async {
    final busy = {...state.busyIds, ref.id};
    emit(state.copyWith(busyIds: busy, clearError: true));
    try {
      final existing = await _repository.findById(ref.id);
      if (existing != null) {
        final list = [
          ...state.servers.where((s) => s.id != existing.id),
          existing,
        ];
        emit(state.copyWith(servers: list, clearError: true));
        return existing.id;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final saved = await _repository.upsert(
        McpServer(
          id: ref.id,
          name: ref.name,
          description: ref.description,
          server: ref.server,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final list = [...state.servers.where((s) => s.id != saved.id), saved];
      emit(state.copyWith(servers: list, clearError: true));
      return saved.id;
    } catch (e) {
      appLogger.w('[team-hub] mcp dep ${ref.name} failed: $e');
      return null;
    } finally {
      final nextBusy = {...state.busyIds}..remove(ref.id);
      emit(state.copyWith(busyIds: nextBusy));
    }
  }
}
