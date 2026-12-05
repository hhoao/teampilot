import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/ai_history_capability.dart';
import 'package:teampilot_agent_copilot/src/capabilities/defaults.dart';
import 'package:teampilot_agent_copilot/src/capabilities/executable.dart';
import 'package:teampilot_agent_copilot/src/capabilities/session.dart';
import 'package:teampilot_agent_copilot/src/hook_support.dart';
import 'package:teampilot_agent_copilot/src/session_usage.dart';
import 'package:teampilot_common/agent_id.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  test('team, terminal, and plugins stay ACP-only', () {
    const team = CopilotTeamBehavior();
    expect(team.supportsNativeTeam, isFalse);
    expect(team.requiresPtyFallback, isFalse);
    expect(team.supportsLocalStdioBridge, isFalse);
    expect(team.doneEventNames, isEmpty);
    expect(team.usesDoorbellPush, isFalse);
    expect(team.defaultForceWaitBeforeStop, isFalse);
    expect(team.usesRosterActivity, isFalse);
    expect(team.usesShellActivity, isFalse);
    expect(team.longBlockingWaitForMessage, isFalse);

    const terminal = CopilotTerminalBehavior();
    expect(terminal.usesFullScreenInput, isFalse);
    expect(terminal.interruptPlan.steps, ['\x03']);
    expect(terminal.startupDeadline, const Duration(seconds: 15));

    const plugins = CopilotPluginCapability();
    expect(plugins.supported, isEmpty);
    expect(plugins.consumesMarketplaces, isFalse);
    expect(plugins.pluginsSubdir, 'plugins');
    expect(
      plugins.pluginsRepresentation,
      ResourceRepresentation.linkedDirectory,
    );
    expect(plugins.runtimeOwnership, PluginRuntimeOwnership.teamPilot);
    expect(plugins.writesAssembledMcp, isFalse);
    expect(plugins.needsSharedPluginDepsBeforeReconcile, isFalse);
    expect(plugins.manifestPaths, isNull);

    const chat = CopilotChatInteraction();
    expect(chat.normalize(const {}), isNull);
    expect(chat.supportsStructuredAsk, isFalse);
    expect(chat.supportsInChatApproval, isFalse);
    expect(chat.answerKind, AskUserAnswerKind.none);
    expect(chat.approvalKind, ExitPlanApprovalKind.none);
    expect(
      chat.managedHookEntries(
        const RuntimeEventHookContext(
          endpoint: MemberAgentStatusEndpoint(url: 'http://127.0.0.1:9'),
          memberId: 'm1',
          hookSupport: copilotHookSupport,
        ),
      ),
      isEmpty,
    );
  });

  test('native commands are the ACP set', () {
    expect(
      const CopilotNativeCommands().commands.map((command) => command.name),
      [
        'compact',
        'plan',
        'goal',
        'context',
        'usage',
        'model',
        'review',
        'research',
      ],
    );
    final byName = {
      for (final command in const CopilotNativeCommands().commands)
        command.name: command,
    };
    expect(byName['compact']!.description, NativeCommandDescription.compact);
    expect(byName['plan']!.description, NativeCommandDescription.plan);
    expect(byName['goal']!.description, NativeCommandDescription.goal);
    expect(byName['context']!.descriptionText, isNotNull);
    expect(byName['help'], isNull);
    expect(byName['diff'], isNull);
  });

  test('executable, session env, history, and usage', () async {
    const executable = CopilotExecutableCapability();
    expect(executable.npmPackage, '@github/copilot');
    expect(executable.executableName, 'copilot');
    expect(executable.displayName, 'GitHub Copilot');
    expect(executable.labelKey, 'copilot.displayName');
    expect(executable.preferencesPathKey, 'copilot');
    expect(executable.defaultExecutableName, 'copilot');

    expect(const CopilotCliSessionCapability().configDirEnvKeys, [
      'HOME',
      'USERPROFILE',
      'COPILOT_HOME',
    ]);

    const history = CopilotAiHistoryCapability();
    expect(history.sessionEnv(toolRoot: '/seat'), {'COPILOT_HOME': '/seat'});
    expect(history.sessionEnv(), isEmpty);
    expect(history.binding, ResumeBinding.postCaptured);
    expect(history.adapter.id, 'copilot');
    expect(
      await history.locate(
        SessionHistoryContext(
          fs: InMemoryFilesystem(),
          taskId: 't',
          env: const {},
          transcriptRoots: const [],
          bucket: 'b',
        ),
      ),
      isNull,
    );

    final usage = await const CopilotSessionUsageCapability()
        .discoverUsageSources(
          UsageScanContext(
            fs: InMemoryFilesystem(),
            cli: const AgentId('copilot'),
            env: const {},
            transcriptRoots: const [],
            taskId: 't',
            nativeSessionId: '',
            sessionId: 's',
            memberId: 'm',
            teamId: 'team',
            workingDirectory: '/work',
            appDataRoot: '/data',
          ),
        );
    expect(usage, isEmpty);
  });
}
