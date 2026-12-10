import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_catalog.dart';

import 'managed_provider_query_support.dart';

void main() {
  final catalog = ManagedProviderCatalog(registry: AgentCatalog.instance);
  final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);

  Future<ProviderUsageSnapshot> fetchPreset(
    String presetId,
    String body, {
    Map<String, String> credentials = const {'apiKey': 'key', 'accessToken': 'tok'},
  }) {
    final preset = catalog.presetById(presetId)!;
    final query = catalog.queryById(preset.template.queryId)!;
    return query.fetch(
      preset.template.copyWith(id: presetId, name: presetId),
      ManagedProviderQueryContext(
        fs: const UnusedAgentFileSystem(),
        basePath: '/base',
        credentials: FakeCredentialResolver(FakeCredentialScope(credentials)),
        http: FakeProviderUsageHttpClient(
          response: ProviderUsageHttpResponse(statusCode: 200, body: body),
        ),
        now: now,
      ),
    );
  }

  test('every agent preset binds to a registered query engine', () {
    expect(catalog.presets, isNotEmpty);
    for (final preset in catalog.presets) {
      expect(preset.id.trim(), isNotEmpty);
      expect(preset.labelKey.trim(), isNotEmpty);
      expect(preset.hintKey.trim(), isNotEmpty);
      expect(
        catalog.queryById(preset.template.queryId),
        isNotNull,
        reason: '${preset.id} query ${preset.template.queryId}',
      );
      expect(preset.template.queryId, preset.template.queryId.trim());
    }
  });

  test('official app-provider presets map to their usage presets', () {
    const expected = {
      'claude-official': ['claude-code'],
      'deepseek': ['deepseek'],
      'openai-official': ['codex'],
      'cursor-account': ['cursor', 'grok-x'],
      'codebuddy': ['codebuddy'],
      'qoder': ['qoder'],
      'qoder-cn': ['qoder-cn'],
      'antigravity': ['antigravity'],
    };
    for (final entry in expected.entries) {
      final ids = catalog
          .presetsForAppProviderPreset(entry.key)
          .map((preset) => preset.id)
          .toList();
      expect(ids, entry.value, reason: entry.key);
    }
    expect(catalog.presetsForAppProviderPreset('custom'), isEmpty);
  });

  test('every CLI-login preset names a CLI with a credential reader', () {
    final readers = catalog.clisWithCredentialReader.toSet();
    for (final preset in catalog.presets) {
      final source = preset.template.credentialSource;
      if (source is! ManagedProviderCliLogin) continue;
      expect(
        readers,
        contains(source.cli),
        reason: '${preset.id} reads ${source.cli.value} login',
      );
      expect(catalog.credentialReaderFor(source.cli), isNotNull);
    }
  });

  test('claude preset maps five hour and weekly windows', () async {
    final snapshot = await fetchPreset(
      'claude-code',
      '{"five_hour":{"utilization":20,"resets_at":"2026-04-01T00:00:00Z"},'
          '"seven_day":{"utilization":40,"resets_at":"2026-04-08T00:00:00Z"}}',
    );

    expect(snapshot.measures.map((measure) => measure.label), [
      '5h',
      'Weekly',
    ]);
    expect(snapshot.measures.map((measure) => measure.used), ['20', '40']);
  });

  test('codex preset maps primary, secondary and monthly windows', () async {
    final snapshot = await fetchPreset(
      'codex',
      '{"rate_limit":{"primary_window":{"used_percent":15,"reset_at":1711929600},'
          '"secondary_window":{"used_percent":25,"reset_at":1712534400}},'
          '"spend_control":{"individual_limit":{"used_percent":35,"reset_at":1714521600}}}',
    );

    expect(snapshot.measures.map((measure) => measure.label), [
      '5h',
      'Weekly',
      'Monthly',
    ]);
    expect(snapshot.measures.map((measure) => measure.used), ['15', '25', '35']);
  });

  test('cursor preset maps Plan, Auto and API windows', () async {
    final snapshot = await fetchPreset(
      'cursor',
      '{"billingCycleEnd":"2026-04-01T00:00:00Z","individualUsage":'
          '{"plan":{"totalPercentUsed":30,"autoPercentUsed":10,"apiPercentUsed":5}}}',
    );

    expect(snapshot.measures.map((measure) => measure.label), [
      'Plan',
      'Auto',
      'API',
    ]);
    expect(snapshot.measures.map((measure) => measure.used), ['30', '10', '5']);
  });

  test('deepseek preset maps both balance currencies', () async {
    final snapshot = await fetchPreset(
      'deepseek',
      '{"is_available":true,"balance_infos":['
          '{"currency":"USD","total_balance":"12.50","granted_balance":"0","topped_up_balance":"12.50"},'
          '{"currency":"CNY","total_balance":"88.00","granted_balance":"0","topped_up_balance":"88.00"}]}',
    );

    expect(snapshot.measures.map((measure) => measure.label), ['USD', 'CNY']);
    expect(snapshot.measures.map((measure) => measure.remaining), [
      '12.50',
      '88.00',
    ]);
  });

  test('opencode preset maps the zen usage windows', () async {
    final preset = catalog.presetById('opencode-go')!;
    final query = catalog.queryById(preset.template.queryId)!;
    final snapshot = await query.fetch(
      preset.template.copyWith(id: 'opencode-go'),
      ManagedProviderQueryContext(
        fs: const UnusedAgentFileSystem(),
        basePath: '/base',
        credentials: const FakeCredentialResolver(
          FakeCredentialScope({'apiKey': 'key'}),
        ),
        http: FakeProviderUsageHttpClient(
          response: const ProviderUsageHttpResponse(
            statusCode: 200,
            body: '{"usage":{"rolling":{"percent":10},'
                '"weekly":{"percent":20},"monthly":{"percent":30}}}',
          ),
        ),
        now: now,
      ),
    );

    expect(snapshot.measures.map((measure) => measure.label), [
      '5h',
      'Weekly',
      'Monthly',
    ]);
    expect(snapshot.measures.map((measure) => measure.used), ['10', '20', '30']);
  });
}
