import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Built-in Cursor CLI provider presets.
class CursorProviderPresets {
  const CursorProviderPresets._();

  static const account = AppProviderPreset(
    id: 'cursor-account',
    label: 'Cursor Account',
    template: AppProviderConfig(
      id: 'cursor-account',
      cli: AgentId('cursor'),
      name: 'Cursor Account',
      websiteUrl: 'https://cursor.com',
      apiKeyUrl: '',
      category: AppProviderCategory.official,
      apiKeyField: 'api_key',
      baseUrl: '',
      defaultModel: '',
      icon: 'cursor',
      iconColor: '',
      isOfficial: true,
      isPartner: false,
      partnerPromotionKey: '',
      endpointCandidates: [],
      config: {},
    ),
  );

  static const all = <AppProviderPreset>[account];

  static AppProviderPreset? byId(String id) {
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}
