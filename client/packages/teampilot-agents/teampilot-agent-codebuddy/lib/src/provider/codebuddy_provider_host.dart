import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../capabilities/session_home_materializer.dart';
import '../widgets/codebuddy_login_dialog.dart';
import 'codebuddy_auth_store.dart';
import 'codebuddy_models_service.dart';

final class CodebuddyProviderHost
    implements ProviderSessionHomeHost, ProviderLoginHost {
  const CodebuddyProviderHost({
    required this.storage,
    this.environment = const AgentHostEnvironment.standard(),
    this.modelsService,
    this.catalog,
    this.labels,
    this.starter,
  });

  final AgentHomeStorage? storage;
  final AgentHostEnvironment environment;
  final CodebuddyModelsService? modelsService;
  final AppProviderCatalog? catalog;
  final CodebuddyLoginLabels Function(BuildContext context)? labels;
  final AgentTransportStarter? starter;

  @override
  String get loginExecutableName => 'codebuddy';

  @override
  List<String> get loginArguments => const [];

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => CodebuddySessionHomeMaterializer(
    storage: storage,
    catalog: catalog,
    modelsService: modelsService,
  ).materializeSessionHome(ctx);

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final home = storage;
    final labels = this.labels;
    final starter = this.starter;
    if (home == null || labels == null || starter == null) {
      throw StateError('CodebuddyProviderHost requires storage/labels/starter');
    }
    return CodebuddyLoginDialog(
      executable: executable,
      arguments: loginArguments,
      store: CodebuddyAuthStore(
        fs: home.fs,
        basePath: home.paths.basePath,
        pathContext: home.fs.pathContext,
      ),
      providerId: provider.id,
      starter: starter,
      labels: labels(context),
    );
  }
}
