import '../../../../l10n/l10n_extensions.dart';
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../../repositories/app_provider_repository.dart';
import '../../../../utils/logging/logger_utils.dart';
import '../../../../widgets/home_storage_scope.dart';
import '../../../io/filesystem.dart';
import '../../../provider/oauth_credential_authority.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/config_profile/config_profile_context.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import '../../../terminal/terminal_transport_starter.dart';

/// Host side of the Grok provider: credential actions, the login terminal and
/// session-home materialization.
final class GrokProviderHost extends GrokProviderCapability
    implements SessionHomeMaterializer {
  GrokProviderHost({
    this.storage,
    this.fallbackCredentialSource,
    this.authority,
    this.adapter,
  });

  final HomeStorage? storage;

  /// App-wide xAI API key used by the ACP capability when a seat has no
  /// provider-bound credential. This only suppresses the pre-launch warning;
  /// headless provisioning still requires its own key or a lease.
  final AcpCredentialSource? fallbackCredentialSource;

  /// Control-plane single owner of the xAI refresh token.
  final OAuthCredentialAuthority? authority;

  /// Injects the lease shim into the session home.
  final GrokCredentialAdapter? adapter;

  GrokAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return GrokAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
      machineHome: home.home,
    );
  }

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    // The Authority, not the presence of a legacy auth.json, owns readiness.
    // `expiring` means the access token is stale but the RT can still mint a
    // lease, so it must not read as "needs sign-in".
    final health = provider.apiKey.trim().isNotEmpty
        ? CredentialHealth.ready
        : authority == null
        ? CredentialHealth.missing
        : await authority!.status(provider.id);
    final ready =
        health != CredentialHealth.missing &&
        health != CredentialHealth.rejected;
    final path = _authStore?.providerAuthDir(provider.id) ?? '';
    final stat = path.isEmpty ? null : await _authStore!.fs.stat(path);
    return CredentialProbe(
      providerId: provider.id,
      status: ready ? CredentialStatus.ready : CredentialStatus.missing,
      credentialPath: path,
      updatedAt: stat != null && stat.isDirectory ? stat.mtime : null,
    );
  }

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    final store = _authStore;
    if (store == null) return CredentialActionResult.serviceUnavailable();
    final target = authority;
    if (kind == ProviderCredentialActionKind.login) {
      if (target == null) return CredentialActionResult.serviceUnavailable();
      final bytes = await store.fs.readBytes(store.loginAuthPath(providerId));
      if (bytes == null || bytes.isEmpty) {
        return CredentialActionResult.failure(
          const CredentialActionFailure(
            code: CredentialActionFailureCode.verifyFailed,
          ),
        );
      }
      if (!await target.importFromLogin(providerId, bytes)) {
        return CredentialActionResult.failure(
          const CredentialActionFailure(
            code: CredentialActionFailureCode.verifyFailed,
          ),
        );
      }
      // The isolated login auth.json still holds an RT copy; after a
      // successful import the control-plane credential.json is the only
      // place a refresh token may live.
      await store.clearLoginAuth(providerId);
      return CredentialActionResult.success;
    }
    if (kind == ProviderCredentialActionKind.importGlobal) {
      if (target == null) return CredentialActionResult.serviceUnavailable();
      final home = input.homeDirectory?.trim() ?? '';
      final importer = home.isEmpty || home == storage?.home
          ? store
          : GrokAuthStore(
              fs: store.fs,
              basePath: store.basePath,
              pathContext: store.pathContext,
              machineHome: home,
            );
      final bytes = await store.fs.readBytes(importer.machineAuthPath);
      if (bytes == null || bytes.isEmpty) {
        return CredentialActionResult.failure(
          const CredentialActionFailure(
            code: CredentialActionFailureCode.verifyFailed,
          ),
        );
      }
      return await target.importFromLogin(providerId, bytes)
          ? CredentialActionResult.success
          : CredentialActionResult.failure(
              const CredentialActionFailure(
                code: CredentialActionFailureCode.verifyFailed,
              ),
            );
    }
    if (kind == ProviderCredentialActionKind.revoke) {
      if (target == null) return CredentialActionResult.serviceUnavailable();
      await target.revoke(providerId);
      return CredentialActionResult.success;
    }
    return CredentialActionResult.unsupported();
  }

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final home = homeStorageOf(context);
    final store = GrokAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
      machineHome: home.home,
    );
    final l10n = context.l10n;
    return GrokLoginDialog(
      executable: executable,
      arguments: loginArguments,
      store: store,
      providerId: provider.id,
      starter: defaultTransportStarter,
      labels: GrokLoginLabels(
        title: l10n.grok.credentialsLoginTitle,
        intro: l10n.grok.credentialsLoginIntro,
        starting: l10n.grok.credentialsLoginStarting,
        failed: (error) => l10n.grok.credentialsLoginFailed(error: error),
        signedIn: l10n.grok.credentialsSignedIn,
        exited: l10n.grok.credentialsLoginExited,
        cancel: l10n.grok.credentialsCancel,
        relaunch: l10n.grok.credentialsRelaunch,
        done: l10n.grok.credentialsDone,
      ),
    );
  }

  // ---- Session-home materialization ----

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths as ConfigProfileDelegate;
    // Must equal GrokCredentialAdapter's session-home dir: the adapter returns
    // `GROK_HOME` from its own computation, and config.toml written anywhere
    // else would be invisible to the agent.
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('grok').value,
      memberId: ctx.memberId ?? ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);

    final provider = await _resolveLaunchProvider(ctx);
    final model = _resolveModel(ctx, provider);
    final configPath = delegate.joinWork(
      configDir,
      GrokConstants.configFileName,
    );
    if (model.isNotEmpty) {
      await mergeGrokTomlSection(
        fs: delegate.fs,
        configPath: configPath,
        section: 'models',
        values: {'default': model},
      );
    }
    await writeGrokIsolationDefaults(delegate.fs, configPath);

    final memberProvider = ctx.member?.provider.trim() ?? '';
    final providerId =
        provider?.id.trim() ??
        (memberProvider.isEmpty
            ? GrokProviderCapability.defaultProviderId
            : memberProvider);
    final apiKey = provider?.apiKey.trim() ?? '';
    final warnings = <String>[];
    final environment = <String, String>{
      GrokConstants.homeEnvKey: configDir,
      if (apiKey.isNotEmpty) GrokConstants.apiKeyEnvKey: apiKey,
    };
    // A new seat must not inherit a token from an earlier launch of the same
    // config dir: grok prefers a signed-in session token over `XAI_API_KEY`,
    // and an OAuth seat must resolve auth from the current lease only.
    await _removeSessionAuth(delegate, configDir);
    if (apiKey.isEmpty) {
      final grokAdapter = adapter;
      if (grokAdapter == null) {
        warnings.add('grok_credentials_missing');
      } else {
        try {
          final leaseContribution = await grokAdapter.materialize(
            ctx,
            providerId: providerId,
          );
          for (final entry in leaseContribution.environment.entries) {
            environment[entry.key] = entry.value;
          }
        } on CredentialUnavailableException catch (error) {
          // Stage 1 pre-launch gate: fail before spawning an agent that would
          // immediately report "not logged in".
          throw GrokCredentialUnavailableException(providerId, error.health);
        } on CredentialTransientException catch (error) {
          // An IdP outage / timeout is not a sign-in problem. Fail the launch
          // with a stable, non-leaking error instead of letting the raw
          // transient (which may quote internal text / token material) reach
          // the UI. The refresh token is intact, so a retry can succeed.
          AppLogger.instance.w(
            'GrokProviderHost: credential refresh temporarily '
            'unavailable for provider $providerId (${error.cause.runtimeType})',
          );
          throw GrokCredentialTransientException(providerId);
        }
      }
    }

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  Future<void> _removeSessionAuth(
    ConfigProfileDelegate delegate,
    String configDir,
  ) async {
    for (final name in [
      GrokConstants.authFileName,
      GrokConstants.authMarkerFileName,
    ]) {
      final path = delegate.joinWork(configDir, name);
      if ((await delegate.fs.stat(path)).exists) {
        await delegate.fs.removeRecursive(path);
      }
    }
  }

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final home = storage;
    if (home == null) return null;
    final resolver = GrokProviderSettingsResolver(
      catalog: AppProviderRepository(
        basePath: (ctx.catalog as ConfigProfilePaths).basePath,
        fs: (ctx.catalog as ConfigProfilePaths).fs,
        storage: home,
      ),
    );
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final fromMember = ctx.member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final byId = await resolver.findById(fromMember);
      if (byId != null) return byId;
    }
    final resolved = ctx.resolvedProviderId?.trim() ?? '';
    if (resolved.isNotEmpty) {
      final byId = await resolver.findById(resolved);
      if (byId != null) return byId;
    }
    final official = await resolver.findById(defaultOfficialProviderId);
    return official ?? resolver.resolveSole();
  }

  String _resolveModel(SessionHomeContext ctx, AppProviderConfig? provider) {
    final fromMember = ctx.member?.model.trim() ?? '';
    if (fromMember.isNotEmpty) return fromMember;
    return provider?.defaultModel.trim() ?? '';
  }
}

/// Launch-time failure: the seat's provider has no usable credential, so an
/// agent must not be spawned. Propagates through `materializeSessionHome` as a
/// session-connect failure; [health] drives the "needs sign-in" row.
final class GrokCredentialUnavailableException implements Exception {
  const GrokCredentialUnavailableException(this.providerId, this.health);

  final String providerId;
  final CredentialHealth health;

  @override
  String toString() =>
      'Grok provider $providerId needs a sign-in (${health.name})';
}

/// Launch-time failure: the control-plane credential refresh is temporarily
/// unavailable (IdP outage / timeout). The stored refresh token is intact, so
/// this is a retry, not a sign-in. Deliberately carries no underlying error
/// text, which must never leak into the session-connect failure UI.
final class GrokCredentialTransientException implements Exception {
  const GrokCredentialTransientException(this.providerId);

  final String providerId;

  @override
  String toString() =>
      'Grok provider $providerId credentials are temporarily unavailable';
}
