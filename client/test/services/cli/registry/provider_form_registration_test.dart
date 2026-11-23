import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';

void main() {
  test('every provider catalog CLI exposes ProviderFormCapability', () {
    final registry = CliToolRegistry.builtIn();
    for (final def in registry.withCapability<ProviderCapability>()) {
      final cap = registry.capability<ProviderCapability>(def.id);
      expect(
        cap,
        isNotNull,
        reason: '${def.id.value} missing ProviderFormCapability',
      );
      expect(cap!.presets, isNotEmpty);
    }
  });

  test('every provider CLI exposes a session-home materializer', () {
    // Provider capabilities that delegate materialization to a host must still
    // be resolvable by the launch chain; a delegating capability that forgot
    // to implement SessionHomeMaterializer would only fail at launch time.
    final registry = CliToolRegistry.builtIn();
    for (final def in registry.withCapability<ProviderCapability>()) {
      expect(
        registry.capability<SessionHomeMaterializer>(def.id),
        isNotNull,
        reason: '${def.id.value} missing SessionHomeMaterializer',
      );
    }
  });
}
