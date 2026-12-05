# PlatformScript Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace per-CLI Linux/Windows shell branches with one `PlatformScript` value and a resolver driven by a persisted default terminal.

**Architecture:** Add `PlatformScript` + `PlatformScriptResolver`; extend `HostScriptRunner` with launcher overrides; persist `defaultTerminalShellPath`; add `runLocalScript` to `CliInstallerHost`; migrate the five branch sites and fill the missing OpenCode/Qoder CN Windows scripts.

**Tech Stack:** Dart 3, Flutter, bloc/cubit, slang l10n, `dart run tool/run_tests.dart`.

## Global Constraints

- Never run `flutter test` directly. Use `cd client && dart run tool/run_tests.dart <paths>`.
- Fast inner loop: `cd client && flutter analyze`.
- l10n: edit `client/lib/i18n/<feature>_en.i18n.json` / `_zh.i18n.json`, then `cd client && dart run slang`.
- Logging: diagnostics through `AppLogger`; no `print`.
- Do not touch unrelated working-tree changes.
- Empty `defaultTerminalShellPath` preserves current behavior.

---

### Task 1: `PlatformScript` and resolver

**Files:**
- Create: `client/lib/services/host/power_shell_executable.dart`
- Create: `client/lib/services/cli/platform_script.dart`
- Create: `client/lib/services/cli/platform_script_resolver.dart`
- Test: `client/test/services/cli/platform_script_resolver_test.dart`

**Interfaces:**
- Produces: `typedef PowerShellExecutable = ({String path, bool isPwsh});`
- Produces: `PlatformScript({required String posix, String? powershell, String? cmd})`
- Produces: `PlatformScriptResolver({required HostExecutionEnvironment environment, HostInteractiveShellSpec? shell, PowerShellExecutable? Function({required bool preferPwsh})? powerShellExecutable, String posixInlineShell = 'sh'})`
- Produces: `ResolvedPlatformScript resolve(PlatformScript script)`
- Produces: `PlatformScriptUnavailable`

- [ ] **Step 1: Write the failing resolver test**

`client/test/services/cli/platform_script_resolver_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/platform_script.dart';
import 'package:teampilot/services/cli/platform_script_resolver.dart';
import 'package:teampilot/services/host/host_execution_environment.dart';
import 'package:teampilot/services/host/host_interactive_shell.dart';
import 'package:teampilot/services/host/host_interactive_shell_kind.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

HostExecutionEnvironment _env({required bool windows}) =>
    HostExecutionEnvironment.resolve(
      isWindowsHost: windows,
      storageMode: StorageBackendMode.native,
    );

HostInteractiveShellSpec _shell(String executable, HostInteractiveShellKind kind) =>
    HostInteractiveShellSpec(executable: executable, kind: kind);

const _script = PlatformScript(
  posix: 'echo posix',
  powershell: 'Write-Output ps',
);

void main() {
  test('unix always resolves posix through sh -c', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: false),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.posix);
    expect(resolved.command.executable, 'sh');
    expect(resolved.command.arguments, ['-c', 'echo posix']);
  });

  test('windows auto resolves powershell', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.powershell);
    expect(resolved.command.executable, 'powershell.exe');
    expect(
      resolved.command.arguments,
      ['-NoProfile', '-Command', 'Write-Output ps'],
    );
  });

  test('pwsh selection falls back to powershell with a fallback marker', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell('pwsh.exe', HostInteractiveShellKind.pwsh),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.fallback, ScriptFallback.pwshToPowerShell);
    expect(resolved.command.executable, 'powershell.exe');
  });

  test('cmd without a cmd body falls back to powershell', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell('cmd.exe', HostInteractiveShellKind.cmd),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.fallback, ScriptFallback.cmdToPowerShell);
  });

  test('cmd with a cmd body runs cmd /C', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell('cmd.exe', HostInteractiveShellKind.cmd),
    ).resolve(
      const PlatformScript(
        posix: 'echo posix',
        powershell: 'Write-Output ps',
        cmd: 'echo cmd',
      ),
    );
    expect(resolved.dialect, ScriptDialect.cmd);
    expect(resolved.command.executable, 'cmd');
    expect(resolved.command.arguments, ['/C', 'echo cmd']);
  });

  test('git bash on windows runs the posix body with bash -c', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell(r'C:\Program Files\Git\bin\bash.exe', HostInteractiveShellKind.bash),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.posix);
    expect(
      resolved.command.executable,
      r'C:\Program Files\Git\bin\bash.exe',
    );
    expect(resolved.command.arguments, ['-c', 'echo posix']);
  });

  test('missing powershell and cmd bodies fail explicitly', () {
    expect(
      () => PlatformScriptResolver(
        environment: _env(windows: true),
      ).resolve(const PlatformScript(posix: 'echo posix')),
      throwsA(isA<PlatformScriptUnavailable>()),
    );
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/platform_script_resolver_test.dart`
Expected: FAIL — `platform_script.dart` / `platform_script_resolver.dart` not found.

- [ ] **Step 3: Add the value type and resolver**

`client/lib/services/host/power_shell_executable.dart`:

```dart
/// A resolved PowerShell launcher. [isPwsh] distinguishes PowerShell 7 from
/// Windows PowerShell 5.1 so callers can report a fallback.
typedef PowerShellExecutable = ({String path, bool isPwsh});
```

`client/lib/services/cli/platform_script.dart`:

```dart
import 'package:flutter/foundation.dart';

import 'installer_types.dart';

enum ScriptDialect { posix, powershell, cmd }

/// One install step expressed per script dialect. [posix] is required; the
/// caller writes only the dialects that differ.
@immutable
final class PlatformScript {
  const PlatformScript({
    required this.posix,
    this.powershell,
    this.cmd,
  });

  final String posix;
  final String? powershell;
  final String? cmd;
}

enum ScriptFallback { cmdToPowerShell, pwshToPowerShell, powershellToPwsh }

@immutable
final class ResolvedPlatformScript {
  const ResolvedPlatformScript({
    required this.command,
    required this.dialect,
    this.fallback,
  });

  final CliInstallerCommand command;
  final ScriptDialect dialect;
  final ScriptFallback? fallback;
}

final class PlatformScriptUnavailable implements Exception {
  const PlatformScriptUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}
```

`client/lib/services/cli/platform_script_resolver.dart`:

```dart
import '../host/host_execution_environment.dart';
import '../host/host_interactive_shell.dart';
import '../host/host_interactive_shell_kind.dart';
import '../host/power_shell_executable.dart';
import 'installer_types.dart';
import 'platform_script.dart';

typedef PowerShellExecutableResolver =
    PowerShellExecutable? Function({required bool preferPwsh});

final class PlatformScriptResolver {
  const PlatformScriptResolver({
    required this.environment,
    this.shell,
    this.powerShellExecutable,
    this.posixInlineShell = 'sh',
  });

  final HostExecutionEnvironment environment;
  final HostInteractiveShellSpec? shell;
  final PowerShellExecutableResolver? powerShellExecutable;
  final String posixInlineShell;

  ResolvedPlatformScript resolve(PlatformScript script) {
    if (!environment.isWindowsHost) {
      return ResolvedPlatformScript(
        command: CliInstallerCommand(posixInlineShell, ['-c', script.posix]),
        dialect: ScriptDialect.posix,
      );
    }

    final kind = shell?.kind ?? HostInteractiveShellKind.unknown;
    switch (kind) {
      case HostInteractiveShellKind.bash:
      case HostInteractiveShellKind.zsh:
      case HostInteractiveShellKind.fish:
        final executable = kind == HostInteractiveShellKind.bash
            ? shell!.executable
            : posixInlineShell;
        return ResolvedPlatformScript(
          command: CliInstallerCommand(executable, ['-c', script.posix]),
          dialect: ScriptDialect.posix,
        );
      case HostInteractiveShellKind.cmd:
        final cmdBody = script.cmd?.trim() ?? '';
        if (cmdBody.isNotEmpty) {
          return ResolvedPlatformScript(
            command: CliInstallerCommand('cmd', ['/C', cmdBody]),
            dialect: ScriptDialect.cmd,
          );
        }
        return _powershell(script, preferPwsh: false, fallback: ScriptFallback.cmdToPowerShell);
      case HostInteractiveShellKind.powershell:
        return _powershell(script, preferPwsh: false);
      case HostInteractiveShellKind.pwsh:
        return _powershell(script, preferPwsh: true);
      case HostInteractiveShellKind.unknown:
        return _powershell(script, preferPwsh: false);
    }
  }

  ResolvedPlatformScript _powershell(
    PlatformScript script, {
    required bool preferPwsh,
    ScriptFallback? fallback,
  }) {
    final body = script.powershell?.trim() ?? '';
    if (body.isEmpty) {
      final cmdBody = script.cmd?.trim() ?? '';
      if (cmdBody.isNotEmpty) {
        return ResolvedPlatformScript(
          command: CliInstallerCommand('cmd', ['/C', cmdBody]),
          dialect: ScriptDialect.cmd,
          fallback: fallback,
        );
      }
      throw const PlatformScriptUnavailable(
        'This install step has no PowerShell or cmd script.',
      );
    }

    final resolved = (powerShellExecutable ??
        HostInteractiveShell.resolvePowerShell)(preferPwsh: preferPwsh);
    if (resolved == null) {
      throw const PlatformScriptUnavailable(
        'PowerShell was not found. Install PowerShell 7 and retry.',
      );
    }
    final usedDifferentPowerShell = resolved.isPwsh != preferPwsh;
    return ResolvedPlatformScript(
      command: CliInstallerCommand(
        resolved.path,
        ['-NoProfile', '-Command', body],
      ),
      dialect: ScriptDialect.powershell,
      fallback: fallback ??
          (usedDifferentPowerShell
              ? (preferPwsh
                    ? ScriptFallback.pwshToPowerShell
                    : ScriptFallback.powershellToPwsh)
              : null),
    );
  }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/platform_script_resolver_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/host/power_shell_executable.dart \
  client/lib/services/cli/platform_script.dart \
  client/lib/services/cli/platform_script_resolver.dart \
  client/test/services/cli/platform_script_resolver_test.dart
git commit -m "feat(cli): add PlatformScript and installer script resolver"
```

---

### Task 2: `HostScriptRunner` launcher overrides

**Files:**
- Modify: `client/lib/services/host/host_script_runner.dart`
- Test: `client/test/services/host/host_script_runner_test.dart`

**Interfaces:**
- Produces: `HostScriptRunner(HostExecutionEnvironment environment, {String posixInlineShell = 'sh', String posixFileShell = 'bash', String powerShellExecutable = 'powershell'})`
- Existing method signatures unchanged.

- [ ] **Step 1: Add failing assertions**

Append to `host_script_runner_test.dart`:

```dart
test('launcher overrides are used for inline and file commands', () {
  final runner = HostScriptRunner(
    HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    ),
    posixInlineShell: r'C:\Program Files\Git\bin\bash.exe',
    posixFileShell: r'C:\Program Files\Git\bin\bash.exe',
    powerShellExecutable: r'C:\Program Files\PowerShell\7\pwsh.exe',
  );
  final inline = runner.installerCommandForInline('echo hi');
  expect(inline.executable, r'C:\Program Files\Git\bin\bash.exe');
  expect(inline.arguments, ['-c', 'echo hi']);
  final ps = runner.installerCommandForInline('Write-Output hi');
  expect(ps.executable, r'C:\Program Files\PowerShell\7\pwsh.exe');
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/host/host_script_runner_test.dart`
Expected: FAIL — named parameters are not defined.

- [ ] **Step 3: Add the fields and use them**

Modify `host_script_runner.dart`:

```dart
final class HostScriptRunner {
  const HostScriptRunner(
    this.environment, {
    this.posixInlineShell = 'sh',
    this.posixFileShell = 'bash',
    this.powerShellExecutable = 'powershell',
  });

  final HostExecutionEnvironment environment;
  final String posixInlineShell;
  final String posixFileShell;
  final String powerShellExecutable;
```

Use `posixFileShell` / `powerShellExecutable` in `commandStringForScriptFile` and
`installerCommandForScriptFile`; use `posixInlineShell` / `powerShellExecutable`
in `installerCommandForInline`. Quote the file shell only when it contains a
space:

```dart
String get _fileShell => posixFileShell.contains(' ')
    ? '"${posixFileShell.replaceAll('"', r'\"')}"'
    : posixFileShell;
```

Expected existing test output stays `bash "/tmp/hooks/foo.sh"`.

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/host/host_script_runner_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/host/host_script_runner.dart client/test/services/host/host_script_runner_test.dart
git commit -m "feat(host): allow installer launcher overrides"
```

---

### Task 3: Persist the default terminal

**Files:**
- Modify: `client/lib/models/session_preferences.dart`
- Modify: `client/lib/cubits/session_preferences_cubit.dart`
- Test: `client/test/models/session_preferences_test.dart`
- Test: `client/test/cubits/session_preferences_cubit_test.dart`

**Interfaces:**
- Produces: `SessionPreferences.defaultTerminalShellPath` (`String`, empty = auto)
- Produces: `SessionPreferencesCubit.setDefaultTerminalShellPath(String)`

- [ ] **Step 1: Add failing tests**

In `session_preferences_test.dart`:

```dart
test('defaultTerminalShellPath defaults empty and round-trips', () {
  expect(SessionPreferences().defaultTerminalShellPath, '');
  final prefs = SessionPreferences(defaultTerminalShellPath: '/bin/bash');
  expect(
    SessionPreferences.fromJson(prefs.toJson()).defaultTerminalShellPath,
    '/bin/bash',
  );
  expect(
    SessionPreferences.fromJson(const {}).defaultTerminalShellPath,
    '',
  );
});

test('copyWith updates defaultTerminalShellPath', () {
  expect(
    SessionPreferences().copyWith(defaultTerminalShellPath: '/bin/zsh')
        .defaultTerminalShellPath,
    '/bin/zsh',
  );
});
```

In `session_preferences_cubit_test.dart`:

```dart
test('setDefaultTerminalShellPath persists and emits', () async {
  final cubit = await makeCubit();
  await cubit.load();
  final seen = <String>[];
  final sub = cubit.stream.listen(
    (state) => seen.add(state.preferences.defaultTerminalShellPath),
  );
  await cubit.setDefaultTerminalShellPath('/bin/bash');
  expect(cubit.state.preferences.defaultTerminalShellPath, '/bin/bash');
  await Future<void>.delayed(Duration.zero);
  expect(seen, contains('/bin/bash'));
  await sub.cancel();
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/models/session_preferences_test.dart test/cubits/session_preferences_cubit_test.dart`
Expected: FAIL — no such getter/setter.

- [ ] **Step 3: Add the field, JSON, copyWith, setter**

In `SessionPreferences`:
- constructor parameter `this.defaultTerminalShellPath = ''`
- field with doc comment
- `fromJson`: `defaultTerminalShellPath: json['defaultTerminalShellPath'] as String? ?? ''`
- `toJson`: `'defaultTerminalShellPath': defaultTerminalShellPath`
- `copyWith`: parameter + `defaultTerminalShellPath: defaultTerminalShellPath ?? this.defaultTerminalShellPath`

In `SessionPreferencesCubit`:

```dart
Future<void> setDefaultTerminalShellPath(String value) {
  return _save(
    state.preferences.copyWith(defaultTerminalShellPath: value.trim()),
  );
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/models/session_preferences_test.dart test/cubits/session_preferences_cubit_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/session_preferences.dart \
  client/lib/cubits/session_preferences_cubit.dart \
  client/test/models/session_preferences_test.dart \
  client/test/cubits/session_preferences_cubit_test.dart
git commit -m "feat(settings): persist the default terminal shell"
```

---

### Task 4: Resolve configured shell, PowerShell, and Git Bash

**Files:**
- Modify: `client/lib/services/host/host_interactive_shell.dart`
- Test: `client/test/services/host/host_interactive_shell_test.dart`

**Interfaces:**
- Produces: `HostInteractiveShell.configuredOrDefault(String? storedPath)`
- Produces: `HostInteractiveShell.resolvePowerShell({required bool preferPwsh, List<PowerShellExecutable>? candidates, bool Function(String)? exists})`

- [ ] **Step 1: Add failing tests**

```dart
test('configuredOrDefault returns the stored shell when it exists', () {
  final shell = HostInteractiveShell.configuredOrDefault('/bin/bash');
  expect(shell.kind, HostInteractiveShellKind.bash);
});

test('resolvePowerShell prefers the requested family and reports fallback', () {
  const pwsh = (path: 'pwsh.exe', isPwsh: true);
  const powershell = (path: 'powershell.exe', isPwsh: false);
  final resolved = HostInteractiveShell.resolvePowerShell(
    preferPwsh: true,
    candidates: const [pwsh, powershell],
    exists: (path) => path == 'powershell.exe',
  );
  expect(resolved, powershell);
});

test('resolvePowerShell returns null when nothing exists', () {
  expect(
    HostInteractiveShell.resolvePowerShell(
      preferPwsh: false,
      candidates: const [(path: 'powershell.exe', isPwsh: false)],
      exists: (_) => false,
    ),
    isNull,
  );
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/host/host_interactive_shell_test.dart`
Expected: FAIL — methods are not defined.

- [ ] **Step 3: Implement**

Add to `HostInteractiveShell`:

```dart
static HostInteractiveShellSpec configuredOrDefault(String? storedPath) {
  final trimmed = storedPath?.trim() ?? '';
  if (trimmed.isEmpty) return defaultSpec();
  if (_exists(trimmed)) return resolveSpec(trimmed);
  appLogger.w('[host] configured shell is missing: $trimmed');
  return defaultSpec();
}

static PowerShellExecutable? resolvePowerShell({
  required bool preferPwsh,
  List<PowerShellExecutable>? candidates,
  bool Function(String path)? exists,
}) {
  final check = exists ?? _exists;
  final all = candidates ?? _powerShellCandidates();
  final ordered = preferPwsh
      ? all.where((candidate) => candidate.isPwsh).followedBy(all.where((candidate) => !candidate.isPwsh))
      : all.where((candidate) => !candidate.isPwsh).followedBy(all.where((candidate) => candidate.isPwsh));
  for (final candidate in ordered) {
    if (check(candidate.path)) return candidate;
  }
  return null;
}

static List<PowerShellExecutable> _powerShellCandidates() {
  final root = Platform.environment['SystemRoot']?.trim() ?? r'C:\Windows';
  return [
    (
      path: p.join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      isPwsh: false,
    ),
    (path: r'C:\Program Files\PowerShell\7\pwsh.exe', isPwsh: true),
    (path: r'C:\Program Files (x86)\PowerShell\7\pwsh.exe', isPwsh: true),
  ];
}
```

Add Git Bash candidates to `_windowsCandidatePaths` after the existing entries:

```dart
p.join(r'C:\Program Files\Git', 'bin', 'bash.exe'),
p.join(r'C:\Program Files (x86)\Git', 'bin', 'bash.exe'),
if (Platform.environment['LOCALAPPDATA'] case final local?)
  p.join(local, 'Programs', 'Git', 'bin', 'bash.exe'),
```

Import `../../utils/logging/logger.dart` and `power_shell_executable.dart`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/host/host_interactive_shell_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/host/host_interactive_shell.dart client/test/services/host/host_interactive_shell_test.dart
git commit -m "feat(host): resolve configured terminals, PowerShell, and Git Bash"
```

---

### Task 5: `runLocalScript` on the installer host

**Files:**
- Modify: `client/lib/services/cli/installer_types.dart` (imports only if needed)
- Modify: `client/lib/services/cli/cli_installer_service.dart`
- Modify: `client/lib/services/cli/registry/installer/installer_context.dart`
- Modify: `client/lib/app/bootstrap/install_wiring.dart`
- Modify: `client/test/services/cli/fake_cli_installer_host.dart`

**Interfaces:**
- Produces: `CliInstallerHost.runLocalScript(PlatformScript script, {required CliInstallPhase phase, bool streamOutput = false})`
- Consumes: `PlatformScriptResolver`

- [ ] **Step 1: Add the interface method and fakes**

In `installer_context.dart`, add:

```dart
Future<CliInstallerCommandResult> runLocalScript(
  PlatformScript script, {
  required CliInstallPhase phase,
  bool streamOutput = false,
});
```

In `fake_cli_installer_host.dart`, add a `runLocalScript` that records the
script and returns `runLocal` with a resolved stand-in:

```dart
final runLocalScripts = <PlatformScript>[];

@override
Future<CliInstallerCommandResult> runLocalScript(
  PlatformScript script, {
  required CliInstallPhase phase,
  bool streamOutput = false,
}) {
  runLocalScripts.add(script);
  return runLocal(
    CliInstallerCommand('script', [script.posix]),
    phase: phase,
    streamOutput: streamOutput,
  );
}
```

Add `isWindows` as a constructor parameter (default `false`) so capability tests
can exercise the Windows branch, and use it in `hostEnvironment`.

- [ ] **Step 2: Verify the project no longer compiles**

Run: `cd client && flutter analyze`
Expected: FAIL — missing implementation in `_CliInstallerHost`.

- [ ] **Step 3: Implement the service side**

In `CliInstallerService`:
- Constructor parameter `String? Function()? defaultTerminalShellPath`, stored in
  `_defaultTerminalShellPath`.
- Add getters `_installerShellSpec`, `_installerDialect`,
  `_installerEnvironment`, `_installerPosixShell`, `_installerPosixFileShell`,
  `_installerPowerShell`, `_installerScriptRunner`, `_platformScriptResolver`
  exactly as described in the spec.
- `_CliInstallerHost.scriptRunner` returns `_service._installerScriptRunner`.
- Add `_CliInstallerHost.runLocalScript`:

```dart
@override
Future<CliInstallerCommandResult> runLocalScript(
  PlatformScript script, {
  required CliInstallPhase phase,
  bool streamOutput = false,
}) async {
  final ResolvedPlatformScript resolved;
  try {
    resolved = _service._platformScriptResolver.resolve(script);
  } on PlatformScriptUnavailable catch (error) {
    return CliInstallerCommandResult(exitCode: 126, stderr: error.message);
  }
  final fallback = resolved.fallback;
  if (fallback != null) {
    appLogger.w('[cli-install] script fallback ${fallback.name}');
  }
  return runLocal(resolved.command, phase: phase, streamOutput: streamOutput);
}
```

- In `install_wiring.dart`, pass:

```dart
defaultTerminalShellPath: () =>
    sessionPreferences.state.preferences.defaultTerminalShellPath,
```

- [ ] **Step 4: Run analyze and the installer tests**

Run: `cd client && flutter analyze`
Expected: PASS.
Run: `cd client && dart run tool/run_tests.dart test/services/cli/cli_installer_service_test.dart test/services/cli/antigravity/antigravity_executable_test.dart`
Expected: PASS (fake manifests still compile).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/cli/installer_types.dart \
  client/lib/services/cli/cli_installer_service.dart \
  client/lib/services/cli/registry/installer/installer_context.dart \
  client/lib/app/bootstrap/install_wiring.dart \
  client/test/services/cli/fake_cli_installer_host.dart
git commit -m "feat(cli): resolve local installer scripts through the host"
```

---

### Task 6: Settings row and new-terminal default

**Files:**
- Modify: `client/lib/pages/config/session_config_section.dart`
- Modify: `client/lib/widgets/workspace_terminal_panel.dart`
- Modify: `client/lib/app/app_shell.dart`
- Modify: `client/lib/i18n/terminal_en.i18n.json`
- Modify: `client/lib/i18n/terminal_zh.i18n.json`
- Test: `client/test/pages/config/session_default_terminal_test.dart`

- [ ] **Step 1: Add failing widget test**

Model it on `session_git_auto_fetch_settings_test.dart`; assert the row exists
and the cubit setter updates the value:

```dart
testWidgets('default terminal row renders and persists', (tester) async {
  // ...same harness as session_git_auto_fetch_settings_test.dart...
  expect(find.text('Default terminal'), findsOneWidget);
  await cubit.setDefaultTerminalShellPath('/bin/bash');
  expect(cubit.state.preferences.defaultTerminalShellPath, '/bin/bash');
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/config/session_default_terminal_test.dart`
Expected: FAIL — row not found.

- [ ] **Step 3: Add l10n and the row**

`terminal_en.i18n.json`:

```json
"defaultShellTitle": "Default terminal",
"defaultShellDescription": "New terminals and local CLI installs use this shell. Auto follows the system default.",
"defaultShellAuto": "Auto (system default)"
```

`terminal_zh.i18n.json`:

```json
"defaultShellTitle": "默认终端",
"defaultShellDescription": "新建终端和本地 CLI 安装使用这个 shell；自动表示跟随系统默认。",
"defaultShellAuto": "自动（系统默认）"
```

Run `cd client && dart run slang`.

In `_SessionControlsSnapshot`, add `defaultTerminalShellPath`.
In the build column, before the scrollback row:

```dart
TpPreferenceRow(
  title: l10n.terminal.defaultShellTitle,
  subtitle: l10n.terminal.defaultShellDescription,
  trailing: SizedBox(
    width: 220,
    child: TpCompactSelect<String>(
      value: snapshot.defaultTerminalShellPath,
      entries: [
        ('', l10n.terminal.defaultShellAuto),
        for (final shell in HostInteractiveShell.discoverSpecs())
          (shell.executable, shell.menuLabel),
        if (snapshot.defaultTerminalShellPath.isNotEmpty &&
            !HostInteractiveShell.discoverSpecs().any(
              (shell) => shell.executable == snapshot.defaultTerminalShellPath,
            ))
          (
            snapshot.defaultTerminalShellPath,
            HostInteractiveShell.menuLabelFor(snapshot.defaultTerminalShellPath),
          ),
      ],
      onChanged: (value) =>
          unawaited(cubit.setDefaultTerminalShellPath(value ?? '')),
    ),
  ),
  showDividerBelow: true,
)
```

- [ ] **Step 4: Use the preference for new terminals**

`workspace_terminal_panel.dart` `_defaultSpec`:

```dart
fallbackLocalShell: HostInteractiveShell.configuredOrDefault(
  context
      .read<SessionPreferencesCubit>()
      .state
      .preferences
      .defaultTerminalShellPath,
).executable,
```

`app_shell.dart` `WorkbenchShellLauncher`:

```dart
fallbackLocalShell: () => HostInteractiveShell.configuredOrDefault(
  sessionPreferencesCubit.state.preferences.defaultTerminalShellPath,
).executable,
```

Add the two imports.

- [ ] **Step 5: Run the test and analyze**

Run: `cd client && dart run tool/run_tests.dart test/pages/config/session_default_terminal_test.dart`
Expected: PASS.
Run: `cd client && flutter analyze`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/lib/pages/config/session_config_section.dart \
  client/lib/widgets/workspace_terminal_panel.dart \
  client/lib/app/app_shell.dart \
  client/lib/i18n/terminal_en.i18n.json \
  client/lib/i18n/terminal_zh.i18n.json \
  client/lib/l10n \
  client/test/pages/config/session_default_terminal_test.dart
git commit -m "feat(settings): add a default terminal shared by terminals and installers"
```

---

### Task 7: Migrate CLI installers and fill missing Windows scripts

**Files:**
- Modify: `client/lib/services/cli/opencode/capabilities/executable.dart`
- Modify: `client/lib/services/cli/grok/capabilities/executable.dart`
- Modify: `client/lib/services/cli/cursor/capabilities/executable.dart`
- Modify: `client/lib/services/cli/antigravity/capabilities/executable.dart`
- Modify: `client/lib/services/cli/qoder/capabilities/executable_cn.dart`
- Test: `client/test/services/cli/qoder/qoder_cn_executable_test.dart`
- Test: `client/test/services/cli/opencode/opencode_executable_test.dart` (new)

- [ ] **Step 1: Write failing capability tests**

Qoder CN:

```dart
test('supports installation on Windows and exposes ps1/cmd variants', () {
  const cap = QoderCnExecutableCapability();
  expect(cap.supportsInstaller, isTrue);
  final script = cap.installPlatformScript;
  expect(script.posix, contains('qoder.com.cn/install'));
  expect(script.powershell, contains('qoder.com.cn/install.ps1'));
  expect(script.cmd, contains('qoder.com.cn/install.cmd'));
});
```

OpenCode:

```dart
test('Windows install uses the standalone zip, not bash', () async {
  final host = FakeCliInstallerHost(isWindows: true);
  final result = await const OpencodeExecutableCapability().install(
    CliInstallContext(
      mode: CliInstallMode.local,
      host: host,
      hostEnvironment: host.hostEnvironment,
    ),
  );
  expect(host.runLocalScripts, hasLength(2));
  expect(host.runLocalScripts.first.powershell, contains('opencode-windows'));
  expect(host.runLocalScripts.first.posix, contains('opencode.ai/v2/install'));
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/qoder/qoder_cn_executable_test.dart test/services/cli/opencode/opencode_executable_test.dart`
Expected: FAIL — no `installPlatformScript`, wrong `supportsInstaller`.

- [ ] **Step 3: Migrate each capability**

OpenCode:
- Add `static installPlatformScript` with the POSIX body and the PowerShell zip
  body from the spec.
- `_installLocal` calls `host.runLocalScript(OpencodeExecutableCapability.installPlatformScript, ...)`.
- Replace the post-install locate with a `PlatformScript` whose PowerShell body
  checks `%USERPROFILE%\.opencode\bin\opencode.exe`.

Grok:
- `installPlatformScript = PlatformScript(posix: unixInstallScript, powershell: "irm '${GrokConstants.powershellInstallUrl}' | iex")`.
- `_installLocal` calls `runLocalScript`.

Cursor:
- `installPlatformScript = PlatformScript(posix: 'curl $installUrl -fsS | bash', powershell: "irm '$winInstallUrl' | iex")`.
- `_installLocal` calls `runLocalScript`.

Antigravity:
- `installPlatformScript = const PlatformScript(posix: 'curl -fsSL https://antigravity.google/cli/install.sh | bash', powershell: 'irm https://antigravity.google/cli/install.ps1 | iex')`.
- Remove the local `script` ternary and call `runLocalScript`.

Qoder CN:
- `supportsInstaller => true`.
- Remove the `Platform.isWindows` early return and the `dart:io` import if
  unused.
- `installPlatformScript` with POSIX / PowerShell / cmd bodies from the spec.
- `_installLocal` calls `runLocalScript`.

- [ ] **Step 4: Run the focused tests**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/qoder/qoder_cn_executable_test.dart test/services/cli/opencode/opencode_executable_test.dart test/services/cli/antigravity/antigravity_executable_test.dart`
Expected: PASS.

- [ ] **Step 5: Run analyze**

Run: `cd client && flutter analyze`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/lib/services/cli/opencode/capabilities/executable.dart \
  client/lib/services/cli/grok/capabilities/executable.dart \
  client/lib/services/cli/cursor/capabilities/executable.dart \
  client/lib/services/cli/antigravity/capabilities/executable.dart \
  client/lib/services/cli/qoder/capabilities/executable_cn.dart \
  client/test/services/cli/qoder/qoder_cn_executable_test.dart \
  client/test/services/cli/opencode/opencode_executable_test.dart
git commit -m "feat(cli): migrate install scripts to PlatformScript and fill Windows gaps"
```

---

### Task 8: Full verification

- [ ] **Step 1: Run the focused suite**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/cli/platform_script_resolver_test.dart \
  test/services/host/host_script_runner_test.dart \
  test/services/host/host_interactive_shell_test.dart \
  test/models/session_preferences_test.dart \
  test/cubits/session_preferences_cubit_test.dart \
  test/pages/config/session_default_terminal_test.dart \
  test/services/cli/cli_installer_service_test.dart \
  test/services/cli/qoder/qoder_cn_executable_test.dart \
  test/services/cli/opencode/opencode_executable_test.dart \
  test/services/cli/antigravity/antigravity_executable_test.dart
```

Expected: PASS.

- [ ] **Step 2: Run the full suite once before delivery**

Run: `cd client && dart run tool/run_tests.dart`
Expected: PASS. (Background if needed; see `docs/DEVELOPMENT.md`.)

- [ ] **Step 3: Commit any generated l10n or formatting changes**

```bash
git add client/lib/l10n client/lib/i18n
git commit -m "chore(l10n): regenerate default terminal strings"
```

Only commit if `git status` shows generated changes.
