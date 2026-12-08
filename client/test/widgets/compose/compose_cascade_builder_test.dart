import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/compose/compose_model_preset_chip.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/utils/ui/format_tokens.dart';

import '../../support/test_agent_catalog.dart';

AppProviderConfig provider(
  String id, {
  String? name,
  Map<String, Object?> config = const {},
}) => AppProviderConfig(
  id: id,
  cli: AgentId('claude'),
  name: name ?? id,
  config: config,
);

CliPreset preset(String id, String name) => CliPreset(
  id: id,
  name: name,
  cli: AgentId('claude'),
  provider: 'p1',
  model: 'm1',
  effort: '',
  createdAt: 0,
  updatedAt: 0,
);

void main() {
  final registry = AgentCatalog.instance;

  group('resolveComposeCascadeCliGroups', () {
    test('builds providers with models and custom-entry flag', () {
      final groups = resolveComposeCascadeCliGroups(
        registry: registry,
        providersByCli: {
          const AgentId('claude'): [
            provider(
              'official',
              name: 'Claude Official',
              config: {
                'models': {
                  'm-a': {'model': 'm-a'},
                  'm-b': {'model': 'm-b'},
                },
              },
            ),
          ],
        },
        cliItems: [const AgentId('claude')],
      );
      expect(groups, hasLength(1));
      final p = groups.single.providers.single;
      expect(p.supportsCustomModelEntry, isTrue); // claude picker mode
      expect(p.models, containsAll(['m-a', 'm-b']));
      expect(p.config.id, 'official');
    });

    test('skips CLIs without providers or capability', () {
      final groups = resolveComposeCascadeCliGroups(
        registry: registry,
        providersByCli: {const AgentId('codex'): []},
        cliItems: [const AgentId('codex'), const AgentId('claude')],
      );
      expect(groups.where((g) => g.cli == const AgentId('codex')), isEmpty);
    });

    test('live agent models replace the catalog groups', () {
      const bound = AppProviderConfig(
        id: 'opencode',
        cli: AgentId('opencode'),
        name: 'OpenCode',
        config: {'opencodeSubscription': 'opencode-go'},
      );

      final groups = resolveComposeCascadeCliGroups(
        registry: registry,
        providersByCli: {
          const AgentId('opencode'): [bound],
        },
        cliItems: [const AgentId('opencode')],
        liveModelsByNamespace: const {
          'opencode-go': ['hy3'],
          'opencode': ['big-pickle'],
        },
      );

      final p = groups.single.providers.single;
      expect(p.groups.map((g) => g.namespace), ['opencode-go', 'opencode']);
      expect(p.groups[0].models, ['hy3']);
      expect(p.groups[1].models, ['big-pickle']);
    });

    test('drops a namespace the running agent does not advertise', () {
      const bound = AppProviderConfig(
        id: 'opencode',
        cli: AgentId('opencode'),
        name: 'OpenCode',
        config: {'opencodeSubscription': 'opencode-go'},
      );

      final groups = resolveComposeCascadeCliGroups(
        registry: registry,
        providersByCli: {
          const AgentId('opencode'): [bound],
        },
        cliItems: [const AgentId('opencode')],
        liveModelsByNamespace: const {
          'opencode-go': ['hy3'],
        },
      );

      final p = groups.single.providers.single;
      expect(p.groups.map((g) => g.namespace), ['opencode-go']);
    });

    test('sorts providers by category then lowercase name', () {
      final zebra = AppProviderConfig(
        id: 'z',
        cli: AgentId('claude'),
        name: 'Zebra',
        category: AppProviderCategory.custom,
      );
      final alpha = AppProviderConfig(
        id: 'a',
        cli: AgentId('claude'),
        name: 'alpha',
        category: AppProviderCategory.custom,
      );
      official() => AppProviderConfig(
        id: 'o',
        cli: AgentId('claude'),
        name: 'mid',
        category: AppProviderCategory.official,
      );
      final groups = resolveComposeCascadeCliGroups(
        registry: registry,
        providersByCli: {
          const AgentId('claude'): [zebra, official(), alpha],
        },
        cliItems: [const AgentId('claude')],
      );
      expect(groups.single.providers.map((p) => p.id).toList(), [
        'a',
        'z',
        'o',
      ]);
    });

    test(
      'a loading live catalog keeps the custom model id and the spinner',
      () {
        final capability = _LoadingCatalogCapability();
        final catalog = TestAgentCatalog()
          ..registerCapabilities(const AgentId('doubao'), [capability]);
        final config = const AppProviderConfig(
          id: 'doubao',
          cli: AgentId('doubao'),
          name: 'Doubao',
        );

        ComposeCascadeProvider resolve() => resolveComposeCascadeCliGroups(
          registry: catalog,
          providersByCli: {
            const AgentId('doubao'): [config],
          },
          cliItems: [const AgentId('doubao')],
        ).single.providers.single;

        capability.loading = true;
        final loading = resolve();
        expect(loading.supportsCustomModelEntry, isTrue);
        expect(loading.models, isEmpty);
        expect(loading.catalogLoading, isTrue);

        final loadingSpecs = buildComposeModelCascadeMenuSpecs(
          presets: const [],
          selectedPresetId: null,
          emptyHintLabel: 'x',
          emptyProvidersLabel: 'y',
          presetsLabel: 'Presets',
          defaultEffortLabel: 'Default',
          customModelIdLabel: '自定义模型 ID…',
          noModelsLabel: '暂无模型目录',
          modelsLoadingLabel: '正在读取模型…',
          savePresetLabel: 'Save',
          managePresetsLabel: 'Manage',
          cliGroups: [
            ComposeCascadeCliGroup(
              cli: const AgentId('doubao'),
              providers: [loading],
            ),
          ],
          groupByCli: false,
        );
        final loadingRows = loadingSpecs
            .firstWhere((spec) => spec.label == 'Doubao')
            .children!;
        expect(loadingRows.first.label, '正在读取模型…');
        expect(loadingRows.first.enabled, isFalse);
        expect(
          loadingRows.first.iconWidget,
          isA<ComposeCascadeCatalogSpinner>(),
        );
        expect(
          loadingRows.any((spec) => spec.value is CascadeCustomModelRequest),
          isTrue,
        );
        expect(loadingRows.any((spec) => spec.label == '暂无模型目录'), isFalse);

        capability.loading = false;
        final idle = resolve();
        expect(idle.catalogLoading, isFalse);
        expect(idle.supportsCustomModelEntry, isTrue);
        final idleSpecs = buildComposeModelCascadeMenuSpecs(
          presets: const [],
          selectedPresetId: null,
          emptyHintLabel: 'x',
          emptyProvidersLabel: 'y',
          presetsLabel: 'Presets',
          defaultEffortLabel: 'Default',
          customModelIdLabel: '自定义模型 ID…',
          noModelsLabel: '暂无模型目录',
          modelsLoadingLabel: '正在读取模型…',
          savePresetLabel: 'Save',
          managePresetsLabel: 'Manage',
          cliGroups: [
            ComposeCascadeCliGroup(
              cli: const AgentId('doubao'),
              providers: [idle],
            ),
          ],
          groupByCli: false,
        );
        final idleRows = idleSpecs
            .firstWhere((spec) => spec.label == 'Doubao')
            .children!;
        expect(idleRows.first.label, '暂无模型目录');
        expect(
          idleRows.any((spec) => spec.value is CascadeCustomModelRequest),
          isTrue,
        );
      },
    );

    test('catalogLoads tracks an in-flight provider refresh', () async {
      final catalog = TestAgentCatalog()
        ..registerCapabilities(const AgentId('doubao'), [
          _LoadingCatalogCapability(),
        ]);
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      unawaited(
        tracker.trackLoading(const AgentId('doubao'), 'doubao', gate.future),
      );
      ComposeCascadeProvider resolve() => resolveComposeCascadeCliGroups(
        registry: catalog,
        providersByCli: {
          const AgentId('doubao'): [
            const AppProviderConfig(
              id: 'doubao',
              cli: AgentId('doubao'),
              name: 'Doubao',
            ),
          ],
        },
        cliItems: [const AgentId('doubao')],
        catalogLoads: tracker,
      ).single.providers.single;

      expect(resolve().catalogLoading, isTrue);
      expect(resolve().refreshable, isTrue);

      gate.complete();
      await pumpEventQueue();
      expect(resolve().catalogLoading, isFalse);
    });

    test('overlapping refreshes keep loading until the last one settles',
        () async {
      final catalog = TestAgentCatalog()
        ..registerCapabilities(const AgentId('doubao'), [
          _LoadingCatalogCapability(),
        ]);
      final tracker = CascadeCatalogListenable(registry: catalog);
      final first = Completer<void>();
      final second = Completer<void>();
      unawaited(
        tracker.trackLoading(const AgentId('doubao'), 'doubao', first.future),
      );
      unawaited(
        tracker.trackLoading(const AgentId('doubao'), 'doubao', second.future),
      );
      ComposeCascadeProvider resolve() => resolveComposeCascadeCliGroups(
        registry: catalog,
        providersByCli: {
          const AgentId('doubao'): [
            const AppProviderConfig(
              id: 'doubao',
              cli: AgentId('doubao'),
              name: 'Doubao',
            ),
          ],
        },
        cliItems: [const AgentId('doubao')],
        catalogLoads: tracker,
      ).single.providers.single;

      expect(resolve().catalogLoading, isTrue);

      first.complete();
      await pumpEventQueue();
      expect(resolve().catalogLoading, isTrue);

      second.complete();
      await pumpEventQueue();
      expect(resolve().catalogLoading, isFalse);
    });

    test('providers that share a source share catalogLoading', () async {
      final catalog = TestAgentCatalog()
        ..registerCapabilities(const AgentId('claude'), [
          _SharedSourceCapability(),
        ]);
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      unawaited(
        tracker.trackLoadingSource(
          const AgentId('claude'),
          'shared-source',
          gate.future,
        ),
      );
      List<ComposeCascadeProvider> resolve() => resolveComposeCascadeCliGroups(
        registry: catalog,
        providersByCli: {
          const AgentId('claude'): [
            const AppProviderConfig(
              id: 'a',
              cli: AgentId('claude'),
              name: 'A',
            ),
            const AppProviderConfig(
              id: 'b',
              cli: AgentId('claude'),
              name: 'B',
            ),
          ],
        },
        cliItems: [const AgentId('claude')],
        catalogLoads: tracker,
      ).single.providers;

      final before = resolve();
      expect(before.map((p) => p.catalogSourceKey), ['shared-source', 'shared-source']);
      expect(before.every((p) => p.catalogLoading), isTrue);

      gate.complete();
      await pumpEventQueue();
      expect(resolve().every((p) => p.catalogLoading), isFalse);
    });

    test('refresh completing after dispose does not notify', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      final future = tracker.trackLoading(
        const AgentId('doubao'),
        'doubao',
        gate.future,
      );
      tracker.dispose();
      gate.complete();
      await future;
    });
  });

  group('buildComposeModelCascadeMenuSpecs', () {
    ComposeCascadeProvider cascadeProvider({
      String id = 'p1',
      String name = 'X',
      bool supportsCustomModelEntry = false,
      List<String> models = const ['plain-model'],
      Map<String, List<String>> efforts = const {'plain-model': []},
    }) => ComposeCascadeProvider(
      id: id,
      name: name,
      supportsCustomModelEntry: supportsCustomModelEntry,
      models: models,
      config: provider(id, name: name),
      effortByModel: efforts,
    );

    test(
      'presets group, provider drill-down, effort leaves, bottom actions',
      () {
        final groups = [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [
              cascadeProvider(
                id: 'p1',
                name: 'DeepSeek',
                supportsCustomModelEntry: true,
                models: ['deepseek-chat'],
                efforts: {
                  'deepseek-chat': ['low', 'high'],
                },
              ),
            ],
          ),
        ];
        final specs = buildComposeModelCascadeMenuSpecs(
          presets: [preset('preset-1', 'Work')],
          selectedPresetId: 'preset-1',
          emptyHintLabel: 'No presets',
          emptyProvidersLabel: 'No providers',
          presetsLabel: 'Presets',
          defaultEffortLabel: 'Default',
          customModelIdLabel: 'Custom model ID…',
          noModelsLabel: 'No models',
          savePresetLabel: 'Save as preset…',
          managePresetsLabel: 'Manage',
          cliGroups: groups,
          groupByCli: true,
        );

        // Presets are a submenu whose sole child is a fixed-height scroll block.
        expect(specs.first.isSubmenu, isTrue);
        expect(specs.first.label, 'Presets');
        final presetBlock = specs.first.children!.single;
        expect(presetBlock.isScrollBlock, isTrue);
        final presetRows = presetBlock.scrollChildren!;
        expect(presetRows, hasLength(1));
        final presetRow = presetRows.first;
        expect(presetRow.selected, isTrue);
        expect(presetRow.value, 'preset-1');

        final cliSubmenu = specs.where((s) => s.isSubmenu).toList();
        final providerLevel = cliSubmenu.last.children!;
        final providerSpec = providerLevel.first;
        expect(providerSpec.isSubmenu, isTrue);

        final modelLevel = providerSpec.children!;
        final modelSpec = modelLevel.first;
        expect(modelSpec.isSubmenu, isTrue); // has effort candidates ⇒ submenu

        final effortLevel = modelSpec.children!;
        expect(effortLevel.first.value, isA<CascadeModelPick>()); // 默认 entry
        expect(effortLevel[1].value, isA<CascadeEffortPick>());
        expect(modelLevel.last.value, isA<CascadeCustomModelRequest>());

        expect(
          specs.any((s) => s.value == ComposeModelPresetChipAction.savePreset),
          isTrue,
        );
        expect(
          specs.any((s) => s.value == ComposeModelPresetChipAction.manage),
          isTrue,
        );
      },
    );

    test('onModelsOpened fires from provider submenu onOpen', () {
      final config = provider('prov-1', name: 'Prov');
      Object? captured;
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('claude'),
          providers: [
            ComposeCascadeProvider(
              id: 'prov-1',
              name: 'Prov',
              supportsCustomModelEntry: false,
              models: ['m1'],
              config: config,
              refreshable: true,
              effortByModel: {
                'm1': ['low'],
              },
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom…',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        onModelsOpened: (cli, providerId, cfg) async {
          captured = (cli, providerId, cfg);
        },
      );
      // Refresh-on-open is wired to the provider submenu (model list), not
      // the nested effort submenu under a model row.
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      expect(providerSpec.label, 'Prov');
      providerSpec.onOpen?.call();
      final tuple = captured! as (AgentId, String, AppProviderConfig);
      expect(tuple.$1, const AgentId('claude'));
      expect(tuple.$2, 'prov-1');
      expect(identical(tuple.$3, config), isTrue);

      final modelSpec = providerSpec.children!.first;
      expect(modelSpec.onOpen, isNull);
    });

    test('zero providers renders hint row and a single divider', () {
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'No presets',
        emptyProvidersLabel: 'No providers',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom…',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(cli: const AgentId('claude'), providers: []),
          ComposeCascadeCliGroup(cli: const AgentId('codex'), providers: []),
        ],
        groupByCli: true,
      );
      expect(specs.where((s) => s.isDivider), hasLength(1));
      expect(
        specs.any(
          (s) =>
              !s.isDivider &&
              !s.isSubmenu &&
              s.enabled == false &&
              s.label == 'No providers',
        ),
        isTrue,
      );
      expect(
        specs.any((s) => s.value == ComposeModelPresetChipAction.savePreset),
        isTrue,
      );
    });

    test('model without effort candidates is a direct leaf', () {
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'No presets',
        emptyProvidersLabel: 'No providers',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom…',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [
              cascadeProvider(
                id: 'p1',
                name: 'X',
                models: ['plain-model'],
                efforts: {'plain-model': []},
              ),
            ],
          ),
        ],
        groupByCli: false,
      );
      // top level (no CLI wrapper): divider, provider submenu, divider, save, manage
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      final modelRows = providerSpec.children!;
      final leaf = modelRows.firstWhere((s) => s.value is CascadeModelPick);
      expect(leaf.isSubmenu, isFalse);
      expect((leaf.value as CascadeModelPick).modelId, 'plain-model');
      expect(
        modelRows.any((s) => s.value is CascadeCustomModelRequest),
        isFalse,
      );
    });

    test('model rows show the per-model context window', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('qoder'),
          providers: [
            ComposeCascadeProvider(
              id: 'p1',
              name: 'Qoder',
              supportsCustomModelEntry: false,
              models: const ['m1', 'm2'],
              config: provider(
                'p1',
                config: {
                  'models': {
                    'm1': {'model': 'm1', 'contextWindow': 200000},
                  },
                },
              ),
              effortByModel: const {'m1': [], 'm2': []},
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        modelTooltip: (cli, providerId, model) => 'desc-$model',
        contextWindowLabel: (tokens) => '${compactTokenCount(tokens)} ctx',
      );
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      final rows = providerSpec.children!;
      expect(rows[0].trailingSubtitle, '200K ctx · desc-m1');
      expect(rows[1].trailingSubtitle, 'desc-m2');
      expect(rows.map((row) => row.tooltip), everyElement(isNull));
    });

    test('the agent reported window fills the suffix when config is empty', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('grok'),
          providers: [
            ComposeCascadeProvider(
              id: 'xai',
              name: 'xAI',
              supportsCustomModelEntry: true,
              models: const ['m1', 'm2'],
              config: provider('xai'),
              effortByModel: const {'m1': [], 'm2': []},
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        contextWindowLabel: (tokens) => '${compactTokenCount(tokens)} ctx',
        reportedContextWindow: (cli, providerId, model) =>
            model == 'm1' ? 256000 : null,
      );
      final rows = specs.firstWhere((s) => s.isSubmenu).children!;
      expect(rows[0].trailingSubtitle, '256K ctx');
      expect(rows[1].trailingSubtitle, isNull);
    });

    test('a configured window wins over the reported one', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('grok'),
          providers: [
            ComposeCascadeProvider(
              id: 'xai',
              name: 'xAI',
              supportsCustomModelEntry: true,
              models: const ['m1'],
              config: provider(
                'xai',
                config: {
                  'models': {
                    'm1': {'model': 'm1', 'contextWindow': 300000},
                  },
                },
              ),
              effortByModel: const {'m1': []},
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        contextWindowLabel: (tokens) => '${compactTokenCount(tokens)} ctx',
        reportedContextWindow: (cli, providerId, model) => 256000,
      );
      final rows = specs.firstWhere((s) => s.isSubmenu).children!;
      expect(rows.first.trailingSubtitle, '300K ctx');
    });

    test('credit multipliers move to the trailing label', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('codebuddy'),
          providers: [
            ComposeCascadeProvider(
              id: 'p1',
              name: 'CodeBuddy',
              supportsCustomModelEntry: false,
              models: const ['m1', 'm2'],
              config: provider(
                'p1',
                config: {
                  'models': {
                    'm1': {'model': 'm1', 'contextWindow': 200000},
                  },
                },
              ),
              effortByModel: const {
                'm1': [],
                'm2': ['low'],
              },
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        modelTooltip: (cli, providerId, model) =>
            model == 'm2' ? 'Vision' : null,
        modelCreditLabel: (cli, providerId, model) =>
            model == 'm1' ? 'x0.69 credits' : 'x0.11',
        contextWindowLabel: (tokens) => '${compactTokenCount(tokens)} ctx',
      );
      final rows = specs.firstWhere((s) => s.isSubmenu).children!;
      expect(rows[0].trailingLabel, 'x0.69 credits');
      expect(rows[0].trailingSubtitle, '200K ctx');
      expect(rows[1].isSubmenu, isTrue);
      expect(rows[1].trailingLabel, 'x0.11');
      expect(rows[1].trailingSubtitle, 'Vision');
    });

    test('context window is absent when no formatter is supplied', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('qoder'),
          providers: [
            ComposeCascadeProvider(
              id: 'p1',
              name: 'Qoder',
              supportsCustomModelEntry: false,
              models: const ['m1'],
              config: provider(
                'p1',
                config: {
                  'models': {
                    'm1': {'model': 'm1', 'contextWindow': 200000},
                  },
                },
              ),
              effortByModel: const {'m1': []},
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
      );
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      expect(providerSpec.children!.first.trailingSubtitle, isNull);
    });

    test('showEffortLevels=false keeps model rows as direct leaves', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('qoder'),
          providers: [
            cascadeProvider(
              id: 'p1',
              name: 'Qoder',
              models: ['m1'],
              efforts: {
                'm1': ['low', 'high'],
              },
            ),
          ],
        ),
      ];
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
        showEffortLevels: false,
      );
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      final modelSpec = providerSpec.children!.first;
      expect(modelSpec.isSubmenu, isFalse);
      expect(modelSpec.value, isA<CascadeModelPick>());
    });

    test('omits save preset when showSavePreset is false', () {
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'empty',
        emptyProvidersLabel: 'none',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: const [],
        groupByCli: true,
        showSavePreset: false,
        showManagePresets: true,
      );
      final labels = specs.map((s) => s.label).whereType<String>().toList();
      expect(labels, isNot(contains('Save')));
      expect(labels, contains('Manage'));
    });

    test('omits manage presets when showManagePresets is false', () {
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'empty',
        emptyProvidersLabel: 'none',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: const [],
        groupByCli: true,
        showSavePreset: true,
        showManagePresets: false,
      );
      expect(
        specs.any((s) => s.value == ComposeModelPresetChipAction.savePreset),
        isTrue,
      );
      expect(
        specs.any((s) => s.value == ComposeModelPresetChipAction.manage),
        isFalse,
      );
    });

    test('empty model catalog shows disabled row but keeps custom entry', () {
      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'No providers',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom…',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [
              ComposeCascadeProvider(
                id: 'p1',
                name: 'X',
                supportsCustomModelEntry: true,
                models: [],
                config: provider('p1'),
                effortByModel: {},
              ),
            ],
          ),
        ],
        groupByCli: false,
      );
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      expect(
        providerSpec.children!.any(
          (s) => !s.isDivider && s.enabled == false && s.label == 'No models',
        ),
        isTrue,
      );
      expect(
        providerSpec.children!.any((s) => s.value is CascadeCustomModelRequest),
        isTrue,
      );
    });

    test('refresh row appears and reflects loading', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      ComposeCascadeProvider providerWith({required bool refreshable}) =>
          ComposeCascadeProvider(
            id: 'p1',
            name: 'P',
            supportsCustomModelEntry: false,
            models: const ['m1'],
            config: provider('p1'),
            effortByModel: const {'m1': []},
            refreshable: refreshable,
          );
      List<TpActionMenuSpec> specsFor(ComposeCascadeProvider p) =>
          buildComposeModelCascadeMenuSpecs(
            presets: const [],
            selectedPresetId: null,
            emptyHintLabel: 'x',
            emptyProvidersLabel: 'y',
            presetsLabel: 'Presets',
            defaultEffortLabel: 'Default',
            customModelIdLabel: 'Custom',
            noModelsLabel: 'No models',
            refreshModelsLabel: 'Refresh models',
            savePresetLabel: 'Save',
            managePresetsLabel: 'Manage',
            cliGroups: [
              ComposeCascadeCliGroup(
                cli: const AgentId('claude'),
                providers: [p],
              ),
            ],
            groupByCli: false,
            catalogLoads: tracker,
          );

      final staticRow = specsFor(providerWith(refreshable: false))
          .firstWhere((s) => s.label == 'P')
          .children!;
      expect(
        staticRow.any((s) => s.value is CascadeModelRefreshRequest),
        isFalse,
      );

      final gate = Completer<void>();
      unawaited(
        tracker.trackLoading(const AgentId('claude'), 'p1', gate.future),
      );
      final loadingRow = specsFor(providerWith(refreshable: true))
          .firstWhere((s) => s.label == 'P')
          .children!
          .firstWhere((s) => s.value is CascadeModelRefreshRequest);
      expect(loadingRow.label, 'Loading models…');
      expect(loadingRow.closeOnTap, isFalse);
      expect(loadingRow.enabled, isFalse);
      expect(loadingRow.trailing, isA<ComposeCascadeRefreshChip>());

      gate.complete();
      await pumpEventQueue();
      final idleRow = specsFor(providerWith(refreshable: true))
          .firstWhere((s) => s.label == 'P')
          .children!
          .firstWhere((s) => s.value is CascadeModelRefreshRequest);
      expect(idleRow.label, 'Refresh models');
      expect(idleRow.enabled, isTrue);
    });

    test('rows sharing a source show loading together', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      ComposeCascadeProvider providerWith(String id) => ComposeCascadeProvider(
        id: id,
        name: id.toUpperCase(),
        supportsCustomModelEntry: false,
        models: const ['m1'],
        config: provider(id),
        effortByModel: const {'m1': []},
        refreshable: true,
        sourceKey: 'api:x',
      );
      List<TpActionMenuSpec> specsFor() => buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        refreshModelsLabel: 'Refresh models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [providerWith('a'), providerWith('b')],
          ),
        ],
        groupByCli: false,
        catalogLoads: tracker,
        onRefreshModels: (cli, providerId, config) => gate.future,
      );
      TpActionMenuSpec refreshRow(List<TpActionMenuSpec> specs, String label) =>
          specs
              .firstWhere((s) => s.label == label)
              .children!
              .firstWhere((s) => s.value is CascadeModelRefreshRequest);

      expect(refreshRow(specsFor(), 'A').enabled, isTrue);
      expect(refreshRow(specsFor(), 'B').enabled, isTrue);

      refreshRow(specsFor(), 'A').onAction!();

      expect(refreshRow(specsFor(), 'A').enabled, isFalse);
      expect(refreshRow(specsFor(), 'A').label, 'Loading models…');
      expect(
        refreshRow(specsFor(), 'B').enabled,
        isFalse,
        reason: 'the sibling row reads the same source',
      );
      expect(refreshRow(specsFor(), 'B').label, 'Loading models…');

      gate.complete();
      await pumpEventQueue();
      expect(refreshRow(specsFor(), 'B').label, 'Refresh models');
    });

    test('rows on different sources do not share loading', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      ComposeCascadeProvider providerWith(String id, String sourceKey) =>
          ComposeCascadeProvider(
            id: id,
            name: id.toUpperCase(),
            supportsCustomModelEntry: false,
            models: const ['m1'],
            config: provider(id),
            effortByModel: const {'m1': []},
            refreshable: true,
            sourceKey: sourceKey,
          );
      List<TpActionMenuSpec> specsFor() => buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        refreshModelsLabel: 'Refresh models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [providerWith('a', 'api:x'), providerWith('b', 'api:y')],
          ),
        ],
        groupByCli: false,
        catalogLoads: tracker,
        onRefreshModels: (cli, providerId, config) => gate.future,
      );
      TpActionMenuSpec refreshRow(List<TpActionMenuSpec> specs, String label) =>
          specs
              .firstWhere((s) => s.label == label)
              .children!
              .firstWhere((s) => s.value is CascadeModelRefreshRequest);

      refreshRow(specsFor(), 'A').onAction!();

      expect(refreshRow(specsFor(), 'A').enabled, isFalse);
      expect(
        refreshRow(specsFor(), 'B').enabled,
        isTrue,
        reason: 'a different source is not loading',
      );
      expect(refreshRow(specsFor(), 'B').label, 'Refresh models');

      gate.complete();
      await pumpEventQueue();
    });

    test('submenu open tracks loading only for refreshable providers', () {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      var opened = 0;
      Future<void> onOpened(
        AgentId cli,
        String providerId,
        AppProviderConfig config,
      ) {
        opened++;
        return Completer<void>().future;
      }

      ComposeCascadeProvider providerWith({required bool refreshable}) =>
          ComposeCascadeProvider(
            id: 'p1',
            name: 'P',
            supportsCustomModelEntry: false,
            models: const ['m1'],
            config: provider('p1'),
            effortByModel: const {'m1': []},
            refreshable: refreshable,
          );
      TpActionMenuSpec specFor(ComposeCascadeProvider p) =>
          buildComposeModelCascadeMenuSpecs(
            presets: const [],
            selectedPresetId: null,
            emptyHintLabel: 'x',
            emptyProvidersLabel: 'y',
            presetsLabel: 'Presets',
            defaultEffortLabel: 'Default',
            customModelIdLabel: 'Custom',
            noModelsLabel: 'No models',
            refreshModelsLabel: 'Refresh models',
            savePresetLabel: 'Save',
            managePresetsLabel: 'Manage',
            cliGroups: [
              ComposeCascadeCliGroup(
                cli: const AgentId('claude'),
                providers: [p],
              ),
            ],
            groupByCli: false,
            catalogLoads: tracker,
            onModelsOpened: onOpened,
          ).firstWhere((s) => s.label == 'P');

      specFor(providerWith(refreshable: false)).onOpen!();
      expect(opened, 0);
      expect(tracker.isLoading(const AgentId('claude'), 'p1'), isFalse);

      specFor(providerWith(refreshable: true)).onOpen!();
      expect(opened, 1);
      expect(tracker.isLoading(const AgentId('claude'), 'p1'), isTrue);
    });

    test('submenu open spins every row on the same source', () async {
      final catalog = TestAgentCatalog();
      final tracker = CascadeCatalogListenable(registry: catalog);
      final gate = Completer<void>();
      ComposeCascadeProvider providerWith(String id) => ComposeCascadeProvider(
        id: id,
        name: id.toUpperCase(),
        supportsCustomModelEntry: false,
        models: const ['m1'],
        config: provider(id),
        effortByModel: const {'m1': []},
        refreshable: true,
        sourceKey: 'api:x',
      );
      List<TpActionMenuSpec> specs() => buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        refreshModelsLabel: 'Refresh models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('claude'),
            providers: [providerWith('a'), providerWith('b')],
          ),
        ],
        groupByCli: false,
        catalogLoads: tracker,
        onModelsOpened: (cli, providerId, config) => gate.future,
      );
      TpActionMenuSpec refreshRow(List<TpActionMenuSpec> specs, String label) =>
          specs
              .firstWhere((s) => s.label == label)
              .children!
              .firstWhere((s) => s.value is CascadeModelRefreshRequest);

      specs().firstWhere((s) => s.label == 'A').onOpen!();

      expect(refreshRow(specs(), 'A').enabled, isFalse);
      expect(
        refreshRow(specs(), 'B').enabled,
        isFalse,
        reason: 'opening A refreshes the shared source, so B spins too',
      );

      gate.complete();
      await pumpEventQueue();
      expect(refreshRow(specs(), 'B').enabled, isTrue);
    });
  });

  group('decodeComposeCascadeValue', () {
    test('decodeComposeCascadeValue maps picks and ignores actions', () {
      final effort = decodeComposeCascadeValue(
        CascadeEffortPick(
          cli: const AgentId('claude'),
          providerId: 'p',
          modelId: 'm',
          effort: 'high',
        ),
      )!;
      expect(effort.effort, 'high');
      final model = decodeComposeCascadeValue(
        CascadeModelPick(
          cli: const AgentId('claude'),
          providerId: 'p',
          modelId: 'm',
        ),
      )!;
      expect(model.effort, isEmpty);
      expect(
        decodeComposeCascadeValue(ComposeModelPresetChipAction.manage),
        isNull,
      );
      expect(
        decodeComposeCascadeValue(
          CascadeCustomModelRequest(
            cli: const AgentId('claude'),
            providerId: 'p',
          ),
        ),
        isNull,
      );
    });

    test('grouped provider renders one submenu per upstream namespace', () {
      final groups = [
        ComposeCascadeCliGroup(
          cli: const AgentId('opencode'),
          providers: [
            ComposeCascadeProvider(
              id: 'opencode',
              name: 'OpenCode',
              supportsCustomModelEntry: true,
              models: const ['deepseek-v4.1-flash', 'deepseek-v4.1-flash-free'],
              config: provider('opencode'),
              effortByModel: const {},
              groups: const [
                ComposeCascadeModelGroup(
                  namespace: 'opencode-go',
                  models: ['deepseek-v4.1-flash'],
                ),
                ComposeCascadeModelGroup(
                  namespace: 'opencode',
                  models: ['deepseek-v4.1-flash-free'],
                ),
              ],
            ),
          ],
        ),
      ];

      final specs = buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'No presets',
        emptyProvidersLabel: 'No providers',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom model ID…',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save as preset…',
        managePresetsLabel: 'Manage',
        cliGroups: groups,
        groupByCli: false,
      );

      final providerSpec = specs.firstWhere(
        (s) => s.isSubmenu && s.label == 'OpenCode',
      );
      final levelTwo = providerSpec.children!;
      // The extra level is labeled with the namespace itself, because that is
      // exactly the prefix written into `model: "<namespace>/<model>"`.
      expect(levelTwo, hasLength(2));
      expect(levelTwo[0].label, 'opencode-go');
      expect(levelTwo[1].label, 'opencode');

      // Each layer offers its own custom-id entry, so unrestricted ids still
      // land in the namespace the user chose.
      expect(levelTwo[0].children!.last.label, 'Custom model ID…');
      final goCustom =
          levelTwo[0].children!.last.value as CascadeCustomModelRequest;
      expect(goCustom.providerId, 'opencode');
      expect(goCustom.namespace, 'opencode-go');

      final freeCustom =
          levelTwo[1].children!.last.value as CascadeCustomModelRequest;
      expect(freeCustom.providerId, 'opencode');
      expect(freeCustom.namespace, 'opencode');

      // The pick keeps the catalog row id (what a preset stores) and carries
      // the upstream namespace separately.
      final goPick = levelTwo[0].children!.first.value as CascadeModelPick;
      expect(goPick.providerId, 'opencode');
      expect(goPick.namespace, 'opencode-go');
      expect(goPick.modelId, 'deepseek-v4.1-flash');

      final freePick = levelTwo[1].children!.first.value as CascadeModelPick;
      expect(freePick.providerId, 'opencode');
      expect(freePick.namespace, 'opencode');
      expect(freePick.modelId, 'deepseek-v4.1-flash-free');
    });
  });

  group('configWithModelContextWindow', () {
    test('sets the window on a row keyed by the model id', () {
      final config = <String, Object?>{
        'keep': true,
        'models': {
          'm1': {'name': 'M1', 'model': 'm1', 'enabled': true},
          'm2': {'name': 'M2', 'model': 'm2', 'enabled': true},
        },
      };
      final next = configWithModelContextWindow(config, 'm1', 200000);
      expect(next['keep'], isTrue);
      final models = next['models'] as Map;
      expect((models['m1'] as Map)['contextWindow'], 200000);
      expect((models['m2'] as Map).containsKey('contextWindow'), isFalse);
      // Pure: the input config is not mutated.
      expect(
        ((config['models'] as Map)['m1'] as Map).containsKey('contextWindow'),
        isFalse,
      );
    });

    test('matches a row whose key differs from the served model id', () {
      final config = <String, Object?>{
        'models': {
          'alias': {'name': 'Alias', 'model': 'served-model', 'enabled': true},
        },
      };
      final next = configWithModelContextWindow(config, 'served-model', 128000);
      expect(
        ((next['models'] as Map)['alias'] as Map)['contextWindow'],
        128000,
      );
      expect((next['models'] as Map).containsKey('served-model'), isFalse);
    });

    test('creates a row for a model with none', () {
      final next = configWithModelContextWindow(const {}, 'new-model', 300000);
      final row = (next['models'] as Map)['new-model'] as Map;
      expect(row['model'], 'new-model');
      expect(row['enabled'], isTrue);
      expect(row['contextWindow'], 300000);
    });

    test('clearing removes the key and keeps the rest of the row', () {
      final config = <String, Object?>{
        'models': {
          'm1': {
            'name': 'M1',
            'model': 'm1',
            'enabled': true,
            'contextWindow': 200000,
            'provider': 'X',
          },
        },
      };
      final next = configWithModelContextWindow(config, 'm1', null);
      final row = (next['models'] as Map)['m1'] as Map;
      expect(row.containsKey('contextWindow'), isFalse);
      expect(row['provider'], 'X');
    });
  });

  group('context window editor submenu', () {
    List<TpActionMenuSpec> buildSpecs({
      List<ComposeCascadeModelGroup> groups = const [],
      bool withEditLabel = true,
    }) {
      return buildComposeModelCascadeMenuSpecs(
        presets: const [],
        selectedPresetId: null,
        emptyHintLabel: 'x',
        emptyProvidersLabel: 'y',
        presetsLabel: 'Presets',
        defaultEffortLabel: 'Default',
        customModelIdLabel: 'Custom',
        noModelsLabel: 'No models',
        savePresetLabel: 'Save',
        managePresetsLabel: 'Manage',
        cliGroups: [
          ComposeCascadeCliGroup(
            cli: const AgentId('qoder'),
            providers: [
              ComposeCascadeProvider(
                id: 'p1',
                name: 'Qoder',
                supportsCustomModelEntry: false,
                models: groups.isEmpty ? const ['m1', 'm2'] : const [],
                config: provider(
                  'p1',
                  config: {
                    'models': {
                      'm1': {'model': 'm1', 'contextWindow': 200000},
                    },
                  },
                ),
                effortByModel: const {'m1': [], 'm2': []},
                groups: groups,
              ),
            ],
          ),
        ],
        groupByCli: false,
        contextWindowLabel: (t) => '${compactTokenCount(t)} ctx',
        contextWindowEditLabel: withEditLabel ? 'Context window' : null,
        contextWindowDefaultLabel: 'Model default',
      );
    }

    test('lists models with their current value and routes edit requests', () {
      final specs = buildSpecs();
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      final editSubmenu = providerSpec.children!
          .where((s) => s.isSubmenu && s.label == 'Context window')
          .single;
      final rows = editSubmenu.children!;
      expect(rows, hasLength(2));
      final pick = rows[0].value as CascadeContextWindowEditRequest;
      expect(pick.cli, const AgentId('qoder'));
      expect(pick.providerId, 'p1');
      expect(pick.modelId, 'm1');
      expect(rows[0].subtitleSuffix, '200K ctx');
      expect(rows[1].subtitleSuffix, 'Model default');
    });

    test('hidden when the surface does not opt into the editor', () {
      final specs = buildSpecs(withEditLabel: false);
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      expect(
        providerSpec.children!.where((s) => s.label == 'Context window'),
        isEmpty,
      );
    });

    test('grouped provider nests the editor under each namespace', () {
      final specs = buildSpecs(
        groups: const [
          ComposeCascadeModelGroup(namespace: 'ns-a', models: ['m1']),
          ComposeCascadeModelGroup(namespace: 'ns-b', models: ['m2']),
        ],
      );
      final providerSpec = specs.firstWhere((s) => s.isSubmenu);
      final namespaceSubmenus = providerSpec.children!
          .where((s) => s.isSubmenu && s.label != 'Context window')
          .toList();
      expect(namespaceSubmenus, hasLength(2));
      for (final submenu in namespaceSubmenus) {
        final editor = submenu.children!
            .where((s) => s.isSubmenu && s.label == 'Context window')
            .single;
        final request =
            editor.children!.single.value as CascadeContextWindowEditRequest;
        expect(request.namespace, submenu.label);
      }
    });
  });

  group('standalone effort and window selectors', () {
    test('effort specs mark the current level', () {
      final specs = buildComposeEffortSpecs(
        cli: const AgentId('qoder'),
        providerId: 'p1',
        modelId: 'm1',
        efforts: const ['low', 'high'],
        selectedEffort: 'high',
        defaultLabel: 'Default',
      );
      expect(specs.map((s) => s.label), ['Default', 'low', 'high']);
      expect(specs.first.selected, isFalse);
      expect(specs.last.selected, isTrue);
      expect(specs.first.value, isA<CascadeModelPick>());
      expect(specs.last.value, isA<CascadeEffortPick>());
    });

    test('window specs include default, presets and a custom entry', () {
      final specs = buildComposeContextWindowSpecs(
        cli: const AgentId('qoder'),
        providerId: 'p1',
        modelId: 'm1',
        currentWindow: 200000,
        defaultLabel: 'Model default',
        customLabel: 'Custom…',
        formatTokens: compactTokenCount,
      );
      expect(specs.first.label, 'Model default');
      expect(specs.where((s) => s.selected).single.label, '200K');
      expect(specs.last.label, 'Custom…');
      expect(specs.last.value, isA<CascadeContextWindowEditRequest>());
      final picks = specs
          .where((s) => s.value is CascadeContextWindowPick)
          .map((s) => (s.value as CascadeContextWindowPick).tokens);
      expect(picks, containsAll([null, 128000, 200000, 300000, 1000000]));
    });
  });
}

final class _LoadingCatalogCapability
    implements
        RefreshableProviderModelCapability,
        ModelCatalogLoadingCapability {
  var loading = false;

  @override
  bool isModelCatalogLoading(String providerId) => loading;

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  List<String> modelCandidates({
    required AppProviderConfig? provider,
    required String providerId,
    required String currentModel,
  }) => const [];

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) => const [];

  @override
  Listenable get catalogUpdates => _NoopListenable();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _SharedSourceCapability extends _LoadingCatalogCapability {
  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => 'shared-source';
}

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
