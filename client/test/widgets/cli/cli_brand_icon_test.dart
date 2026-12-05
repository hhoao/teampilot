import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/cli_display_name.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  setUpAll(() {
    AgentCatalog.instance.configureForTestWithNoopPorts();
  });

  test('every built-in CLI resolves presentation through the registry', () {
    for (final cli in builtInAgentIds) {
      final m = AgentCatalog.instance.metadata(cli);
      expect(m, isNotNull, reason: '${cli.value} missing from registry');
      expect(
        cliBrandIconKey(cli, registry: AgentCatalog.instance),
        m!.iconKey,
        reason: '${cli.value} iconKey',
      );
      expect(
        usageCliLabel(
          cli,
          AppLocalizationsEn(),
          registry: AgentCatalog.instance,
        ),
        cliDisplayName(
          cli,
          AppLocalizationsEn(),
          registry: AgentCatalog.instance,
        ),
        reason: '${cli.value} label',
      );
      expect(
        usageCliColor(cli, registry: AgentCatalog.instance),
        Color(m.usageColor!),
        reason: '${cli.value} color',
      );
    }
  });
}
