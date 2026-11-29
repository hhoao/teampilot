import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/chat/launch/session/session_provisional_builder.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;
  final workspace = Workspace(
    workspaceId: 'ws-1',
    createdAt: 0,
    folders: [WorkspaceFolder(path: '/repo/main')],
  );

  test('personal Claude acp true persists true', () {
    final session = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's1',
      workspace: workspace,
      isPersonal: true,
      usesPosixPaths: true,
      cli: const AgentId('claude'),
      acp: true,
    );
    expect(session.isAcp, isTrue);
  });

  test('personal Claude default is false', () {
    final session = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's1',
      workspace: workspace,
      isPersonal: true,
      usesPosixPaths: true,
      cli: const AgentId('claude'),
    );
    expect(session.isAcp, isFalse);
  });

  test('personal Gemini is always acp true', () {
    final session = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's1',
      workspace: workspace,
      isPersonal: true,
      usesPosixPaths: true,
      cli: const AgentId('gemini'),
      acp: false,
    );
    expect(session.isAcp, isTrue);
  });

  test('team session is always acp false, even when requested', () {
    final requested = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's1',
      workspace: workspace,
      isPersonal: false,
      usesPosixPaths: true,
      cli: const AgentId('claude'),
      sessionTeamId: 'team-1',
      acp: true,
    );
    expect(requested.isAcp, isFalse);

    final defaulted = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's2',
      workspace: workspace,
      isPersonal: false,
      usesPosixPaths: true,
      cli: const AgentId('claude'),
      sessionTeamId: 'team-1',
    );
    expect(defaulted.isAcp, isFalse);
  });

  test('team session stays acp false for an ACP-only CLI', () {
    final session = buildProvisionalSession(
      executionCapabilities: executionCapabilities,
      registry: AgentCatalog.instance,
      sessionId: 's1',
      workspace: workspace,
      isPersonal: false,
      usesPosixPaths: true,
      cli: const AgentId('gemini'),
      sessionTeamId: 'team-1',
    );
    expect(session.isAcp, isFalse);
  });
}
