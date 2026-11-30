# SSH Workload Catalog Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把「工作负载主机」的消费方（右下角状态栏、工作区 MCP、远程工作区/session）从设备本地 `remote-targets.json` 切到 home plane 的 `ssh_profiles/profiles.json`；「远程连接」页退回到只负责 home 平面绑定。

**Architecture:** 两个独立目录，两个独立消费链。A 源（`<nativeAppData>/remote-targets.json`，`SshProfileCubit`）只服务 home 绑定；B 源（`<home>/ssh_profiles/profiles.json`，`PlaneSshProfileRepository` + 新的全局 `SshWorkloadProfileCubit`）服务 SSH 服务器页与全部工作负载消费方。`SshConnectionCubit` 仍承担 home 的 storage-pool 连接，但状态栏按当前 home id 过滤掉它。

**Tech Stack:** Flutter / Dart, flutter_bloc, Equatable, slang l10n, `dart run tool/run_tests.dart`.

## Global Constraints

- **Never invoke `flutter test` directly** — always `cd client && dart run tool/run_tests.dart <paths/options>`.
- **Test loop:** inner loop is `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`; verify with the test files covering the change. Do **not** run the full suite.
- **Logging:** diagnostics → `AppLogger`; no `print`.
- **l10n:** slang-based; edit `client/lib/i18n/*_en.i18n.json` / `*_zh.i18n.json`, regenerate with `cd client && dart run slang`.
- **Paths:** injected `HomeStorage` / `RuntimeContextRegistry` — never `Directory.current`.
- **B 源断线时为空是预期行为**：home plane 不可读时状态栏、MCP、远程 session 没有目标，不报错、不回退到 A 源。
- **`SshServerProfile` 永不含凭据或 `vaultEntryId`**；B 源条目连接时靠 `vaultOwnerKindSshProfile + profile.id` 解析本机 vault，或 `PlaneSshProfileRepository._deviceVaultRefs()` 借用。
- **A 源断线必须可用**：远程连接页、`StartupGate`、onboarding 继续读设备本地目录。
- **远程连接页点「连接」后，该主机不得出现在状态栏主机列表**。
- **`profiles.json` 里的历史投影条目保留**，老工作区 folder `ssh:<id>` 靠它们解析。
- 不创建与本任务无关的 md 文档；`docs/ARCHITECTURE.md` 是唯一需要更新的既有文档。
- 每个 task 结束前跑覆盖该 task 的测试并提交一个 commit。

---

### Task 1: 全局 B 源 workload catalog

**Files:**
- Create: `client/lib/cubits/ssh_workload_profile_cubit.dart`
- Modify: `client/lib/app/app_shell.dart`（构造 + 生命周期接线）
- Modify: `client/lib/main.dart`（`BlocProvider` 注入）
- Test: `client/test/cubits/ssh_workload_profile_cubit_test.dart`

**Interfaces:**
- Consumes: `PlaneSshProfileRepository(storage:, servers:, deviceTargets:)`, `HomeStorage.changes` (`Stream<StoragePlaneChange>`).
- Produces: `SshWorkloadProfileCubit extends Cubit<SshProfileState>`，暴露 `Future<void> load()`、`state.profiles: List<SshProfile>`；plane 切换时在同一实例上重新 load 并 emit。

**Requirements:**
- `SshWorkloadProfileCubit` 是**新类型**，不要复用 `SshProfileCubit` 的全局 provider，避免 `context.read<SshProfileCubit>()` 作用域歧义。
- 使用**单个稳定的全局 cubit 实例**：`main.dart` 以 `BlocProvider.value` 注入，childBuilder 只执行一次，替换实例无法到达消费方。`HomeStorage.changes` 订阅由 cubit 自己持有，每次事件触发 `load()`；`load()` 重建 `PlaneSshProfileRepository` 并在同一实例上重新 emit `SshProfileState`。`close()` 取消订阅，由 shell teardown 调用。**不要**做实例替换 / 下一帧关闭旧实例。
- 断线 / 远端读失败时 emit 空列表（不是抛错），与「B 源断线为空」一致。
- 全局 `SshProfileCubit`（A 源）保持不变，不动 `app_shell.dart:630`、`:713`。

- [ ] **Step 1: 写失败测试** — 新测试覆盖：(a) load 读到 plane catalog；(b) `HomeStorage.changes` 触发重载并读到新 plane 的条目；(c) 远端读失败 emit 空列表。
- [ ] **Step 2: 跑测试确认失败** — `cd client && dart run tool/run_tests.dart test/cubits/ssh_workload_profile_cubit_test.dart`
- [ ] **Step 3: 实现** — 新增 cubit；`app_shell.dart` 构造并注入；`main.dart` 加 `BlocProvider<SshWorkloadProfileCubit>`。
- [ ] **Step 4: 跑测试 + analyze** — 测试通过；`cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` 无 error。
- [ ] **Step 5: Commit** — `git add ... && git commit -m "feat(ssh): add global home-plane workload catalog"`

---

### Task 2: `SshProfilesSection` 解耦 profile 源

**Files:**
- Modify: `client/lib/pages/ssh_profiles/ssh_profiles_section.dart`
- Modify: `client/lib/pages/ssh_profiles_page.dart`（`openSshProfileEditor` / `confirmDeleteSshProfile` 需带 repository）
- Modify: `client/lib/pages/config/remote_connections_config_section.dart`
- Modify: `client/lib/pages/remote_connections_page.dart`
- Modify: `client/lib/pages/remote_targets_page.dart`
- Modify: `client/lib/pages/config/ssh_profiles_config_section.dart`（删自建 `_planeCubit`，改用 Task 1 的全局 cubit）
- Test: `client/test/pages/ssh_profiles/ssh_profiles_section_test.dart`
- Test: `client/test/pages/config/remote_connections_config_section_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `SshWorkloadProfileCubit`；既有 `SshProfileCubit`（A 源）。
- Produces: `SshProfilesSection` 新增必填参数 `List<SshProfile> profiles`、`Future<void> Function() onRefresh`、`SshProfileRepository repository`、`Cubit<SshProfileState> profileCubit`；**移除**内部 `context.watch<SshProfileCubit>()` 与 `context.read<SshProfileRepository>()` 的隐式依赖（form dialog / delete 改用注入值，注入值必填，不保留指向全局 A 源的 context 回退）。类型用 `Cubit<SshProfileState>` 是因为 `SshWorkloadProfileCubit` 是 `SshProfileCubit` 的**兄弟类**而非子类，用 `SshProfileCubit` 无法同时接受两者。

**Requirements:**
- 远程连接页 / `RemoteTargetsPage` / `RemoteConnectionsConfigSection` 传 A 源（`context.read<SshProfileCubit>()` + `sshProfileRepo`）。
- `SshProfilesConfigWorkspace`（SSH 服务器页）传 B 源（Task 1 的全局 cubit + `PlaneSshProfileRepository`），并删掉 `_planeCubit` / `_planeRepository` / `_installPlane` 自建逻辑，只保留 heading。
- `SshProfilesSection` 的 `switchHomeOnConnect` / `showRemoteConfig` 语义保留到 Task 5。
- 所有既有组件测试必须继续通过。

- [ ] **Step 1: 更新组件测试** — 覆盖 A 源与 B 源两种注入，确认列表来自传入的 `profiles`。
- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现** — 改 `SshProfilesSection` 签名与全部 5 个调用点。
- [ ] **Step 4: 跑测试 + analyze**
- [ ] **Step 5: Commit** — `git commit -m "refactor(ssh): inject profile source into SshProfilesSection"`

---

### Task 3: 状态栏 / `SshConnectionCubit` 切到 B 源并过滤 home

**Files:**
- Modify: `client/lib/widgets/ssh/ssh_connection_binder.dart`
- Modify: `client/lib/app/bootstrap/shell_boot.dart:139-145`
- Modify: `client/lib/widgets/ssh/ssh_home_disconnected_banner.dart:87`
- Modify: `client/lib/widgets/workspace_status_bar/ssh_hosts_panel.dart`
- Modify: `client/lib/widgets/workspace_status_bar/ssh_hosts_status_item.dart`
- Test: `client/test/widgets/workspace_status_bar/ssh_hosts_status_item_test.dart`
- Test: `client/test/widgets/ssh/ssh_home_disconnected_banner_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `SshWorkloadProfileCubit`；`defaultTargetResolver()` 提供当前 home 的 `sshProfileId`；A 源 `SshProfileCubit` 提供 home profile 对象。
- Produces: `SshConnectionCubit.syncProfiles()` 接收「B 源 profiles + 当前 home profile（若存在且不在 B 源中）」；状态栏 VM 过滤掉 `home.sshProfileId`。

**Requirements:**
- home 连接不能被剥离：`shell_boot.reconnectHomeSshIfNeeded()` 与 banner 重连仍必须能 `connect(pid)`，因此 `syncProfiles` 的输入必须包含当前 home profile。
- 状态栏 `connectedCount` / `connectedHosts` / `inactiveHosts` 过滤掉当前 home id；`isEmpty` 随之正确。
- 远程连接页在 Task 5 改完后不再走 `SshConnectionCubit.connect`，但 banner（home 已断线）仍需。
- 不要改 `SshConnectionCubit` 的连接逻辑本身，只改喂给它的 profiles 与状态栏的展示过滤。

- [ ] **Step 1: 写失败测试** — 覆盖：B 源主机出现在状态栏；当前 home 主机不出现在状态栏；home 仍在 `SshConnectionCubit._profilesById` 中可 connect。
- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**
- [ ] **Step 4: 跑测试 + analyze**
- [ ] **Step 5: Commit** — `git commit -m "refactor(ssh): drive status bar hosts from the workload catalog"`

---

### Task 4: 工作区 MCP / 远程 session 的 `profileOf` 切到 B 源

**Files:**
- Modify: `client/lib/app/app_shell.dart:1239-1256`（`sshProfileRepo.findById` → B 源 repository）
- Modify: `client/lib/services/chat/session/session_lifecycle_service.dart:88,142,900`（`sshProfileById` 注入源）
- Modify: `client/lib/services/chat/launch/connect/session_lifecycle_connect_coordinator.dart:72`
- Modify: `client/lib/services/chat/launch/staging/session_connect_orchestrator.dart:338,380`
- Modify: `client/lib/services/cli/registry/capabilities/workspace_base_info_capability.dart:90`
- Test: `client/test/services/ssh/mcp/session_ssh_mcp_resolver_test.dart`（或就近新增）
- Test: 覆盖 `sessionSshMcpTargetsFromFolders` 的既有测试

**Interfaces:**
- Consumes: `PlaneSshProfileRepository`（B 源）；`sshProfileIdOfId(folder.targetId)`。
- Produces: `profileOf: (String id) => SshProfile?` 全部指向 B 源。

**Requirements:**
- B 源条目没有 `vaultEntryId`；`PlaneSshProfileRepository.loadAll()` 已通过 `_deviceVaultRefs()` 借用本机引用，不要额外把凭据写进 B 源。
- 老工作区 `folder.targetId` 引用历史投影 id，靠 `profiles.json` 里保留的条目解析；不要做 id 重映射。
- B 源为空时 `profileOf` 返回 null，调用方既有 null 处理保持。

- [ ] **Step 1: 写失败测试** — `profileOf` 只解析 B 源条目；A 源独有 id 返回 null。
- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**
- [ ] **Step 4: 跑测试 + analyze**
- [ ] **Step 5: Commit** — `git commit -m "refactor(ssh): resolve workspace MCP and session profiles from the home plane"`

---

### Task 5: 远程连接页的 connect 改为纯 home 绑定

**Files:**
- Modify: `client/lib/pages/ssh_profiles/ssh_profiles_section.dart`（`onConnect` 注入 / `homeBindingMode`）
- Modify: `client/lib/pages/connect/android_pair_sheet.dart:146-148`
- Modify: `client/lib/services/ssh/android_ssh_connect_home.dart`（保持，作为纯 home 绑定入口）
- Test: `client/test/pages/config/remote_connections_config_section_test.dart`
- Test: `client/test/pages/connect/android_pair_sheet_test.dart`

**Interfaces:**
- Consumes: `HomeTargetController.select(String id)`、`SshProfileCubit.selectProfile(String id)`。
- Produces: 远程连接页的 connect 调用 `homeTargetController.select('ssh:$profileId')` + `sshProfileCubit.selectProfile(profileId)`，**不再**调用 `SshConnectionCubit.connect()`。

**Requirements:**
- SSH 服务器页（B 源）的 connect 保持现有 `SshConnectionCubit.connect(id, switchHome: false)`，工作台语义不变。
- `SshProfilesSection` 增加一个明确的模式开关（例如 `bool homeBindingMode = false` 或注入 `onConnect`），不要靠平台判断散落 `if`。
- 远程连接页连接成功后不向状态栏贡献主机（与 Task 3 的过滤一致）。
- `android_pair_sheet` 里 `connections.syncProfiles(...)` / `connections.connect(profileId)` 若属 home 绑定路径，一并改为纯绑定；若属工作负载连接，保持。实现者需读代码判断并在报告里说明。
- **B-only 工作负载主机的远程 session / provisioning 必须能解析到 profile**（Task 4 reviewer 确认的缺口）。现在 `wireChatSession` → `ChatCubit.sshProfileById` / `buildSessionConnectOrchestrator(profileById:)`（注入点在 `app_shell.dart` 的 `wireChatSession`）仍从 A 源解析，导致 B-only 主机的远程工作区连不上。改为**组合 resolver**：先查 B 源（`SshWorkloadProfileCubit.state.profiles` 或 `PlaneSshProfileRepository`），未命中再回退 A 源 home profile。**必须保留** `ChatSessionShellFactory._profileFor`（`client/lib/services/chat/session/chat_session_shell_factory.dart:81`）的 home fallback，保证 SSH home 模式与离线可用。不要做 B-only 替换。参考 Task 3 的 `assembleSshHostProfiles` 思路，但这里语义是「按 id 解析」而非「组装列表」。
- 涉及文件补：`client/lib/app/app_shell.dart`（`wireChatSession` 注入）、`client/lib/services/chat/session/chat_session_shell_factory.dart`（仅当 resolver 契约变化）、相关测试文件（如 `client/test/services/chat/session/chat_session_shell_factory_test.dart`）。

- [ ] **Step 1: 写失败测试** — 远程连接页 connect 不调用 `SshConnectionCubit.connect`，而是触发 `HomeTargetController.select`。
- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**
- [ ] **Step 4: 跑测试 + analyze**
- [ ] **Step 5: Commit** — `git commit -m "refactor(ssh): make remote connections bind home only"`

---

### Task 6: 文档与整体验证

**Files:**
- Modify: `docs/ARCHITECTURE.md`（"Mobile remote connection contract" 段，写清 A/B 两源、消费方、断线行为、状态栏过滤 home）

**Requirements:**
- 明确写下：远程连接页 = home 平面绑定（A 源，断线可用）；SSH 服务器页 = 工作负载主机目录（B 源，home plane，跨设备共享，断线不可用）；状态栏 / 工作区 MCP / 远程 session 消费 B 源；状态栏不显示当前 home 主机。
- 删掉与「两页数据隔离但消费方仍读 A 源」矛盾的旧表述。
- 不要新增 md 文档。

- [ ] **Step 1: 更新文档**
- [ ] **Step 2: 最终验证** — `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`；`cd client && dart run tool/run_tests.dart` 带上 Task 1-5 涉及的全部测试文件，以及 `test/pages/ssh_servers_page_error_test.dart`、`test/pages/remote_connections_status_test.dart`、`test/cubits/ssh_connection_cubit_test.dart`、`test/repositories/plane_ssh_profile_repository_test.dart`。
- [ ] **Step 3: Commit** — `git commit -m "docs(ssh): document the two catalogs and their consumers"`
