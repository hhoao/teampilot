import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

/// Plan 9 moved production execution capabilities onto the package registry.
/// Host-side execution callers resolve ACP / TUI / headless / transport / team
/// / terminal / event capabilities through [AgentCatalog.executionRegistry]
/// (the generated descriptors) instead of the legacy `AgentCapabilityCatalog`.
///
/// Execution-chain code must resolve capabilities through the package
/// execution catalog rather than the host catalog.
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

  test(
    'execution chain no longer reads capabilities from AgentCapabilityCatalog',
    () {
      final offenders = <String>[];

      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))) {
        final path = file.path.replaceAll(r'\', '/');
        if (!executionRoots.any(path.startsWith)) continue;
        final text = file.readAsStringSync();
        final forbidden = RegExp(
          r'\b(?:AgentCatalog\.instance|defaultExecutionCapabilities|defaultCapabilityCatalog)\b',
        );
        if (!forbidden.hasMatch(text) &&
            !text.contains(
              'package:teampilot/services/host/agent_catalog.dart',
            )) {
          continue;
        }
        offenders.add(path);
      }

      expect(
        offenders,
        isEmpty,
        reason:
            'Inject AgentExecutionCapabilities from the composition root; '
            'execution-chain code must not read the host catalog.',
      );
    },
  );

  test('host catalog exposes a separate execution view', () {
    final AgentCapabilityCatalog catalog = AgentCatalog.instance;

    expect(catalog, isNot(isA<AgentExecutionCapabilities>()));
    expect(catalog.executionCapabilities, isNot(same(catalog)));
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
            name: 'ChatInteractionCapability',
            has: (caps) => caps.any((c) => c is ChatInteractionCapability),
          ),
        ];

    // Qoder CN's descriptor is deliberately ACP/headless only: it has no TUI,
    // so the legacy qoder-flavored tool over-provisions terminal/chat/transport
    // capabilities that this catalog omits (transport routing derives from the
    // descriptor manifest instead).
    const intentionalAcpOnlyGaps = <String, Set<String>>{
      'qoder-cn': {'TerminalBehaviorCapability', 'ChatInteractionCapability'},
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
