import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/pages/automations/automation_session_picker.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

AppSession _session(String id) => AppSession(
  sessionId: id,
  workspaceId: 'ws1',
  display: 'Session $id',
  cli: AgentId('claude'),
  createdAt: 1,
);

Widget _host(Widget child) => MaterialApp(
  builder: (context, child) =>
      AgentCatalogScope(registry: AgentCatalog.instance, child: child!),
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('returns the tapped session id', (tester) async {
    late Future<String?> result;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => FilledButton(
            onPressed: () {
              result = showAutomationSessionPicker(
                context,
                sessions: [_session('s1'), _session('s2')],
                selectedId: 's1',
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Session s2'));
    await tester.pumpAndSettle();
    expect(await result, 's2');
  });

  testWidgets('empty state shows no selectable rows', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => FilledButton(
            onPressed: () {
              showAutomationSessionPicker(
                context,
                sessions: const <AppSession>[],
                selectedId: null,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(AutomationSessionPickerDialog), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });
}
