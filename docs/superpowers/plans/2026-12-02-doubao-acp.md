# Doubao CLI ACP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land `@bytedance/doubao-cli` as TeamPilot's 12th built-in agent, speaking Agent Client Protocol through a separate `doubao-acp` adapter.

**Architecture:** Official `doubao` has no ACP server. `adapter/doubao-acp.mjs` is a stdio JSON-RPC process that wraps `doubao -C <abs> [--resume id] -p <prompt> --output-format stream-json`. The Dart package `teampilot_agent_doubao` declares launch, auth, history, permissions, and installer. The client injects the selected CLI path and approval chip in `AcpLaunchPlanBuilder` only. No `if (cli == doubao)` branches in generic code.

**Tech Stack:** Node ESM (`node --test`), Flutter/Dart SDK `^3.8.1`, `teampilot_agent_api` / `teampilot_agent_kernel`, bundle `build_runner`, slang via `dart run tool/generate_l10n.dart`.

## Global Constraints

- New CLI is package `teampilot_agent_doubao`, id `doubao`. Do not branch on `if (cli == doubao)` outside that package.
- Display name: English `Doubao CLI`, Chinese `豆包 CLI`. Label key `doubao.displayName`. i18n files are `assets/i18n/doubao_en.i18n.json` and `assets/i18n/doubao_zh.i18n.json`. Do not put those filenames under `client/lib/i18n/`.
- Executable `doubao`. npm package `@bytedance/doubao-cli`. Adapter executable `doubao-acp`. Icon key `doubao`, fallback icon key `sparkle`, usage color `0xFF3D7EFF`.
- Protocols: ACP only. Transports: `localPipe` and `sshExec`. Kernel manifest `ptyFallback: false`. API metadata `transport: {'acp'}`. No TUI protocol. No `PackageTuiExecutionCapability`.
- Do not set `usesHookSubmitAck`, `usesGridPasteAck`, `usesPasteBaseline`, or `usesFullScreenInput` to true. Terminal interrupt steps are `['\x03']`.
- Do not pass `--dangerously-bypass-approvals-and-sandbox`. Permission modes are only `ask_risky`, `ask_always`, `always_allow`.
- Do not invent model ids. Model select is omitted when `model list` is empty and `DOUBAO_MODEL` is empty. Effort levels are exactly `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`. Default effort `medium`.
- `forwardSessionNewMcpServers` is false. `authenticateMethodId` is `doubao-login`. `supportsInPlaceSessionLoad` is true. `usesHookSubmitAck` stays false.
- `DOUBAO_SESSION_DIR/conversation-id` is the exact native id bytes with no added newline. Transcript is `doubao-transcript.jsonl` of `{"role","text"}`.
- Launch env injection lives only in `AcpLaunchPlanBuilder.build`, via `acpLaunchBaseEnvironment`. Do not add those keys in `HeadlessLaunchPlanBuilder`.
- Host map for `doubao` is `DefaultMemberConfigInspection`, `DoubaoSessionHomeMaterializer`, `HookSupportCapability({})`, `CacheLayoutCapability([])`. Do not add `DefaultAcpSettingsCapability`.
- Alphabetical id order: after `cursor`, before `flashskyai`. Built-in count is 12. Do not add doubao to `managed_provider_presets_test.dart`.
- Do not commit unrelated dirty files (`event_codec_test.dart`, `teampilot-agent-copilot`, dartssh2, fastforge).
- The validated sources already exist in the parent checkout and are copied into this worktree. Do not delete them to manufacture a red test. If a required behavior is missing, add a failing test and the smallest fix. Commit only the files named in the task.

---

### Task 1: doubao-acp stream-json adapter

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-doubao/adapter/doubao-acp.mjs`
- Test: `client/packages/teampilot-agents/teampilot-agent-doubao/adapter/test/protocol.test.mjs`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: ESM exports `permissionModeFromApproval`, `permissionModeFromEnv`, `toolKind`, `buildArgv`, `parseModelList`, `configOptions`, `promptText`, `consumeStreamLine`, `createStreamMapper`, `createSessionController`, `main`. `main()` runs only when this file is the entrypoint. Shebang `#!/usr/bin/env node`.

- [ ] **Step 1: Confirm the adapter contract**

The module must do all of the following:

- `initialize` returns `protocolVersion: 1`, `agentInfo.name` `Doubao CLI`, `loadSession: true`, prompt capabilities `image: false`, `audio: false`, `embeddedContext: true`, mcp `http: false`, `sse: false`, auth method id `doubao-login`.
- `session/new` mints `doubao-N` and does not spawn `doubao -p`. It may run `doubao model list --json` with an 8s timeout.
- `session/load` stores the request `sessionId` as the resume id. The next prompt uses `--resume`.
- `session/prompt` streams text and tools. A second prompt while one is running is an error. `session/cancel` is a notification (no response) and kills the child process group.
- `authenticate` runs `doubao auth status --verify`. Success is `{}`. Failure is JSON-RPC `-32000` and the message tells the user to run `doubao login`.
- Modes are `ask_risky`, `ask_always`, `always_allow`. Explicit `DOUBAO_PERMISSION_MODE` wins. `full_access`, `never`, and `autoApprove` map to `always_allow`. Anything else maps to `ask_risky`.
- Effort is always advertised. Model select is omitted when the live list and `DOUBAO_MODEL` are empty. Include `DOUBAO_MODEL` in the options when it is set.
- `-C` is absolute, exists, and precedes business flags. Prompt is one argv. Do not combine `-p` with `--list`, `model list`, or `--export`.
- `system/init` or a session object with `session_id` remembers the conversation id. Text deltas become `agent_message_chunk`. Do not also emit a later assistant text block when a delta was already seen. Tool use becomes `tool_call` `in_progress`. Tool result becomes `tool_call_update`. Result success is `end_turn`. Non-zero exit without a result line is JSON-RPC `-32603` including a stderr tail. Exit 0 without a result line is `end_turn`.
- Writes `$DOUBAO_SESSION_DIR/conversation-id` as the exact id with no extra newline, and appends `{"role","text"}` jsonl.
- First prompt of a new session (no resume) prefixes `$DOUBAO_SESSION_DIR/role.md`.
- Unknown session is `-32602`. Unknown method is `-32601`. Parse error is `-32700`.

- [ ] **Step 2: Run the adapter tests**

Run:

```bash
node --test client/packages/teampilot-agents/teampilot-agent-doubao/adapter/test/protocol.test.mjs
```

Expected: exit 0. A `NO_COLOR` / `FORCE_COLOR` warning is environmental and is not a failure. If the test file or module is missing, stop with BLOCKED.

- [ ] **Step 3: Commit only the adapter**

```bash
git add client/packages/teampilot-agents/teampilot-agent-doubao/adapter
git commit -m "feat: add doubao-acp stream-json adapter"
```

---

### Task 2: teampilot_agent_doubao package

**Files:**
- Create: `client/packages/teampilot-agents/teampilot-agent-doubao/` (Dart library, assets, package tests)
- Test: `client/packages/teampilot-agents/teampilot-agent-doubao/test/`

**Interfaces:**
- Consumes: `doubao-acp.mjs` bytes, embedded as `const doubaoAcpScript` in `lib/src/doubao_acp_script.dart` with no extra leading newline. The embed must equal the mjs file.
- Produces:
  - `DoubaoAcpCapability.agentExecutable` returns the located adapter path or `doubao-acp`.
  - `launchArgCandidates` returns `[[executable]]`.
  - `buildEnvironment` sets `DOUBAO_SESSION_DIR`, copies `TEAMILOT_CLI_EXECUTABLE` into `DOUBAO_BIN` when non-empty, and sets `DOUBAO_PERMISSION_MODE` via `permissionModeForApproval` unless an explicit mode is already set.
  - `DoubaoAcpAdapterInstaller` writes `~/.local/bin/doubao-acp` unless `binDirectory` is passed. SSH install script is base64 of `doubaoAcpScript` and prints the remote path.
  - `DoubaoAgentDescriptor` manifest: protocols `{acp}`, transports local pipe and ssh exec, `ptyFallback: false`, `fallbackIconKey: sparkle`, `usageColor: 0xFF3D7EFF`.
  - `DoubaoProviderCapability`: `defaultOfficialProviderId` `doubao`, `hidesApiKeyFields` true, `appliesTo` false, picker hidden, effort placements team / member / hidden, candidates the seven levels, default `medium`.
  - History: `ResumeBinding.postCaptured`, `detectNativeId` reads `conversation-id`, parser accepts jsonl `{role,text}` and export arrays `{query,response}`.

- [ ] **Step 1: Confirm package tests exist**

These files must exist and be the tests that lock the contract:

- `test/doubao_acp_capability_test.dart`
- `test/doubao_acp_script_test.dart`
- `test/doubao_adapter_installer_test.dart`
- `test/doubao_history_test.dart`
- `test/doubao_provider_test.dart`
- `test/doubao_agent_descriptor_test.dart`

`doubao_acp_script_test.dart` asserts `doubaoAcpScript` equals `adapter/doubao-acp.mjs`. `doubao_history_test.dart` asserts `detectNativeId` returns `conv-7` for file bytes `conv-7`.

- [ ] **Step 2: Run the package tests**

```bash
cd client/packages/teampilot-agents/teampilot-agent-doubao && flutter test
```

Expected: `All tests passed!`

- [ ] **Step 3: Commit the package, excluding the adapter commit's files if they are already committed**

```bash
git add client/packages/teampilot-agents/teampilot-agent-doubao
git commit -m "feat: add teampilot_agent_doubao ACP package"
```

---

### Task 3: Register doubao and inject ACP launch environment

**Files:**
- Modify: `client/lib/services/agent_runtime/acp_launch_plan.dart`
- Modify: `client/lib/services/host/app_host_capabilities.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.yaml`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_manifest.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/built_in_capabilities.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` (generated)
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_descriptors.g.dart` (generated)
- Modify: `client/lib/l10n/translations.g.dart`, `translations_en.g.dart`, `translations_zh.g.dart` (generated)
- Modify: the 12-agent tests listed in Step 1
- Test: `client/test/services/agent_runtime/acp_launch_base_environment_test.dart`

**Interfaces:**
- Consumes: `DoubaoSessionHomeMaterializer`, `DoubaoAgentDefinition`, `DoubaoAgentDescriptor` from Task 2.
- Produces: top-level `acpLaunchBaseEnvironment` and built-in id `doubao` at index after `cursor`.

`acpLaunchBaseEnvironment` must be exactly this behavior:

```dart
Map<String, String> acpLaunchBaseEnvironment({
  required Map<String, String> baseEnv,
  required String executable,
  required LaunchSecurityPolicy securityPolicy,
}) {
  final env = Map<String, String>.of(baseEnv);
  env.putIfAbsent('TEAMILOT_CLI_EXECUTABLE', () => executable);
  env.putIfAbsent(
    'TEAMILOT_ACP_APPROVAL',
    () => securityPolicy.requiresDangerousExecution
        ? 'full_access'
        : securityPolicy.approval.name,
  );
  return env;
}
```

`AcpLaunchPlanBuilder.build` passes that map as `baseEnv` to `capability.buildEnvironment`. `HeadlessLaunchPlanBuilder` does not call it.

Host entry:

```dart
const AgentId('doubao'): [
  const DefaultMemberConfigInspection(),
  const DoubaoSessionHomeMaterializer(),
  const HookSupportCapability({}),
  const CacheLayoutCapability([]),
],
```

- [ ] **Step 1: Confirm registration edits**

These expectations must hold:

- Bundle pubspec path-depends on `teampilot_agent_doubao` after cursor and before flashskyai.
- `agent_manifest.dart` imports the doubao barrel. `built_in_capabilities.dart` exports it.
- Generated registries list `DoubaoAgentDefinition` and `DoubaoAgentDescriptor`, and `common.AgentId('doubao')` sits between cursor and flashskyai.
- `client/test/services/cli/agent_registration_test.dart` expects 12 identities and `transport: {'acp'}` for doubao.
- `client/test/app/agent_runtime/composition_test.dart` expects `hasLength(12)`.
- `client/test/models/team_config_cli_tool_test.dart` expects length 12 and `tryDecodeAgentId('Doubao')`.
- `client/test/agent_modularity_test.dart` includes `doubao` in the id set and in the three package/namespace/key regexes.
- `client/test/services/storage/cache_layout_equivalence_test.dart` has `'doubao': []`.
- `client/test/integration/support/cli_test_profile.dart` has a doubao profile whose gateway notes say ACP, binary name `doubao`.
- EN `doubao.displayName` is `Doubao CLI`. ZH is `豆包 CLI`.

- [ ] **Step 2: Run the registration tests**

From `client/`:

```bash
flutter test --reporter compact \
  test/services/agent_runtime/acp_launch_base_environment_test.dart \
  test/services/cli/agent_registration_test.dart \
  test/app/agent_runtime/composition_test.dart \
  test/models/team_config_cli_tool_test.dart \
  test/agent_modularity_test.dart \
  test/services/storage/cache_layout_equivalence_test.dart \
  test/widgets/cli/cli_display_name_parity_gate_test.dart \
  test/models/hook_support_equivalence_test.dart \
  test/services/cli/registry/execution_capability_source_gate_test.dart \
  test/services/cli/registry/member_config_inspection_registration_test.dart \
  test/integration/support/cli_test_profile_test.dart
```

From the bundle:

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && \
  flutter test test/agent_descriptors_content_test.dart \
    test/register_all_content_test.dart \
    test/agent_manifest_consistency_test.dart
```

Expected: all passed.

- [ ] **Step 3: Commit registration, generated l10n, and lockfiles touched by doubao**

```bash
git add \
  client/lib/services/agent_runtime/acp_launch_plan.dart \
  client/lib/services/host/app_host_capabilities.dart \
  client/lib/l10n/translations.g.dart \
  client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart \
  client/packages/teampilot-agents/teampilot-agents-bundle \
  client/pubspec.lock \
  client/test/agent_modularity_test.dart \
  client/test/app/agent_runtime/composition_test.dart \
  client/test/integration/support/cli_test_profile.dart \
  client/test/models/team_config_cli_tool_test.dart \
  client/test/services/cli/agent_registration_test.dart \
  client/test/services/storage/cache_layout_equivalence_test.dart \
  client/test/widgets/cli/cli_brand_icon_test.dart \
  client/test/services/agent_runtime/acp_launch_base_environment_test.dart \
  docs/superpowers/plans/2026-12-02-doubao-acp.md
git commit -m "feat: register Doubao CLI as an ACP agent"
```

Do not `git add` unrelated dirty paths.
