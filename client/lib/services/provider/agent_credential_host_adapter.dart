import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/credential_host_request.dart';
import '../provider/provider_credential_host_runner.dart';
import '../storage/home_storage.dart';

/// App implementation of [AgentCredentialHost] over the home runtime plane.
final class AgentCredentialHostAdapter implements AgentCredentialHost {
  AgentCredentialHostAdapter({required this.storage, this.runner});

  final HomeStorage storage;
  final ProviderCredentialHostRunner? runner;

  ProviderCredentialHostRunner get _runner =>
      runner ?? ProviderCredentialHostRunner.forHomeStorage(storage: storage);

  @override
  HostRunRequest buildRequest({
    required String preferencePath,
    required List<String> arguments,
    required Map<String, String> environment,
    String? workingDirectory,
    bool allocateTty = false,
  }) {
    final request = CredentialHostRequest.build(
      preferencePath: preferencePath,
      subcommand: arguments,
      environment: environment,
      storage: storage,
    );
    return HostRunRequest(
      executable: request.executable,
      arguments: request.arguments,
      workingDirectory: workingDirectory ?? request.workingDirectory,
      environment: request.environment,
      includeParentEnvironment: request.includeParentEnvironment,
      allocateTty: allocateTty || request.allocateTty,
    );
  }

  @override
  Future<HostRunResult> run(HostRunRequest request) => _runner.run(request);

  @override
  Future<HostRunResult> runLogin(HostRunRequest request) =>
      _runner.runLogin(request);

  @override
  PathDialect cliPathDialect(String preferencePath) =>
      CredentialHostRequest.cliPathDialect(preferencePath, storage: storage);
}
