# GitHub Copilot ACP Agent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Register GitHub Copilot CLI as a built-in ACP-only TeamPilot agent (`copilot`) with session isolation, permissions, MCP, prompts, hooks, skills, plugins contract, provider/BYOK, headless, and usage logging.

**Architecture:** Add package `teampilot_agent_copilot` beside CodeBuddy. The kernel descriptor launches `copilot --acp --stdio` and `copilot -p`, with `ptyFallback: false`. `COPILOT_HOME` is the seat tool directory and receives `settings.json`, `mcp-config.json`, `hooks/teampilot.json`, and `copilot-instructions.md`. The host map attaches the provider (also the session-home materializer), member-config inspection, ACP settings, the hook table, and an empty cache layout. A legacy `@TeampilotAgent` definition stays so the generated registration catalog and the descriptor catalog both list the agent.

**Tech Stack:** Flutter/Dart SDK `^3.8.1`, `teampilot_agent_kernel`, `teampilot_agent_api`, `acpd` ACP v1, `build_runner` agent aggregator, slang via `dart run tool/generate_l10n.dart`.

## Global Constraints

- Work only in `/home/hhoa/git/hhoa/teampilot/.worktrees/github-copilot-acp` on branch `feat/github-copilot-acp`. Do not edit the main checkout at `/home/hhoa/git/hhoa/teampilot`. An untracked sketch of this package may exist there; do not copy it.
- Agent id is `copilot`. Display name is `GitHub Copilot`. Package name is `teampilot_agent_copilot`. Directory is `client/packages/teampilot-agents/teampilot-agent-copilot`. Classes are `CopilotAgentDefinition` and `CopilotAgentDescriptor`.
- Built-in id order becomes: `antigravity`, `claude`, `codebuddy`, `copilot`, `codex`, `cursor`, `flashskyai`, `gemini`, `grok`, `opencode`, `qoder`, `qoder-cn`. Built-in count becomes 12.
- SDK constraint is `sdk: ^3.8.1`. Do not add a hosted dependency other than `flutter_lints: ^5.0.0` and `path: ^1.9.0`.
- ACP argv is exactly `[executable, '--acp', '--stdio']`. `agentExecutable` returns the CLI path. `flagCandidates` is `['--acp']`. `authenticateMethodId` is null. `forwardSessionNewMcpServers` is false. `supportsInPlaceSessionLoad` is true. Startup timeout is 45 seconds. Stay on ACP protocol version 1.
- Manifest protocols are `{acp, headless}`. Transports are `{localPipe, sshExec}` for ACP and `localPipe` for headless. `ptyFallback` is false. Do not register `AgentProtocol.tui`. Do not add a PTY or TUI launch path. The legacy definition metadata still sets `transport: {'pty'}` so the skeleton stays launchable.
- Do not pass `--allow-all` on the ACP spawn. Headless passes `--allow-all` only when `securityPolicy == LaunchSecurityPolicy.fullAccess`.
- `COPILOT_HOME` is the session tool dir. Also set `HOME` and `USERPROFILE` in `configDirEnvKeys`. Do not copy `~/.copilot/config.json`. Do not invent env vars. Documented auth env is `COPILOT_GITHUB_TOKEN`, then `GH_TOKEN`, then `GITHUB_TOKEN`, read by the CLI itself. BYOK file env is `COPILOT_PROVIDERS_CONFIG`. Model env is `COPILOT_MODEL`.
- Official provider id is `github` (`isOfficial: true`, no API key, `defaultModel: gpt-5.3-codex`). Custom preset id is `openai-compatible`. BYOK `providers.json` uses name `teampilot`, type `openai`, and model id `teampilot/<model>`. Known model ids are only `gpt-5.3-codex`, `gpt-6-astra`, `claude-haiku-4.5`, and `auto`. `supportsModelTiers` is false. Picker mode is `catalogWithCustomEntry`.
- Effort levels are `low`, `medium`, `high`, `xhigh`, `max`. Settings key is `effortLevel`. Headless flag is `--effort`.
- MCP file is `$COPILOT_HOME/mcp-config.json` with shape `{"mcpServers":{...}}`. Instructions file is `copilot-instructions.md`. Hook fragment is `$COPILOT_HOME/hooks/teampilot.json` with `{ "version": 1, "hooks": { "<camelCaseEvent>": [ { "type": "command", "bash"|"powershell", "timeoutSec", "matcher"? } ] } }`. Decision stdout is `{"permissionDecision":"allow"}` or `{"permissionDecision":"deny","reason":"TeamPilot hook policy"}`.
- Supported hook events and native names: `sessionStart`, `sessionEnd`, `userPromptSubmit`→`userPromptSubmitted`, `preToolUse`, `postToolUse`, `postToolUseFailure`, `permissionRequest`, `stop`→`agentStop`, `subagentStart`, `subagentStop`, `preCompact`, `notification`. Leave `stopFailure` and `shellCommandRequest` unsupported.
- Native ACP commands: `compact`, `plan`, `goal`, `context`, `usage`, `model`, `review`, `research`. `compact`, `plan`, and `goal` use `NativeCommandDescription`. The others use `descriptionText`. Do not register `/diff`, `/resume`, `/theme`, `/settings`, `/help`, `/tasks`, or `/undo`.
- Plugins: empty `supported`, `consumesMarketplaces` false, `pluginsSubdir` `plugins`, `linkedDirectory`, `runtimeOwnership` `teamPilot`. Skills: `const DefaultSkillCapability()` (`skills` subdir, linked directory, invocation `/name`).
- No `CliBootstrap` entry. No interactive login dialog. No `StaticHookImportCapability`. App code imports the agent only through `package:teampilot_agents_bundle/built_in_capabilities.dart`.
- Never invoke `flutter test` directly. Package tests: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot <file>`. Client tests: `cd client && dart run tool/run_tests.dart <file>`. Bundle tests: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle <file>`.
- Regenerate translations with `cd client && dart run tool/generate_l10n.dart`. Do not hand-edit `translations.g.dart`, `translations_en.g.dart`, or `translations_zh.g.dart`.
- Stage explicit paths only. Never `git add -A`. Do not commit `.worktrees/`, `client/google_fonts/`, or pub caches.
- `/usr/bin/copilot` on this machine is a VS Code shim. Do not probe it for flags.
- npm package is `@github/copilot`. Executable name is `copilot`.
- Label key is `copilot.displayName`. Icon asset is `packages/teampilot_agent_copilot/assets/copilot.svg`. `iconKey` is `copilot`. `usageCategory` is `cli`. `usageColor` is `0xFF1F2328`.

---

## File Structure

**Create**

- `client/packages/teampilot-agents/teampilot-agent-copilot/pubspec.yaml` — package manifest and assets.
- `client/packages/teampilot-agents/teampilot-agent-copilot/assets/copilot.svg` — brand mark.
- `client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_en.i18n.json` — English `displayName`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_zh.i18n.json` — Chinese `displayName`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/teampilot_agent_copilot.dart` — public barrel.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/acp.dart` — translator, ACP launch, usage-log marker.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_support.dart` — event map.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_writer.dart` — Copilot v1 hook JSON.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/mcp.dart` — `mcp-config.json`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/prompt.dart` — `copilot-instructions.md`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_settings.dart` — effort, settings, BYOK helpers.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider_presets.dart` — `github` and `openai-compatible`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_provider.dart` — catalog, binding, session home.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/headless.dart` — `copilot -p`.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/defaults.dart` — team, chat, terminal, workspace, commands, plugins.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/executable.dart` — npm installer.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/session.dart` — config dir env keys.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/ai_history_capability.dart` — app-owned transcript.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/session_usage.dart` — no file scan.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/native_commands.dart` — re-export.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_cli_tool.dart` — package capability list.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_descriptor.dart` — kernel descriptor.
- `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_definition.dart` — legacy definition.
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/support/in_memory_filesystem.dart` — copied from the Grok package.
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_package_scaffold_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_acp_capability_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_hook_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_mcp_prompt_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_provider_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_headless_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_seat_capabilities_test.dart`
- `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_agent_descriptor_test.dart`

**Modify**

- `client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.yaml` — path dependency.
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_manifest.dart` — barrel import.
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/built_in_capabilities.dart` — barrel export.
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` — generated.
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_descriptors.g.dart` — generated.
- `client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart`
- `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_descriptors_content_test.dart`
- `client/lib/services/host/app_host_capabilities.dart` — host capability block.
- `client/lib/l10n/translations.g.dart`, `translations_en.g.dart`, `translations_zh.g.dart` — generated by `generate_l10n.dart`.
- `client/test/agent_modularity_test.dart`
- `client/test/models/team_config_cli_tool_test.dart`
- `client/test/models/hook_support_equivalence_test.dart`
- `client/test/services/storage/cache_layout_equivalence_test.dart`
- `client/test/services/cli/agent_registration_test.dart`
- `client/test/app/agent_runtime/composition_test.dart`
- `client/test/integration/support/cli_test_profile.dart`
- `client/test/widgets/cli/cli_brand_icon_test.dart`
- `client/test/services/cli/registry/cli_tool_registry_test.dart`

Do not change `client/test/services/team/team_generation_coordinator_test.dart` or `client/packages/acpd/packages/acpd/test/schema_compliance_test.dart`. Their `11` counts are unrelated.

---

### Task 1: Package scaffold, icon, and display name

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/pubspec.yaml`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/assets/copilot.svg`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_en.i18n.json`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_zh.i18n.json`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_package_scaffold_test.dart`
- Modify: `client/lib/l10n/translations.g.dart`
- Modify: `client/lib/l10n/translations_en.g.dart`
- Modify: `client/lib/l10n/translations_zh.g.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_package_scaffold_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: package `teampilot_agent_copilot` with Flutter assets `assets/copilot.svg` and `assets/i18n/`. English and Chinese JSON both contain `"displayName": "GitHub Copilot"`. Generated l10n key `copilot.displayName` resolves to `GitHub Copilot`.

- [ ] **Step 1: Write the failing scaffold test**

Create `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_package_scaffold_test.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Directory.current.path.endsWith('teampilot-agent-copilot')
      ? Directory.current
      : Directory(
          'packages/teampilot-agents/teampilot-agent-copilot',
        );

  test('pubspec names the package and ships the icon and i18n assets', () {
    final pubspec = File('${root.path}/pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('name: teampilot_agent_copilot'));
    expect(pubspec, contains('sdk: ^3.8.1'));
    expect(pubspec, contains('assets/copilot.svg'));
    expect(pubspec, contains('assets/i18n/'));
    expect(
      File('${root.path}/assets/copilot.svg').readAsStringSync(),
      contains('svg'),
    );
  });

  test('both locales publish displayName GitHub Copilot', () {
    for (final locale in ['en', 'zh']) {
      final file = File(
        '${root.path}/assets/i18n/copilot_$locale.i18n.json',
      );
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(json['displayName'], 'GitHub Copilot');
    }
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_package_scaffold_test.dart`

Expected: FAIL because `pubspec.yaml` does not exist (`No pubspec.yaml` or a missing-file error).

- [ ] **Step 3: Add the package files**

Create `pubspec.yaml`:

```yaml
name: teampilot_agent_copilot
description: GitHub Copilot CLI agent package for TeamPilot.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  flutter:
    sdk: flutter
  ai_message_core:
    path: ../../ai_message_core
  acpd:
    path: ../../acpd/packages/acpd
  teampilot_agent_api:
    path: ../../teampilot-agent-api
  teampilot_agent_kernel:
    path: ../../teampilot-agent-kernel
  teampilot_common:
    path: ../../teampilot-common

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^5.0.0
  path: ^1.9.0

flutter:
  assets:
    - assets/copilot.svg
    - assets/i18n/
```

Create `assets/copilot.svg`:

```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">
  <path fill="#1F2328" d="M12 2.2 13.6 8 19.4 9.6 13.6 11.2 12 17 10.4 11.2 4.6 9.6 10.4 8 12 2.2Z"/>
  <path fill="#1F2328" d="M18.2 13.4 19 15.6 21.2 16.4 19 17.2 18.2 19.4 17.4 17.2 15.2 16.4 17.4 15.6 18.2 13.4Z"/>
</svg>
```

Create `assets/i18n/copilot_en.i18n.json` and `assets/i18n/copilot_zh.i18n.json` with the same body:

```json
{
  "displayName": "GitHub Copilot"
}
```

- [ ] **Step 4: Run the scaffold test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_package_scaffold_test.dart`

Expected: PASS, 2 tests.

- [ ] **Step 5: Regenerate app translations**

Run: `cd client && dart run tool/generate_l10n.dart`

Expected: exit 0, and the aggregator lists the `copilot` namespace.

Confirm:

```bash
grep -n "GitHub Copilot" client/lib/l10n/translations_en.g.dart client/lib/l10n/translations_zh.g.dart
```

Expected: both files contain `GitHub Copilot`.

- [ ] **Step 6: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/pubspec.yaml \
  client/packages/teampilot-agents/teampilot-agent-copilot/assets/copilot.svg \
  client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_en.i18n.json \
  client/packages/teampilot-agents/teampilot-agent-copilot/assets/i18n/copilot_zh.i18n.json \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_package_scaffold_test.dart \
  client/lib/l10n/translations.g.dart \
  client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart
git commit -m "feat: scaffold the GitHub Copilot agent package"
```

---

### Task 2: ACP launch and auth translation

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/acp.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_acp_capability_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_acp_capability_test.dart`

**Interfaces:**
- Consumes: package from Task 1.
- Produces:
  - `const CopilotAcpTranslator()` with `flagCandidates == ['--acp']`, empty blocking and notification client methods, and `translateStopError` mapping `ErrorCode.authRequired` to `acpStopAuthRequired`.
  - `const CopilotAcpCapability()` implementing `AcpCapability` and `PackageAcpExecutionCapability`.
  - `CopilotAcpCapability.homeEnvKey == 'COPILOT_HOME'`, `modelEnvKey == 'COPILOT_MODEL'`.
  - `launchArgCandidates(executable)` returns `[[executable, '--acp', '--stdio']]`.
  - `agentExecutable` returns its argument. `startupTimeout` is 45 seconds. `authenticateMethodId` and `resolveAuthenticateMethodId` are null. `forwardSessionNewMcpServers` is false. `supportsInPlaceSessionLoad` is true. `sessionNewMeta` is empty. `buildEnvironment` copies `baseEnv` and sets `COPILOT_HOME` to `sessionToolDir`.
  - `const CopilotAcpUsageLog()` implements `AcpUsageLogCapability`.

- [ ] **Step 1: Write the failing ACP test**

Create `test/copilot_acp_capability_test.dart`:

```dart
import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/acp.dart';

void main() {
  test('launch args are copilot --acp --stdio', () {
    const cap = CopilotAcpCapability();
    expect(cap.agentExecutable('/usr/local/bin/copilot'), '/usr/local/bin/copilot');
    expect(cap.launchArgCandidates('/usr/local/bin/copilot'), [
      ['/usr/local/bin/copilot', '--acp', '--stdio'],
    ]);
    expect(cap.startupTimeout, const Duration(seconds: 45));
    expect(cap.supportsInPlaceSessionLoad, isTrue);
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.sessionNewMeta(const {}), isEmpty);
    expect(cap.agentStatusEnvironment, isEmpty);
  });

  test('buildEnvironment sets COPILOT_HOME and keeps base env', () {
    const cap = CopilotAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/sessions/s1/copilot',
      workingDirectory: '/work',
      baseEnv: const {'HOME': '/home/me', 'GH_TOKEN': 'kept'},
    );
    expect(env['COPILOT_HOME'], '/runtime/sessions/s1/copilot');
    expect(env['HOME'], '/home/me');
    expect(env['GH_TOKEN'], 'kept');
    expect(env.containsKey('COPILOT_MODEL'), isFalse);
  });

  test('does not call authenticate', () async {
    const cap = CopilotAcpCapability();
    expect(cap.authenticateMethodId, isNull);
    expect(await cap.resolveAuthenticateMethodId({'HOME': '/x'}), isNull);
  });

  test('translator advertises --acp and no private client methods', () {
    const cap = CopilotAcpCapability();
    expect(cap.translator, isA<CopilotAcpTranslator>());
    expect(cap.translator.flagCandidates, const ['--acp']);
    expect(cap.translator.blockingClientMethods, isEmpty);
    expect(cap.translator.notificationClientMethods, isEmpty);
  });

  test('maps auth_required to the not-logged-in sentinel', () {
    const translator = CopilotAcpTranslator();
    expect(
      translator.translateStopError(
        RpcError(
          code: ErrorCode.authRequired.code,
          message: 'Authentication required',
        ),
        suppressAbort: true,
      ),
      acpStopAuthRequired,
    );
    final other = translator.translateStopError(
      RpcError(code: ErrorCode.internalError.code, message: 'boom'),
      suppressAbort: true,
    );
    expect(other, contains('ACP error'));
    expect(other, contains('boom'));
    expect(other, isNot(acpStopAuthRequired));
  });

  test('usage log marker is constructible', () {
    expect(const CopilotAcpUsageLog(), isA<AcpUsageLogCapability>());
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_acp_capability_test.dart`

Expected: FAIL with an import error for `package:teampilot_agent_copilot/src/acp.dart`.

- [ ] **Step 3: Write `lib/src/acp.dart`**

```dart
import 'package:acpd/acpd.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// GitHub Copilot CLI speaks ACP on the same binary TeamPilot launches
/// (`copilot --acp --stdio`). Stdio is the default transport; `--stdio` keeps
/// a piped spawn from being read as an interactive TUI.
final class CopilotAcpTranslator extends AcpAgentTranslator {
  const CopilotAcpTranslator();

  @override
  List<String> get flagCandidates => const ['--acp'];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      if (error.code == ErrorCode.authRequired.code) {
        return acpStopAuthRequired;
      }
      final data = error.data;
      return 'ACP error ${error.code}: ${error.message}'
          '${data == null ? '' : ' $data'}';
    }
    return error.toString();
  }
}

/// Copilot ACP launch and per-seat environment.
///
/// `COPILOT_HOME` is the session tool dir, so `settings.json`,
/// `mcp-config.json`, `hooks/`, and `copilot-instructions.md` stay off the
/// user's `~/.copilot`. GitHub login stays in the OS credential store (or
/// `COPILOT_GITHUB_TOKEN` / `GH_TOKEN` / `GITHUB_TOKEN`), which the CLI reads
/// outside that directory. MCP is staged into `mcp-config.json`, so
/// `session/new` does not forward the same servers again.
final class CopilotAcpCapability
    implements AcpCapability, PackageAcpExecutionCapability {
  const CopilotAcpCapability();

  static const homeEnvKey = 'COPILOT_HOME';
  static const modelEnvKey = 'COPILOT_MODEL';

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--acp', '--stdio'],
  ];

  @override
  AcpAgentTranslator get translator => const CopilotAcpTranslator();

  @override
  Duration get startupTimeout => const Duration(seconds: 45);

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      null;

  @override
  bool get forwardSessionNewMcpServers => false;

  @override
  bool get supportsInPlaceSessionLoad => true;

  @override
  Map<String, String> get agentStatusEnvironment => const {};

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    final env = Map<String, String>.of(baseEnv);
    env[homeEnvKey] = sessionToolDir;
    return env;
  }
}

/// Records ACP `usage_update` turns into the app-owned usage log.
final class CopilotAcpUsageLog implements AcpUsageLogCapability {
  const CopilotAcpUsageLog();
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_acp_capability_test.dart`

Expected: PASS, 6 tests.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/acp.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_acp_capability_test.dart
git commit -m "feat: launch GitHub Copilot over ACP stdio"
```

---

### Task 3: Hook event map and Copilot v1 writer

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_support.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_writer.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_hook_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_hook_test.dart`

**Interfaces:**
- Consumes: nothing from Task 2.
- Produces:
  - `const copilotHookSupport` of type `HookSupportCapability`.
  - `const CopilotHookWriter({String denyReason = 'TeamPilot hook policy'})`.
  - `CopilotHookWriter.fragmentFileName == 'hooks/teampilot.json'`.
  - `supportsMatcher`, `supportsHttp`, and `supportsPolicy` are true.
  - `nativeEvent(HookEvent.stop) == 'agentStop'`.
  - `nativeEvent(HookEvent.userPromptSubmit) == 'userPromptSubmitted'`.
  - `nativeEvent(HookEvent.stopFailure)` and `nativeEvent(HookEvent.shellCommandRequest)` are null.

- [ ] **Step 1: Write the failing hook test**

Create `test/copilot_hook_test.dart`:

```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/hook_support.dart';
import 'package:teampilot_agent_copilot/src/hook_writer.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('maps Copilot camelCase events and leaves two unsupported', () {
    const writer = CopilotHookWriter();
    expect(writer.supportsMatcher, isTrue);
    expect(writer.supportsHttp, isTrue);
    expect(writer.supportsPolicy, isTrue);
    expect(writer.nativeEvent(HookEvent.sessionStart), 'sessionStart');
    expect(writer.nativeEvent(HookEvent.sessionEnd), 'sessionEnd');
    expect(writer.nativeEvent(HookEvent.userPromptSubmit), 'userPromptSubmitted');
    expect(writer.nativeEvent(HookEvent.preToolUse), 'preToolUse');
    expect(writer.nativeEvent(HookEvent.postToolUse), 'postToolUse');
    expect(writer.nativeEvent(HookEvent.postToolUseFailure), 'postToolUseFailure');
    expect(writer.nativeEvent(HookEvent.permissionRequest), 'permissionRequest');
    expect(writer.nativeEvent(HookEvent.stop), 'agentStop');
    expect(writer.nativeEvent(HookEvent.subagentStart), 'subagentStart');
    expect(writer.nativeEvent(HookEvent.subagentStop), 'subagentStop');
    expect(writer.nativeEvent(HookEvent.preCompact), 'preCompact');
    expect(writer.nativeEvent(HookEvent.notification), 'notification');
    expect(writer.nativeEvent(HookEvent.stopFailure), isNull);
    expect(writer.nativeEvent(HookEvent.shellCommandRequest), isNull);
    expect(writer.supportsEvent(HookEvent.stopFailure), isFalse);
    expect(
      copilotHookSupport.support(HookEvent.preToolUse).nativeEvent,
      'preToolUse',
    );
    expect(copilotHookSupport.support(HookEvent.stopFailure).supported, isFalse);
  });

  test('writes a version-1 command hook with bash and matcher', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'h1',
          source: HookSource.userLibrary,
          event: HookEvent.preToolUse,
          matcher: 'Bash',
          action: const CommandHookAction.raw('echo hi'),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );

    expect(result.warnings, isEmpty);
    expect(result.scripts, isEmpty);
    expect(result.configFragments, {
      'hooks/teampilot.json': {
        'version': 1,
        'hooks': {
          'preToolUse': [
            {
              'type': 'command',
              'bash': 'echo hi',
              'matcher': 'Bash',
              'timeoutSec': 30,
            },
          ],
        },
      },
    });
  });

  test('policy allow emits permissionDecision inside the glue script', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'allow1',
          source: HookSource.userLibrary,
          event: HookEvent.permissionRequest,
          action: const CommandHookAction.raw('echo hi'),
          policy: HookPolicy.allow,
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );

    final fragment =
        result.configFragments['hooks/teampilot.json']! as Map<String, Object?>;
    final hooks = fragment['hooks']! as Map<String, Object?>;
    final list = hooks['permissionRequest']! as List<Object?>;
    final command = list.single as Map<String, Object?>;
    expect(command['type'], 'command');
    expect(command['bash'], '/cfg/hooks/teampilot-hook-allow1.sh');
    expect(result.scripts.single.content, contains('{"permissionDecision":"allow"}'));
    expect(result.scripts.single.content, isNot(contains('"decision"')));
  });

  test('http hooks keep url and timeoutSec', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'http1',
          source: HookSource.userLibrary,
          event: HookEvent.notification,
          action: HttpHookAction(url: 'https://example.test/hook'),
          timeout: const Duration(seconds: 8),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );
    final encoded = jsonEncode(result.configFragments);
    expect(encoded, contains('"type":"http"'));
    expect(encoded, contains('https://example.test/hook'));
    expect(encoded, contains('"timeoutSec":8'));
    expect(encoded, contains('"notification"'));
  });

  test('unsupported events are warnings, not fragments', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'bad',
          source: HookSource.userLibrary,
          event: HookEvent.stopFailure,
          action: const CommandHookAction.raw('echo hi'),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );
    expect(result.warnings, ['hook_unsupported_event_bad_stopFailure']);
    final fragment =
        result.configFragments['hooks/teampilot.json']! as Map<String, Object?>;
    expect(fragment['hooks'], isEmpty);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_hook_test.dart`

Expected: FAIL with an import error for `hook_support.dart`.

- [ ] **Step 3: Write the hook support and writer**

Create `lib/src/hook_support.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Copilot CLI hook events use the camelCase names from the hooks reference.
///
/// `stopFailure` and `shellCommandRequest` have no Copilot event. Tool
/// permission for shell commands goes through `preToolUse`.
const copilotHookSupport = HookSupportCapability({
  HookEvent.sessionStart: HookCliSupport(
    supported: true,
    nativeEvent: 'sessionStart',
  ),
  HookEvent.sessionEnd: HookCliSupport(
    supported: true,
    nativeEvent: 'sessionEnd',
  ),
  HookEvent.userPromptSubmit: HookCliSupport(
    supported: true,
    nativeEvent: 'userPromptSubmitted',
  ),
  HookEvent.preToolUse: HookCliSupport(
    supported: true,
    nativeEvent: 'preToolUse',
  ),
  HookEvent.postToolUse: HookCliSupport(
    supported: true,
    nativeEvent: 'postToolUse',
  ),
  HookEvent.postToolUseFailure: HookCliSupport(
    supported: true,
    nativeEvent: 'postToolUseFailure',
  ),
  HookEvent.permissionRequest: HookCliSupport(
    supported: true,
    nativeEvent: 'permissionRequest',
  ),
  HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'agentStop'),
  HookEvent.subagentStart: HookCliSupport(
    supported: true,
    nativeEvent: 'subagentStart',
  ),
  HookEvent.subagentStop: HookCliSupport(
    supported: true,
    nativeEvent: 'subagentStop',
  ),
  HookEvent.preCompact: HookCliSupport(
    supported: true,
    nativeEvent: 'preCompact',
  ),
  HookEvent.notification: HookCliSupport(
    supported: true,
    nativeEvent: 'notification',
  ),
});
```

Create `lib/src/hook_writer.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'hook_support.dart';

/// Renders `$COPILOT_HOME/hooks/teampilot.json` in Copilot's version-1 format.
///
/// Each event value is a flat list of command or http hooks. A policy on an
/// intercepting event is emitted as `{"permissionDecision":"allow"|"deny"}`.
final class CopilotHookWriter
    with BusProtocolHookDefaults
    implements HookCapability {
  const CopilotHookWriter({this.denyReason = 'TeamPilot hook policy'});

  final String denyReason;

  static const fragmentFileName = 'hooks/teampilot.json';

  @override
  String? nativeEvent(HookEvent event) =>
      copilotHookSupport.support(event).nativeEvent;

  @override
  bool get supportsMatcher => true;

  @override
  bool get supportsHttp => true;

  @override
  bool get supportsPolicy => true;

  @override
  bool supportsEvent(HookEvent event) => nativeEvent(event) != null;

  @override
  HookWriteResult render({
    required List<HookEntry> entries,
    required HookRenderContext ctx,
  }) {
    final hooks = <String, Object?>{};
    final scripts = <GeneratedScript>[];
    final warnings = <String>[];
    final runner = ctx.runner;
    final powershell = runner?.dialect.name == 'powershell';

    for (final entry in entries) {
      final native = nativeEvent(entry.event);
      if (native == null) {
        warnings.add('hook_unsupported_event_${entry.id}_${entry.event.name}');
        continue;
      }
      if (entry.policy != HookPolicy.none && !entry.event.isIntercepting) {
        warnings.add('hook_policy_ignored_${entry.id}_${entry.event.name}');
      }
      final decisionJson =
          entry.policy == HookPolicy.none || !entry.event.isIntercepting
          ? null
          : entry.policy == HookPolicy.allow
          ? '{"permissionDecision":"allow"}'
          : '{"permissionDecision":"deny","reason":"$denyReason"}';
      final hooksList = List<Object?>.from(
        (hooks[native] as List?) ?? const [],
      );
      final matcher = entry.matcher?.trim() ?? '';

      switch (entry.action) {
        case NativePluginHookAction _:
          warnings.add('hook_native_plugin_unsupported_${entry.id}');
          continue;
        case HttpHookAction http:
          hooksList.add({
            'type': 'http',
            'url': http.url,
            if (matcher.isNotEmpty) 'matcher': matcher,
            if (entry.timeout != null) 'timeoutSec': entry.timeout!.inSeconds,
          });
        case CommandHookAction command:
          final script = _scriptCommand(
            command,
            entry,
            ctx,
            scripts,
            decisionJson,
          );
          if (script == null) {
            warnings.add('hook_script_missing_${entry.id}');
            continue;
          }
          hooksList.add({
            'type': 'command',
            if (powershell) 'powershell': script else 'bash': script,
            if (matcher.isNotEmpty) 'matcher': matcher,
            'timeoutSec': entry.timeout?.inSeconds ?? 30,
          });
      }
      hooks[native] = hooksList;
    }

    return HookWriteResult(
      configFragments: {
        fragmentFileName: {'version': 1, 'hooks': hooks},
      },
      scripts: scripts,
      warnings: warnings,
    );
  }

  String? _scriptCommand(
    CommandHookAction command,
    HookEntry entry,
    HookRenderContext ctx,
    List<GeneratedScript> scripts,
    String? decisionJson,
  ) {
    final runner = ctx.runner;
    if (entry.scriptFileName != null &&
        command.command != null &&
        decisionJson == null) {
      return command.command;
    }
    final inner = _innerCommand(command, entry.id, ctx, scripts);
    if (inner == null) return null;
    if (decisionJson == null && command.command != null) return command.command;
    final glue = ctx.glueBuilder.build(
      policy: entry.policy,
      innerCommand: inner,
      decisionJson: decisionJson,
      timeout: entry.timeout,
      env: entry.env,
      blockOnDecision: entry.blockOnDecision,
      dialect: runner?.dialect.name == 'powershell' ? 'powershell' : 'bash',
    );
    final scriptFileName =
        'teampilot-hook-${entry.id}${runner?.dialect.scriptExtension ?? '.sh'}';
    scripts.add(GeneratedScript(fileName: scriptFileName, content: glue));
    return runner == null
        ? '${ctx.hooksDir}/$scriptFileName'
        : runner.commandStringForScriptFile('${ctx.hooksDir}/$scriptFileName');
  }

  String? _innerCommand(
    CommandHookAction command,
    String id,
    HookRenderContext ctx,
    List<GeneratedScript> scripts,
  ) {
    if (command.command != null) return command.command;
    final fileName = command.fileName;
    final content = command.scriptContent;
    if (fileName == null || content == null) return null;
    final scriptFileName = '$id/$fileName';
    scripts.add(GeneratedScript(fileName: scriptFileName, content: content));
    final path = '${ctx.hooksDir}/$scriptFileName';
    return ctx.runner?.commandStringForScriptFile(path) ?? path;
  }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_hook_test.dart`

Expected: PASS, 5 tests. `GlueScriptBuilder` stores the decision JSON in a single-quoted `DECISION=` assignment, so the script still contains the substring `{"permissionDecision":"allow"}`.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_support.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/hook_writer.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_hook_test.dart
git commit -m "feat: write Copilot v1 hook fragments"
```

---

### Task 4: MCP config and instructions file

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/mcp.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/prompt.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/support/in_memory_filesystem.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_mcp_prompt_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_mcp_prompt_test.dart`

**Interfaces:**
- Consumes: nothing from earlier tasks except the package.
- Produces:
  - `const CopilotMcpCapability()` with `metadataFileName == 'mcp-config.json'`.
  - `planConfig` returns an `ApplyPlan` whose blob text contains `"mcpServers"` and the server name.
  - `planAppCredentials` returns null.
  - `const CopilotPromptCapability()` with `providerId == 'copilot'` and `contextFileName == 'copilot-instructions.md'`.
  - `provide` returns an empty iterable when `member` is null, and one `PromptContribution` with id `copilot-member-role` when the member name is non-empty.
  - `plan` returns null when `paths` is null.

- [ ] **Step 1: Copy the in-memory filesystem and write the failing test**

From the worktree root:

```bash
mkdir -p client/packages/teampilot-agents/teampilot-agent-copilot/test/support
cp client/packages/teampilot-agents/teampilot-agent-grok/test/support/in_memory_filesystem.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/support/in_memory_filesystem.dart
```

Create `test/copilot_mcp_prompt_test.dart`:

```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/mcp.dart';
import 'package:teampilot_agent_copilot/src/prompt.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  test('mcp-config.json lists stdio servers under mcpServers', () async {
    final plan = await const CopilotMcpCapability().planConfig(
      fs: InMemoryFilesystem(),
      configDir: '/cfg',
      servers: const [
        StdioMcpServer(name: 'bus', command: 'echo', args: ['hi']),
      ],
    );
    final text = plan.blobs.map((blob) => utf8.decode(blob.bytes)).join('\n');
    expect(plan.operations.map((op) => op.id).join('\n'), contains('mcp-config.json'));
    expect(text, contains('mcpServers'));
    expect(text, contains('bus'));
    expect(text, contains('echo'));
  });

  test('app credentials are not copied into the seat', () async {
    expect(
      await const CopilotMcpCapability().planAppCredentials(
        fs: InMemoryFilesystem(),
        appConfigDir: '/app',
        sessionConfigDir: '/seat',
      ),
      isNull,
    );
  });

  test('prompt file name and empty plan without paths', () async {
    const cap = CopilotPromptCapability();
    expect(cap.providerId, 'copilot');
    expect(CopilotPromptCapability.contextFileName, 'copilot-instructions.md');
    expect(
      await cap.plan(
        const PromptMaterializeContext(),
        document: const PromptDocument.empty(),
      ),
      isNull,
    );
    expect(
      await cap.provide(PromptProviderContext(cli: const AgentId('copilot'))),
      isEmpty,
    );
  });

  test('a named member contributes a role prompt', () async {
    const cap = CopilotPromptCapability();
    final contributions = await cap.provide(
      PromptProviderContext(
        cli: const AgentId('copilot'),
        member: const TeamMemberConfig(id: 'm1', name: 'Ada'),
      ),
    );
    final list = contributions.toList();
    expect(list, hasLength(1));
    expect(list.single.id, 'copilot-member-role');
    expect(list.single.content.trim(), isNotEmpty);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_mcp_prompt_test.dart`

Expected: FAIL with an import error for `mcp.dart` or `prompt.dart`.

- [ ] **Step 3: Write MCP and prompt capabilities**

Create `lib/src/mcp.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as mcp_api;
import 'package:teampilot_common/teampilot_common.dart';

/// User-level Copilot MCP config: `<COPILOT_HOME>/mcp-config.json`.
///
/// The file is `{ "mcpServers": { name: { command, args, env, tools } } }`.
/// Project `.mcp.json` and `.github/mcp.json` stay the CLI's own precedence
/// and are not rewritten here.
final class CopilotMcpCapability implements McpCapability {
  const CopilotMcpCapability();

  static const metadataFileName = 'mcp-config.json';

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final content = await mergedMetadataMcpContent(
      fs: fs,
      configDir: configDir,
      metadataFileName: metadataFileName,
      servers: servers,
    );
    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: configDir,
      operationPrefix: 'copilot-mcp',
    )..writeText(fs.pathContext.join(configDir, metadataFileName), content);
    return plan.build();
  }

  @override
  Future<ApplyPlan?> planAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async => null;

  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) {
    return mcp_api.planStaleProjectTeammateBusRemoval(
      fs: fs,
      extraServers: extraServers,
      projectRoots: mcp_api.projectMcpRootsFromLaunch(
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
      ),
    );
  }
}
```

Create `lib/src/prompt.dart`:

```dart
import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Copilot applies `<COPILOT_HOME>/copilot-instructions.md` to every session.
final class CopilotPromptCapability
    implements PromptCapability, PromptContributionProvider {
  const CopilotPromptCapability();

  static const toolId = 'copilot';
  static const contextFileName = 'copilot-instructions.md';

  @override
  String get providerId => toolId;

  @override
  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext ctx) {
    final member = ctx.member;
    if (member == null || !member.isValid) return const [];
    return [
      PromptContribution(
        id: 'copilot-member-role',
        title: 'Member role',
        scope: PromptScope.member,
        content: MemberRoleProvision.composeRolePrompt(
          member: member,
          forceTeamLeadDelegateMode: ctx.forceTeamLeadDelegateMode,
          mixed: ctx.mixed,
        ).trim(),
        origin: const ContributionOrigin(
          providerId: toolId,
          kind: ResourceOriginKind.cliBuiltIn,
          sourceId: 'copilot-member-role',
        ),
      ),
    ];
  }

  @override
  Future<ApplyPlan?> plan(
    PromptMaterializeContext ctx, {
    required PromptDocument document,
  }) async {
    final paths = ctx.paths;
    final scope = ctx.scope;
    final member = ctx.member;
    if (paths == null || scope == null || member == null || !member.isValid) {
      return null;
    }
    final prompt = document.content;
    if (prompt.isEmpty) return null;
    final configDir = paths.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final plan = AgentConfigPlanBuilder(
      fs: paths.fs,
      workRoot: configDir,
      operationPrefix: toolId,
    )..writeText(paths.joinWork(configDir, contextFileName), '$prompt\n');
    return plan.build();
  }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_mcp_prompt_test.dart`

Expected: PASS, 4 tests.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/mcp.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/prompt.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/support/in_memory_filesystem.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_mcp_prompt_test.dart
git commit -m "feat: stage Copilot MCP config and instructions"
```

---

### Task 5: Settings, presets, and session-home provider

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_settings.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider_presets.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_provider.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_provider_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_provider_test.dart`

**Interfaces:**
- Consumes: nothing from Tasks 2–4.
- Produces:
  - `const copilotEffortLevels` equals `['low', 'medium', 'high', 'xhigh', 'max']`.
  - `String copilotEffort(String raw)` returns the lowercase level or `''`.
  - `Map<String, Object?> copilotSettingsDocument({required String model, required String effort})` uses keys `model` and `effortLevel` and omits empty fields.
  - `Map<String, Object?>? copilotByokDocument(AppProviderConfig provider)` returns null for official providers and when `apiKey` or `baseUrl` is empty. Otherwise `providers[0]` is `{name: teampilot, type: openai, baseUrl, apiKey}` and a non-empty `defaultModel` adds `models: [{id, provider: teampilot}]`.
  - `String copilotLaunchModel({required String model, required AppProviderConfig? provider})` prefixes `teampilot/` only for a complete BYOK provider, and does not double-prefix.
  - `const CopilotProviderCapability({AppProviderCatalog? catalog})` implements `ProviderCapability`, `ManagedProviderCliBindingCapability`, and `SessionHomeMaterializer`.
  - `catalogCli` is `AgentId('copilot')`. `defaultOfficialProviderId` is `github`. `sharedRowId` is null. `presets` is `CopilotProviderPresets.all`. `pickerMode` is `catalogWithCustomEntry`. `supportsModelTiers` is false.
  - `CopilotProviderPresets.byId('github')` and `byId('openai-compatible')`.
  - Env constants `COPILOT_HOME`, `COPILOT_MODEL`, `COPILOT_PROVIDERS_CONFIG`.

- [ ] **Step 1: Write the failing provider test**

Create `test/copilot_provider_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_provider.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_settings.dart';
import 'package:teampilot_agent_copilot/src/provider_presets.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('effort accepts the five Copilot levels only', () {
    expect(copilotEffortLevels, ['low', 'medium', 'high', 'xhigh', 'max']);
    expect(copilotEffort(' HIGH '), 'high');
    expect(copilotEffort('turbo'), '');
  });

  test('settings.json omits empty model and effort', () {
    expect(
      copilotSettingsDocument(model: ' gpt-5.3-codex ', effort: 'max'),
      {'model': 'gpt-5.3-codex', 'effortLevel': 'max'},
    );
    expect(copilotSettingsDocument(model: ' ', effort: 'nope'), isEmpty);
  });

  test('BYOK document requires a key and base URL', () {
    const official = AppProviderConfig(
      id: 'github',
      cli: AgentId('copilot'),
      name: 'GitHub Copilot',
      isOfficial: true,
      apiKey: 'secret',
      baseUrl: 'https://example.test',
    );
    expect(copilotByokDocument(official), isNull);
    const incomplete = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
    );
    expect(copilotByokDocument(incomplete), isNull);
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4.1',
    );
    expect(copilotByokDocument(custom), {
      'providers': [
        {
          'name': 'teampilot',
          'type': 'openai',
          'baseUrl': 'https://api.openai.com/v1',
          'apiKey': 'secret',
        },
      ],
      'models': [
        {'id': 'gpt-4.1', 'provider': 'teampilot'},
      ],
    });
  });

  test('launch model prefixes teampilot/ for BYOK only', () {
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4.1',
    );
    expect(copilotLaunchModel(model: 'gpt-4.1', provider: custom), 'teampilot/gpt-4.1');
    expect(
      copilotLaunchModel(model: 'teampilot/gpt-4.1', provider: custom),
      'teampilot/gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'gpt-5.3-codex', provider: null),
      'gpt-5.3-codex',
    );
  });

  test('presets are github and openai-compatible', () {
    expect(CopilotProviderPresets.all.map((preset) => preset.id), [
      'github',
      'openai-compatible',
    ]);
    final github = CopilotProviderPresets.byId('github')!;
    expect(github.template.isOfficial, isTrue);
    expect(github.template.defaultModel, 'gpt-5.3-codex');
    expect(github.template.cli, const AgentId('copilot'));
    expect(github.template.apiKey, isEmpty);
    final custom = CopilotProviderPresets.byId('openai-compatible')!;
    expect(custom.template.isOfficial, isFalse);
    expect(custom.template.baseUrl, 'https://api.openai.com/v1');
    expect(custom.template.apiKeyField, 'api_key');
    expect(CopilotProviderPresets.byId('missing'), isNull);
  });

  test('provider capability is the static catalog and binding', () {
    const cap = CopilotProviderCapability();
    expect(cap, isA<SessionHomeMaterializer>());
    expect(cap, isA<ManagedProviderCliBindingCapability>());
    expect(cap.catalogCli, const AgentId('copilot'));
    expect(cap.defaultOfficialProviderId, 'github');
    expect(cap.sharedRowId, isNull);
    expect(cap.supportsModelTiers, isFalse);
    expect(cap.hasModelPanel, isFalse);
    expect(cap.supportsDelegate, isFalse);
    expect(cap.supportsOAuthCredentials, isFalse);
    expect(
      cap.pickerMode(CopilotProviderPresets.byId('github')!.template),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
    expect(
      cap.catalogSources.single.modelsFor(provider: null, providerId: 'github'),
      ['gpt-5.3-codex', 'gpt-6-astra', 'claude-haiku-4.5', 'auto'],
    );
    final row = cap.rowTemplate(
      managedProviderId: 'row-1',
      managedProviderName: 'Work',
    );
    expect(row.id, 'row-1');
    expect(row.isOfficial, isTrue);
    expect(row.name, contains('Work'));
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_provider_test.dart`

Expected: FAIL with an import error for `copilot_settings.dart`.

- [ ] **Step 3: Write settings, presets, and the provider**

Create `lib/src/provider/copilot_settings.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Effort values Copilot accepts for `--effort` and `settings.json` `effortLevel`.
const copilotEffortLevels = <String>[
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

/// Returns [raw] when it is a Copilot effort level, otherwise empty.
String copilotEffort(String raw) {
  final value = raw.trim().toLowerCase();
  return copilotEffortLevels.contains(value) ? value : '';
}

/// `settings.json` body for one seat. Empty fields are omitted.
Map<String, Object?> copilotSettingsDocument({
  required String model,
  required String effort,
}) {
  final settings = <String, Object?>{};
  final selected = model.trim();
  if (selected.isNotEmpty) settings['model'] = selected;
  final level = copilotEffort(effort);
  if (level.isNotEmpty) settings['effortLevel'] = level;
  return settings;
}

/// BYOK `providers.json` for one OpenAI-compatible provider row.
///
/// Copilot selects these models as `teampilot/<id>`.
Map<String, Object?>? copilotByokDocument(AppProviderConfig provider) {
  if (provider.isOfficial) return null;
  final apiKey = provider.apiKey.trim();
  final baseUrl = provider.baseUrl.trim();
  if (apiKey.isEmpty || baseUrl.isEmpty) return null;
  final model = provider.defaultModel.trim();
  return {
    'providers': [
      {
        'name': 'teampilot',
        'type': 'openai',
        'baseUrl': baseUrl,
        'apiKey': apiKey,
      },
    ],
    if (model.isNotEmpty)
      'models': [
        {'id': model, 'provider': 'teampilot'},
      ],
  };
}

/// Model id written for [provider]. BYOK models are `teampilot/<id>`.
String copilotLaunchModel({
  required String model,
  required AppProviderConfig? provider,
}) {
  final selected = model.trim();
  if (selected.isEmpty || provider == null || provider.isOfficial) {
    return selected;
  }
  if (copilotByokDocument(provider) == null) return selected;
  if (selected.startsWith('teampilot/')) return selected;
  return 'teampilot/$selected';
}
```

Create `lib/src/provider_presets.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Built-in Copilot provider templates.
///
/// The official row uses the CLI's GitHub login (OS credential store, or
/// `COPILOT_GITHUB_TOKEN` / `GH_TOKEN` / `GITHUB_TOKEN`). The custom row is an
/// OpenAI-compatible BYOK provider written to `providers.json`.
abstract final class CopilotProviderPresets {
  const CopilotProviderPresets._();

  static const all = <AppProviderPreset>[
    AppProviderPreset(
      id: 'github',
      label: 'GitHub Copilot',
      template: AppProviderConfig(
        id: 'github',
        cli: AgentId('copilot'),
        name: 'GitHub Copilot',
        websiteUrl: 'https://github.com/features/copilot',
        category: AppProviderCategory.official,
        isOfficial: true,
        defaultModel: 'gpt-5.3-codex',
        icon: 'copilot',
        notes:
            'Uses the Copilot CLI login on this machine. Sign in with '
            '`copilot login`, or set COPILOT_GITHUB_TOKEN.',
      ),
    ),
    AppProviderPreset(
      id: 'openai-compatible',
      label: 'OpenAI-compatible',
      template: AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('copilot'),
        name: 'OpenAI-compatible',
        category: AppProviderCategory.custom,
        apiKeyField: 'api_key',
        baseUrl: 'https://api.openai.com/v1',
        icon: 'copilot',
        notes:
            'BYOK provider written to the seat\'s providers.json. '
            'The model id is sent as teampilot/<model>.',
      ),
    ),
  ];

  static AppProviderPreset? byId(String id) {
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}
```

Create `lib/src/provider/copilot_provider.dart`:

```dart
import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import 'copilot_settings.dart';

/// Static fallback catalog. Copilot's live list comes from `/model` on an
/// authenticated CLI; the picker also accepts a custom id.
abstract final class CopilotModelCatalog {
  const CopilotModelCatalog._();

  static const knownModels = <String>[
    'gpt-5.3-codex',
    'gpt-6-astra',
    'claude-haiku-4.5',
    'auto',
  ];
}

final class _CopilotCatalogSource implements ModelCatalogSource {
  const _CopilotCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => CopilotModelCatalog.knownModels;
}

/// Official GitHub login plus an OpenAI-compatible BYOK row.
///
/// Session homes set `COPILOT_HOME` and write `settings.json`. A custom
/// provider with an API key and base URL also writes `providers.json`.
final class CopilotProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        ManagedProviderCliBindingCapability,
        SessionHomeMaterializer {
  const CopilotProviderCapability({this.catalog});

  final AppProviderCatalog? catalog;

  static const homeEnvKey = 'COPILOT_HOME';
  static const modelEnvKey = 'COPILOT_MODEL';
  static const providersConfigEnvKey = 'COPILOT_PROVIDERS_CONFIG';

  @override
  AgentId get catalogCli => const AgentId('copilot');

  @override
  String? get defaultOfficialProviderId => 'github';

  @override
  String? get sharedRowId => null;

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final preset = CopilotProviderPresets.byId('github')!.template;
    return preset.copyWith(
      id: managedProviderId,
      name: '${preset.name} ($managedProviderName)',
    );
  }

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) async => const ProviderCatalogSnapshot();

  @override
  bool get hasModelPanel => false;

  @override
  bool get showModelCount => false;

  @override
  bool get supportsDelegate => false;

  @override
  bool get supportsOAuthCredentials => false;

  @override
  bool get usesLlmConfigJsonPreview => false;

  @override
  List<AppProviderPreset> get presets => CopilotProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => const [
    _CopilotCatalogSource(),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  static final Listenable _emptyCatalogUpdates = ChangeNotifier();

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {}

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('copilot').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    final environment = <String, String>{homeEnvKey: configDir};

    final provider = await _resolveProvider(ctx);
    final requested = ctx.member?.model.trim().isNotEmpty == true
        ? ctx.member!.model.trim()
        : (provider?.defaultModel.trim() ?? '');
    final model = copilotLaunchModel(model: requested, provider: provider);
    final effort = copilotEffort(
      ctx.member?.effort.trim().isNotEmpty == true
          ? ctx.member!.effort
          : (ctx.team?.effortForCli(const AgentId('copilot')) ?? ''),
    );
    if (model.isNotEmpty) environment[modelEnvKey] = model;

    final byok = provider == null ? null : copilotByokDocument(provider);
    if (byok != null) {
      final providersPath = delegate.joinWork(configDir, 'providers.json');
      await delegate.writeSettingsFile(
        providersPath,
        byok,
        tool: 'copilot',
        teamId: ctx.team?.id,
        workspaceId: ctx.workspaceId,
      );
      environment[providersConfigEnvKey] = providersPath;
    }

    final settings = copilotSettingsDocument(model: model, effort: effort);
    if (settings.isNotEmpty) {
      final settingsPath = delegate.joinWork(configDir, 'settings.json');
      final existing = Map<String, Object?>.of(
        await delegate.readSettingsFile(settingsPath),
      );
      existing.addAll(settings);
      await delegate.writeSettingsFile(
        settingsPath,
        existing,
        tool: 'copilot',
        teamId: ctx.team?.id,
        workspaceId: ctx.workspaceId,
      );
    }
    return SessionHomeContribution(environment: environment);
  }

  Future<AppProviderConfig?> _resolveProvider(SessionHomeContext ctx) async {
    final catalog = this.catalog;
    if (catalog == null) return null;
    final id = (ctx.member?.provider ?? ctx.resolvedProviderId ?? '').trim();
    if (id.isEmpty) return null;
    return catalog.findById(const AgentId('copilot'), id);
  }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_provider_test.dart`

Expected: PASS, 6 tests.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_settings.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider/copilot_provider.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/provider_presets.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_provider_test.dart
git commit -m "feat: add Copilot provider presets and session home"
```

---

### Task 6: Headless `copilot -p`

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/headless.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_headless_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_headless_test.dart`

**Interfaces:**
- Consumes: `copilotEffort` and `copilotLaunchModel` from Task 5.
- Produces: `CopilotHeadlessCapability({AgentHomeStorage? storage, AppProviderCatalog? providerCatalog, AgentHostEnvironment environment})`.
  - `executable` is `copilot`. `isSupported` is true. `supportsStreaming` is false. `supportsPromptStdin` is true. `streamResultText` returns null.
  - `buildEnvironment` returns `{COPILOT_HOME: configDir}`.
  - Args are `-p`, then `--model` when the launch model is non-empty, then `--effort` when effort is a known level, then `--allow-all` only for `LaunchSecurityPolicy.fullAccess`, then the prompt unless `promptViaStdin` is true.
  - `extractText` returns trimmed stdout.
  - `provision` returns `HeadlessProvisionResult(extraEnvironment: ...)` and never a field named `environment`.

- [ ] **Step 1: Write the failing headless test**

Create `test/copilot_headless_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/capabilities/headless.dart';
import 'package:teampilot_common/agent_id.dart';

const _configDir = '/runtime/copilot';

HeadlessLaunchContext _run({
  String prompt = 'P',
  String model = '',
  String effort = '',
  bool promptViaStdin = false,
  LaunchSecurityPolicy securityPolicy = LaunchSecurityPolicy.ask,
  AppProviderConfig? provider,
}) => HeadlessLaunchContext(
  prompt: prompt,
  model: model,
  effort: effort,
  configDir: _configDir,
  promptViaStdin: promptViaStdin,
  securityPolicy: securityPolicy,
  provider: provider,
);

List<String> _args(HeadlessLaunchContext ctx) => const CopilotHeadlessCapability()
    .buildHeadlessLaunchArgs(ctx)
    .expand((contribution) => contribution.args)
    .toList();

void main() {
  test('headless pins COPILOT_HOME and does not stream', () {
    const cap = CopilotHeadlessCapability();
    expect(cap.isSupported, isTrue);
    expect(cap.executable, 'copilot');
    expect(cap.supportsStreaming, isFalse);
    expect(cap.supportsPromptStdin, isTrue);
    expect(cap.streamResultText('{"text":"x"}'), isNull);
    expect(cap.configFiles(_run()), isEmpty);
    expect(cap.buildEnvironment(_run()), {'COPILOT_HOME': _configDir});
    expect(
      cap.extractText(ProcessResult(0, 0, '  hello \n', '')),
      'hello',
    );
  });

  test('ask policy passes model, effort, and prompt without --allow-all', () {
    expect(
      _args(_run(model: 'gpt-5.3-codex', effort: 'high')),
      containsAllInOrder(['-p', '--model', 'gpt-5.3-codex', '--effort', 'high', 'P']),
    );
    expect(_args(_run()), isNot(contains('--allow-all')));
    expect(_args(_run(effort: 'turbo')), isNot(contains('--effort')));
  });

  test('full access adds --allow-all and stdin omits the prompt arg', () {
    final full = _args(
      _run(securityPolicy: LaunchSecurityPolicy.fullAccess, model: 'auto'),
    );
    expect(full, contains('--allow-all'));
    expect(full, contains('P'));
    final stdin = _args(_run(promptViaStdin: true, model: 'auto'));
    expect(stdin, isNot(contains('P')));
    expect(stdin, contains('-p'));
  });

  test('BYOK rewrites the model flag to teampilot/<id>', () {
    const provider = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
    );
    expect(
      _args(_run(model: 'gpt-4.1', provider: provider)),
      containsAllInOrder(['--model', 'teampilot/gpt-4.1']),
    );
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_headless_test.dart`

Expected: FAIL with an import error for `headless.dart`.

- [ ] **Step 3: Write `lib/src/capabilities/headless.dart`**

```dart
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../provider/copilot_settings.dart';

/// One-shot Copilot via `copilot -p`.
///
/// `COPILOT_HOME` points at the temp config dir. Model and effort are written
/// to `settings.json` and also passed as flags. Full access passes
/// `--allow-all`, which is the CLI's non-interactive form of `/allow-all`.
final class CopilotHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const CopilotHeadlessCapability({
    this.storage,
    this.providerCatalog,
    this.environment = const AgentHostEnvironment.standard(),
  });

  @override
  final AgentHostEnvironment environment;

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  static const homeEnvKey = 'COPILOT_HOME';

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => false;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => 'copilot';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    homeEnvKey: context.configDir,
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('copilot'),
    );
    yield const CliLaunchArgContribution(
      key: 'copilot-headless-command',
      phase: LaunchArgPhase.command,
      args: ['-p'],
    );
    final model = copilotLaunchModel(model: ctx.model, provider: ctx.provider);
    if (model.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-model',
        phase: LaunchArgPhase.behavior,
        args: ['--model', model],
      );
    }
    final effort = copilotEffort(ctx.effort);
    if (effort.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-effort',
        phase: LaunchArgPhase.behavior,
        args: ['--effort', effort],
      );
    }
    if (ctx.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      yield const CliLaunchArgContribution(
        key: 'copilot-headless-permission',
        phase: LaunchArgPhase.behavior,
        args: ['--allow-all'],
      );
    }
    if (!ctx.promptViaStdin && ctx.prompt.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: [ctx.prompt],
      );
    }
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String? streamResultText(String line) => null;

  @override
  String extractText(ProcessResult result) =>
      (result.stdout as String? ?? '').trim();

  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);
    final model = copilotLaunchModel(model: ctx.model, provider: ctx.provider);
    final settings = copilotSettingsDocument(model: model, effort: ctx.effort);
    if (settings.isNotEmpty) {
      await writeJson(
        fs.pathContext.join(ctx.configDir, 'settings.json'),
        settings,
      );
    }
    final provider = ctx.provider;
    final byok = provider == null ? null : copilotByokDocument(provider);
    final extra = <String, String>{};
    if (byok != null) {
      final path = fs.pathContext.join(ctx.configDir, 'providers.json');
      await writeJson(path, byok);
      extra['COPILOT_PROVIDERS_CONFIG'] = path;
    }
    if (model.isNotEmpty) extra['COPILOT_MODEL'] = model;
    return HeadlessProvisionResult(extraEnvironment: extra);
  }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_headless_test.dart`

Expected: PASS, 4 tests. `UserExtraArgsProvider` may append nothing when extra args are empty. The ordered expectations above still hold.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/headless.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_headless_test.dart
git commit -m "feat: add Copilot headless copilot -p"
```

---

### Task 7: Seat capabilities

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/defaults.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/executable.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/session.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/ai_history_capability.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/session_usage.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/native_commands.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_seat_capabilities_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_seat_capabilities_test.dart`

**Interfaces:**
- Consumes: `InMemoryFilesystem` from Task 4.
- Produces:
  - `CopilotTeamBehavior`: every bool is false and `doneEventNames` is empty. `requiresPtyFallback` is false.
  - `CopilotChatInteraction`: `normalize` returns null, structured ask/approval are false, `answerKind` is `AskUserAnswerKind.none`, `approvalKind` is `ExitPlanApprovalKind.none`.
  - `CopilotTerminalBehavior`: `usesFullScreenInput` is false, interrupt steps are `['\x03']`, `startupDeadline` is 15 seconds.
  - `CopilotWorkspaceBaseInfo.buildWorkspaceAccessArgs` is empty.
  - `CopilotNativeCommands.commands` names, in order: `compact`, `plan`, `goal`, `context`, `usage`, `model`, `review`, `research`.
  - `CopilotPluginCapability`: `supported` empty, `consumesMarketplaces` false, `pluginsSubdir` `plugins`, `pluginsRepresentation` `ResourceRepresentation.linkedDirectory`, `runtimeOwnership` `PluginRuntimeOwnership.teamPilot`, `writesAssembledMcp` false.
  - `const CopilotExecutableCapability()`: `npmPackage` `@github/copilot`, `executableName` `copilot`, `displayName` `GitHub Copilot`, `labelKey` `copilot.displayName`, `preferencesPathKey` `copilot`.
  - `CopilotCliSessionCapability.configDirEnvKeys` is `['HOME', 'USERPROFILE', 'COPILOT_HOME']`.
  - `CopilotAiHistoryCapability.sessionEnv(toolRoot: '/seat')` is `{COPILOT_HOME: /seat}`. `binding` is `ResumeBinding.postCaptured`. `adapter.id` is `copilot`. `locate` returns null.
  - `CopilotSessionUsageCapability.discoverUsageSources` returns an empty list.

- [ ] **Step 1: Write the failing seat test**

Create `test/copilot_seat_capabilities_test.dart`:

```dart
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
    expect(plugins.pluginsRepresentation, ResourceRepresentation.linkedDirectory);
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
      ['compact', 'plan', 'goal', 'context', 'usage', 'model', 'review', 'research'],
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

    final usage = await const CopilotSessionUsageCapability().discoverUsageSources(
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
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_seat_capabilities_test.dart`

Expected: FAIL with an import error for `defaults.dart`.

- [ ] **Step 3: Write the seat capability files**

Create `lib/src/capabilities/executable.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// GitHub Copilot CLI identity and the official npm installer (`@github/copilot`).
final class CopilotExecutableCapability extends NpmInstallerCapability
    implements CliExecutableCapability {
  const CopilotExecutableCapability();

  static const packageName = '@github/copilot';

  @override
  String get npmPackage => packageName;

  @override
  String get executableName => 'copilot';

  @override
  String get displayName => 'GitHub Copilot';

  @override
  String get labelKey => 'copilot.displayName';

  @override
  String get defaultExecutableName => 'copilot';

  @override
  String get preferencesPathKey => 'copilot';

  @override
  Future<String?> locateRemote(SshCommandRunner run) =>
      const DefaultRemoteCliLocator('copilot').locate(run);

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        fieldKey: 'copilot-cli-executable-path-field',
        browseKey: 'copilot-cli-executable-path-browse-button',
        resetKey: 'copilot-cli-executable-path-reset-button',
        debouncerTag: 'copilot_cli_executable_path',
        installKey: 'copilot-cli-install-button',
        showDividerBelow: true,
      );
}
```

Create `lib/src/capabilities/session.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// ACP owns the transcript. `COPILOT_HOME` is the isolated config directory.
final class CopilotCliSessionCapability extends NoopCliSessionCapability {
  const CopilotCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'COPILOT_HOME',
  ];
}
```

Create `lib/src/native_commands.dart`:

```dart
export 'capabilities/defaults.dart' show CopilotNativeCommands;
```

Create `lib/src/session_usage.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Live usage comes from ACP `usage_update` ([CopilotAcpUsageLog]).
///
/// Copilot does not publish a stable per-session token transcript that
/// TeamPilot can scan, so this capability discovers no files.
final class CopilotSessionUsageCapability implements SessionUsageCapability {
  const CopilotSessionUsageCapability();

  @override
  Future<List<SessionUsageSource>> discoverUsageSources(
    UsageScanContext ctx,
  ) async => const [];

  @override
  Future<UsageScanResult> scanUsageSource({
    required UsageScanContext ctx,
    required SessionUsageSource source,
    required UsageCursor? cursor,
  }) async {
    return UsageScanResult(
      events: const [],
      nextCursor: cursor ?? UsageCursor.empty,
    );
  }
}
```

Create `lib/src/ai_history_capability.dart`:

```dart
import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Copilot history is the app-owned ACP transcript. The CLI's session files
/// under `COPILOT_HOME` are not parsed.
final class CopilotAiHistoryCapability implements AiHistoryCapability {
  const CopilotAiHistoryCapability();

  static const _resolvers = SharedToolCallResolvers();

  @override
  Future<AiTranscriptBundle?> locate(SessionHistoryContext ctx) async => null;

  @override
  AiTranscriptAdapter get adapter => const CopilotAiTranscriptAdapter();

  @override
  AiTranscriptLineAppend? get lineAppend => null;

  @override
  AiTranscriptPageReader? get pageReader => null;

  @override
  Future<String?> resolveParentTranscriptPath(SessionHistoryContext ctx) =>
      Future.value();

  @override
  Future<String?> liveCacheToken(SessionHistoryContext ctx) => Future.value();

  @override
  AiTranscriptIncrementalRefresher? get incrementalRefresher => null;

  @override
  String get tailFallbackPrefix => 'copilot';

  @override
  Set<String> get subagentToolNames => const {};

  @override
  SubagentSideResolver get subagentSideResolver =>
      const NullSubagentSideResolver();

  @override
  ToolResultEnricher get toolResultEnricher => const NoOpToolResultEnricher();

  @override
  Map<String, String> sessionEnv({String? toolRoot}) {
    if (toolRoot == null || toolRoot.isEmpty) return const {};
    return {'COPILOT_HOME': toolRoot};
  }

  @override
  ResumeBinding get binding => ResumeBinding.postCaptured;

  @override
  Future<String?> detectNativeId(ResumeContext ctx) async => null;

  @override
  AiEditToolTargetResolver get editResolver => _resolvers.editResolver;

  @override
  AiToolFileTargetResolver get fileResolver => _resolvers.fileResolver;

  @override
  AiShellToolTargetResolver get shellResolver => _resolvers.shellResolver;

  @override
  AiToolCallCategoryResolver get categoryResolver =>
      _resolvers.categoryResolver;
}

final class CopilotAiTranscriptAdapter implements AiTranscriptAdapter {
  const CopilotAiTranscriptAdapter();

  @override
  String get id => 'copilot';

  @override
  Future<List<AiMessage>> parse(AiTranscriptBundle bundle) async => const [];
}
```

Create `lib/src/capabilities/defaults.dart` with `CopilotTeamBehavior`, `CopilotChatInteraction`, `CopilotTerminalBehavior`, `CopilotWorkspaceBaseInfo`, `CopilotNativeCommands`, and `CopilotPluginCapability` using these exact members:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class CopilotTeamBehavior implements TeamBehaviorCapability {
  const CopilotTeamBehavior();

  @override
  bool get supportsNativeTeam => false;

  @override
  bool get longBlockingWaitForMessage => false;

  @override
  bool get supportsLocalStdioBridge => false;

  @override
  Set<String> get doneEventNames => const {};

  @override
  bool get requiresPtyFallback => false;

  @override
  bool get usesDoorbellPush => false;

  @override
  bool get defaultForceWaitBeforeStop => false;

  @override
  bool get usesRosterActivity => false;

  @override
  bool get usesShellActivity => false;
}

final class CopilotChatInteraction
    implements ChatInteractionCapability, RuntimeEventCapability {
  const CopilotChatInteraction();

  @override
  AgentStatusEvent? normalize(Map<String, Object?> body) => null;

  @override
  RuntimeEventEnvelopeDraft? normalizeRuntimeEvent(
    Map<String, Object?> raw,
    RuntimeSeatKey seat,
    DateTime occurredAt,
  ) => null;

  @override
  RuntimeCorrelationStrength get promptCorrelationStrength =>
      RuntimeCorrelationStrength.exact;

  @override
  List<HookEntry> managedHookEntries(RuntimeEventHookContext context) =>
      const [];

  @override
  bool get supportsStructuredAsk => false;

  @override
  bool get supportsInChatAnswer => false;

  @override
  bool get supportsMultiSelectInChat => false;

  @override
  bool get supportsMultiQuestionInChat => false;

  @override
  bool get supportsInChatPermissionReply => false;

  @override
  AskUserAnswerKind get answerKind => AskUserAnswerKind.none;

  @override
  bool get supportsInChatApproval => false;

  @override
  ExitPlanApprovalKind get approvalKind => ExitPlanApprovalKind.none;
}

final class CopilotTerminalBehavior implements TerminalBehaviorCapability {
  const CopilotTerminalBehavior();

  @override
  bool get supportsTurnInterrupt => true;

  @override
  TurnInterruptPlan get interruptPlan =>
      const TurnInterruptPlan(steps: ['\x03']);

  @override
  bool get usesFullScreenInput => false;

  @override
  Duration get fullScreenPasteSettleDelay => const Duration(milliseconds: 10);

  @override
  bool get usesGridPasteAck => false;

  @override
  bool get usesHookSubmitAck => false;

  @override
  bool get usesPasteBaseline => false;

  @override
  int get pasteZoneBottomPad => 0;

  @override
  TerminalPathDropBehavior get pathDropBehavior =>
      TerminalPathDropBehavior.defaultFor(usesFullScreenInput: false);

  @override
  FullscreenCrAckStrategy get fullscreenCrAckStrategy =>
      FullscreenCrAckStrategy.anchorCellClears;

  @override
  bool get mentionAutocompletePopup => false;

  @override
  FullscreenInputReadiness get inputReadiness =>
      FullscreenInputReadiness.bootFrameOnly;

  @override
  Duration get startupDeadline => const Duration(seconds: 15);
}

final class CopilotWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const CopilotWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) => const [];
}

final class CopilotNativeCommands implements NativeCommandCapability {
  const CopilotNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(
      name: 'compact',
      description: NativeCommandDescription.compact,
      argumentHint: '[instructions]',
    ),
    NativeCommand(
      name: 'plan',
      description: NativeCommandDescription.plan,
    ),
    NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
    ),
    NativeCommand(
      name: 'context',
      descriptionText: 'Show the context window for this session',
    ),
    NativeCommand(
      name: 'usage',
      descriptionText: 'Show Copilot usage for this session',
    ),
    NativeCommand(
      name: 'model',
      descriptionText: 'Show or change the model',
      argumentHint: '[model]',
    ),
    NativeCommand(
      name: 'review',
      descriptionText: 'Review the current changes',
    ),
    NativeCommand(
      name: 'research',
      descriptionText: 'Research the codebase before editing',
    ),
  ];
}

final class CopilotPluginCapability implements PluginCapability {
  const CopilotPluginCapability();

  @override
  bool get writesAssembledMcp => false;

  @override
  PluginRuntimeOwnership get runtimeOwnership =>
      PluginRuntimeOwnership.teamPilot;

  @override
  PluginManifestPaths? get manifestPaths => null;

  @override
  List<String> get memberPluginsSubpath => const ['plugins'];

  @override
  Set<PluginComponentKind> get supported => const {};

  @override
  Future<void> provision(PluginProvisionContext ctx) async {}

  @override
  bool get consumesMarketplaces => false;

  @override
  bool get needsSharedPluginDepsBeforeReconcile => false;

  @override
  Future<void> seedSharedPluginDeps({
    required AgentWritableFileSystem homeFs,
    required String homeRoot,
  }) async {}

  @override
  String get pluginsSubdir => 'plugins';

  @override
  ResourceRepresentation get pluginsRepresentation =>
      ResourceRepresentation.linkedDirectory;
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_seat_capabilities_test.dart`

Expected: PASS, 3 tests.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/defaults.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/executable.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/capabilities/session.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/ai_history_capability.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/session_usage.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/native_commands.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_seat_capabilities_test.dart
git commit -m "feat: add Copilot seat capabilities"
```

---

### Task 8: CliTool, kernel descriptor, and legacy definition

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_cli_tool.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_descriptor.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_definition.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/lib/teampilot_agent_copilot.dart`
- Create: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_agent_descriptor_test.dart`
- Test: `client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_agent_descriptor_test.dart`

**Interfaces:**
- Consumes: every capability class from Tasks 2–7. `CopilotProviderCapability` is not placed on the CliTool. The host attaches it in Task 10.
- Produces:
  - `const CopilotCliTool()` with `id == AgentId('copilot')` and `isLaunchSupported == true`.
  - Its `capabilities` include executable, session, team, terminal, plugin, chat interaction, the same object as runtime events, `DefaultSkillCapability`, native commands, history, session usage, `UserExtraArgsProvider`, prompt, MCP, hook writer, workspace, `AcpAskFullAccessCliLaunchSecurityCapability`, ACP, and `CopilotAcpUsageLog`. They do not include `StaticHookImportCapability` or `CopilotProviderCapability`.
  - `const CopilotAgentDescriptor()` with manifest `engineId` `copilot`, `flavorId` `default`, `ptyFallback` false, protocols `{acp, headless}`, transports `{localPipe, sshExec}`, and launches `(acp, localPipe)`, `(acp, sshExec)`, `(headless, localPipe)`.
  - `createExecutablePolicy()` returns `defaultExecutableName` `copilot`, `preferencesPathKey` `copilot`, `labelKey` `copilot.displayName`.
  - `createDefinition` prepends `StaticProtocolCapability(acp)`, `StaticProtocolCapability(headless)`, and `StaticTransportCapability` of those three launches, then the tool capabilities plus one `CopilotHeadlessCapability`, then host capabilities whose `runtimeType` is not already present.
  - `CopilotAgentDefinition` annotated `@TeampilotAgent(id: 'copilot', displayName: 'GitHub Copilot', icon: 'packages/teampilot_agent_copilot/assets/copilot.svg')`. Its metadata `transport` is `{'pty'}`, `usageCategory` is `cli`, `iconKey` is `copilot`, `usageColor` is `0xFF1F2328`.
  - Barrel `lib/teampilot_agent_copilot.dart` exports the definition, descriptor, CliTool, ACP, hooks, MCP, prompt, presets, provider, settings, defaults, executable, headless, session, history, session usage, and native commands.

- [ ] **Step 1: Write the failing descriptor test**

Create `test/copilot_agent_descriptor_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('manifest is ACP and headless with no PTY fallback', () {
    const descriptor = CopilotAgentDescriptor();
    final manifest = descriptor.manifest;
    expect(descriptor.id, const AgentId('copilot'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'copilot');
    expect(manifest.flavorId, 'default');
    expect(manifest.ptyFallback, isFalse);
    expect(manifest.supportedProtocols, {
      AgentProtocol.acp,
      AgentProtocol.headless,
    });
    expect(manifest.supportedProtocols.contains(AgentProtocol.tui), isFalse);
    expect(manifest.supportedTransports, {
      ExecutionTransport.localPipe,
      ExecutionTransport.sshExec,
    });
    expect(manifest.compatibleLaunches, {
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.sshExec,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.headless,
        transport: ExecutionTransport.localPipe,
      ),
    });
    expect(manifest.metadata.displayName, 'GitHub Copilot');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_copilot/assets/copilot.svg',
    );
    expect(manifest.metadata.iconKey, 'copilot');
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.usageColor, 0xFF1F2328);

    final policy = descriptor.createExecutablePolicy();
    expect(policy.defaultExecutableName, 'copilot');
    expect(policy.preferencesPathKey, 'copilot');
    expect(policy.labelKey, 'copilot.displayName');
  });

  test('package capabilities include ACP and exclude the provider', () {
    const tool = CopilotCliTool();
    expect(tool.id, const AgentId('copilot'));
    expect(tool.isLaunchSupported, isTrue);
    final types = tool.capabilities.map((capability) => capability.runtimeType).toSet();
    expect(types, contains(CopilotAcpCapability));
    expect(types, contains(CopilotAcpUsageLog));
    expect(types, contains(CopilotHookWriter));
    expect(types, contains(AcpAskFullAccessCliLaunchSecurityCapability));
    expect(types, contains(DefaultSkillCapability));
    expect(types, isNot(contains(CopilotProviderCapability)));
    expect(types, isNot(contains(StaticHookImportCapability)));
  });

  test('legacy definition keeps the pty transport bit', () {
    final definition = CopilotAgentDefinition(
      AgentContext(
        ports: AgentPorts(
          storage: _Stub(),
          fileSystem: _Stub(),
          processRunner: _Stub(),
          modelCatalog: _Stub(),
          acpRuntime: _Stub(),
          hookRuntime: _Stub(),
          localization: _Stub(),
          logger: _Stub(),
        ),
      ),
    );
    expect(definition.id, const AgentId('copilot'));
    expect(definition.metadata.displayName, 'GitHub Copilot');
    expect(definition.metadata.transport, {'pty'});
    expect(definition.metadata.iconKey, 'copilot');
    expect(definition.metadata.usageColor, 0xFF1F2328);
    expect(definition.metadata.usageCategory, 'cli');
  });
}

final class _Stub
    implements
        AgentStorage,
        AgentFileSystem,
        AgentProcessRunner,
        AgentModelCatalog,
        AgentAcpRuntime,
        AgentHookRuntime,
        AgentLocalization,
        AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  String homeDirectory() => '/tmp';
  @override
  Map<String, Object?>? readJson(String path) => null;
  @override
  void writeJson(String path, Map<String, Object?> value) {}
  @override
  p.Context get pathContext => p.posix;
  @override
  PathAddressing get addressing => PathAddressing.posix;
  @override
  Future<AgentFileStat> stat(String path) async => _StubStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> atomicWrite(String path, String content) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) => (exitCode: 0, stdout: '', stderr: '');
  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
  @override
  String? locateAdapter(AgentId id) => null;
  @override
  String renderGlueScript(String hookId, String event, String command) => '';
  @override
  String label(String key) => key;
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _StubStat implements AgentFileStat {
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_agent_descriptor_test.dart`

Expected: FAIL because `package:teampilot_agent_copilot/teampilot_agent_copilot.dart` does not exist.

- [ ] **Step 3: Write the tool, descriptor, definition, and barrel**

Create `lib/src/copilot_cli_tool.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'ai_history_capability.dart';
import 'capabilities/defaults.dart';
import 'capabilities/executable.dart';
import 'capabilities/session.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'session_usage.dart';

/// GitHub Copilot CLI.
///
/// ACP-only: the CLI is launched as `copilot --acp --stdio` and never as a PTY.
/// Provider, ACP settings, and member-config inspection stay host-side.
final class CopilotCliTool implements CliToolDefinition {
  const CopilotCliTool({
    this.teamBehavior = const CopilotTeamBehavior(),
    this.executable = const CopilotExecutableCapability(),
    this.session = const CopilotCliSessionCapability(),
    this.terminalBehavior = const CopilotTerminalBehavior(),
    this.plugin = const CopilotPluginCapability(),
    this.chatInteraction = const CopilotChatInteraction(),
    this.runtimeEvents = const CopilotChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const CopilotNativeCommands(),
    this.aiHistory = const CopilotAiHistoryCapability(),
    this.sessionUsage = const CopilotSessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const CopilotPromptCapability(),
    this.mcp = const CopilotMcpCapability(),
    this.hookWriter = const CopilotHookWriter(),
    this.workspaceBaseInfo = const CopilotWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.acp = const CopilotAcpCapability(),
    this.usageLog = const CopilotAcpUsageLog(),
  });

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final TeamBehaviorCapability teamBehavior;
  final TerminalBehaviorCapability terminalBehavior;
  final PluginCapability plugin;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final AiHistoryCapability aiHistory;
  final CopilotSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final CopilotAcpUsageLog usageLog;

  @override
  AgentId get id => const AgentId('copilot');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    executable,
    session,
    teamBehavior,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    skill,
    nativeCommands,
    aiHistory,
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    workspaceBaseInfo,
    launchSecurity,
    acp,
    usageLog,
  ];
}
```

Create `lib/src/copilot_agent_descriptor.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/headless.dart';
import 'copilot_cli_tool.dart';

final _copilotLaunches = <ProtocolTransportPair>{
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.sshExec,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.headless,
    transport: ExecutionTransport.localPipe,
  ),
};

final _copilotManifest = AgentManifest(
  engineId: 'copilot',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  ptyFallback: false,
  compatibleLaunches: _copilotLaunches,
  requiredPorts: const {AgentCapabilitySource},
  capabilities: const [
    CapabilitySpec(
      key: CapabilityKey<ProtocolCapability>(),
      cardinality: CapabilityCardinality.orderedMany,
      stage: CapabilityStage.start,
      roles: {
        ProductRole.simple,
        ProductRole.teamMember,
        ProductRole.headless,
        ProductRole.automation,
      },
    ),
    CapabilitySpec(
      key: CapabilityKey<TransportCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {
        ProductRole.simple,
        ProductRole.teamMember,
        ProductRole.headless,
        ProductRole.automation,
      },
    ),
  ],
  metadata: AgentMetadata(
    displayName: 'GitHub Copilot',
    icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
    usageCategory: 'cli',
    iconKey: 'copilot',
    fallbackIconKey: 'workspace',
    usageColor: 0xFF1F2328,
  ),
);

@TeampilotAgentDescriptor(
  id: 'copilot',
  displayName: 'GitHub Copilot',
  icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
)
final class CopilotAgentDescriptor implements AgentDescriptor {
  const CopilotAgentDescriptor();

  @override
  AgentId get id => const AgentId('copilot');

  @override
  AgentManifest get manifest => _copilotManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'copilot',
    preferencesPathKey: 'copilot',
    labelKey: 'copilot.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(AgentExecutionEnvironmentServices)
        ? context.services.require<AgentExecutionEnvironmentServices>()
        : null;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = const CopilotCliTool();
    final headless = CopilotHeadlessCapability(
      storage: host?.storage,
      providerCatalog: host?.providerCatalog,
      environment: environment,
    );
    final packageCapabilities = <AgentCapability>[
      ...tool.capabilities,
      headless,
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _CopilotRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_copilotLaunches),
        ...packageCapabilities,
        ...services
            .capabilitiesFor(id)
            .where(
              (capability) => !packageTypes.contains(capability.runtimeType),
            ),
      ]),
    );
  }
}

final class _CopilotRuntimeDefinition implements AgentDefinition {
  const _CopilotRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('copilot');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
```

Create `lib/src/copilot_agent_definition.dart`:

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp.dart';
import 'ai_history_capability.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'session_usage.dart';

@TeampilotAgent(
  id: 'copilot',
  displayName: 'GitHub Copilot',
  icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
)
final class CopilotAgentDefinition implements AgentDefinition {
  CopilotAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('copilot');

  @override
  Iterable<AgentCapability> get capabilities => const [
    CopilotPromptCapability(),
    CopilotAiHistoryCapability(),
    CopilotHookWriter(),
    CopilotAcpCapability(),
    CopilotSessionUsageCapability(),
    CopilotMcpCapability(),
    copilotHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'GitHub Copilot',
    icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'copilot',
    usageColor: 0xFF1F2328,
  );
}
```

Create `lib/teampilot_agent_copilot.dart`:

```dart
export 'src/acp.dart';
export 'src/ai_history_capability.dart';
export 'src/capabilities/defaults.dart';
export 'src/capabilities/executable.dart';
export 'src/capabilities/headless.dart';
export 'src/capabilities/session.dart';
export 'src/copilot_agent_definition.dart';
export 'src/copilot_agent_descriptor.dart';
export 'src/copilot_cli_tool.dart';
export 'src/hook_support.dart';
export 'src/hook_writer.dart';
export 'src/mcp.dart';
export 'src/native_commands.dart';
export 'src/prompt.dart';
export 'src/provider/copilot_provider.dart';
export 'src/provider/copilot_settings.dart';
export 'src/provider_presets.dart';
export 'src/session_usage.dart';
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot test/copilot_agent_descriptor_test.dart`

Expected: PASS, 3 tests.

Then run the whole package:

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot`

Expected: PASS, every package test from Tasks 1–8.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_cli_tool.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_descriptor.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/src/copilot_agent_definition.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/lib/teampilot_agent_copilot.dart \
  client/packages/teampilot-agents/teampilot-agent-copilot/test/copilot_agent_descriptor_test.dart
git commit -m "feat: register the Copilot descriptor and definition"
```

---

### Task 9: Bundle discovery and generated catalogs

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.yaml` after the `teampilot_agent_codebuddy` path block
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_manifest.dart` after the codebuddy import
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/built_in_capabilities.dart` after the codebuddy export
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_descriptors_content_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` (generated)
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_descriptors.g.dart` (generated)

**Interfaces:**
- Consumes: `CopilotAgentDefinition` and `CopilotAgentDescriptor` exported by the Task 8 barrel.
- Produces: generated catalogs whose id list is the 12-id order in Global Constraints, with class names `CopilotAgentDefinition` and `CopilotAgentDescriptor`.

- [ ] **Step 1: Update the content tests so they fail on the current 11-id catalogs**

In `register_all_content_test.dart`, insert `'copilot',` immediately after `'codebuddy',` in `_builtInIds`. Add `'copilot': 'CopilotAgentDefinition',` immediately after the codebuddy entry in `_expectedClasses`. Change `hasLength(11)` to `hasLength(12)`. Change the test name `createAgentDefinitions emits all 11 built-in definitions` to `createAgentDefinitions emits all 12 built-in definitions`.

In `agent_descriptors_content_test.dart`, insert `'copilot',` immediately after `'codebuddy',` in `_expectedIds`. Change the test name `generated registry constructs all eleven definitions` to `generated registry constructs all twelve definitions`.

- [ ] **Step 2: Run the bundle tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/register_all_content_test.dart test/agent_descriptors_content_test.dart`

Expected: FAIL because the generated files still list 11 ids and do not contain `copilot`.

- [ ] **Step 3: Wire the bundle and regenerate**

In `pubspec.yaml`, after the `teampilot_agent_codebuddy` path dependency, add:

```yaml
  teampilot_agent_copilot:
    path: ../teampilot-agent-copilot
```

In `lib/agent_manifest.dart`, after the codebuddy import, add:

```dart
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
```

In `lib/built_in_capabilities.dart`, after the codebuddy export, add:

```dart
export 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
```

Regenerate from the bundle directory:

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle
dart pub get
dart run build_runner build --delete-conflicting-outputs
```

Expected: `register_all.g.dart` contains `CopilotAgentDefinition(context)` and `common.AgentId('copilot')`. `agent_descriptors.g.dart` contains `CopilotAgentDescriptor` and the same id. Both lists stay sorted with `copilot` between `codebuddy` and `codex`. Do not hand-edit the generated files unless `build_runner` fails. If it fails, fix the annotation or the barrel export and run the same command again.

- [ ] **Step 4: Run the bundle tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/register_all_content_test.dart test/agent_descriptors_content_test.dart`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add \
  client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.yaml \
  client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.lock \
  client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_manifest.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle/lib/built_in_capabilities.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_descriptors.g.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_descriptors_content_test.dart
git commit -m "feat: generate the Copilot agent catalogs"
```

---

### Task 10: Host capabilities and the 12-agent gates

**Files:**
- Modify: `client/lib/services/host/app_host_capabilities.dart` — insert the copilot map entry after the `codebuddy` entry (around line 405)
- Modify: `client/test/agent_modularity_test.dart`
- Modify: `client/test/models/team_config_cli_tool_test.dart`
- Modify: `client/test/models/hook_support_equivalence_test.dart`
- Modify: `client/test/services/storage/cache_layout_equivalence_test.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`
- Modify: `client/test/app/agent_runtime/composition_test.dart`
- Modify: `client/test/integration/support/cli_test_profile.dart`
- Modify: `client/test/widgets/cli/cli_brand_icon_test.dart`
- Modify: `client/test/services/cli/registry/cli_tool_registry_test.dart`

**Interfaces:**
- Consumes: `CopilotProviderCapability` and `copilotHookSupport` from the bundle export added in Task 9. `app_host_capabilities.dart` already imports `package:teampilot_agents_bundle/built_in_capabilities.dart`. Do not add a direct `package:teampilot_agent_copilot` import under `client/lib`.
- Produces: host capabilities for `AgentId('copilot')`: `const CopilotProviderCapability()`, `const DefaultMemberConfigInspection()`, `const DefaultAcpSettingsCapability(usesSeparateAdapter: false)`, `copilotHookSupport`, `const CacheLayoutCapability([])`. No bootstrap adapter.

- [ ] **Step 1: Update the client tests so the current 11-agent tree fails them**

`client/test/agent_modularity_test.dart`: add `'copilot',` after `'codebuddy',` in `_builtInAgentIds`.

`client/test/models/team_config_cli_tool_test.dart`: change `builtInAgentIds length is 11 after adding grok` and `expect(..., 11)` to 12. Add this test next to the grok round-trip test:

```dart
test('AgentId has a copilot value that parses round-trip', () {
  expect(const AgentId('copilot').value, 'copilot');
  expect(tryDecodeAgentId('copilot'), const AgentId('copilot'));
  expect(tryDecodeAgentId('Copilot'), const AgentId('copilot'));
});
```

`client/test/app/agent_runtime/composition_test.dart`: change `hasLength(11)` to `hasLength(12)`.

`client/test/services/cli/agent_registration_test.dart`: insert `'copilot',` after `'codebuddy',` in the id list. Change both `11` counts in that test to `12`. Change the test name to `built-in definitions register all 12 identities`. Add:

```dart
test('copilot is ACP-only and has no TUI protocol', () {
  final catalog = AgentCatalog.instance;
  expect(catalog.launchesAcpOnly(const AgentId('copilot')), isTrue);
  expect(
    catalog.supportsProtocol(const AgentId('copilot'), AgentProtocol.tui),
    isFalse,
  );
  expect(
    catalog.supportsProtocol(const AgentId('copilot'), AgentProtocol.acp),
    isTrue,
  );
  expect(catalog.supportsPtyFallback(const AgentId('copilot')), isFalse);
});
```

`client/test/services/cli/registry/cli_tool_registry_test.dart`: inside `launchesAcpOnly marks only ACP-only CLIs`, after the codebuddy expectation, add:

```dart
expect(registry.launchesAcpOnly(const AgentId('copilot')), isTrue);
```

`client/test/widgets/cli/cli_brand_icon_test.dart`: rename `all 11 CLIs resolve presentation through the registry` to `all 12 CLIs resolve presentation through the registry`.

`client/test/services/storage/cache_layout_equivalence_test.dart`: add `'copilot': [],` immediately after `'codebuddy': [],`.

`client/test/integration/support/cli_test_profile.dart`: in `forTool`, add `'copilot' => _copilot,` immediately after `'codebuddy' => _codebuddy,`. After `_codebuddy`, add:

```dart
/// Copilot is ACP-only (`copilot --acp --stdio`), so it stays outside the
/// mock-gateway matrix until an ACP harness lands.
static final CliTestProfile _copilot = CliTestProfile(
  tool: const AgentId('copilot'),
  wire: CliTestWire.openaiChat,
  binaryName: 'copilot',
  resolveBinary: () => whichOnPath('copilot'),
  toolName: mapShortMcpToolRef,
  assistantVisibleMarkers: const [markA1, markA2, markA3],
  bootToPrompt: bootToPromptStub,
  dismissBootGates: dismissBootGatesStub,
  gatewayRedirectNotes:
      'N/A: copilot targets ACP (`copilot --acp --stdio`), not the '
      'mock-gateway matrix.',
);
```

`client/test/models/hook_support_equivalence_test.dart`: add a copilot entry to every event Copilot supports. Do not add one for `HookEvent.stopFailure` or `HookEvent.shellCommandRequest`.

Insert this entry before the closing of `HookEvent.sessionStart`, after the grok entry:

```dart
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'sessionStart',
    ),
```

Use the same shape for the other events, with these `nativeEvent` strings:

| Event | nativeEvent |
| --- | --- |
| `sessionEnd` | `sessionEnd` |
| `userPromptSubmit` | `userPromptSubmitted` |
| `preToolUse` | `preToolUse` |
| `postToolUse` | `postToolUse` |
| `postToolUseFailure` | `postToolUseFailure` |
| `permissionRequest` | `permissionRequest` |
| `stop` | `agentStop` |
| `subagentStart` | `subagentStart` |
| `subagentStop` | `subagentStop` |
| `preCompact` | `preCompact` |
| `notification` | `notification` |

`permissionRequest` has no grok row. Insert the copilot entry after the opencode `permission.asked` entry. For `stop`, the grok row is the one-line `HookCliSupport(supported: true, nativeEvent: 'Stop')`; add the copilot row after that line and before the map closes.

- [ ] **Step 2: Run the client gates to verify they fail**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/agent_modularity_test.dart \
  test/models/team_config_cli_tool_test.dart \
  test/models/hook_support_equivalence_test.dart \
  test/services/storage/cache_layout_equivalence_test.dart \
  test/services/cli/agent_registration_test.dart \
  test/app/agent_runtime/composition_test.dart \
  test/integration/support/cli_test_profile_test.dart \
  test/widgets/cli/cli_brand_icon_test.dart \
  test/services/cli/registry/cli_tool_registry_test.dart
```

Expected: FAIL. Modular and catalog tests miss `copilot` until the host block exists. The hook test fails on supported events because the live table says supported and the frozen matrix does not, until the matrix rows are present. `cli_test_profile_test.dart` throws `no CliTestProfile for agent identity` until `_copilot` exists.

- [ ] **Step 3: Add the host block**

In `buildAppHostCapabilities`, after the `const AgentId('codebuddy'): [ ... ],` entry and before `const AgentId('antigravity')`, insert:

```dart
    const AgentId('copilot'): [
      const CopilotProviderCapability(),
      const DefaultMemberConfigInspection(),
      const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
      copilotHookSupport,
      const CacheLayoutCapability([]),
    ],
```

Do not add a `CliBootstrap` arm for copilot in `client/lib/app/bootstrap/cli_bootstrap_wiring.dart`.

- [ ] **Step 4: Run the client gates to verify they pass**

Run the same `dart run tool/run_tests.dart` command from Step 2.

Expected: PASS.

Then run the package and bundle suites again:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agent-copilot
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/register_all_content_test.dart test/agent_descriptors_content_test.dart
```

Expected: PASS.

Final app gate, once, from `client`:

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
cd client && dart run tool/run_tests.dart
```

Expected: analyze exit 0. The full suite exits 0. Do not start a second full run.

- [ ] **Step 5: Commit**

```bash
git add \
  client/lib/services/host/app_host_capabilities.dart \
  client/test/agent_modularity_test.dart \
  client/test/models/team_config_cli_tool_test.dart \
  client/test/models/hook_support_equivalence_test.dart \
  client/test/services/storage/cache_layout_equivalence_test.dart \
  client/test/services/cli/agent_registration_test.dart \
  client/test/app/agent_runtime/composition_test.dart \
  client/test/integration/support/cli_test_profile.dart \
  client/test/widgets/cli/cli_brand_icon_test.dart \
  client/test/services/cli/registry/cli_tool_registry_test.dart
git commit -m "feat: host the GitHub Copilot ACP agent"
```

---

## Self-review

- ACP spawn, isolation, auth sentinel, MCP file, instructions file, hook JSON, permissions, headless flags, BYOK, model list, plugins, skills, usage log, and both catalogs each have a task.
- No PTY launch path is added. Legacy `transport: {'pty'}` is only the skeleton bit the launchable count already requires.
- `stopFailure` and `shellCommandRequest` stay unsupported in both the package table and the frozen matrix.
- Provider types used in Task 10 (`CopilotProviderCapability`, `copilotHookSupport`) are produced by Tasks 5 and 3 and exported by Tasks 8 and 9.
- `HeadlessProvisionResult.extraEnvironment` is the field used in Task 6.
