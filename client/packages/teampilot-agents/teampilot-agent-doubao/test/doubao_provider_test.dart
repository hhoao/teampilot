import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_doubao/src/provider/doubao_model_catalog.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const provider = DoubaoProviderCapability();
  const config = AppProviderConfig(
    id: 'doubao',
    cli: AgentId('doubao'),
    name: 'Doubao',
  );

  tearDown(() {
    DoubaoProviderCapability.debugCatalog = null;
  });

  test('official preset hides keys and invented model ids', () {
    expect(provider.defaultOfficialProviderId, 'doubao');
    expect(provider.presets.single.id, 'doubao');
    expect(
      provider.presets.single.template.websiteUrl,
      'https://www.doubao.com',
    );
    expect(provider.hidesApiKeyFields(config), isTrue);
    expect(provider.appliesTo(config), isFalse);
    expect(provider.hasModelPanel, isFalse);
    expect(
      provider.pickerMode(config),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
    expect(provider, isA<RefreshableProviderModelCapability>());
    expect(provider, isA<ModelCatalogLoadingCapability>());
    expect(
      provider.modelCandidates(
        provider: config,
        providerId: config.id,
        currentModel: '',
      ),
      isEmpty,
    );
    final raw = {'keep': true};
    expect(
      identical(
        provider.normalizeConfig(providerId: 'doubao', config: raw),
        raw,
      ),
      isTrue,
    );
  });

  test('refreshModelCatalog loads doubao model list into the picker', () async {
    final gate = Completer<DoubaoModelListProcessResult>();
    String? executable;
    List<String>? arguments;
    var bumps = 0;
    DoubaoProviderCapability.debugCatalog = DoubaoModelCatalog(
      runner: (bin, args) {
        executable = bin;
        arguments = args;
        return gate.future;
      },
    );
    provider.catalogUpdates.addListener(() => bumps++);

    final pending = provider.refreshModelCatalog(
      providerId: config.id,
      provider: config,
      executable: '/opt/doubao',
    );

    expect(provider.isModelCatalogLoading(config.id), isTrue);
    expect(bumps, 1);
    expect(executable, '/opt/doubao');
    expect(arguments, ['model', 'list', '--json']);

    gate.complete(
      const DoubaoModelListProcessResult(
        exitCode: 0,
        stdout:
            '{"models":[{"id":"seed-b","name":"Seed B"},{"id":"seed-a","name":"Seed A"}],"defaultModel":"seed-b"}',
      ),
    );
    await pending;

    expect(provider.isModelCatalogLoading(config.id), isFalse);
    expect(bumps, 2);
    expect(
      provider.modelCandidates(
        provider: config,
        providerId: config.id,
        currentModel: '',
      ),
      ['seed-a', 'seed-b'],
    );
    expect(
      provider.modelDisplayName(providerId: config.id, modelId: 'seed-b'),
      'Seed B',
    );
    expect(
      provider.defaultModel(provider: config, providerId: config.id),
      'seed-b',
    );
  });

  test('effort is always available at the seven CLI levels', () {
    expect(provider.teamPickerPlacement(), EffortPickerPlacement.team);
    expect(provider.memberPickerPlacement(), EffortPickerPlacement.member);
    expect(
      provider.providerPickerPlacement(config),
      EffortPickerPlacement.hidden,
    );
    expect(provider.isApplicable(model: ''), isTrue);
    expect(provider.effortCandidates(model: ''), doubaoEffortLevels);
    expect(provider.defaultEffort(model: ''), 'medium');
    expect(doubaoEffortLevels, [
      'none',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
    ]);
  });
}
