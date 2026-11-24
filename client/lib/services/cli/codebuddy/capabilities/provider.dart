import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

import '../../../../l10n/l10n_extensions.dart';
import '../../../../repositories/app_provider_repository.dart';
import '../../../../widgets/home_storage_scope.dart';
import '../../registry/config_profile/config_profile_context.dart';
import '../../../storage/home_storage.dart';
import '../../../terminal/terminal_transport_starter.dart';

final class CodebuddyProviderHost
    implements ProviderSessionHomeHost, ProviderLoginHost {
  CodebuddyProviderHost({required this.storage, this.modelsService});

  final HomeStorage? storage;
  final CodebuddyModelsService? modelsService;

  static const configDirEnvKey =
      CodebuddySessionHomeMaterializer.configDirEnvKey;

  @override
  String get loginExecutableName => 'codebuddy';

  @override
  List<String> get loginArguments => const [];

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) {
    final home = storage;
    final catalogPaths = ctx.catalog is ConfigProfilePaths
        ? ctx.catalog as ConfigProfilePaths
        : null;
    final catalog = home == null
        ? null
        : AppProviderRepository(
            basePath: catalogPaths?.basePath ?? home.paths.basePath,
            fs: catalogPaths?.fs ?? home.fs,
            storage: home,
          );
    return CodebuddySessionHomeMaterializer(
      storage: home,
      catalog: catalog,
      modelsService: modelsService,
    ).materializeSessionHome(ctx);
  }

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final storage = homeStorageOf(context);
    final store = CodebuddyAuthStore(
      fs: storage.fs,
      basePath: storage.paths.basePath,
      pathContext: storage.fs.pathContext,
    );
    final l10n = context.l10n;
    return CodebuddyLoginDialog(
      executable: executable,
      arguments: loginArguments,
      store: store,
      providerId: provider.id,
      starter: defaultTransportStarter,
      labels: CodebuddyLoginLabels(
        title: l10n.codebuddy.credentialsLoginTitle,
        intro: l10n.codebuddy.credentialsLoginIntro,
        starting: l10n.codebuddy.credentialsLoginStarting,
        failed: (error) => l10n.codebuddy.credentialsLoginFailed(error: error),
        exited: l10n.codebuddy.credentialsLoginExited,
        cancel: l10n.codebuddy.credentialsCancel,
        sendLogin: l10n.codebuddy.credentialsSendLogin,
        done: l10n.codebuddy.credentialsDone,
        retry: l10n.codebuddy.credentialsRetry,
      ),
    );
  }
}
