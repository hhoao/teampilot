import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

/// Plan 9 moved production execution capabilities onto the package registry.
/// Host-side execution callers resolve ACP / TUI / headless / transport / team
/// / terminal / event capabilities through [AgentCatalog.executionRegistry]
/// (the generated descriptors) instead of the legacy `AgentCapabilityCatalog`.
///
/// This gate pins that split: new execution-chain code may not reintroduce a
/// `AgentCatalog.instance` lookup. The remaining files are Plan 10 deletion
/// candidates whose lookups are host-owned (provider / session-home / history)
/// or an unreferenced legacy implementation. The table cannot rot — a migrated
/// file that reappears here fails, and a listed file that no longer calls the
/// legacy factory also fails.
void main() {
  setUpAll(() {
    AgentCatalog.instance.configureForTestWithNoopPorts();
  });

  const executionRoots = <String>[
    'lib/services/agent_runtime/',
    'lib/services/terminal/',
    'lib/services/chat/runtime/',
    'lib/services/chat/launch/connect/',
    'lib/services/chat/launch/session/',
    'lib/services/chat/launch/staging/',
    'lib/services/chat/launch/pre_send/',
    'lib/services/chat/launch/workspace/',
    'lib/services/chat/team_bus/',
    'lib/services/chat/session/',
  ];

  /// Legacy lookups that Plan 9 deliberately leaves for Plan 10.
  const knownLegacy = <String, String>{
    'lib/services/chat/launch/connect/launch_command_builder.dart':
        'unreferenced legacy launch-arg assembler (Plan 10 deletion)',
    'lib/services/chat/launch/session/session_provisional_builder.dart':
        'official provider id is a host provider capability',
    'lib/services/chat/session/session_lifecycle_service.dart':
        'provider / session-home / plugin provisioning',
    'lib/services/chat/session/workspace_session_content_index.dart':
        'AI history locator',
    'lib/services/chat/launch/staging/session_connect_orchestrator.dart':
        'session lifecycle + official provider id (host capabilities)',
    // Migrated from the legacy `CliToolRegistry.builtIn()` to the full revision
    // catalog. These still resolve host capabilities (or pass the catalog as a
    // dependency) and are Plan 10 executionCapability migration candidates.
    'lib/services/agent_runtime/runtime_event_projection.dart':
        'full catalog injected for runtime projections',
    'lib/services/agent_runtime/agent_event_gateway.dart':
        'full catalog injected for event dispatch',
    'lib/services/agent_runtime/seat_lease_projection.dart':
        'full catalog injected for lease projections',
    'lib/services/chat/runtime/member_coordination.dart':
        'team behavior via injected catalog',
    'lib/services/chat/runtime/member_presence_service.dart':
        'static default catalog for presence lookups',
    'lib/services/chat/runtime/pty/pty_quiet_turn_end.dart':
        'team behavior via injected catalog',
    'lib/services/chat/launch/session/launch_acp_policy.dart':
        'acp-only policy via catalog default',
    'lib/services/chat/team_bus/remote/remote_bus_binding_resolver.dart':
        'catalog injected for remote bus resolution',
    'lib/services/chat/session/session_working_resolver.dart':
        'catalog injected for working-directory resolution',
    'lib/services/terminal/terminal_session.dart':
        'terminal behavior via executionCapability',
    'lib/services/chat/runtime/pty/tab_member_pty_delivery.dart':
        'terminal behavior via executionCapability',
    'lib/services/chat/launch/connect/chat_session_shell_factory.dart':
        'launch args via catalog default',
    'lib/services/chat/launch/connect/acp_runtime_attach.dart':
        'acp runtime via catalog default',
    'lib/services/chat/launch/pre_send/workspace_landing_launch_gate.dart':
        'acp-only policy check',
    'lib/services/chat/launch/workspace/remote_app_data_materializer.dart':
        'plugin capability via executionCapability',
    'lib/services/chat/team_bus/tab_team_bus_coordinator.dart':
        'team behavior via executionCapability',
  };

  test('execution chain no longer reads capabilities from AgentCapabilityCatalog', () {
    final offenders = <String>[];
    final listedStillLegacy = <String>{};

    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = file.path.replaceAll(r'\', '/');
      if (!executionRoots.any(path.startsWith)) continue;
      final text = file.readAsStringSync();
      if (!text.contains('AgentCatalog.instance')) continue;
      if (knownLegacy.containsKey(path)) {
        listedStillLegacy.add(path);
        continue;
      }
      offenders.add(path);
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'Use AgentCatalog.instance.executionCapability<T>(cli) in the '
          'execution chain; the legacy registry is a Plan 10 deletion target.',
    );
    expect(
      listedStillLegacy,
      knownLegacy.keys.toSet(),
      reason:
          'A known-legacy file was migrated or removed. Delete its row from '
          'knownLegacy so the allowlist cannot rot.',
    );
  });

  test('app imports no concrete agent package', () {
    final concrete = RegExp(
      r'''package:teampilot_agent_(?!api|kernel|contracts|runtime|acp|tui|headless)[a-z0-9_]+''',
    );
    final offenders = <String>[];
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final match = concrete.firstMatch(file.readAsStringSync());
      if (match != null) {
        offenders.add('${file.path.replaceAll(r'\', '/')}: ${match.group(0)}');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'App composition must go through teampilot_agents_bundle; only the '
          'bundle may depend on concrete agent packages.',
    );
  });

  test('execution registry covers every built-in identity', () {
    final ids = AgentCatalog.instance.builtInIds;
    for (final id in ids) {
      expect(
        AgentCatalog.instance.executionRegistry.tryGet(id),
        isNotNull,
        reason: '${id.value} is missing from the generated execution catalog',
      );
    }
  });

  test('execution registry matches legacy for execution capability presence', () {
    final legacy = AgentCatalog.instance;
    final execution = AgentCatalog.instance.executionRegistry;
    final probes =
        <({String name, bool Function(Iterable<kernel.AgentCapability>) has})>[
          (
            name: 'AcpCapability',
            has: (caps) => caps.any((c) => c is AcpCapability),
          ),
          (
            name: 'TerminalBehaviorCapability',
            has: (caps) => caps.any((c) => c is TerminalBehaviorCapability),
          ),
          (
            name: 'TeamBehaviorCapability',
            has: (caps) => caps.any((c) => c is TeamBehaviorCapability),
          ),
          (
            name: 'CliTransportCapability',
            has: (caps) => caps.any((c) => c is CliTransportCapability),
          ),
          (
            name: 'ChatInteractionCapability',
            has: (caps) => caps.any((c) => c is ChatInteractionCapability),
          ),
        ];

    // Qoder CN's descriptor is deliberately ACP/headless only: it has no TUI,
    // so the legacy qoder-flavored tool over-provisions terminal/chat/transport
    // capabilities that this catalog omits (transport routing derives from the
    // descriptor manifest instead).
    const intentionalAcpOnlyGaps = <String, Set<String>>{
      'qoder-cn': {
        'TerminalBehaviorCapability',
        'ChatInteractionCapability',
        'CliTransportCapability',
      },
    };

    for (final id in AgentCatalog.instance.builtInIds) {
      final legacyCaps = legacy.tryGet(id)?.capabilities ?? const [];
      final executionCaps = execution.require(id).capabilities;
      for (final probe in probes) {
        if (intentionalAcpOnlyGaps[id.value]?.contains(probe.name) == true) {
          continue;
        }
        expect(
          probe.has(executionCaps),
          probe.has(legacyCaps),
          reason:
              '${id.value} ${probe.name} presence diverged: the package '
              'execution catalog must stay in parity with the legacy tool '
              'until Plan 10 removes it',
        );
      }
    }
  });
}
