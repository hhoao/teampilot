import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/services/storage/workspace_cli_cache.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  test('every cli binding list matches the legacy switch', () {
    for (final cli in CliTool.values) {
      final legacy = WorkspaceCliCache.bindingFor(cli);
      final cap = AppAgentRegistry.instance.capability<CacheLayoutCapability>(
        cli.value,
      );
      expect(
        cap,
        isNotNull,
        reason: '${cli.value} missing CacheLayoutCapability',
      );
      final actual = cap!.bindings;
      expect(actual.length, legacy.length, reason: '${cli.value} count');
      for (var i = 0; i < legacy.length; i++) {
        expect(
          actual[i].cacheRel,
          legacy[i].cacheRel,
          reason: '${cli.value}[$i].cacheRel',
        );
        expect(
          actual[i].toolRel,
          legacy[i].toolRel,
          reason: '${cli.value}[$i].toolRel',
        );
        expect(
          actual[i].isFile,
          legacy[i].isFile,
          reason: '${cli.value}[$i].isFile',
        );
      }
    }
  });
}
