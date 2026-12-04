import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/l10n_extensions.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

import '../../support/kernel_agent_definition.dart';

/// A deliberately divergent `'qoder-cn'` definition. Presentation values
/// differ from the real definition so hardcoded identity tables fail.
final class _SentinelAgentDefinition extends TestKernelAgentDefinition {
  const _SentinelAgentDefinition()
    : super(
        id: const AgentId('qoder-cn'),
        metadata: const kernel.AgentMetadata(
          displayName: 'Sentinel',
          icon: 'sentinel.svg',
          usageCategory: 'cli',
          iconKey: 'sentinel',
          fallbackIconKey: 'sparkle',
          usageColor: 0xFF000001,
        ),
      );
}

void main() {
  setUpAll(() {
    AgentCatalog.instance.configureForTestWithDefinitions(const [
      _SentinelAgentDefinition(),
    ]);
  });

  test('icon and color metadata prove the registry is the source', () {
    const id = AgentId('qoder-cn');
    expect(cliBrandIconKey(id, registry: AgentCatalog.instance), 'sentinel');
    expect(
      agentFallbackIcon(id, registry: AgentCatalog.instance),
      Icons.auto_awesome_outlined,
    );
    expect(
      usageCliLabel(id, AppLocalizationsEn(), registry: AgentCatalog.instance),
      id.value,
    );
    expect(
      usageCliColor(id, registry: AgentCatalog.instance),
      const Color(0xFF000001),
    );
  });
}
