# Architecture

TeamPilot is a Flutter client (`client/`, package `teampilot`). App code lives under `client/lib/`. Layering, file-size, and test conventions: [CODE_QUALITY.md](CODE_QUALITY.md). CLI plugin pattern: [cli-architecture.md](cli-architecture.md). On-disk layout: [workspace-storage-layout.md](workspace-storage-layout.md).

## Core concepts

| Concept | What it is | Persistence |
|---------|------------|-------------|
| **Workspace** | Project container: folders, default team, sessions, workbench layout | `workspace/workspaces/{id}/manifest.json` |
| **Launch profile** | Team identity (`TeamProfile`): roster slots pointing at catalog experts, CLI, skills | `launch-profiles/{id}/profile.json` |
| **Expert** | Catalog persona + capability pack; teams store `expertKey` + optional overrides, not a copy of the prompt | Expert Hub / `member-hub/` |
| **Session** | One running (or resumable) conversation with member bindings and per-seat CLI runtime | `sessions/{sessionId}/session.json` |
| **Simple launch** | Unteamed single-agent session; not a personal launch-identity document | `sessionTeam` empty; optional `expertKey` on the session |

CLI config at connect is layered by `RuntimeLayout` into the session `CONFIG_DIR` (app → identity → workspace → session). Details: [workspace-storage-layout.md](workspace-storage-layout.md#cli-config-inheritance).

## Bootstrap and routing

- Entry: `client/lib/main.dart` → `AppShell` (`client/lib/app/app_shell.dart`) wires cubits, repositories, and services explicitly. No hidden feature singletons.
- Routing: `go_router` in `client/lib/router/app_router.dart`. Home is `/home-v2` (workspace shell). Settings, team config, skills/plugins/MCP/hooks, and providers are sibling routes under the same chrome.
- Storage: inject `HomeStorage` / `RuntimeContextRegistry`. Never `Directory.current` for workspace or app data roots.

## `services/chat/` — team-session product line

`client/lib/services/chat/` is the **team-session lifecycle**, not chat-bubble UI. Pages stay in `pages/chat/` and `pages/home_workspace/`; cubit emit ownership stays on `ChatCubit`.

### Two kinds of directories

Every folder under `services/chat/` is one of:

1. **Logical stage** — a slice of the lifecycle (generate team → launch → live session → conversation).
2. **Complete feature** — a named product capability. Keep the real name (`team_bus`, `team_generation`, `pty`). Do not rename a feature to a stage nickname (`bus`, `generation`).

Subdirectories inside a stage are allowed when they are real steps or nested features. Do **not** flatten `conversation/` onto `chat/` just because the files are “session-related.”

A small **shared** folder is allowed only when several stages need the same session documents or stores (`chat/session/`). Do not dump unrelated code there.

### Stages (flow)

```
team_generation  →  launch  →  runtime  →  conversation
```

| Stage | Path | Owns |
|-------|------|------|
| Generate a team | `team_generation/` | Coordinator, handoff, commit, team-composer MCP. Also a **named feature** — keep this directory name. |
| Launch | `launch/` | Create/open intent, connect, tab attach, staging overlays, workspace provision. Public API stays at the `launch/` root. |
| Live session | `runtime/` | Coordination, presence, idle/reclaim watches. Nested feature: `runtime/pty/`. |
| Conversation | `conversation/` | After the session is up: history, compose, follow-up, prompt delivery, timeline, approvals. Keep these as nested feature folders; do not hoist them to `chat/`. |

### Complete features (keep the name)

| Feature | Path | Notes |
|---------|------|-------|
| TeamBus | `team_bus/` | Mixed-team mailbox, tasks, MCP gateway, roster. Not a stage. |
| Team generation | `team_generation/` | See stages. |
| PTY delivery | `runtime/pty/` | Full-screen TUI paste/submit machine, transports, inject. Nested under the live-session stage. Spec: [pty-fullscreen-delivery.md](pty-fullscreen-delivery.md). |
| Conversation subfeatures | `conversation/{approvals,compose,follow_up,history,prompt_delivery,timeline}/` | Each is a complete concern inside the conversation stage. |

### Shared session types

`chat/session/` holds tab/session stores, open/create DTOs, and ports used by more than one stage (`ChatTab`, `SessionDataStore`, `TabPort`, `SessionRepositoryPort`, …).

This is **not** `launch/session/`. That folder is launch **intent** (create/open coordinator, CLI locks, command builder). The name collision is intentional: different parents, different jobs.

### `launch/` layout

Root of `launch/` is the outward API plus team-settings commit (landing / member-targets), not internals:

- Public API: `session_launch_host.dart`, `session_launch_service.dart`, `launch_factory.dart`, `launch_environment_port.dart`, `session_launch_retry.dart`
- Team settings: `team_settings_commit_service.dart`, `team_lead_delegate_settings_merge.dart`, `team_config_launch_validator.dart`, `member_placement_save.dart`

| Subdir | Owns |
|--------|------|
| `connect/` | Member connect pipeline, shell factory, lifecycle gate, connect types |
| `tab/` | Tab register/reuse/activate, member materializer, TeamBus tab coordinator, input-ready wait |
| `staging/` | Config overlay, runtime plan, launch manifest |
| `workspace/` | Pre-session machine/CLI provision and landing gate |
| `session/` | Create/open intent, persistence writer, launch command / CLI locks |

Do not add one-file “folder types” (`contracts/`, a `tab/` that only holds the surface coordinator). Sink types next to the pipeline that uses them.

### Session launch flow

Two views of the same pipeline: **what happens** (features, including CLI), then **which modules call whom**.

#### Feature flow

```mermaid
flowchart TD
  Start["User: new session / reopen / pick member / SSH reconnect"] --> Valid{"Placement and team valid?"}
  Valid -->|no| Block["Stop: mixed targets or missing member"]
  Valid -->|yes| Tab["Show or reuse the session tab"]

  Tab --> Persist["Write session.json"]
  Persist --> Locks["Pin per-type CLI lock"]
  Locks --> Snap["Snapshot provider / model / preset"]
  Snap --> WhichCli["Resolve this seat CLI: lock then preset then team"]
  WhichCli --> Roster["sessionRosterMembers"]

  Roster --> Mixed{"mixed TeamBus?"}
  Mixed -->|yes| Bus["Start TeamBus + teammate MCP"]
  Mixed -->|no| Plan
  Bus --> Plan["Merge skills / MCP / hooks / plugins: team then expert then workspace"]
  Plan --> Persona["Resolve expert persona into session runtime"]

  Persona --> Remote{"Work machine is SSH or Termux?"}
  Remote -->|yes| Locate["Locate CLI binary on that machine"]
  Locate --> AppData["Copy app data / credentials if opted in"]
  AppData --> WsTree["Provision workspace CLI tree"]
  Remote -->|no| LocalBin["Resolve local CLI executable"]
  WsTree --> Stage
  LocalBin --> Stage

  Stage["Stage CONFIG_DIR: app defaults then identity then workspace then session"]
  Stage --> Mcp["Write MCP: catalog, TeamBus, SSH MCP, extra servers"]
  Mcp --> Hooks["Write hooks"]
  Hooks --> Flush["Flush launch manifest to the work plane"]
  Flush --> Plugins["Install native CLI plugins"]
  Plugins --> AfterFlush["CliSessionCapability.afterManifestFlush"]

  AfterFlush --> Argv["Assemble argv: CliLaunchArgProvider per CLI"]
  Argv --> Gate["CLI session gate: persist / auth / config / ready"]
  Gate -->|blocked or deferred| NoPty["Do not attach PTY"]
  Gate -->|allowed| Pty["Spawn PTY: executable + CONFIG_DIR env"]
  Pty --> Live["Live session: runtime watches"]
  Live --> More{"More members to launch?"}
  More -->|yes| WhichCli
```

CLI capabilities used here: `CliExecutableCapability` (find binary), `CliSessionCapability` (gate + after flush), `CliLaunchArgProvider` (argv), `TeamBehaviorCapability` (native vs mixed), `WorkspaceBaseInfoCapability` (prompt inputs), plus provider / skill / MCP / hook writers under `services/cli/{cli}/`. Config layering: [workspace-storage-layout.md](workspace-storage-layout.md#cli-config-inheritance). Adding a CLI: [cli-architecture.md](cli-architecture.md).

#### Module call graph

All create / open / member / SSH-reconnect paths become one `SessionConnectJob`. The scheduler is the only queue; the executor is the only path that calls `SessionShellConnector.connect()`.

```mermaid
flowchart TD
  UI["UI"] --> Cubit["ChatCubit"]
  Cubit --> Svc["SessionLaunchService"]
  Svc --> Create["createAndOpen"]
  Svc --> Open["open existing"]
  Svc --> Member["openMemberTab / launchAllMembers"]
  Svc --> Reconnect["SSH reconnect"]

  Create --> Coord["SessionLaunchCoordinator"]
  Open --> Coord
  Reconnect --> Coord
  Member --> MCS["MemberConnectStage"]
  MCS -->|"no tab"| Mat["SessionDefaultMaterializer"]
  Mat --> Coord
  MCS -->|"tab open"| Job
  Coord --> TabSurf["SessionTabSurfaceCoordinator"]
  Coord --> Job["SessionConnectJob"]
  Job --> Sched["SessionConnectScheduler"]
  Sched --> Exec["SessionConnectExecutor"]

  Exec --> PrepPort["persist, ready, resolve CLI, install TeamBus"]
  PrepPort --> Factory["ChatSessionShellFactory"]
  Factory --> Conn["SessionShellConnector.connect"]
  Conn --> Orch["SessionConnectOrchestrator"]
  Orch --> PlanB["SessionRuntimePlanBuilder"]
  Orch --> Prov["WorkspaceProvisioner"]
  Orch --> Cfg["ConfigProfileService.stage*Launch"]
  Orch --> Man["ManifestExecutor.flush"]
  Orch --> Life["SessionLifecycleService.prepareShellLaunch"]
  Conn --> Gate["MemberLifecycleConnectGate"]
  Gate --> Pty["TerminalSession.connect"]
  Pty --> Args["LaunchCommandBuilder + CliLaunchArgProvider"]
  Conn --> Fan{"more members?"}
  Fan -->|yes| Sched
```

Simple vs team only diverges inside the orchestrator (`prepareSimpleConnect` / `prepareTeamConnect`). After a successful attach, mixed teams may enqueue remaining members on the same scheduler.

### Ports

Ports are outward seams: **the cubit implements, services depend**. Put a port in the **owning feature**, not in a shared `ports/` dump and not re-exported from `SessionLaunchHost`.

| Port | Lives in |
|------|----------|
| `SessionLaunchHost` (plus `SessionConnectStatePort`, `SessionSnapshotPort`, `ChatWorkbenchPort`) | `launch/session_launch_host.dart` |
| `LaunchEnvironmentPort` | `launch/launch_environment_port.dart` |
| `ChatStatePort` | `cubits/chat_state_port.dart` |
| `TabPort`, `SessionRepositoryPort` | `chat/session/` |
| TeamBus `MemberLauncher` | `team_bus/`; launch implements `ChatCubitMemberLauncher` |

Callers of launch import `launch/session_launch_host.dart` (or `session_launch_service.dart` when that file exports the host). Tests import the owning-feature port file, not a host re-export.

### Anti-patterns

- Treating `services/chat/` as UI message widgets (those belong in `pages/` / `packages/ai_message_ui`).
- Renaming `team_bus` / `team_generation` to stage nicknames.
- Flattening `conversation/` or `runtime/pty/` to `chat/` top-level.
- One-file directories, or a fake `ports/` / `contracts/` folder.
- Putting a port next to an unrelated stage because a caller happens to import it.
- Using `launch/session/` and `chat/session/` interchangeably.

### Paths: addressing vs dialect

Path convention is never a field of a plan or a request; it is a property of whoever owns the bytes (addressing) or whoever runs the process (dialect). Read this before touching launch planning, path projection, or workspace trust.

| Axis | Values | Declared by | Used for |
|---|---|---|---|
| `PathAddressing` | `windows` / `posix` | `AgentFileSystem.addressing`, forwarded by `AgentFilesystemAdapter` from `Filesystem.pathContext` | plan interpretation, `ApplyPathSandbox`, trust documents, journal case folding |
| `PathDialect` | `windows` / `msys` / `wsl` / `posix` | `HostExecutionEnvironment.pathDialect`, derived from the configured shell + storage plane | spawn argv/env, hook command strings, CLI-read config |

Hard rules:

- `ApplyPlan` and `WorkTargetRef` carry **no** convention field. A plan is an absolute `workRoot` plus relative operation paths.
- Paths crossing a process boundary go through `PathProjection.spell`; the only conversion implementation lives in `packages/teampilot-agent-contracts/lib/src/path_convention.dart`, everywhere else delegates.
- Read permissive, write precise: matching keys a CLI wrote uses `PathProjection.addressingVariants` (`C:\x`, `C:/x`, `/c/x`, `/mnt/c/x`); paths we emit use exactly the current dialect.

Windows + Git Bash is why two axes exist: one NTFS file is addressed `windows` while the child process spells it `/c/...` (`msys`). No single enum can say that. `client/test/architecture/path_convention_guard_test.dart` fails the build when an inference helper reappears.

#### Values: `RootedPath` / `RelativePath`

Two axes alone still leave a path as an untyped `String`, so the plan's shape ("one absolute root, relative operations") has to be asserted at apply time. The value types move that to construction:

| Type | Guarantees | Built by |
|---|---|---|
| `RootedPath` | absolute, dot-free, no device path, one separator style, **carries its `PathAddressing`**, structurally split into `root` + `segments` | `RootedPath.inPlane` (owner spelling) or `RootedPath.parse(..., dialect:)` (a foreign process's spelling) |
| `RelativePath` | non-empty name sequence, no root, no drive prefix, no `.`/`..`, no empty segment, no Windows device name, no `\` on a POSIX plane | `RelativePath.parse(spelled, addressing:)` |
| `String` | nothing | only at I/O and process boundaries |

Three rules keep the boundary honest:

- **In** — `inPlane` for JSON and anything that never left the plane, `parse(..., dialect:)` for a spelling produced by a process.
- **Out, lossless** — `canonical`. This is what `AgentFileSystem` receives; the port keeping `String` is safe only because this form cannot be ambiguous.
- **Out, for a process** — `render(dialect)`. Argv, environment values, hook commands and CLI-read config use this and nothing else.

`contains`, `parent` and `relativeTo` live on the value, so containment is segment-wise and case-folded per plane in exactly one place. The sandbox no longer validates paths (the type does) and no longer asks a string whether it is absolute.

The types are deliberately not merged (A `Path` with `isAbsolute()`): one process here holds several planes at once, so a merged type would turn every method partial and push the discrimination back to runtime — which is where it already was.

### ACP remote transport

`services/acp/` keeps a byte-pipe seam (`AcpTransport`). Two implementations
exist: `AcpProcessTransport` (local `dart:io` process) and `AcpSshTransport`
(non-PTY SSH exec channel, `dartssh2`). `productionAcpSpawner`
(`cubits/session/acp/acp_launch_wiring.dart`) picks one through the
`AcpTransportStarter` seam; `acpStarterForTarget` chooses the SSH starter when
the launch target uses SSH transport. Remote executable / env / config-dir
values come from the PTY staging path
(`SessionConnectOrchestrator.prepareSimpleConnect` /
`prepareTeamConnect`), selected by `selectAcpRemoteLaunch` for personal seats
and staged directly for team seats.

On desktop, **every session scope follows the CLI's transport preference**:
personal, native team, and mixed team launches all resolve through
`resolveLaunchAcp` / `resolveMemberBindingAcp`. Team ACP is per seat, not per
session: `stampMemberAcp` writes `SessionMemberBinding.acp`, `isAcpChatSeat`
reads it, and `AppSession.acp` stays personal-only (`isAcpChatSession`
additionally requires `isSimple`). The four seeds are Claude, Codex, Cursor,
and OpenCode; ACP-only CLIs (Gemini, CodeBuddy, Qoder, Grok) are always ACP when
the gates pass.

Remote members use the same SSH exec transport as personal remote sessions:
`prepareTeamConnect` stages the work plane and its `remoteCliPath` becomes the
member executable, while the staged env keeps the remote `PATH` (the desktop
`PATH` is never injected). Each seat gets one member SSH session keyed by
roster member id (`ChatTab.memberSshSessions`), closed on disconnect, discard,
and tab disposal.

ACP availability is resolved by
`services/chat/launch/session/launch_acp_policy.dart` from two inputs: the CLI's
declared capabilities and the work target's exec channel. `local`, `ssh`, and
`termux` targets support ACP; `wsl` does not. Android is no longer special-cased.
ACP-only CLIs are forced when the target supports ACP; dual-transport CLIs
follow the user preference.

Remote mixed-team ACP seats bind the same `RemoteBusMount` reverse tunnel as PTY
seats, so `teammate-bus` MCP points at the remote tunnel ports instead of an
unreachable loopback address. Remote adapter install is wired through
`RemoteCliReadinessService`; Antigravity also supports remote CLI/adapter
install and remote OAuth login. SSH reconnect for an in-flight ACP seat remains
unimplemented.

The remote attach paths are unit-tested with injected staging / SSH-launch seams
plus the `_Host` / `_FakeLifecycle` harness, and the production SSH factory is
covered through a connector-backed `SshClientFactory`; the only gap is that no
test opens a real channel against a real sshd.

The personal remote ACP working directory is the session folder's target-owned
path (`session.folders.first.path`) — the same value the personal PTY path
derives via `personalWorkDirsForPrimaryPath`. `termux` targets also satisfy
`usesSshTransport` (`models/runtime_target.dart`).

## Member placement machines

Always resolve runtime members with `sessionRosterMembers(session, team)` (`client/lib/models/app_session.dart`).

Native writers that stage CLI team files use `cliTeamRosterMembers` / `runtimeRosterMembers` (`client/lib/models/member_instance.dart`).

Never iterate raw `team.members` or expand stale `TeamMemberConfig.replicas` as the session pod list. Placement saves can change replica counts on disk while the in-memory type still says `replicas: 1`; filtering an expand of that type drops numbered pods (`builder-0`, `builder-1`).

## TeamBus

Mixed-mode teams talk through `services/chat/team_bus/`: per-member mail JSONL, task log, idle doorbell, and the teammate-bus MCP gateway. Launch attaches the bus at connect (`launch/tab/tab_team_bus_coordinator.dart`); conversation timeline adapters read mailbox events. Do not fold TeamBus into `launch/` or `conversation/` because those stages call it.

## Where to change code

| Change | Start here |
|--------|------------|
| Team generate / handoff / commit | `services/chat/team_generation/` |
| Create/open session, connect member, launch factory | `services/chat/launch/` (`launch_factory.dart`, then `session/`, `connect/`, `tab/`) |
| Team settings from landing UI | `launch/team_settings_commit_service.dart` |
| Live PTY, paste/submit, inject | `services/chat/runtime/pty/` — [pty-fullscreen-delivery.md](pty-fullscreen-delivery.md) |
| History / compose / follow-up / approvals | `services/chat/conversation/<feature>/` |
| TeamBus mailbox, MCP, roster | `services/chat/team_bus/` |
| Session DTOs, tab store | `services/chat/session/` |
| Chat UI | `pages/chat/`, `pages/home_workspace/` |
| Chat emit / connect state | `cubits/chat_cubit.dart`, `cubits/chat_connect_state_mixin.dart` |
| Add or change a CLI | `services/cli/registry/` + `services/cli/{cli}/` — [cli-architecture.md](cli-architecture.md) |
| Workspace / launch-profile documents | `repositories/`, [workspace-storage-layout.md](workspace-storage-layout.md) |
| Event transport / presence | `services/event/` |
| Workbench splits / tabs | `cubits/workbench/`, `services/workbench/` |
| Generic terminal (workspace shell, not agent CLI) | `services/terminal/` (session still exists; agent PTY lives under `chat/runtime/pty/`) |
| Credential vault (SSH/provider/usage/GitHub secrets) | `services/vault/` — `VaultCredentialCapture` (find-or-create + verify + rollback), `VaultLegacyImportService` (one-shot migration), `VaultUnlockGate`; owners keep explicit references and read secrets only through the vault |
| Storage cleanup (session data / caches) | `services/storage_maintenance/` — `StorageScanService` (measure), `StorageCleanupService` (delete), `storage_path_rules.dart` (what counts as disposable) |
| Wire a new service | `app/app_shell.dart` |

## Routes (high level)

Defined in `client/lib/router/app_router.dart`:

| Path | Screen |
|------|--------|
| `/home-v2` | Home workspace shell |
| `/home-v2/workspace/:workspaceId` | Open workspace |
| `/config`, `/config/llm`, `/config/cli`, `/config/ssh-profiles`, `/config/connect`, … | Settings |
| `/team-config` | Team launch identity |
| `/skills`, `/plugins`, `/mcp`, `/hooks`, `/extensions` | Catalog managers |
| `/providers/:cli` | Per-CLI providers |

## Related docs

| Doc | Topic |
|-----|--------|
| [CODE_QUALITY.md](CODE_QUALITY.md) | Layering, file size, tests |
| [cli-architecture.md](cli-architecture.md) | Adding a CLI |
| [pty-fullscreen-delivery.md](pty-fullscreen-delivery.md) | Full-screen TUI submission machine |
| [workspace-storage-layout.md](workspace-storage-layout.md) | On-disk trees |
| [AGENTS.md](../AGENTS.md) | Hard rules for assistants |
## Profile-scoped SSH worker

Each SSH profile has at most one active `SshProfileWorker` generation. The
profile worker owns every dartssh2 `SSHClient`, `SftpClient`, `SSHSession`,
forward, and their socket/session lifecycle. Storage, member sessions, PTYs,
exec, and forwarding for the same profile lease that worker rather than
creating UI-isolate dartssh2 clients. Within a generation those planes share
one authenticated `SSHClient` (and one handshake/auth challenge); each plane
owns only its own SFTP handles, sessions, and forward channels.

The UI isolate communicates with a worker only through primitive
`SshWorkerRequest`, `SshWorkerReply`, and `SshWorkerEvent` DTOs. UI-facing
services receive TeamPilot-owned storage, member, PTY, and forwarding proxies;
they do not receive a dartssh2 object. Terminal rendering, Flutter/plugin
access, profile reconnect policy, and user-visible state remain in the UI
isolate.

### Authentication boundary

The worker asks the UI-side `SshWorkerAuthBridge` for host-key decisions,
credential material, and the current relay/direct dial target. The bridge uses
the credential and known-host repositories plus the existing prompt policy in
the UI isolate. It returns only the challenge response to the worker; private
keys, passwords, passphrases, repositories, callbacks, and Flutter objects do
not cross the worker boundary as objects or appear in diagnostics.

### Lifecycle and generations

`SshProfileWorkerManager` reference-counts leases, performs idle shutdown, and
assigns every replacement worker a new generation. Requests and events carry
that generation, so replies from a retired worker cannot complete a request or
alter terminal/reconnect state for its successor. Storage retirement closes
only the storage plane (`disconnectStorage`); member, PTY, exec, and forward
leases survive a single failed or timed-out file operation. A worker
transport-close is
reported once through `SshConnectionEvents`; `SshProfileConnectionCoordinator`
continues to own disconnect coalescing and reconnect decisions. Explicit
profile disconnect, removal, and application shutdown invalidate the active
generation and close its channels before a later acquire can create a fresh
worker.

### Connection gate

Each profile has one `SshConnectionGate` shared by the storage, member, exec,
and forwarding planes. Normal I/O (`storageFor`, `openMemberTransport`,
`openForwardChannel`, reverse-tunnel opens) must pass `beforeIo`; when the
profile is known-down it fails fast with `SshProfileDownException` instead of
opening another transport. Only `SshProfileConnectionCoordinator` may bypass
the gate for its single retry driver. Consumers that need the transport wait
through `waitUntilUp`; that waiter is the coordinator's demand signal, so the
loop keeps retrying past `maxAttempts` while someone is waiting. An explicit
user disconnect or a non-retryable auth/host-key failure `suspend`s the gate
until an explicit resume.

Storage-lease retirements (probe/request timeouts) are plane-scoped: the
coordinator does not take the whole home down for them. The next `storageFor`
reopens the SFTP plane on the shared SSH client; only a failed reopen trips the
gate and starts the retry loop.

### Direct-mode test adapters

Unit tests may inject `SshClientFactory.connector`, an injected reverse-tunnel
factory, a worker launcher, or `SshMemberSession.testing` to make deterministic
in-process tests. These are explicit test adapters, not production fallbacks.
They are the only reason a compatibility SSH-layer adapter may reference raw
dartssh2 types outside `client/lib/services/ssh/worker/`. Real embedded and
Docker integration tests intentionally use dartssh2 clients to validate the
wire protocol against an SSH server.

## Mobile remote connection contract

两个**互相独立**的 SSH profile 目录，各有自己的存储与消费链。它们不是同一份清单的两个视图，彼此不重复、不合并、不同步、不投影：`RemoteTargetSync` 已移除，远程连接页与 SSH 服务器页是服务不同消费方的两个不同目录，条目数与字段集天然可以不同 —— 不是「同一份清单把本机目标隐藏掉」。

- **A 源（设备本地 home 绑定目录）**：`<nativeAppData>/remote-targets.json`，由全局 `SshProfileCubit` 持有，只写本机、**必须离线可用**（home plane 不可达时照常读写）。消费方：远程连接页（列表与增删改查 / 导入 / 连接-断开-重连 / 切换 home）、`StartupGate`、onboarding、home-target 选择、CLI 路径发现。设置里常驻入口（`ConfigSection.remoteConnections`），不依赖启动门控。在此新增 / 编辑只改本机的 `remote-targets.json`。
- **B 源（home plane 工作负载主机目录）**：`<home>/ssh_profiles/profiles.json`，由 `PlaneSshProfileRepository` + 全局 `SshWorkloadProfileCubit` 持有，对配对了同一 home plane 的所有设备**跨设备共享**；`HomeStorage.changes` 切换平面时 cubit 在**同一实例**上重新 `load()` 并 emit，**不重建 cubit 实例**（`profileOf` 链的单仓库经 lazy getter 复用、catalog 每次 `load()` 新建临时仓库，仓库也都无需因切平面重建）。home plane 不可读时该目录**直接为空**（不报错）；状态栏 / SSH 服务器页列表 / 工作区 MCP `profileOf` 这些 B-only 消费链**不回退到 A 源**。消费方：SSH 服务器页、右下角状态栏、工作区 MCP（`profileOf`）、远程 session / 工作区；其中按 id 点查远程 session 的链走下面的「远程 session 的组合 id resolver」（先 B 源、未命中回退 A 源），不属于本条「无 A 回退」范围。`profiles.json` 中已有的历史投影条目**保留**，让老工作区 folder `ssh:<id>` 仍能解析，不做 id 重映射。
- **工作区机器枚举与 home 选择分离（两个 registry）**：`RuntimeTargetRegistry` 按注入的 `SshProfileRepository` 决定来源，`repo`（`targets.json`）可选。两个实例各自独立：`homeTargetRegistry`（A 源、`repo == null`）是只读调色板，只供设置里的 home-target 选择器（`HomeTargetController.listSelectable` / `RuntimeTargetPicker`），**永不读写 `targets.json`**；`workspaceTargetRegistry`（B 源 `PlaneSshProfileRepository` + `repo == targetsRepo`）服务全部工作区 / 混合工作区机器下拉、目录选择器和 team-generation 目标探测（`HomeTargetController.listWorkspaceTargets` / `WorkspaceDirectoryPicker` / `buildTeamGenerationGraph`），列出 home plane 工作负载主机。二者由 `HomeTargetController` 同时持有：home 选择走 A、机器枚举走 B，互不投影。B 源为空时（home plane 不可达）`workspaceTargetRegistry.listTargets()` **保留 `targets.json` 原样、不做 orphan 清理**，避免离线平面把 CLI / ACP 路径覆盖所在的目标登记清空；B 源非空时才按 B 目录对齐 label、补新条目、删真实孤儿并回写。
- **状态栏过滤当前 home**：状态栏只显示 B 源主机。当前 SSH home 本身是 `SshConnectionCubit` 里的一条 storage-pool 连接，必须保持可连接：`assembleSshHostProfiles` 把「B 源 + 当前 home」喂给 cubit，`SshConnectionState.excluding(homeId)` 再把 home 主机从可见列表 / `connectedCount` / `isEmpty` 中隐藏；启动重连与 `SshHomeDisconnectedBanner` 仍通过 `connect(pid)` 触达它。这是「组装列表」的消费链，与下面的 id resolver 不同。
- **远程 session 的组合 id resolver**：`wireChatSession` → `ChatCubit.sshProfileById` / `buildSessionConnectOrchestrator(profileById:)` 用 `combinedSshProfileResolver` 按 id 点查 —— **先 B 源，未命中回退 A 源 home profile**（让 B-only 工作负载主机能跑远程 session，同时保留 SSH home 模式 / 离线 home 绑定）。`ChatSessionShellFactory._profileFor` 的 selected-profile 兜底必须保留，不能换成 B-only 查询。工作区 MCP 的 `profileOf` 只读 B 源、无 A 回退。
- **工作平面执行链统一走组合仓库 / 组合 resolver（按 id 点查，不投影清单）**：工作区 folder / 机器目标 id 形如 `ssh:<id>`，指向 home plane 工作负载主机（B 源）。所有「按 id 拿到 `SshProfile` 去执行」的链路——终端传输（`TerminalTransportFactory` / `WorkspaceShellConnector`）、run / clone SSH spawner（`WorkspaceRunPlatformFactory` / `repoCloneSshSpawner`）、CLI 就绪探测（`RemoteCliReadinessService`）、folder / 机器 liveness（`DefaultTargetLiveness`）、工作平面 runtime context（`RuntimeContextRegistry.forTarget`）——必须解析到 B 源，不能再用设备本地 A 源点查。实现分四层：
  - `CombinedSshProfileRepository extends SshProfileRepository`：只读点查视图，`findById` **先 B（`PlaneSshProfileRepository`）后 A（`sshProfileRepo`）**，`loadAll` 只返回 B（绝不把 A+B 渲染成一份机器清单；机器枚举归 `workspaceTargetRegistry`），写操作抛 `UnsupportedError`（改写必须回到 A 或 B 各自的仓库）。
  - `combinedSshProfileResolver` 同步 resolver（B-first + A-fallback）是 canonical。`app_shell.dart` 用 late-bound 前向闭包 `combinedProfileById`（`workPlaneResolverRef` 在 B cubit 建好前回退 A、建好后注入 `sessionProfileById`）解决 bootstrap 环：`RemoteCliReadinessService` / `wireHomePlane` 早于 `SshWorkloadProfileCubit`（它依赖 `wireHomePlane` 产出的 `homeStorage`）构造，但所有点查都是运行期惰性发生。
  - `RuntimeContextRegistry` target-aware：`ensureHome` / `ensureHomeCached` / `rebindHome` 用 A 源 `sshProfileById`（home 绑定绝不落到 B 工作负载主机），`forTarget` 用组合 `workProfileById`（省略时回退 `sshProfileById`，保证独立 / 测试 registry 仍可用）。
  - Provider 分工：`RepositoryProvider<SshProfileRepository>` 仍是 A 源（远程连接页 / onboarding / pairing / config 表单 / 终端「+」菜单），另加 `RepositoryProvider<CombinedSshProfileRepository>` 专供工作区 liveness widget（`chat_workbench` / `workspace_folders_section` / `mixed_workspace_member_placement_panel`）。终端「+」菜单刻意留在 A 源：它列出并创建设备本地直连 SSH 目标，而工作区 folder `ssh:<id>` 项经已组合的 `WorkspaceShellConnector` 解析，二者在菜单里各归各源、互不投影。Vault / managed-provider 接线（`wireVaultCubit` / `wireManagedProviders` / `wireVaultState`）保留 A 源：它们索引设备本地 `vaultEntryId`，不是 `ssh:<id>` 工作平面目标执行点查。
- **连接语义按入口分离**：SSH 服务器页（B 源）的「连接」= 桌面语义 `connect(id, switchHome: false)`，只建立工作负载连接、不切 home；远程连接页（A 源）的「连接」= **纯 home 绑定**：`HomeTargetController.select('ssh:$id')` + `SshProfileCubit.selectProfile(id)`（`applyAndroidSshConnectHome`），**不调用** `SshConnectionCubit.connect`，也不向状态栏贡献主机。
- **凭据**：`SshServerProfile` 永不携带凭据或 `vaultEntryId`。B 源条目连接时按 `vaultOwnerKindSshProfile + profile.id` 解析本机 vault，或经 `PlaneSshProfileRepository._deviceVaultRefs()` 借用设备引用；`profiles.json` 不写入任何凭据。SSH 登录凭据留在设备 vault（断线仍可重连）；业务凭据（provider key、GitHub token 等）写 `<home>/vault/business.json`，随 home plane 走。`VaultDocumentStore` 同时读取两侧、按 owner kind 路由写入，远端侧故障不阻断本地 SSH 凭据；拆分前的业务条目做一次性复制迁移，不删除原数据。
- **凭据迁移**：启动时 + 每次 home 平面切换后都执行（`migrateBusinessVaultEntries` + `VaultLegacyImportService.runRepair`），两者幂等。`runRepair` 不受 `legacyImportVersion` 一次性标记限制，会把仍带明文 `apiKey` 且没有 vault 引用的 provider 回填进 home vault 并清掉明文；设备 vault 里的业务条目会复制到当前平面，SSH 登录凭据跳过。因此桌面端作为手机的 home 时会把自己的业务凭据发布成 `business.json`。注意：未启用加密时该文件是明文。

## Home connection resilience

Boot never blocks the splash on unbounded remote home I/O. The first home
connect is a bounded attempt (2s TCP probe + 8s SSH budget). On failure the
shell still builds, `StartupGate` shows a connection page (host/port, attempt,
error kind) with Stop retrying / Retry now / Switch connection, and the
reconnect coordinator keeps retrying in the background. A successful reconnect
replays the deferred remote boot once (hot recovery). The storage pool's
existing single-flight open semantics are unchanged.

## 经 home 拨号（SSH 跳板与 relay target）

工作负载主机的地址是**相对本机连接**的，不是相对 home 的：`localhost:32223` 指的是
**home 自己的** localhost。当这台设备直连不到工作负载主机时，拨号改由 home 代拨，
手机只驱动 home。决策点是 `resolveWorkloadDialTarget`
（`services/connect/paired_relay_tunnel_registry.dart`），按顺序：

1. **直连探测可达（250ms）→ 直连**，即使已经有活隧道：relay 多一跳、占它的带宽，
   同网设备不该走它；
2. 已有活隧道 → 复用其 loopback；
3. profile 自己就是配对（QR）条目（`pairedDesktopId != null`）→ 不介入，交给它自己的 relay 链；
4. profile 就是当前 home、或没有 home → 不介入；
5. 不可达且 **home 是 relay 配对**（`pairedDesktopId` + `relayUrl`）：
   - home 本身直连可达 → **SSH 跳板**（device → home → 工作负载，省掉 relay 那一跳）；
   - home 不可达 → 用 home 的 relay 凭据开 `target=工作负载地址` 的隧道
     （`ensureHomeRoutedTunnel`）；
6. 否则 / relay 开失败 → **SSH 跳板**：`HomeSshJumpTunnel` 在设备 loopback 起一个
   `ServerSocket`，每条接入连接经 `SshClientFactory.openForwardChannel(home, host, port)`
   让 home 用自己的网络去拨 `host:port`；
7. 跳板也失败 → 返回 null（回退直连，保持旧的失败路径，不引入新错误）。

探测结果按 `host:port` 缓存：可达 60s、不可达 10s（`ssh_plane_wiring.dart` 的
`probeHost`），所以「一直不可达」的 relay-only 网络最多每 10s 付一次 250ms，
而不是每次拨号都付。

接线在 `app/bootstrap/ssh_plane_wiring.dart`（`dialTargetResolver`）；home 身份是
late-bound 的，因为拨号解析器早于 home 解析构造（`app_shell.dart` 的
`homeProfileResolver`）。

### relay target 必须 fail-closed

relay dial 允许携带 `target`（`connect_relay_protocol.dart` 的 `keyTarget` /
`parseTarget`），**桌面端只有在白名单接受时才采用**：`ConnectAgent.resolveRelayTarget`
对未接白名单的 target 一律拒绝。生产接线用 `sshWorkloadProfileCubit` 里已有的
工作负载地址做白名单（`connect_wiring.dart` 的 `allowRelayTarget`）。否则 home
会变成开放代理：任意配对设备都能让 home 去拨它内网里的任意主机。

### SSH 凭据跨设备共享

`sshProfile` 的登录凭据本来就是 device-only。`mirrorSshCredentialsToHome`
（`services/vault/vault_split_migration.dart`）把**工作负载**的 SSH 凭据**复制**
到 home vault，让没有本地副本的配对设备也能经 home 连上目标：

- 复制，不搬移：设备保留自己的副本，home 掉线仍可重连；
- 排除 home 自身与配对连接，避免一个 home 的登录跟着设备漂到下一个平面；
- 幂等（home 侧已有同 id 就跳过）；
- 接在 `vault_wiring.dart` 的 home 切换同步链上，与业务凭据迁移同一触发点。

### 两个容易踩的启动坑

- **catalog 不带可达性**：`SshCatalogEntry` 只表示成员关系，地址 / 账号 / 凭据属于
  设备连接（`SshPlan` / `DeviceConnection`）。`connection_identity_pin_test` 用源码
  断言钉住这条契约；`loadView()` 把「平面有、本机没有连接」的机器放进
  `needsConnection` 而不是伪造可达性。
- **首次启动的目录与软链**：`WorkMachineMaterializer` 复制 app-data 时会跳过
  **指向目录的软链**（SFTP 里它能 `open` 成功但 `read` 返回 EISDIR → `FAILURE` →
  `sftp_error`，会毁掉整个启动）；ACP 启动前会先 `ensureDir` 会话的
  `runtime/<tool>` 目录，因为启动计划要求 workRoot 已存在，而新会话还没建它。
