import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/home_workspace/workspace/member_detail_dialog.dart';
import 'package:teampilot/services/cli/member_config/member_config_detail.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('renders skills tab from a loaded detail', (tester) async {
    const detail = MemberConfigDetail(
      cli: AgentId('claude'),
      resolvedDir: '/tp/.../claude',
      sourceLayer: MemberConfigSourceLayer.runtime,
      skills: [SkillEntry(name: 'alpha', description: 'does alpha')],
    );

    await tester.pumpWidget(
      _host(
        MemberDetailDialogBody(
          memberName: 'Backend',
          detail: detail,
          onOpenInFileManager: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final l10n = tester.element(find.byType(MemberDetailDialogBody)).l10n;
    await tester.tap(find.text(l10n.member.detailTabSkills));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('alpha'), findsOneWidget);
  });

  testWidgets('shows empty state when there is no config', (tester) async {
    const detail = MemberConfigDetail.none(cli: AgentId('claude'));
    await tester.pumpWidget(
      _host(
        MemberDetailDialogBody(
          memberName: 'Backend',
          detail: detail,
          onOpenInFileManager: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final l10n = tester.element(find.byType(MemberDetailDialogBody)).l10n;
    expect(find.text(l10n.member.detailEmpty), findsOneWidget);
  });

  testWidgets('shows a warning banner when a section failed to parse', (
    tester,
  ) async {
    const detail = MemberConfigDetail(
      cli: AgentId('claude'),
      resolvedDir: '/x',
      sourceLayer: MemberConfigSourceLayer.runtime,
      warnings: [SectionWarning(section: 'settings', message: 'bad json')],
    );
    await tester.pumpWidget(
      _host(
        MemberDetailDialogBody(
          memberName: 'Backend',
          detail: detail,
          onOpenInFileManager: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final l10n = tester.element(find.byType(MemberDetailDialogBody)).l10n;
    // Switch to the Settings tab (last tab) and confirm the warning shows.
    await tester.tap(find.text(l10n.member.detailTabSettings));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.member.detailLoadError), findsOneWidget);
  });
}
