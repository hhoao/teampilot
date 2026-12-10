import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  final binding = ManagedProviderCliBinding(registry: AgentCatalog.instance);

  test('row id is cli-mp-providerId', () {
    expect(
      managedProviderCliRowId(const AgentId('cursor'), 'managed-123'),
      'cursor-mp-managed-123',
    );
    expect(
      managedProviderCliRowId(const AgentId('claude'), 'managed-123'),
      'claude-mp-managed-123',
    );
    expect(
      managedProviderCliRowId(const AgentId('codex'), 'managed-123'),
      'codex-mp-managed-123',
    );
    expect(
      managedProviderCliRowId(const AgentId('codebuddy'), 'managed-123'),
      'codebuddy-mp-managed-123',
    );
    expect(
      managedProviderCliRowId(const AgentId('cursor'), '  managed-123  '),
      'cursor-mp-managed-123',
    );
  });

  test('supported CLIs are those whose preset names an official row', () {
    final supported = binding.supportedClis.map((cli) => cli.value).toSet();
    expect(
      supported,
      containsAll(<String>['claude', 'codex', 'cursor', 'codebuddy']),
    );
    expect(supported, isNot(contains('opencode')));
  });

  test('sharedRowIdFor reports the CLI official row', () {
    expect(
      binding.sharedRowIdFor(const AgentId('claude')),
      'claude-official',
    );
    expect(binding.sharedRowIdFor(const AgentId('codex')), 'openai-official');
    expect(binding.sharedRowIdFor(const AgentId('cursor')), 'cursor-account');
    expect(binding.sharedRowIdFor(const AgentId('codebuddy')), isNull);
    expect(binding.sharedRowIdFor(const AgentId('opencode')), isNull);
  });

  test('rowTemplateFor derives the dedicated row from the official preset', () {
    final template = binding.rowTemplateFor(
      const AgentId('cursor'),
      'managed-1',
      'My Cursor',
    );
    expect(template?.id, 'cursor-mp-managed-1');
    expect(template?.cli, const AgentId('cursor'));
    expect(template?.name, 'Cursor Account (My Cursor)');
    expect(template?.isOfficial, isTrue);
    expect(template?.category, AppProviderCategory.official);

    final claude = binding.rowTemplateFor(
      const AgentId('claude'),
      'm1',
      'Work',
    );
    expect(claude?.id, 'claude-mp-m1');
    expect(claude?.isOfficial, isTrue);

    final codex = binding.rowTemplateFor(const AgentId('codex'), 'm1', 'Work');
    expect(codex?.id, 'codex-mp-m1');
    expect(codex?.isOfficial, isTrue);

    final codebuddy = binding.rowTemplateFor(
      const AgentId('codebuddy'),
      'm1',
      'Work',
    );
    expect(codebuddy?.id, 'codebuddy-mp-m1');
    expect(codebuddy?.cli, const AgentId('codebuddy'));
    expect(codebuddy?.isOfficial, isTrue);

    expect(binding.rowTemplateFor(const AgentId('opencode'), 'm1', 'X'), isNull);
  });

  test('antigravity owns dedicated rows but keeps its official row', () {
    // The official row is the sign-in users already have; it must never be
    // reclaimed as a legacy shared row.
    expect(binding.sharedRowIdFor(const AgentId('antigravity')), isNull);

    final template = binding.rowTemplateFor(
      const AgentId('antigravity'),
      '1',
      'Work',
    );
    expect(template?.id, 'antigravity-mp-1');
    expect(template?.cli, const AgentId('antigravity'));
    expect(template?.name, 'Google account (Work)');
    expect(template?.isOfficial, isTrue);
  });
}
