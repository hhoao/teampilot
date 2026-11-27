import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

import '../../support/kernel_agent_definition.dart';

/// A deliberately divergent `'qoder-cn'` definition. Every value differs
/// from both the real qoder-cn definition AND the deleted fallback switch
/// ('qoder' / 'Qoder CN' / 0xFF6B4FF). This is a PERSISTENT gate: if a
/// future change makes the 3 presentation functions stop consulting the
/// registry (e.g. re-adds an equivalent `switch (cli)` or hardcodes the
/// constants), these assertions FAIL. Registered in its own isolate via
/// the test seam, so it never collides with `registerAllAgents`' 11 ids.
final class _SentinelAgentDefinition extends TestKernelAgentDefinition {
  const _SentinelAgentDefinition()
    : super(
        id: const AgentId('qoder-cn'),
        metadata: const kernel.AgentMetadata(
          displayName: 'Sentinel',
          icon: 'sentinel.svg',
          usageCategory: 'cli',
          iconKey: 'sentinel',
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

  test('divergent AgentMetadata proves the registry is the source', () {
    expect(cliBrandIconKey(const AgentId('qoder-cn')), 'sentinel');
    expect(usageCliLabel(AgentId('qoder-cn')), 'Sentinel');
    expect(usageCliColor(AgentId('qoder-cn')), const Color(0xFF000001));
  });
}
