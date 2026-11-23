import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'qoder_models_service.dart';

abstract final class QoderModelCatalog {
  const QoderModelCatalog._();

  /// Fallback when the live ACP probe cannot run (offline, not signed in).
  ///
  /// These are the ids `session/set_model` accepts on qodercli 1.1.81 — the
  /// display names from `--list-models` (`Qwen3.8-Max`) are rejected.
  static const knownModels = <String>[
    'auto',
    'ultimate',
    'fast',
    'efficient',
    'smodel',
    'cmodel',
    'qmodel_38max',
    'qfmodel',
    'kmodel_latest',
    'kmodel',
    'gmodel',
    'gfmodel',
    'dmodel',
    'dfmodel',
    'mmodel',
  ];

  static List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
    QoderModelsService? service,
  }) {
    final live = service?.modelIdsFor(providerId: providerId) ?? const [];
    return live.isNotEmpty ? live : knownModels;
  }

  /// `--list-models` display names for the static fallback.
  static const fallbackNames = <String, String>{
    'auto': 'Auto',
    'ultimate': 'Ultimate',
    'fast': 'Fast',
    'efficient': 'Efficient',
    'smodel': 'Sonus',
    'cmodel': 'Cantus',
    'qmodel_38max': 'Qwen3.8-Max',
    'qfmodel': 'Qwen3.8-Flash',
    'kmodel_latest': 'Kimi-K3.1-Pro',
    'kmodel': 'Kimi-K2.8-Preview',
    'gmodel': 'GLM-5.3',
    'gfmodel': 'GLM-5.3-Flash',
    'dmodel': 'DeepSeek-V4-Pro',
    'dfmodel': 'DeepSeek-Flash',
    'mmodel': 'MiniMax-M3.1-Flash',
  };

  /// Capability / credit text for the static fallback.
  static const fallbackDescriptions = <String, String>{
    'auto': 'Vision · 0.50x Credit',
    'ultimate': 'Reasoning · Vision · 2.00x Credit',
    'fast': 'Vision · 0.80x Credit',
    'efficient': 'Vision · 0.30x Credit',
    'smodel': 'Reasoning · Vision · New · 8.00x Credit',
    'cmodel': 'Reasoning · Vision · New · 4.00x Credit',
    'qmodel_38max': 'Reasoning · Vision · New · 0.50x Credit',
    'qfmodel': 'Reasoning · Vision · New · 0.00x Credit',
    'kmodel_latest': 'Vision · New · 1.00x Credit',
    'kmodel': 'Vision · New · 0.80x Credit',
    'gmodel': 'Reasoning · Vision · New · 0.80x Credit',
    'gfmodel': 'Reasoning · Vision · New · 0.10x Credit',
    'dmodel': 'Reasoning · Vision · New · 0.50x Credit',
    'dfmodel': 'Reasoning · Vision · New · 0.10x Credit',
    'mmodel': 'Vision · New · 0.10x Credit',
  };
}
