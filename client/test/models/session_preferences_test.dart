import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/models/session_preferences.dart';

void main() {
  group('SessionPreferences', () {
    test('defaults are empty path with session scoping on', () {
      final prefs = SessionPreferences();
      expect(prefs.cliExecutablePathFor('flashskyai'), '');
      expect(prefs.defaultSshWorkingDirectory, '');
      expect(prefs.sshUseLoginShell, false);
      expect(prefs.autoLaunchAllMembersOnConnect, false);
      expect(prefs.scopeSessionsToSelectedTeam, true);
      expect(prefs.notifyOnSessionIdle, true);
      expect(prefs.openExistingSessionStartsTerminal, false);
    });

    test('defaultTerminalShellPath defaults empty and round-trips', () {
      expect(SessionPreferences().defaultTerminalShellPath, '');
      final prefs = SessionPreferences(defaultTerminalShellPath: '/bin/bash');
      expect(
        SessionPreferences.fromJson(prefs.toJson()).defaultTerminalShellPath,
        '/bin/bash',
      );
      expect(
        SessionPreferences.fromJson(
          const <String, Object?>{},
        ).defaultTerminalShellPath,
        '',
      );
    });

    test('copyWith updates defaultTerminalShellPath', () {
      expect(
        SessionPreferences()
            .copyWith(defaultTerminalShellPath: '/bin/zsh')
            .defaultTerminalShellPath,
        '/bin/zsh',
      );
    });

    test('toJson/fromJson round-trips', () {
      final prefs = SessionPreferences(
        cliExecutablePaths: const {
          'flashskyai': '/opt/bin/flashskyai',
          'claude': '/opt/bin/claude',
          'codex': '/opt/bin/codex',
        },
        defaultSshWorkingDirectory: '~/work',
        sshUseLoginShell: true,
        autoLaunchAllMembersOnConnect: true,
        scopeSessionsToSelectedTeam: true,
        notifyOnSessionIdle: false,
        openExistingSessionStartsTerminal: true,
      );
      final restored = SessionPreferences.fromJson(prefs.toJson());
      expect(restored.cliExecutablePaths, {
        'flashskyai': '/opt/bin/flashskyai',
        'claude': '/opt/bin/claude',
        'codex': '/opt/bin/codex',
      });
      expect(restored.defaultSshWorkingDirectory, '~/work');
      expect(restored.sshUseLoginShell, true);
      expect(restored.autoLaunchAllMembersOnConnect, true);
      expect(restored.scopeSessionsToSelectedTeam, true);
      expect(restored.notifyOnSessionIdle, false);
      expect(restored.openExistingSessionStartsTerminal, true);
    });

    test('toJson is free of legacy runtime knobs', () {
      final json = SessionPreferences().toJson();
      expect(json.containsKey('connectionMode'), isFalse);
      expect(json.containsKey('windowsStorageBackend'), isFalse);
      expect(json.containsKey('simpleModeDefaultFullAccess'), isFalse);
    });

    test('fromJson falls back to defaults when keys are missing', () {
      final restored = SessionPreferences.fromJson(const <String, Object?>{});
      expect(restored.cliExecutablePaths, isEmpty);
      expect(restored.defaultSshWorkingDirectory, '');
      expect(restored.sshUseLoginShell, false);
      expect(restored.autoLaunchAllMembersOnConnect, false);
      expect(restored.scopeSessionsToSelectedTeam, true);
      expect(restored.openExistingSessionStartsTerminal, false);
    });

    test('copyWith updates only specified fields', () {
      final prefs = SessionPreferences();
      final next = prefs.copyWith(
        cliExecutablePaths: const {'flashskyai': '/a/b', 'claude': '/c/d'},
        openExistingSessionStartsTerminal: true,
      );
      expect(next.cliExecutablePathFor('flashskyai'), '/a/b');
      expect(next.cliExecutablePaths, {'flashskyai': '/a/b', 'claude': '/c/d'});
      expect(next.defaultSshWorkingDirectory, '');
      expect(next.sshUseLoginShell, false);
      expect(next.autoLaunchAllMembersOnConnect, false);
      expect(next.scopeSessionsToSelectedTeam, true);
      expect(next.openExistingSessionStartsTerminal, true);
    });

    test('acpAdapterPaths round-trip and omit empties', () {
      final prefs = SessionPreferences(
        acpAdapterPaths: const {'claude': '/opt/claude-agent-acp', 'codex': ''},
      );
      expect(prefs.acpAdapterPathFor('claude'), '/opt/claude-agent-acp');
      expect(prefs.acpAdapterPathFor('codex'), '');
      final restored = SessionPreferences.fromJson(prefs.toJson());
      expect(restored.acpAdapterPaths, {'claude': '/opt/claude-agent-acp'});
      expect(SessionPreferences.fromJson(const {}).acpAdapterPaths, isEmpty);
    });

    test('chatSubmitSwitchesToTerminal defaults false', () {
      expect(SessionPreferences().chatSubmitSwitchesToTerminal, isFalse);
    });

    test('chatSubmitSwitchesToTerminal JSON round-trip', () {
      final prefs = SessionPreferences(chatSubmitSwitchesToTerminal: true);
      final again = SessionPreferences.fromJson(prefs.toJson());
      expect(again.chatSubmitSwitchesToTerminal, isTrue);
    });

    test('absent chatSubmitSwitchesToTerminal key defaults false', () {
      expect(
        SessionPreferences.fromJson(const {}).chatSubmitSwitchesToTerminal,
        isFalse,
      );
    });

    test('personalAcpDefaults defaults true and round-trips', () {
      final defaults = SessionPreferences();
      expect(defaults.acpDefaultFor(const AgentId('claude')), isTrue);
      expect(defaults.acpDefaultFor(const AgentId('gemini')), isTrue);
      expect(
        SessionPreferences.fromJson(
          const {},
        ).acpDefaultFor(const AgentId('codex')),
        isTrue,
      );

      final off = defaults.withAcpDefault(const AgentId('cursor'), false);
      expect(off.acpDefaultFor(const AgentId('cursor')), isFalse);
      expect(off.acpDefaultFor(const AgentId('claude')), isTrue);
      expect(off.toJson()['personalAcpDefaults'], {
        const AgentId('cursor').value: false,
      });
      expect(
        SessionPreferences.fromJson(
          off.toJson(),
        ).acpDefaultFor(const AgentId('cursor')),
        isFalse,
      );
    });

    test('legacy per-CLI keys migrate into personalAcpDefaults', () {
      final migrated = SessionPreferences.fromJson(const {
        'claudePersonalAcpDefault': false,
        'codexPersonalAcpDefault': true,
        'cursorPersonalAcpDefault': false,
        'opencodePersonalAcpDefault': true,
      });
      expect(migrated.acpDefaultFor(const AgentId('claude')), isFalse);
      expect(migrated.acpDefaultFor(const AgentId('codex')), isTrue);
      expect(migrated.acpDefaultFor(const AgentId('cursor')), isFalse);
      expect(migrated.acpDefaultFor(const AgentId('opencode')), isTrue);
      expect(
        migrated.toJson().containsKey('claudePersonalAcpDefault'),
        isFalse,
      );
    });

    test('acpPermissionDefault defaults fullAccess and round-trips ask', () {
      expect(
        SessionPreferences().acpPermissionDefault,
        LaunchSecurityPolicy.fullAccess,
      );
      expect(
        SessionPreferences.fromJson(const {}).acpPermissionDefault,
        LaunchSecurityPolicy.fullAccess,
      );
      expect(
        SessionPreferences().toJson().containsKey('acpPermissionDefault'),
        isFalse,
      );
      final ask = SessionPreferences(
        acpPermissionDefault: LaunchSecurityPolicy.ask,
      );
      expect(ask.toJson()['acpPermissionDefault'], 'ask');
      expect(
        SessionPreferences.fromJson(ask.toJson()).acpPermissionDefault,
        LaunchSecurityPolicy.ask,
      );
    });

    test('git auto-fetch defaults on with 5 minute interval', () {
      final prefs = SessionPreferences();
      expect(prefs.gitAutoFetchEnabled, isTrue);
      expect(prefs.gitAutoFetchIntervalMinutes, 5);
    });

    test('git auto-fetch fields round-trip and fall back to defaults', () {
      final prefs = SessionPreferences(
        gitAutoFetchEnabled: false,
        gitAutoFetchIntervalMinutes: 15,
      );
      final restored = SessionPreferences.fromJson(prefs.toJson());
      expect(restored.gitAutoFetchEnabled, isFalse);
      expect(restored.gitAutoFetchIntervalMinutes, 15);

      final legacy = SessionPreferences.fromJson({'gitAutoFetchEnabled': null});
      expect(legacy.gitAutoFetchEnabled, isTrue);
      expect(legacy.gitAutoFetchIntervalMinutes, 5);
    });

    test('git changes horizontal scrolling defaults on and round-trips', () {
      expect(SessionPreferences().gitChangesHorizontalScrollEnabled, isTrue);
      expect(
        SessionPreferences.fromJson(const {}).gitChangesHorizontalScrollEnabled,
        isTrue,
      );

      final prefs = SessionPreferences(
        gitChangesHorizontalScrollEnabled: false,
      );
      final restored = SessionPreferences.fromJson(prefs.toJson());
      expect(restored.gitChangesHorizontalScrollEnabled, isFalse);
      expect(restored.toJson()['gitChangesHorizontalScrollEnabled'], isFalse);
    });

    test('fromJson ignores non-string cli executable path entries', () {
      final restored = SessionPreferences.fromJson(const <String, Object?>{
        'cliExecutablePaths': {
          'claude': '/opt/bin/claude',
          'codex': 42,
          '': '/bad',
          'flashskyai': '   ',
        },
      });

      expect(restored.cliExecutablePaths, {'claude': '/opt/bin/claude'});
    });
  });

  group('idle terminal reclaim', () {
    test('reclaim defaults: enabled, 3 minutes', () {
      final p = SessionPreferences();
      expect(p.reclaimIdleTerminals, isTrue);
      expect(p.reclaimIdleTerminalAfterSeconds, 180);
    });

    test('reclaim fields survive JSON round-trip', () {
      final p = SessionPreferences(
        reclaimIdleTerminals: false,
        reclaimIdleTerminalAfterSeconds: 7,
      );
      final back = SessionPreferences.fromJson(p.toJson());
      expect(back.reclaimIdleTerminals, isFalse);
      expect(back.reclaimIdleTerminalAfterSeconds, 7);
    });

    test('fromJson falls back to defaults for missing reclaim keys', () {
      final p = SessionPreferences.fromJson(const {});
      expect(p.reclaimIdleTerminals, isTrue);
      expect(p.reclaimIdleTerminalAfterSeconds, 180);
    });

    test('copyWith updates reclaim fields', () {
      final p = SessionPreferences();
      final q = p.copyWith(
        reclaimIdleTerminals: false,
        reclaimIdleTerminalAfterSeconds: 12,
      );
      expect(q.reclaimIdleTerminals, isFalse);
      expect(q.reclaimIdleTerminalAfterSeconds, 12);
    });
  });
}
