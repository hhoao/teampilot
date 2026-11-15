import 'package:teampilot_common/agent_id.dart';

// LLM 配置页统一留白（8dp 网格）。

String llmCliRoute(AgentId cli) => '/providers/${cli.value}';

String llmProviderAddRoute(AgentId cli) => '${llmCliRoute(cli)}/provider/add';

String llmProviderConfigRoute(AgentId cli, String providerName) =>
    '${llmCliRoute(cli)}/provider/${Uri.encodeComponent(providerName)}';

String llmProviderEditRoute(AgentId cli, String providerName) =>
    '${llmProviderConfigRoute(cli, providerName)}/edit';

String llmProviderModelsRoute(AgentId cli, String providerName) =>
    '${llmProviderConfigRoute(cli, providerName)}/models';

const double kLlmInsetH = 16;
const double kLlmInsetHSm = 12;
const double kLlmSectionGap = 12;
const double kLlmFieldGap = 8;
