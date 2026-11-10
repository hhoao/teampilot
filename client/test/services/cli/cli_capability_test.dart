import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('a CliCapability is resolvable via an AgentCapability-typed API', () {
    // Mirrors CliToolRegistry.capability<T extends CliCapability> and
    // AgentRegistry.capability<T extends AgentCapability>: the two markers
    // must be the same type or an api-defined capability cannot be looked up
    // through the app registry's generic bound.
    final List<AgentCapability> caps = <CliCapability>[_LegacyCapability()];
    final resolved = _pick<AgentCapability>(caps);
    expect(resolved, isA<_LegacyCapability>());
  });
}

/// Minimal stand-in for a registry lookup whose generic bound is the api
/// marker. Assigning a `List<CliCapability>` to `List<AgentCapability>` only
/// compiles when the two names denote the same type.
T? _pick<T extends AgentCapability>(List<AgentCapability> caps) {
  for (final cap in caps) {
    if (cap is T) return cap;
  }
  return null;
}

final class _LegacyCapability implements CliCapability {}
