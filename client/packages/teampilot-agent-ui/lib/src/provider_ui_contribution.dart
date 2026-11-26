import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class ProviderUiMetadata {
  const ProviderUiMetadata({
    required this.title,
    this.iconAsset,
    this.showModelCount = true,
  });

  final String title;
  final String? iconAsset;
  final bool showModelCount;
}

final class ProviderFormSectionProps {
  const ProviderFormSectionProps({
    required this.provider,
    required this.localization,
    required this.onChanged,
    required this.onCredentialFieldChanged,
  });

  final ProviderDescriptor provider;
  final ProviderUiLocalization localization;
  final ValueChanged<ProviderDescriptor> onChanged;
  final ValueChanged<String> onCredentialFieldChanged;
}

final class ProviderLoginProps {
  const ProviderLoginProps({
    required this.provider,
    required this.executable,
    required this.localization,
  });

  final ProviderDescriptor provider;
  final String executable;
  final ProviderUiLocalization localization;
}

abstract interface class ProviderUiLocalization {
  String label(String key);
}

abstract interface class ProviderUiContribution {
  AgentId get agentId;
  String? get flavorId;
  ProviderUiMetadata get metadata;

  Widget buildForm(BuildContext context, ProviderFormSectionProps props);

  Widget? buildLoginDialog(BuildContext context, ProviderLoginProps props);
}

final class ProviderUiRegistry {
  ProviderUiRegistry(Iterable<ProviderUiContribution> contributions)
    : _contributions = _index(contributions);

  static Map<(AgentId, String?), ProviderUiContribution> _index(
    Iterable<ProviderUiContribution> contributions,
  ) {
    final list = List<ProviderUiContribution>.unmodifiable(contributions);
    final indexed = <(AgentId, String?), ProviderUiContribution>{};
    for (final contribution in list) {
      final key = (contribution.agentId, contribution.flavorId);
      if (indexed.containsKey(key)) {
        throw ArgumentError('Duplicate provider UI contribution for $key');
      }
      indexed[key] = contribution;
    }
    return Map.unmodifiable(indexed);
  }

  final Map<(AgentId, String?), ProviderUiContribution> _contributions;

  ProviderUiContribution? find(AgentId agentId, {String? flavorId}) =>
      _contributions[(agentId, flavorId)];

  ProviderUiContribution require(AgentId agentId, {String? flavorId}) {
    final contribution = find(agentId, flavorId: flavorId);
    if (contribution == null) {
      throw ArgumentError(
        'No provider UI contribution for ${agentId.value}/${flavorId ?? '*'}',
      );
    }
    return contribution;
  }

  Iterable<ProviderUiContribution> get all => _contributions.values;
}
