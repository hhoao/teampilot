# Launch / Resource / Apply Implementation Plan

- 日期：2026-11-26
- 状态：已完成
- 设计依据：`docs/superpowers/specs/2026-11-25-agent-execution-runtime-design.md` 第 5、8、9、10、20 节
- 依赖：Plan 1–5 已完成

## Goal

在纯 Dart `teampilot-agent-contracts` / `teampilot-agent-runtime` 中建立唯一的 launch/resource/apply 计划链：

```text
LaunchIntent
  → preflight
  → neutral ResourceSnapshot
  → ConfigPlan
  → versioned ApplyPlan
  → PlanApplier
  → SpawnPlan → ByteTransport → ProtocolDriver
```

本阶段交付中性契约、资源编排、统一解释器、local applier、可实际执行的 helper 通道和 launch 组合验证。它不切换 app 生产流量，不迁移具体 agent，也不删除 `CliToolRegistry`。

## Architecture

- `contracts` 拥有不可变 launch/resource/config/apply 值类型、版本化 codec、filesystem/journal/step/remote endpoint 窄端口。
- `runtime` 拥有 neutral assembler、ConfigPlanBuilder、LaunchPlanner、path sandbox、唯一 `PlanInterpreter`、local/remote applier。
- `ConfigPlan` 是 agent 级逻辑 mutation；`ApplyPlan` 增加工作面根目录、blob、precondition、digest 和 recovery 元数据，两者不合并。
- `SpawnPlan` 只描述 executable、argv、env、cwd 与 channel requirements。本阶段删除新核心中的 `TransportLaunchSpec`，所有 ACP/TUI/headless 测试 fake 同步迁移。
- `CompositeSeatConnector` 以 `SeatBinding.launchPlanDigest` 解析并校验 `LaunchPlan`，先 apply config，再打开 spawn；apply 失败时不得 open transport。
- local 与 remote helper 必须调用同一个 `PlanInterpreter`。helper 入口使用 `dart:io`，只能位于 `bin/`；`lib/` 继续保持纯 Dart。
- 现有 app staging 的 `apply_plan.dart` / `WorkPlaneApplier` / SSH bash-tar compiler 是行为参考，不被新核心反向依赖。生产切换和全局 legacy 删除仍属 Plan 9/10。

## Global Constraints

- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`。
- 不保留 `TransportLaunchSpec` alias、兼容 facade、fallback 或 required no-op port。
- contracts/runtime 的 `lib/**` 禁止 Flutter、`dart:io`、dartssh2、PTY、app、bundle、旧 agent API 和具体 agent 包。
- resource provider 只接收中性 `ResourceRequest`，不接收 filesystem、config dir 或 SSH client。
- 不把 secret 写入 plan、digest、journal 或 helper 请求。
- 所有 plan/blob 编码确定性；blob 使用 SHA-256 content address。
- 路径使用逻辑相对路径；拒绝 NUL、绝对路径、drive/UNC/device 路径和越界 `..`。执行前校验 canonical root/parent，防止 symlink 逃逸。
- 非幂等 `RunArtifactStep` 只有显式 idempotency key；journal 显示未完成时进入 `needsRecovery`，不静默重跑。
- 测试禁止真实 SSH/SFTP、真实 agent CLI 和 Flutter binding。helper parity 使用真实 Dart 子进程与临时目录。
- 禁止直接运行 `flutter test`；包测试统一使用 `cd client && dart run tool/run_tests.dart --package <package>`。
- 测试通过必须读取 runner 的 `All tests passed!` 摘要。
- 本次实现不自动创建 git commit；阶段正式验收需用户明确授权提交后，在干净 HEAD 上完成最终验证。

## File Structure

```text
client/packages/teampilot-agent-contracts/
  lib/src/
    launch_intent.dart
    resource_plan.dart
    spawn_plan.dart
    launch_plan.dart
    config_operation.dart
    apply_plan.dart
    plan_codec.dart
    apply_ports.dart
    seat_binding.dart                 (modify)
    byte_transport.dart               (modify)
    local_pipe_transport.dart         (modify)
    composite_seat_connector.dart     (modify)
  test/
    launch_plan_test.dart
    resource_plan_test.dart
    apply_plan_test.dart
    plan_codec_test.dart
    contracts_purity_test.dart        (modify)
    composite_seat_connector_test.dart (modify)
    local_pipe_transport_test.dart    (modify)

client/packages/teampilot-agent-runtime/
  lib/src/
    resource_assembler.dart
    config_plan_builder.dart
    launch_planner.dart
    apply_path_sandbox.dart
    plan_interpreter.dart
    local_plan_applier.dart
    remote_plan_applier.dart
  bin/apply_plan_helper.dart
  test/
    resource_assembler_test.dart
    config_plan_builder_test.dart
    launch_planner_test.dart
    apply_path_sandbox_test.dart
    plan_interpreter_test.dart
    local_plan_applier_test.dart
    remote_plan_applier_test.dart
    apply_plan_helper_test.dart
    runtime_purity_test.dart          (modify)

client/packages/teampilot-agent-{acp,tui,headless}/test/  (modify launch fakes)
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
docs/superpowers/plans/2026-11-26-launch-resource-apply-plan.md
```

## Public Contracts

### Launch

- `SeatScope`：`sessionId + memberId`，成为 contracts 的统一 seat 标识；runtime `SeatRef` 指向它。
- `WorkTargetRef`：`kind/id/profileId/path/executable/configDirectory/environment`，只存非敏感目标事实。
- `ProviderSelection`、`ModelSelection`、`SecurityPolicyRequest`、`ResumeRequest`、`ResourceRequest`。
- `LaunchIntent`：agent、seat、target、protocol、transport、provider、model、security、resources、resume。
- `SpawnPlan`：executable、arguments、environment、workingDirectory、`ChannelRequirements`。
- `ProtocolPlan`、`SecurityPlan`、`LaunchPlan`；`LaunchPlan.digest` 覆盖完整非敏感计划。
- `SeatLaunchSnapshot`：flavor/provider/model/resource ids/security；加入 `SeatBinding`，不内嵌 plan 或 host 对象。

### Resource / Config

- `ResourceKind`、`ResourceProvenance`、`ResourceContribution`、`ResourceConflict`、`AgentDiagnostic`、`ResourceSnapshot`。
- `ResourceProvider`：只接受 `ResourceRequest`，返回有序 typed contribution。
- `ConfigPlan`：不可变 `ConfigOperation` 列表。
- 11 类 sealed operations：`WriteJson`、`MergeJson`、`WriteToml`、`MergeToml`、`WriteText`、`WriteBytes`、`LinkDirectory`、`RemovePath`、`WriteScript`、`AddEnvironment`、`RunArtifactStep`。

### Apply

- `PlanBlob(digest, bytes)`、`ConfigPrecondition`、`ApplyPlan(protocolVersion, workRoot, pathStyle, operations, blobs, preconditions, digest)`。
- `ApplyResult`、`AppliedOperation`、`ApplyJournalEntry`。
- `AgentFileSystem` / `AgentWritableFileSystem`：stat/read/atomic write/ensure/remove/link/canonical path；host 必须保证 atomic write 不跟随 final symlink。
- `ApplyJournalStore`、`ArtifactStepRunner`、`RemotePlanEndpoint`、`PlanApplier`。
- `StandardConfigFormatCodec`：JSON/TOML 共享 encode/decode/merge；import/export/materialization 后续必须复用。

## Tasks

### Task 1: Launch 契约与 SpawnPlan seam

**Files:** contracts 的 launch/spawn/launch-plan/seat-binding，byte transport、local pipe、composite connector；ACP/TUI/headless launch fakes。

- [x] 先写 launch round-trip、digest 稳定性、target remote fail-closed 测试。
- [x] 新增 `SeatScope`、`WorkTargetRef`、selection/security/resume/resource request、`LaunchIntent`。
- [x] 新增 `SpawnPlan`、`ChannelRequirements`、`ProtocolPlan`、`SecurityPlan`、`LaunchPlan` 与确定性 digest。
- [x] 用 `SpawnPlan` 替换 `TransportLaunchSpec`，删除旧文件及其 barrel export。
- [x] `SeatBinding` 增加 `SeatLaunchSnapshot`；runtime `SeatRef` 与 `PromptRequest` 使用统一 `SeatScope`。
- [x] 运行 contracts/runtime/ACP/TUI/headless analyze 与定向测试。

**Acceptance:** 无 `TransportLaunchSpec` 残留；transport 不认识 AgentId/target；binding 不含 host 对象；remote 缺 executable/config dir/env/channel 时 planner 明确失败。

### Task 2: Neutral ResourceSnapshot 与 ConfigPlanBuilder

**Files:** contracts `resource_plan.dart`；runtime `resource_assembler.dart`、`config_plan_builder.dart`。

- [x] 写 provider 顺序、provenance、冲突、unsupported diagnostics 测试。
- [x] 实现不可变 request/provenance/contribution/conflict/diagnostic/snapshot。
- [x] assembler 按 provider order + request order 收集；显式冲突不静默覆盖。
- [x] 无 provider 时返回结构化 `unsupported` diagnostic，并阻止 error snapshot 降低为 ApplyPlan。
- [x] ConfigPlanBuilder 合并有序 typed operations，检测重复 operation id，收集去重 blobs。

**Acceptance:** provider 不接收 FS/config dir；snapshot 保留来源与冲突；ConfigPlan 不含 workRoot 或执行 journal。

### Task 3: ApplyPlan、11 类 ops 与共享 codec

**Files:** contracts `config_operation.dart`、`apply_plan.dart`、`plan_codec.dart`、`apply_ports.dart`。

- [x] 写 11 类 op JSON round-trip、canonical digest、blob 篡改、缺失 blob、version 拒绝测试。
- [x] 实现 sealed operations、precondition、ApplyPlan/ApplyResult/journal entry。
- [x] 实现 SHA-256 blob、canonical JSON、版本化 `ApplyPlanCodec`。
- [x] 实现 JSON/TOML `StandardConfigFormatCodec`，merge 使用同一 codec。
- [x] 定义 filesystem/journal/artifact/remote/PlanApplier 窄端口；unsupported 必须抛结构化错误。

**Acceptance:** 同一计划编码稳定；错误 version/digest/blob 在任何写入前失败；ConfigPlan 与 ApplyPlan 边界清晰。

### Task 4: Path sandbox 与唯一 PlanInterpreter

**Files:** runtime `apply_path_sandbox.dart`、`plan_interpreter.dart`；runtime fake filesystem/step runner/journal。

- [x] 写 POSIX/Windows traversal、absolute/drive/UNC/NUL、symlink parent escape、root removal 测试。
- [x] sandbox 校验逻辑相对路径与 canonical root/parent；每次 IO 前重新校验。
- [x] 先验证 plan version、digest、unique op ids、precondition、全部 blob，再执行任何 op。
- [x] 按顺序解释 11 类 ops；`AddEnvironment` 只修改结果环境，`RunArtifactStep` 只走注入 runner。
- [x] 写入使用 host atomic write；script mode 由 host 端口落实；不拼 shell。

**Acceptance:** precondition 失败零写入；missing blob 零写入；越界/symlink 逃逸零写入；11 类 ops 均有成功与失败路径覆盖。

### Task 5: Journaled local applier 与 replay-safe

**Files:** runtime `local_plan_applier.dart`、contracts journal/result types。

- [x] 写首次 apply、重复 apply、write 崩溃点、remove/link/step 未完成恢复测试。
- [x] journal key 包含 namespace + canonical root + plan digest；先记 intent，执行后记 completion。
- [x] replay 跳过已完成 op，但校验其记录的目标状态；状态漂移时 fail closed。
- [x] 未完成的原子 write 可重放；未完成的 `RunArtifactStep` 返回 `needsRecovery`。
- [x] 两个 namespace/root 使用同一 digest 时 journal 不串用。

**Acceptance:** 重放不产生重复副作用；journal 写入失败不执行后续 op；非幂等 step 不自动重试。

### Task 6: Remote helper 与 RemotePlanApplier

**Files:** runtime `remote_plan_applier.dart`、`bin/apply_plan_helper.dart`、helper/parity tests。

- [x] helper 从固定 `--root` / `--journal` 启动，stdin 读取版本化请求，stdout 只返回 JSON result。
- [x] helper 校验 protocol version、plan digest、root identity、blob，随后调用同一个 `LocalPlanApplier` / `PlanInterpreter`。
- [x] `RemotePlanApplier` 只负责编码和调用注入 `RemotePlanEndpoint`，不做本地 fallback。
- [x] 用真实 Dart 子进程执行同一 plan，比较 local/helper 文件树 hash、env、journal replay 与结果。
- [x] 覆盖断帧、错误 version/digest、缺 blob、helper 非零退出；不得打开 local transport。

**Acceptance:** local/helper parity 通过；helper 失败明确返回 structured failure；本阶段不宣称 SFTP/SSH 生产迁移完成。

### Task 7: LaunchPlanner 与 CompositeSeatConnector

**Files:** runtime `launch_planner.dart`；contracts `launch_plan_resolver.dart`、`composite_seat_connector.dart`。

- [x] 写 protocol/transport matrix、remote target 缺失、auth/capability preflight failure、apply-before-spawn 测试。
- [x] `LaunchPlanner` 校验 manifest 合法组合与 target/transport 一致性，执行注入 preflight。
- [x] planner 组装 ResourceSnapshot → ConfigPlan → ApplyPlan → SpawnPlan/ProtocolPlan/SecurityPlan → LaunchPlan/digest。
- [x] `AddEnvironment` 有序折叠进 SpawnPlan env；后值覆盖前值，不写入 secret journal。
- [x] connector 用 binding digest 解析 LaunchPlan，先 apply，再 `transport.open(spawn)`，最后 driver attach。
- [x] apply 失败时 transport open 次数为 0；digest 不匹配时不得 apply。

**Acceptance:** 唯一组合顺序为 validate → apply → open → attach；不存在第二套 launch resolver 或本地 remote fallback。

### Task 8: 门禁、文档与最终验证

- [x] contracts/runtime purity 与生产依赖闭包门禁通过；helper 的 `dart:io` 只允许出现在 `bin/`。
- [x] contracts/runtime 每个 `lib/src/*.dart` 不超过 600 行。
- [x] 更新程序索引：Plan 6 文件链接、真实状态、生产迁移仍属 Plan 9/10。
- [x] 运行 format、五个纯 Dart package analyze、contracts/runtime/ACP/TUI/headless 定向测试。
- [x] app analyze 运行一次。
- [x] 完整 app suite 运行一次并等待真实结果。
- [x] 在计划 Execution Record 记录命令、退出码、测试数量、已知限制和未提交状态。

**Acceptance:** 所有定向摘要为 `All tests passed!`；app analyze 0 error；full suite 为 `All tests passed!`；无生产 app switch、legacy registry 删除或具体 agent 迁移。

## Out of Scope

- 具体 11 个 agent 的 descriptor/resource renderer 迁移：Plan 9。
- `CliToolRegistry`、旧 resource writer、`ShellLaunchSpec`、`AcpLaunchPlan`、`CliHeadlessLaunchContext` 的生产替换与全局删除：Plan 9/10。
- SFTP 上传实现、SSH profile/credential、WSL/container host adapter：Plan 9 host composition。
- provider/auth/model/trust 领域拆分：Plan 7。
- app production composition root 接线：Plan 9。

## Execution Record

- 实现日期：2026-11-26。
- 代码实现于 `teampilot-agent-contracts` / `teampilot-agent-runtime`；`dart:io` 仅用于 runtime `bin/apply_plan_helper.dart`，core `lib/` 保持纯 Dart。
- codec 与 config builder 测试按职责合并到 `apply_plan_test.dart` / `launch_plan_test.dart` / `resource_assembler_test.dart`，未创建空的 `plan_codec.dart` 兼容层。
- 格式化：对全部本次修改和新增的 Dart 文件执行 `dart format`；`git diff --check` 退出码 0。
- 依赖：contracts 直接依赖 crypto/path/toml，runtime 直接依赖 crypto/path；ACP/TUI/headless lockfile 同步加入 toml/petitparser 传递依赖，无版本升级；`dart pub deps --style=compact` 确认两者生产依赖闭包无 Flutter、dartssh2、PTY 或 app 包。
- 包分析：`dart analyze client/packages/teampilot-agent-{contracts,runtime,acp,tui,headless}` 全部退出码 0，均为 `No issues found!`。
- 包测试（统一经 `cd client && dart run tool/run_tests.dart --package <package>`）：
  - contracts：退出码 0，`00:00 +32: All tests passed!`。
  - runtime：退出码 0，`00:16 +101: All tests passed!`。
  - ACP：退出码 0，`00:00 +25: All tests passed!`。
  - TUI：退出码 0，`00:03 +144: All tests passed!`。
  - headless：退出码 0，`00:00 +36: All tests passed!`。
- helper parity 使用真实 Dart 子进程和临时目录，比较文件树 SHA-256、环境、脚本 mode 与 replay 结果；覆盖 malformed input、root/protocol 不匹配、missing blob 零写入、plan workRoot 与 `--root` 绑定，以及并发 helper replay。
- 独立审查修复：precondition 只约束初始状态；sandbox 在首次写入前预检全部 canonical path；journal 按 key 串行化 local/helper apply；blob/provider options/resource payload 改为不可变快照；pipe/PTY requirement 在 planner 和 local pipe transport 双重校验。
- app 分析：`cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` 最终退出码 0，无 error；现有 528 条 warning/info 未在本阶段扩大修改范围。
- app 全量测试：`cd client && dart run tool/run_tests.dart` 最终状态复验退出码 0，摘要 `09:14 +12974 ~2: All tests passed!`（2 项 skipped）。
- purity 最终复验：`cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-contracts test/contracts_purity_test.dart` 退出码 0，`00:00 +3: All tests passed!`；runtime 同命令替换包名与测试文件，退出码 0，`00:00 +4: All tests passed!`。
- 已知限制：`client/lib/` 无修改，未切换 app 生产流量，未迁移 11 个具体 agent，未删除 `CliToolRegistry`；未实现 SFTP/SSH/WSL/container 生产 host adapter；helper 的 artifact step runner 对不支持的命令 fail closed，不执行 shell；plan 只接受非敏感值，credential reference/secret 注入边界归 Plan 7；文件 journal 锁在进程崩溃后可能遗留，需要显式清理锁文件后恢复，绝不自动猜测删除。
- 提交状态：用户已于 2026-11-26 授权提交；本次提交仅包含 Plan 6 的实现、测试与验收记录。
