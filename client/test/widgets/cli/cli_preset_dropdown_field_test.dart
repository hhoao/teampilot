import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/cli/cli_preset_dropdown_field.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void _noop(String? _) {}

CliPresetsCubit _cubit() {
  final cubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  cubit.emit(
    CliPresetsState(
      status: CliPresetsLoadStatus.ready,
      presets: [
        CliPreset(
          id: 'p-claude',
          name: 'Claude preset',
          cli: AgentId('claude'),
          provider: 'anthropic',
          model: 'sonnet',
          createdAt: 1,
          updatedAt: 1,
        ),
        CliPreset(
          id: 'p-codex',
          name: 'Codex preset',
          cli: AgentId('codex'),
          provider: 'openai',
          model: 'o3',
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
    ),
  );
  return cubit;
}

Widget _host(CliPresetsCubit cubit, Widget child) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  home: Scaffold(
    body: BlocProvider<CliPresetsCubit>.value(
      value: cubit,
      child: AgentCatalogScope(registry: AgentCatalog.instance, child: child),
    ),
  ),
);

void main() {
  testWidgets('without filter all presets are offered', (tester) async {
    final cubit = _cubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      _host(
        cubit,
        const CliPresetDropdownField(
          selectedPresetId: 'p-claude',
          onChanged: _noop,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TpSelect<String>>(find.byType(TpSelect<String>)).items,
      ['p-claude', 'p-codex'],
    );
  });

  testWidgets('cliFilter restricts items to that CLI', (tester) async {
    final cubit = _cubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      _host(
        cubit,
        const CliPresetDropdownField(
          selectedPresetId: 'p-claude',
          cliFilter: AgentId('codex'),
          onChanged: _noop,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TpSelect<String>>(find.byType(TpSelect<String>)).items,
      ['p-codex'],
    );
    // The selected id is filtered out, so initialItem re-resolves to the
    // first (and only) filtered preset instead of keeping 'p-claude'.
    expect(
      tester
          .widget<TpSelect<String>>(find.byType(TpSelect<String>))
          .initialItem,
      'p-codex',
    );
  });

  testWidgets('emptyHint is shown when filter matches nothing', (tester) async {
    final cubit = _cubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      _host(
        cubit,
        const CliPresetDropdownField(
          selectedPresetId: 'p-claude',
          cliFilter: AgentId('gemini'),
          emptyHint: 'No presets available for this CLI.',
          onChanged: _noop,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No presets available for this CLI.'), findsOneWidget);
    expect(find.byType(TpSelect<String>), findsNothing);
  });
}
