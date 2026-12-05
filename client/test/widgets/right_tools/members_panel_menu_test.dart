import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/right_tools/members_panel.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

const _member = TeamMemberConfig(id: 'm1', name: 'Backend');
const _team = TeamProfile(
  id: 't',
  name: 'T',
  cli: AgentId('claude'),
  members: [_member],
);

Widget _host(Widget child, AppProviderCubit providerCubit) {
  final cliPresetsCubit = CliPresetsCubit(
    repository: CliPresetsRepository(
      fs: InMemoryFilesystem(),
      presetsPath: '/cli-presets.json',
    ),
  );
  addTearDown(cliPresetsCubit.close);
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: MultiBlocProvider(
      providers: [
        BlocProvider.value(value: providerCubit),
        BlocProvider.value(value: cliPresetsCubit),
      ],
      child: AgentCatalogScope(
        registry: AgentCatalog.instance,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('right-click opens the member menu with view-detail', (
    tester,
  ) async {
    final providerCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      repository: testAppProviderRepository(storage: testHomeStorage),
    );
    addTearDown(providerCubit.close);

    await tester.pumpWidget(
      _host(
        MembersPanel(
          team: _team,
          members: const [_member],
          memberPresence: const {},
          providersByCli: const {},
          selectedMemberId: '',
          onSelected: (_) {},
          onSwitchTo: (_) {},
          onOpen: (_) {},
          onLaunchAll: () {},
          canViewDetail: true,
          onViewDetail: (_) {},
          onOpenConfigDir: (_) {},
        ),
        providerCubit,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(MembersPanel)).l10n;

    await tester.tap(
      find.byKey(const Key('member-row-m1')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.member.detailViewAction), findsOneWidget);
    expect(find.text(l10n.switchToMember), findsOneWidget);
    expect(find.text(l10n.openMember), findsOneWidget);
    expect(find.text(l10n.member.detailOpenConfigDir), findsOneWidget);
  });

  testWidgets('tapping view-detail dispatches after the menu closes', (
    tester,
  ) async {
    final providerCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      repository: testAppProviderRepository(storage: testHomeStorage),
    );
    addTearDown(providerCubit.close);

    String? viewedId;
    await tester.pumpWidget(
      _host(
        MembersPanel(
          team: _team,
          members: const [_member],
          memberPresence: const {},
          providersByCli: const {},
          selectedMemberId: '',
          onSelected: (_) {},
          onSwitchTo: (_) {},
          onOpen: (_) {},
          onLaunchAll: () {},
          canViewDetail: true,
          onViewDetail: (id) => viewedId = id,
          onOpenConfigDir: (_) {},
        ),
        providerCubit,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(MembersPanel)).l10n;

    await tester.tap(
      find.byKey(const Key('member-row-m1')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.member.detailViewAction));
    await tester.pumpAndSettle();

    expect(viewedId, 'm1');
    expect(find.text(l10n.member.detailOpenConfigDir), findsNothing);
  });

  testWidgets('tapping switch-to-member dispatches select-only', (
    tester,
  ) async {
    final providerCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      repository: testAppProviderRepository(storage: testHomeStorage),
    );
    addTearDown(providerCubit.close);

    String? switchedId;
    String? openedId;
    await tester.pumpWidget(
      _host(
        MembersPanel(
          team: _team,
          members: const [_member],
          memberPresence: const {},
          providersByCli: const {},
          selectedMemberId: '',
          onSelected: (_) {},
          onSwitchTo: (id) => switchedId = id,
          onOpen: (id) => openedId = id,
          onLaunchAll: () {},
          canViewDetail: true,
          onViewDetail: (_) {},
          onOpenConfigDir: (_) {},
        ),
        providerCubit,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(MembersPanel)).l10n;

    await tester.tap(
      find.byKey(const Key('member-row-m1')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.switchToMember));
    await tester.pumpAndSettle();

    expect(switchedId, 'm1');
    expect(openedId, isNull);
  });

  testWidgets('row tap dispatches onSelected without onOpen', (tester) async {
    final providerCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      repository: testAppProviderRepository(storage: testHomeStorage),
    );
    addTearDown(providerCubit.close);

    String? selectedId;
    String? openedId;
    await tester.pumpWidget(
      _host(
        MembersPanel(
          team: _team,
          members: const [_member],
          memberPresence: const {},
          providersByCli: const {},
          selectedMemberId: '',
          onSelected: (id) => selectedId = id,
          onSwitchTo: (_) {},
          onOpen: (id) => openedId = id,
          onLaunchAll: () {},
          canViewDetail: true,
          onViewDetail: (_) {},
          onOpenConfigDir: (_) {},
        ),
        providerCubit,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('member-row-m1')));
    await tester.pumpAndSettle();

    expect(selectedId, 'm1');
    expect(openedId, isNull);
  });

  testWidgets('disabled view-detail does not dispatch', (tester) async {
    final providerCubit = AppProviderCubit(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      repository: testAppProviderRepository(storage: testHomeStorage),
    );
    addTearDown(providerCubit.close);

    var viewed = false;
    await tester.pumpWidget(
      _host(
        MembersPanel(
          team: _team,
          members: const [_member],
          memberPresence: const {},
          providersByCli: const {},
          selectedMemberId: '',
          onSelected: (_) {},
          onSwitchTo: (_) {},
          onOpen: (_) {},
          onLaunchAll: () {},
          canViewDetail: false,
          onViewDetail: (_) => viewed = true,
          onOpenConfigDir: (_) {},
        ),
        providerCubit,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(MembersPanel)).l10n;

    await tester.tap(
      find.byKey(const Key('member-row-m1')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.member.detailViewAction));
    await tester.pumpAndSettle();

    expect(viewed, isFalse);
  });
}
