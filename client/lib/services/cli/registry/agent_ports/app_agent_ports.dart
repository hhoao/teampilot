import '../../../../repositories/app_provider_repository.dart';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../chat/team_bus/mcp/bus_bridge_locator.dart';
import '../../../provider/config_profile_infrastructure.dart';
import '../../../storage/home_storage.dart';
import '../../../io/filesystem.dart';
import '../../../io/local_filesystem.dart';
import '../../../storage/storage_failure.dart';
import 'app_agent_logger.dart';
import 'ssh_login_hooks.dart';

/// Builds the host-side `AgentPorts` for the production registry.
///
/// `AgentContext` requires all eight groups non-null, so every group is
/// provided. Only `fileSystem` / `logger` / `processRunner` have real host
/// mappings. `storage.readJson/writeJson` is a sync signature with no real
/// caller (the host filesystem is async); `hookRuntime` / `modelCatalog` /
/// `acpRuntime` / `localization` likewise have no real call site and their
/// signatures do not match the app engines (`GlueScriptBuilder.build` takes
/// policy/innerCommand/dialect). Per Spec 1/1B §19.3#2 we do **not** guess
/// those signatures — they are honest no-ops with a note, to be grown from
/// real call sites in 10.2/10.3.
final class AppAgentPorts {
  AppAgentPorts._();

  /// Lets headless capabilities that only received storage resolve providers.
  ///
  /// Installed by [build] and by the test harness (which configures the
  /// registry without going through `build`).
  static void installCatalogHost(HomeStorage storage) {
    AgentProviderCatalogHost.factory = (home) => AppProviderRepository(
      basePath: home.rootPath,
      fs: home.fs as Filesystem,
      storage: home as HomeStorage,
    );
    AgentProviderCatalogHost.launchFactory =
        ({
          required AgentHomeStorage storage,
          required String basePath,
          required AgentWritableFileSystem fs,
        }) => AppProviderRepository(
          basePath: basePath,
          fs: fs as Filesystem,
          storage: storage as HomeStorage,
        );
  }

  static AgentPorts build({required HomeStorage storage}) {
    AgentLog.install(const AppAgentLogger());
    installCatalogHost(storage);
    AgentProfileInfrastructureHost.installFactory(
      (home) => _ProfileInfrastructureAdapter(
        ConfigProfileInfrastructure(
          basePath: home.rootPath,
          layout: RuntimeLayout(
            teampilotRoot: home.rootPath,
            fs: home.fs as Filesystem,
          ),
          storage: home as HomeStorage,
        ),
      ),
    );
    AgentHostHooks.isTransportFailure = isStorageTransportFailure;
    AgentHostHooks.diskFileSystem = (fs) =>
        fs is Filesystem ? filesystemDisk(fs) : fs;
    AgentHostHooks.isSymlinkStat = (stat) => stat is FsStat && stat.isSymlink;
    AgentHostHooks.localFileSystem = LocalFilesystem.new;
    AgentHostHooks.isLocalFileSystem = (fs) => fs is LocalFilesystem;
    AgentHostHooks.busBridgePath = (home) =>
        home is HomeStorage && home.context.mode != StorageBackendMode.native
            ? null
            : BusBridgeLocator.resolve();
    AgentHostHooks.sshLoginContext = buildSshLoginContext;
    return AgentPorts(
      fileSystem: storage.fs,
      logger: const AppAgentLogger(),
      storage: _HomeStorageAdapter(storage),
      processRunner: _ProcessRunnerAdapter(),
      hookRuntime: const _NoopHookRuntime(),
      modelCatalog: const _EmptyModelCatalog(),
      acpRuntime: const _NullAcpRuntime(),
      localization: const _KeyLocalization(),
    );
  }
}

final class _HomeStorageAdapter implements AgentStorage {
  _HomeStorageAdapter(this._storage);

  final HomeStorage _storage;

  @override
  String homeDirectory() => _storage.home;

  /// Sync signature, async host filesystem: no real caller yet (§19.3#2).
  @override
  Map<String, Object?>? readJson(String path) => null;

  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _ProcessRunnerAdapter implements AgentProcessRunner {
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) {
    final result = Process.runSync(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return (
      exitCode: result.exitCode,
      stdout: result.stdout.toString(),
      stderr: result.stderr.toString(),
    );
  }
}

/// No real caller yet: the app renders glue scripts via
/// `GlueScriptBuilder.build(policy:…, innerCommand:…, dialect:…)`, a different
/// shape. Return an empty script rather than guessing (§19.3#2).
final class _NoopHookRuntime implements AgentHookRuntime {
  const _NoopHookRuntime();

  @override
  String renderGlueScript(String hookId, String event, String command) => '';
}

final class _EmptyModelCatalog implements AgentModelCatalog {
  const _EmptyModelCatalog();

  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
}

final class _NullAcpRuntime implements AgentAcpRuntime {
  const _NullAcpRuntime();

  @override
  String? locateAdapter(AgentId id) => null;
}

/// No global `AppLocalizations` exists; the host passes l10n explicitly at UI
/// call sites. Echo the key so callers see a stable identifier (§19.3#2).
final class _KeyLocalization implements AgentLocalization {
  const _KeyLocalization();

  @override
  String label(String key) => key;
}

final class _ProfileInfrastructureAdapter implements AgentProfileInfrastructure {
  _ProfileInfrastructureAdapter(this._infra);

  final ConfigProfileInfrastructure _infra;

  @override
  String get flashskyaiLlmConfigFile => _infra.layout.appFlashskyaiLlmConfigFile;

  @override
  Future<Map<String, Object?>> metadataWithTrustedProjects({
    required String metadataPath,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required Iterable<String> directories,
  }) => _infra.metadataWithTrustedProjects(
    metadataPath: metadataPath,
    defaultMetadata: defaultMetadata,
    defaultProjectConfig: defaultProjectConfig,
    directories: directories,
  );
}
