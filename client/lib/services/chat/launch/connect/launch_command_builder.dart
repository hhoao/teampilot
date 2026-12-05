import 'dart:async';
import 'dart:io';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, PathDialect, PathProjection;
import 'package:teampilot_common/agent_id.dart';

import '../../../cli/preset_resolver.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as launch_context;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as launch_args;
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Final transport input for one TUI seat.
///
/// Executable and argv are resolved once at the seat boundary; the terminal
/// transport spawns this command verbatim. [environment] is the normalized CLI
/// environment (including launch-settings keys); the PTY environment is built
/// from it by the transport.
final class TuiLaunchCommand {
  const TuiLaunchCommand({
    required this.executable,
    required this.arguments,
    required this.environment,
    required this.workingDirectory,
    required this.dialect,
    required this.launchCli,
    required this.memberId,
    this.sessionTeam,
    this.fixedSessionId,
    this.resumeSessionId,
    this.additionalDirectories = const [],
  });

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;

  /// Process working directory after dialect spelling.
  final String workingDirectory;

  /// How the child process spells paths. [PathDialect.wsl] means the child is
  /// a POSIX process wrapped by `wsl.exe`, so CreateProcess needs a native cwd.
  final PathDialect dialect;

  /// CLI identity and member whose argv this command was built for.
  final AgentId launchCli;
  final String memberId;
  final String? sessionTeam;

  final String? fixedSessionId;
  final String? resumeSessionId;
  final List<String> additionalDirectories;
}

typedef ProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      bool runInShell,
      Map<String, String>? environment,
      bool includeParentEnvironment,
    });

class LaunchCommandBuilder {
  const LaunchCommandBuilder._();

  static List<String> buildArgumentsFromContext(
    launch_context.CliLaunchContext context, {
    required AgentExecutionCapabilities executionCapabilities,
  }) {
    final cli = stagedMemberLaunchCli(context.team, context.member);
    final tool = executionCapabilities.definition(cli);
    if (tool == null) {
      throw CliLaunchCapabilityException(
        cli: cli,
        contributionKey: 'tool-definition',
        reason:
            'CLI tool ${cli.value} is not registered and cannot build launch arguments.',
      );
    }
    if (!tool.isLaunchSupported) {
      throw CliLaunchCapabilityException(
        cli: cli,
        contributionKey: 'tool-definition',
        reason:
            'CLI tool ${cli.value} is not launch-supported and cannot build launch arguments.',
      );
    }
    if (context.team.teamMode == TeamMode.native &&
        !context.isSimpleSynthetic &&
        executionCapabilities
                .capability<TeamBehaviorCapability>(cli)
                ?.supportsNativeTeam !=
            true) {
      throw CliLaunchCapabilityException(
        cli: cli,
        contributionKey: 'team-mode',
        reason:
            'CLI ${cli.value} does not support native team launches. Use '
            'mixed TeamBus mode or select a CLI with native team support.',
      );
    }
    if (!tool.capabilities.any(
      (capability) => capability is CliLaunchArgProvider,
    )) {
      throw CliLaunchCapabilityException(
        cli: tool.id,
        contributionKey: 'launch-arg-provider',
        reason:
            'CLI tool ${tool.id.value} has no CLI launch argument providers.',
      );
    }
    return const CliLaunchArgAssembler().assemble(tool, context);
  }

  /// Resolves executable, argv, cwd, and normalized env for one TUI seat.
  ///
  /// This is the single argv-assembly point for the embedded terminal and the
  /// package TUI runtime; [TerminalSession.connect] only spawns the result.
  static TuiLaunchCommand prepareTuiLaunchCommand({
    required String executable,
    required CliLaunchContext launchContext,
    required String workingDirectory,
    String? executableOverride,
    String? fixedSessionId,
    String? resumeSessionId,
    Map<String, String>? extraEnvironment,
    bool parseExecutable = true,
    required AgentExecutionCapabilities executionCapabilities,
    required AgentCapabilityCatalog cliRegistry,
  }) {
    final effectiveCliRegistry = cliRegistry;
    final override = executableOverride?.trim() ?? '';
    final effectiveExecutable = override.isNotEmpty ? override : executable;
    final invocation = parseExecutable
        ? CliInvocation.fromExecutable(effectiveExecutable)
        : CliInvocation(executable: effectiveExecutable);
    // `wsl.exe` wraps a POSIX child; any other executable here is spawned
    // natively, so it keeps the caller's dialect (host or Git Bash).
    final dialect = invocation.usesWsl
        ? PathDialect.wsl
        : launchContext.dialect;
    final normalizedEnvironment =
        spellEnvironmentForProcess(
          extraEnvironment,
          addressing: _hostAddressing,
          dialect: dialect,
        ) ??
        const <String, String>{};
    final args = buildArgumentsFromContext(
      launchContext.copyWith(
        fixedSessionId: fixedSessionId,
        resumeSessionId: resumeSessionId,
        settingsPath: settingsPathFromEnvironment(
          normalizedEnvironment,
          cliRegistry: effectiveCliRegistry,
        ),
        appendSystemPromptFile: appendSystemPromptFileFromEnvironment(
          normalizedEnvironment,
        ),
        dialect: dialect,
      ),
      executionCapabilities: executionCapabilities,
    );
    var launchArgs = invocation.withArgs(
      args,
      environment: launchEnvironmentForProcess(
        normalizedEnvironment,
        cliRegistry: effectiveCliRegistry,
      ),
    );
    if (invocation.usesWsl) {
      final linuxCwd = spellPathForProcess(
        workingDirectory,
        addressing: launchContext.addressing,
        dialect: _childDialect(launchContext.addressing, dialect),
      ).trim();
      if (linuxCwd.isNotEmpty && !launchArgs.contains('--cd')) {
        launchArgs = ['--cd', linuxCwd, ...launchArgs];
      }
    }
    return TuiLaunchCommand(
      executable: invocation.executable,
      arguments: List<String>.unmodifiable(launchArgs),
      environment: Map<String, String>.unmodifiable(normalizedEnvironment),
      workingDirectory: workingDirectoryForProcess(
        workingDirectory,
        dialect: dialect,
      ),
      dialect: dialect,
      launchCli: stagedMemberLaunchCli(
        launchContext.team,
        launchContext.member,
      ),
      memberId: launchContext.member.id,
      sessionTeam: launchContext.sessionTeam,
      fixedSessionId: fixedSessionId,
      resumeSessionId: resumeSessionId,
      additionalDirectories: List<String>.unmodifiable(
        launchContext.additionalDirectories,
      ),
    );
  }

  static String preview(
    TeamProfile team,
    TeamMemberConfig member, {
    String? sessionTeam,
    required String executable,
    String? workingDirectory,
    List<String> additionalDirectories = const [],
    String? fixedSessionId,
    String? resumeSessionId,
    required AgentExecutionCapabilities executionCapabilities,
  }) {
    final invocation = CliInvocation.fromExecutable(executable);
    return [
      invocation.executable,
      ...invocation.prefixArgs,
      ...buildArgumentsFromContext(
        launch_context.CliLaunchContext(
          team: team,
          member: member,
          launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
          sessionTeam: sessionTeam,
          workingDirectory: workingDirectory,
          additionalDirectories: additionalDirectories,
          fixedSessionId: fixedSessionId,
          resumeSessionId: resumeSessionId,
          dialect: invocation.usesWsl ? PathDialect.wsl : null,
        ),
        executionCapabilities: executionCapabilities,
      ),
    ].map(_quoteForPreview).join(' ');
  }

  static List<String> splitArgs(String input) => launch_args.splitArgs(input);

  static Future<void> launch(
    TeamProfile team, {
    required TeamMemberConfig member,
    required String executable,
    String? sessionTeam,
    String? workingDirectory,
    List<String> additionalDirectories = const [],
    String? fixedSessionId,
    String? resumeSessionId,
    Map<String, String>? extraEnvironment,
    ProcessStarter starter = Process.start,
    bool launchInExternalTerminal = true,
    required AgentExecutionCapabilities executionCapabilities,
    required AgentCapabilityCatalog cliRegistry,
  }) async {
    final effectiveCliRegistry = cliRegistry;
    final wd = workingDirectory ?? '';
    final invocation = CliInvocation.fromExecutable(executable);
    final dialect = invocation.usesWsl
        ? PathDialect.wsl
        : (Platform.isWindows ? PathDialect.windows : PathDialect.posix);
    final processWorkingDirectory = workingDirectoryForProcess(
      wd,
      dialect: dialect,
    );
    final normalizedEnvironment = spellEnvironmentForProcess(
      extraEnvironment,
      addressing: _hostAddressing,
      dialect: dialect,
    );
    final settingsPath = settingsPathFromEnvironment(
      normalizedEnvironment,
      cliRegistry: effectiveCliRegistry,
    );
    final appendSystemPromptFile = appendSystemPromptFileFromEnvironment(
      normalizedEnvironment,
    );
    final env = launchEnvironmentForProcess(
      normalizedEnvironment,
      cliRegistry: effectiveCliRegistry,
    );
    final args = buildArgumentsFromContext(
      launch_context.CliLaunchContext(
        team: team,
        member: member,
        launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
        sessionTeam: sessionTeam,
        workingDirectory: wd,
        additionalDirectories: additionalDirectories,
        fixedSessionId: fixedSessionId,
        resumeSessionId: resumeSessionId,
        settingsPath: settingsPath,
        appendSystemPromptFile: appendSystemPromptFile,
        dialect: dialect,
      ),
      executionCapabilities: executionCapabilities,
    );
    final launchArgs = invocation.withArgs(args, environment: env);

    if (launchInExternalTerminal && Platform.isLinux) {
      if (await _tryStartTerminal(
        starter,
        'x-terminal-emulator',
        ['-e', invocation.executable, ...launchArgs],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
      if (await _tryStartTerminal(
        starter,
        'gnome-terminal',
        ['--', invocation.executable, ...launchArgs],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
      if (await _tryStartTerminal(
        starter,
        'konsole',
        ['-e', invocation.executable, ...launchArgs],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
      if (await _tryStartTerminal(
        starter,
        'xterm',
        ['-e', invocation.executable, ...launchArgs],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
    } else if (launchInExternalTerminal && Platform.isMacOS) {
      // `open -a Terminal` does not propagate parent env to the spawned shell.
      // Inline `export` so flashskyai sees the values we want.
      final exports = env == null || env.isEmpty
          ? ''
          : '${env.entries.map((e) => 'export ${e.key}=${_shellQuote(e.value)}').join('; ')}; ';
      final script =
          '${exports}cd ${_shellQuote(wd)} && '
          '${_shellQuote(invocation.executable)} ${launchArgs.map(_shellQuote).join(' ')}';
      if (await _tryStartTerminal(
        starter,
        'open',
        ['-a', 'Terminal', script],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
    } else if (launchInExternalTerminal && Platform.isWindows) {
      // `cmd /c start ... cmd /k` doesn't reliably forward parent env. Prefix
      // explicit `set` commands so the child process sees them in the new console.
      final sets = env == null || env.isEmpty
          ? ''
          : '${env.entries.map((e) => 'set ${e.key}=${e.value}').join(' && ')} && ';
      final command =
          '$sets${[invocation.executable, ...launchArgs].map(_windowsQuote).join(' ')}';
      if (await _tryStartTerminal(
        starter,
        'cmd',
        ['/c', 'start', 'TeamPilot', 'cmd', '/k', command],
        processWorkingDirectory,
        env,
      )) {
        return;
      }
    }

    await starter(
      invocation.executable,
      launchArgs,
      workingDirectory: processWorkingDirectory,
      runInShell: true,
      environment: env,
      includeParentEnvironment: true,
    );
  }

  static Future<bool> _tryStartTerminal(
    ProcessStarter starter,
    String terminal,
    List<String> args,
    String workingDirectory,
    Map<String, String>? environment,
  ) async {
    try {
      await starter(
        terminal,
        args,
        workingDirectory: workingDirectory,
        runInShell: true,
        environment: environment,
        includeParentEnvironment: true,
      );
      return true;
    } on IOException {
      return false;
    }
  }

  static String _quoteForPreview(String value) {
    if (value.isEmpty) {
      return "''";
    }
    if (!value.contains(RegExp(r'\s'))) {
      return value;
    }
    return _shellQuote(value);
  }

  static String _shellQuote(String value) {
    return "'${value.replaceAll("'", r"'\''")}'";
  }

  static String _windowsQuote(String value) {
    if (!value.contains(RegExp(r'\s'))) {
      return value;
    }
    return '"${value.replaceAll('"', r'\"')}"';
  }

  /// The plane host-produced values (config dirs, home roots) are written for.
  static PathAddressing get _hostAddressing =>
      Platform.isWindows ? PathAddressing.windows : PathAddressing.posix;

  /// A value already written on a POSIX plane is the child's own spelling;
  /// only a Windows-addressed value needs the Windows-side dialect.
  static PathDialect _childDialect(
    PathAddressing addressing,
    PathDialect dialect,
  ) => addressing == PathAddressing.posix ? PathDialect.posix : dialect;

  static String spellPathForProcess(
    String path, {
    required PathAddressing addressing,
    required PathDialect dialect,
  }) => launch_context.spellPathForProcess(
    path,
    addressing: addressing,
    dialect: dialect,
  );

  static String? windowsPathToWsl(String path) =>
      launch_context.windowsPathToWsl(path);

  /// Inverse of [windowsPathToWsl] for `/mnt/<drive>/...` paths.
  static String? wslPathToWindows(String path) =>
      PathProjection.wslToWindows(path);

  static String workingDirectoryForProcess(
    String workingDirectory, {
    required PathDialect dialect,
  }) {
    // A POSIX child hosted on Windows (`wsl.exe`, Git Bash) cannot receive a
    // `/mnt/c/...` or `/c/...` CreateProcess cwd; the workspace dir rides argv.
    final posixOnWindows =
        Platform.isWindows &&
        (dialect == PathDialect.wsl || dialect == PathDialect.msys);
    if (!posixOnWindows) return workingDirectory;
    // Windows PTY wraps `wsl.exe`; CreateProcess cwd must be a native path.
    // Workspace dirs are passed separately via CLI args in WSL form.
    final userProfile = Platform.environment['USERPROFILE']?.trim();
    if (userProfile != null && userProfile.isNotEmpty) {
      return userProfile;
    }
    final systemRoot = Platform.environment['SystemRoot']?.trim();
    if (systemRoot != null && systemRoot.isNotEmpty) {
      return systemRoot;
    }
    return Directory.current.path;
  }

  /// Spells every path-valued entry for [dialect].
  ///
  /// Native pairs are returned untouched: the environment also carries values
  /// that are not paths (tokens, URLs, bare flags), and normalizing those
  /// through a path library would rewrite them.
  static Map<String, String>? spellEnvironmentForProcess(
    Map<String, String>? environment, {
    required PathAddressing addressing,
    required PathDialect dialect,
  }) {
    if (environment == null) return null;
    final native =
        (addressing == PathAddressing.windows &&
            dialect == PathDialect.windows) ||
        (addressing == PathAddressing.posix && dialect == PathDialect.posix);
    if (native) return environment;
    return {
      for (final entry in environment.entries)
        entry.key: spellPathForProcess(
          entry.value,
          addressing: addressing,
          dialect: dialect,
        ),
    };
  }

  static Iterable<String> _launchSettingsFileEnvKeys([
    AgentCapabilityCatalog? cliRegistry,
  ]) {
    if (cliRegistry == null) return const [];
    return cliRegistry.launchable
        .map(
          (def) => cliRegistry
              .capability<ProviderCapability>(def.id)
              ?.launchSettingsFileEnvKey,
        )
        .whereType<String>();
  }

  static String? settingsPathFromEnvironment(
    Map<String, String>? environment, {
    AgentCapabilityCatalog? cliRegistry,
  }) {
    if (environment == null) return null;
    for (final key in _launchSettingsFileEnvKeys(cliRegistry)) {
      final value = environment[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  static String? appendSystemPromptFileFromEnvironment(
    Map<String, String>? environment,
  ) {
    final value = environment?[MemberRoleProvision.appendSystemPromptFileEnvKey]
        ?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static Set<String> _launchOnlyEnvKeys([
    AgentCapabilityCatalog? cliRegistry,
  ]) => {
    ..._launchSettingsFileEnvKeys(cliRegistry),
    MemberRoleProvision.appendSystemPromptFileEnvKey,
  };

  static Map<String, String>? launchEnvironmentForProcess(
    Map<String, String>? environment, {
    AgentCapabilityCatalog? cliRegistry,
  }) {
    if (environment == null) return null;
    final keys = _launchOnlyEnvKeys(cliRegistry);
    if (!keys.any(environment.containsKey)) {
      return environment;
    }
    return {
      for (final entry in environment.entries)
        if (!keys.contains(entry.key)) entry.key: entry.value,
    };
  }
}
