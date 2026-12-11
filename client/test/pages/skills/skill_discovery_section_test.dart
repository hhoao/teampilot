import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/skill_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/models/skill_registry_source.dart';
import 'package:teampilot/pages/skills/skill_discovery_section.dart';
import 'package:teampilot/repositories/skill_repository.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/skill/marketplace/skill_marketplace_source.dart';
import 'package:teampilot/services/skill/registry/skill_registry_config_service.dart';
import 'package:teampilot/services/skill/registry/skill_registry_source.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../../support/test_runtime_context.dart';
import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _FakeSource implements SkillRegistrySource {
  _FakeSource(this.id);
  @override
  final String id;
  int searchCount = 0;
  @override
  String get label => id;
  @override
  bool get enabled => true;
  @override
  SkillRegistryKind get kind => SkillRegistryKind.api;
  @override
  MarketplaceCapabilities get capabilities => const MarketplaceCapabilities();

  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery q) async {
    searchCount++;
    return SkillRegistryPage(
      entries: [
        RegistrySkillEntry(
          key: '$id-skill-1',
          name: '$id-skill-1',
          description: 'd',
          sourceLabel: id,
          detailUrl: 'https://github.com/o/r',
          metrics: const CatalogMetrics(
            adoptionCount: 42,
            rating: 4.5,
            updatedAtMs: 1_700_000_000_000,
            publishedAtMs: 1_600_000_000_000,
          ),
          install: GitDirSpec(owner: 'o', repo: 'r', directory: '$id/1'),
        ),
      ],
      hasNext: false,
      total: 1,
    );
  }

  @override
  Future<void> setApiKey(String key) async {}

  @override
  Future<void> testConnection() async {}
}

class _QuotaSource extends _FakeSource {
  _QuotaSource(super.id);
  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery q) async {
    searchCount++;
    throw MarketplaceQuotaException('quota');
  }
}

class _ErrorSource extends _FakeSource {
  _ErrorSource(super.id);
  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery q) async {
    searchCount++;
    throw MarketplaceFetchException('network down');
  }
}

class _AuthSource extends _FakeSource {
  _AuthSource(super.id);
  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery q) async {
    searchCount++;
    throw MarketplaceAuthException('401');
  }
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('skill-disc-unified-');
    final paths = AppPaths(tmp.path);
    installTestHomeStorage(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
      ),
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
  });

  tearDown(() {
    resetTestHomeStorage();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget wrap(SkillCubit cubit) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: BlocProvider<SkillCubit>.value(
        value: cubit,
        child: SizedBox(
          height: 800,
          child: SkillDiscoverySection(onGoRegistries: () {}),
        ),
      ),
    ),
  );

  SkillCubit buildCubit(List<SkillRegistrySource> sources) {
    final cfg = SkillRegistryConfigService(
      teampilotRoot: testHomeStorage.paths.basePath,
      storage: fakeHomeStorage(),
    );
    return SkillCubit(
      SkillRepository(storage: fakeHomeStorage()),
      registryConfigService: cfg,
      initialSources: sources,
      rebuildSources: (c) => sources,
      storage: fakeHomeStorage(),
    );
  }

  testWidgets('auto-browses on open and renders cards', (tester) async {
    final cubit = buildCubit([_FakeSource('alpha')]);
    await tester.pumpWidget(wrap(cubit));
    await tester.pumpAndSettle();
    expect(find.text('alpha-skill-1'), findsOneWidget);
  });

  testWidgets('filters by source and status', (tester) async {
    final cubit = buildCubit([_FakeSource('alpha'), _FakeSource('beta')]);
    await tester.pumpWidget(wrap(cubit));
    await tester.pumpAndSettle();
    expect(find.text('alpha-skill-1'), findsOneWidget);
    expect(find.text('beta-skill-1'), findsOneWidget);
  });

  testWidgets(
    'partial source failure keeps cards and shows warning affordance',
    (tester) async {
      final cubit = buildCubit([
        _FakeSource('healthy'),
        _ErrorSource('broken'),
      ]);
      await tester.pumpWidget(wrap(cubit));
      await tester.pumpAndSettle();

      expect(find.text('healthy-skill-1'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byType(TpCatalogListCard), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('4.5'), findsOneWidget);
      expect(find.text('Updated'), findsNothing);
      expect(find.text('Published'), findsNothing);
      expect(find.text('No skills discovered'), findsNothing);
    },
  );

  testWidgets('quota error shows error card with registries action + retry', (
    tester,
  ) async {
    final source = _QuotaSource('quota');
    final cubit = buildCubit([source]);
    await tester.pumpWidget(wrap(cubit));
    await tester.pumpAndSettle();
    expect(find.text('No skills discovered'), findsNothing);
    expect(find.text('Set API key in Registries'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(source.searchCount, 1);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(source.searchCount, 2); // retry re-issues the search
    expect(find.text('Set API key in Registries'), findsOneWidget);
  });

  testWidgets('generic error shows error card with retry, no empty state', (
    tester,
  ) async {
    final source = _ErrorSource('err');
    final cubit = buildCubit([source]);
    await tester.pumpWidget(wrap(cubit));
    await tester.pumpAndSettle();
    expect(find.text('No skills discovered'), findsNothing);
    expect(find.text('Set API key in Registries'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('network down'), findsOneWidget);
  });

  testWidgets('auth failure copy is localized, not the raw sentinel', (
    tester,
  ) async {
    final source = _AuthSource('auth');
    final cubit = buildCubit([source]);
    await tester.pumpWidget(wrap(cubit));
    await tester.pumpAndSettle();

    // 401/403 becomes a localized message in both the failure warning and the
    // error body; the sentinel key must never reach user-visible copy.
    final warning = tester.widget<TpCatalogSourceWarning>(
      find.byType(TpCatalogSourceWarning),
    );
    expect(
      warning.failures.single.message,
      'This source requires an API token.',
    );
    expect(find.text('This source requires an API token.'), findsWidgets);
    expect(find.textContaining('skillsRegistryAuthRequired'), findsNothing);
  });
}
