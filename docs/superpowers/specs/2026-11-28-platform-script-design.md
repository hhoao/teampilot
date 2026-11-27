# PlatformScript — Unified Local Installer Scripts and Default Terminal

Date: 2026-11-28
Status: Approved for planning

## Problem

Local CLI installers repeat the same platform branch in every capability:

```dart
final installCommand = host.isWindows
    ? CliInstallerCommand('powershell', [
        '-NoProfile',
        '-Command',
        "irm '…' | iex",
      ])
    : CliInstallerCommand.unixShellScript(unixInstallScript);
```

The branch, the PowerShell wrapper, and the two script bodies live in each
`_installLocal` (`opencode`, `grok`, `cursor`, `antigravity`, …). A few call
sites also run a POSIX locate script on native Windows where `sh` may not
exist. `Platform.isWindows` appears 128 times under `client/lib`; `isWindows`
appears 236 times. There is no single place that answers "which shell should
this local install use".

Terminal choice is per-tab (`WorkspaceTerminalLocalSpec.shellPath`); there is
no persisted default. Installers therefore cannot follow what the user picked.

Two Windows install scripts are missing or wrong:

- OpenCode v2 has no PowerShell installer. The current Windows branch pipes
  the POSIX installer to `bash`, which is not the supported Windows path.
- Qoder CN reports "no supported in-app installer on Windows" even though the
  vendor ships `install.ps1` and `install.cmd`.

## Goals

1. One `PlatformScript` value declares the POSIX / PowerShell / cmd variants of
   the same install step.
2. One resolver maps the user's default terminal to a dialect + launcher, so
   call sites have no `isWindows` branch and no hand-written PowerShell argv.
3. A persisted "default terminal" preference is shared by new terminals and
   local installers.
4. Fill the missing Windows scripts (OpenCode, Qoder CN) and keep Git Bash
   working through the POSIX variant.
5. SSH / WSL / Termux behavior is unchanged: they remain POSIX-only.

## Non-goals

- A cross-platform script compiler. Script bodies are still written per dialect.
- Cmd-native variants for CLIs that do not publish an official `install.cmd`.
  Cmd selection uses the central PowerShell launcher instead.
- A new UI notice for fallbacks. Fallbacks are logged; install result messages
  stay CLI-owned.
- Migrating every `Platform.isWindows` in the app. Only the local installer
  entry points and the default-terminal plumbing are in scope.

## Terminology

- **Dialect**: script language — `posix`, `powershell`, `cmd`.
- **Family**: compatible launchers — bash / zsh / fish / Git Bash all map to
  `posix`; Windows PowerShell 5.1 and PowerShell 7 both map to `powershell`.
- **Launcher**: the executable + argv prefix that runs the body —
  `sh -c`, `<git-bash> -c`, `powershell -NoProfile -Command`,
  `pwsh -NoProfile -Command`, `cmd /C`.
- **Auto**: empty `defaultTerminalShellPath`. Keeps today's behavior.

## Design

### 1. `PlatformScript`

New file `client/lib/services/cli/platform_script.dart`.

```dart
enum ScriptDialect { posix, powershell, cmd }

@immutable
final class PlatformScript {
  const PlatformScript({
    required this.posix,
    this.powershell,
    this.cmd,
  });

  /// POSIX sh body. Required; every CLI in scope has a POSIX installer.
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
```

`PlatformScript` stays a pure value; no `dart:io` and no environment reads.

### 2. Resolver

New file `client/lib/services/cli/platform_script_resolver.dart`.

```dart
final class PlatformScriptResolver {
  const PlatformScriptResolver({
    required HostExecutionEnvironment environment,
    required HostInteractiveShellSpec shell,
    String Function(bool preferPwsh)? powerShellExecutable,
  });

  ResolvedPlatformScript resolve(PlatformScript script);
}
```

`HostExecutionEnvironment` supplies `isWindowsHost` / storage mode.
`HostInteractiveShellSpec` supplies the user's selected local shell.

Local installs follow `isWindowsHost` only; WSL/SSH/Termux storage modes are
separate install targets and never reach this resolver.

Rules for a **local** install:

| Selected terminal | Dialect | Launcher |
|---|---|---|
| Auto / unset, Windows | `powershell` | `powershell` first, `pwsh` fallback |
| Auto / unset, Unix | `posix` | `sh -c` |
| bash / zsh / fish / Git Bash | `posix` | Git Bash → `<bash.exe> -c`; Unix → `sh -c` |
| powershell | `powershell` | `powershell` first, `pwsh` fallback |
| pwsh | `powershell` | `pwsh` first, `powershell` fallback |
| cmd | `powershell` + `cmdToPowerShell` | PowerShell launcher |
| cmd with `script.cmd != null` | `cmd` | `cmd.exe /C <body>` |

- **Missing variant**:
  - POSIX family with no `posix` body → failed result (exit 126).
  - Windows PowerShell/cmd family with neither `powershell` nor `cmd` body →
    failed result (exit 126).
  - No silent execution of a different language.
- **PowerShell missing**: if neither `powershell.exe` nor `pwsh.exe` exists,
  fail with a message telling the user to install PowerShell 7.
- **Fallback logging**: `AppLogger.w` with the CLI/phase. No UI change.
- **Auto preserves today's behavior**: Windows installers already use
  `powershell`; Unix installs already use `sh -c`.

`runLocalScript` catches the typed `PlatformScriptUnavailable` error and returns
`CliInstallerCommandResult(exitCode: 126, stderr: message)` so existing
capability flows keep using `installerFailureMessage`.

### 3. Default terminal preference

`client/lib/models/session_preferences.dart`:

- Add `final String defaultTerminalShellPath;` (empty = auto).
- Add `fromJson` / `toJson` / `copyWith`.
- `client/lib/cubits/session_preferences_cubit.dart`:
  `Future<void> setDefaultTerminalShellPath(String path)`.

`client/lib/services/host/host_interactive_shell.dart`:

- Add `static HostInteractiveShellSpec configuredOrDefault(String? storedPath)`.
  - Empty → `defaultSpec()`.
  - Non-empty but missing on disk → log and `defaultSpec()`.
- Add `static String resolvePowerShell({required bool preferPwsh})`.
  - Known candidates: `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`,
    `pwsh.exe` on PATH, `C:\Program Files\PowerShell\7\pwsh.exe`.
  - Fall back to the bare name so a PATH-resolved install still works.
- Add Git Bash to Windows discovery:
  - `C:\Program Files\Git\bin\bash.exe`
  - `C:\Program Files (x86)\Git\bin\bash.exe`
  - `%LOCALAPPDATA%\Programs\Git\bin\bash.exe`
  - `%ProgramW6432%\Git\bin\bash.exe`

Settings UI: `client/lib/pages/config/session_config_section.dart` gains a
"Default terminal" dropdown: Auto + `HostInteractiveShell.discoverSpecs()`.
New l10n keys in `_default_en.i18n.json` / `_default_zh.i18n.json`, then
`cd client && dart run slang`.

New-terminal entry points read the preference:

- `client/lib/widgets/workspace_terminal_panel.dart` (`_defaultSpec`) uses
  `configuredOrDefault(preferences.defaultTerminalShellPath)`.
- `client/lib/app/app_shell.dart` passes the same resolver into
  `WorkbenchShellLauncher`.

Empty value leaves current behavior unchanged; no preference migration.

### 4. Installer execution

`client/lib/services/cli/installer_types.dart` / `cli_installer_service.dart`:

- `CliInstallerHost` gains:

```dart
Future<CliInstallerCommandResult> runLocalScript(
  PlatformScript script, {
  required CliInstallPhase phase,
  bool streamOutput = false,
});
```

- `CliInstallerService` constructor gains
  `String? Function()? defaultTerminalShellPath`.
- The service builds an installer-local shell resolution:
  - `HostInteractiveShell.configuredOrDefault(defaultTerminalShellPath?.call())`.
  - `HostScriptRunner` with launcher fields:
    `posixInlineShell` (default `sh`), `posixFileShell` (default `bash`),
    `powershellExecutable` (default `powershell`).
  - `CliInstallerHost.scriptRunner` returns this installer runner, so npm
    bootstrap (`NpmInstallerCapability` → `TeampilotNodeInstall`) follows the
    same selection.
- `install_wiring.dart` passes
  `() => sessionPreferences.state.preferences.defaultTerminalShellPath`.

`HostScriptRunner` changes are additive with defaults, so hook/script file
call sites keep their current behavior.

### 5. Script supplements

| CLI | POSIX | PowerShell | cmd |
|---|---|---|---|
| OpenCode | `curl -fsSL https://opencode.ai/v2/install \| bash` | new standalone zip install (below) | — |
| Qoder CN | `curl -fsSL https://qoder.com.cn/install \| bash` | `irm https://qoder.com.cn/install.ps1 \| iex` | `curl.exe -fsSL https://qoder.com.cn/install.cmd -o "%TEMP%\qoder-install.cmd" && "%TEMP%\qoder-install.cmd"` |
| Cursor | current | current `irm '<winInstallUrl>' \| iex` | — |
| Grok | current | current `irm '<powershellInstallUrl>' \| iex` | — |
| Antigravity | current | current `irm https://antigravity.google/cli/install.ps1 \| iex` | — |

OpenCode v2 has no official PowerShell installer; the documented Windows path
is the standalone zip. The PowerShell body downloads
`https://opencode.ai/update/api/latest/cli/opencode/opencode-windows-<arch>.zip`,
extracts to `%USERPROFILE%\.opencode\bin`, adds that directory to the user PATH
when missing, and prints the executable path.

OpenCode's local post-install locate also becomes a `PlatformScript`: the
PowerShell body checks `%USERPROFILE%\.opencode\bin\opencode.exe` and prints it.
Grok keeps its existing "skip locate on Windows" behavior.

Qoder CN becomes `supportsInstaller => true` on Windows. Its early-return
"no supported in-app installer" path and `Platform.isWindows` checks are
removed in favor of `context.host.isWindows`.

### 6. Migration list

Replace the branch with `host.runLocalScript(PlatformScript(...))` in:

- `client/lib/services/cli/opencode/capabilities/executable.dart`
- `client/lib/services/cli/grok/capabilities/executable.dart`
- `client/lib/services/cli/cursor/capabilities/executable.dart`
- `client/lib/services/cli/antigravity/capabilities/executable.dart`
- `client/lib/services/cli/qoder/capabilities/executable_cn.dart`

Leave unchanged:

- SSH / WSL / Termux paths, which stay `CliInstallerCommand.unixShellScript`.
- `NpmInstallerCapability`'s `cmd /c npm` argv path (already dynamic).
- Qoder international (npm-based).
- Antigravity ACP adapter (binary archive, not a script).

### 7. Error handling

- Missing variant → `CliInstallerCommandResult(exitCode: 126)` with a message
  naming the requested dialect and the CLI display name.
- PowerShell missing → same failure with "Install PowerShell 7" guidance.
- Fallbacks are logged, never silent: `cmdToPowerShell` when cmd is selected
  without a cmd body; `pwshToPowerShell` / `powershellToPwsh` when the selected
  PowerShell executable is unavailable.
- The installer never falls back from POSIX to PowerShell or vice versa.

### 8. Testing

- New `client/test/services/cli/platform_script_resolver_test.dart`: matrix for
  auto / cmd / powershell / pwsh / Git Bash / missing variants, asserting
  argv shape, fallback enum, and typed errors.
- `client/test/services/cli/cli_installer_service_test.dart`: `runLocalScript`
  success, fallback, and missing-variant failure through the fake host.
- `client/test/models/session_preferences_test.dart`: JSON round-trip,
  `copyWith`, empty default.
- Cubit test: `setDefaultTerminalShellPath` persists and emits.
- Widget test for the settings dropdown: options include Auto + discovered
  shells; selecting one calls the cubit.
- Existing `isWindowsOverride` tests stay cross-platform; resolver tests inject
  shell paths instead of reading the host OS.

### 9. Risks

- **PowerShell argv quoting**: inline bodies are already passed as one argv
  element today; the resolver keeps that shape. Cmd bodies use a single
  `/C <body>` element.
- **Git Bash paths**: passed as an argv element, so spaces are safe.
- **PATH visibility after install**: OpenCode's PowerShell body prints the
  executable path, and the post-install locate checks the well-known path, so
  the current process does not depend on a refreshed PATH.
- **Setting breadth**: only new terminals and local installers read the
  preference. Run-config interpreter fields keep their existing platform
  default; changing those is a separate decision.

### 10. Rollout

- Empty preference = current behavior. No migration.
- Explicit terminal choice changes installs immediately; the setting is global
  and applies to the next install.
- Reverting is a one-line change to an empty value.
