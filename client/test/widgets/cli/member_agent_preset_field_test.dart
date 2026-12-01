import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/cli/member_agent_preset_field.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  testWidgets('host field delegates to the selected package contributor', (
    tester,
  ) async {
    Future<void> pump(AgentId cli) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: Scaffold(
            body: MemberAgentPresetField(
              cli: cli,
              agent: '',
              userAgentIds: const ['custom-agent'],
              onAgentChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    await pump(const AgentId('flashskyai'));
    expect(find.byType(FlashskyaiMemberAgentPresetField), findsOneWidget);

    await pump(const AgentId('claude'));
    expect(find.byType(ClaudeMemberAgentPresetField), findsOneWidget);
  });
}
