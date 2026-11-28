import '../agent_capability.dart';
import '../models/app_provider_config.dart';
import '../models/llm_config.dart';

abstract interface class ProviderLlmConfigCapability
    implements AgentCapability {
  LlmConfig buildLlmConfig(AppProviderConfig provider);

  Map<String, Object?> configWithModels(
    AppProviderConfig provider,
    Map<String, LlmModelConfig> models,
  );
}
