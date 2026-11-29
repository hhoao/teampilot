import '../agent_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract interface class ProviderLlmConfigCapability
    implements AgentCapability {
  LlmConfig buildLlmConfig(AppProviderConfig provider);

  Map<String, Object?> configWithModels(
    AppProviderConfig provider,
    Map<String, LlmModelConfig> models,
  );
}
