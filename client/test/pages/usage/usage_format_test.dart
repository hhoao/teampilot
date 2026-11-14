import 'package:teampilot_common/teampilot_common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/session_usage_dashboard.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';

void main() {
  setUp(() {
    AppAgentRegistry.instance.configureForTestWithNoopPorts();
  });

  testWidgets('range labels cover rolling 24-hour and 14-day presets', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Builder(
          builder: (context) {
            expect(
              usageRangeLabel(context, UsageRange.last24Hours),
              'Last 24 hours',
            );
            expect(
              usageRangeLabel(context, UsageRange.fourteenDays),
              'Last 14 days',
            );
            expect(usageCliLabel(const AgentId('qoder-cn')), 'Qoder CN');
            expect(usageCliLabel(const AgentId('grok')), 'Grok');
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });
}
