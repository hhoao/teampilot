import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/post_frame_test_harness.dart';

void main() {
  final registry = AgentCatalog.instance;

  test('CLIs with real credential/config provisioning expose a capability', () {
    for (final cli in [
      const AgentId('claude'),
      const AgentId('codex'),
      const AgentId('opencode'),
      const AgentId('flashskyai'),
    ]) {
      expect(
        registry.capability<HeadlessCapability>(cli),
        isNotNull,
        reason: '${cli.value} should expose a HeadlessCapability',
      );
    }
  });

  test('missing provider settings report providerMissing', () async {
    setUpTestAppStorage();
    addTearDown(tearDownTestAppStorage);

    for (final cli in [
      const AgentId('claude'),
      const AgentId('codex'),
      const AgentId('opencode'),
    ]) {
      final cap = registry.capability<HeadlessCapability>(cli);
      expect(cap, isNotNull, reason: '${cli.value} should provision headless');
      final result = await cap!.provision(
        HeadlessLaunchContext(
          provider: null,
          providerId: 'missing-provider',
          model: '',
          effort: '',
          configDir: '${testHomeStorage.home}/headless-${cli.value}',
        ),
      );

      expect(
        result.status,
        HeadlessProvisionStatus.providerMissing,
        reason: '${cli.value} should report missing provider semantics',
      );
      expect(result.warnings, isEmpty);
    }
  });

  test(
    'cursor provisioning reports credentialsMissing without a login',
    () async {
      setUpTestAppStorage();
      addTearDown(tearDownTestAppStorage);
      final cap = registry.capability<HeadlessCapability>(
        const AgentId('cursor'),
      );
      expect(cap, isNotNull);
      final result = await cap!.provision(
        const HeadlessLaunchContext(
          provider: null,
          providerId: 'cursor-official',
          model: '',
          effort: '',
          configDir: '/tmp/cfg',
        ),
      );
      expect(result.status, HeadlessProvisionStatus.credentialsMissing);
      expect(result.warnings, isEmpty);
      expect(result.extraEnvironment, isEmpty);
    },
  );
}
