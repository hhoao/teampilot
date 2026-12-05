# Spec 10.2 — 11 个 agent 身份进 registry + metadata 成为唯一事实源

## Context

Spec 10 的目标是把宿主代码里散落的 `CliTool.xxx` 枚举彻底去中心化（spec D3「零残留隔离」）。10.1 已建立 `AppAgentRegistry` 生产接线（8 组端口）并让 3 个表现函数 `cliBrandIconKey` / `usageCliLabel` / `usageCliColor` 走「metadata-first + 原 switch fallback」。但 `AppAgentRegistry` 目前**只注册 claude 一个 definition**（`register_all.g.dart` 只有一行 `registry.register(a0.ClaudeAgentDefinition(context))`），所以那 3 个 fallback switch 对 grok/qoder/... 仍然必要，108-key `HookEventCapability.matrix`、11-case `appProviderToolLabel`、17 段 `cli_bootstrap_wiring` 也全都还在枚举 CLI。

用户裁定（打法 1）：先把「11 个身份」补进 registry，让宿主有一个不依赖 `CliTool` 枚举的完整数据源，后续 10.3 才能把各横切表真正搬进各包、删掉 fallback。本检查点就是这个**地基 + 第一批可验收的去枚举**。

**已 merge main**：`3017e8018`（main 12 提交，`HEAD..main=0`）。BASE for this plan = `3017e8018`。

## Scope

### 做

1. 新建 10 个最小 agent 包（claude 已存在），每个带 `@TeampilotAgent` definition + **真实 metadata**（从现有 3 个 switch 搬值），让 `registerAllAgents` 注册全部 11 个身份。
2. 重跑 `build_runner` 生成器产出新的 `register_all.g.dart`（sha **合法变化**，见 Global Constraints）。
3. `AppAgentRegistry` 增加测试注入 seam，化解 10.1 哨兵测试的 `qoder-cn` 冲突。
4. 删掉 10.1 遗留的 3 个 fallback switch → metadata 成为唯一事实源（3 个函数不再枚举 CLI）。
5. 统一默认 `?? CliTool.claude` → `kDefaultCli`（单一事实源，与 `registry.defaultId` 契约绑定）；删除 4 个 `setXxxPersonalAcpDefault` wrapper（用已存在的 `setAcpDefaultFor`）。
6. 验收 + spec §27（scope ruling + 10.3 入口）。

### 不做（明确 defer，写入 §27）

- **108-key `HookEventCapability.matrix` / `workspace_cli_cache.bindingFor` / `cli_bootstrap_wiring` 17 段 / 27 处 `CliTool.values`** → 10.3（各包 capability + registry 遍历）。这些是「搬进各包」的主体，需要各包先长出 capability，超出本检查点。
- **`appProviderToolLabel` 11-case l10n switch / `cliToolIconData` Icons switch** → Spec 10 收尾：D8 硬约束（arb 唯一来源、文案留 app）+ api 依赖白名单（material `Icons` 不能进 api）。本检查点不碰（Task 2 删的只是 `cli_brand_icon.dart` 里的 `cliBrandIconKey`，不是同文件的 `cliToolIconData`）。
- **`CliTool.decode` 去兜底 / `qoderCn` 别名由 definition 提供 / `requireAgent` 未知报错** → 10.4 身份迁移。理由：`decode` 被 session/app_session/team_roster_slot 等持久化反序列化广泛调用，且 `runtime_event_journal` 用 `CliTool.name`（`qoderCn`）而 `tryParse` 用 `.value`（`qoder-cn`），去兜底必须连同 journal legacy-name 兼容 + `aliases` 一起做，否则破坏旧数据。这是 10.4（原 RuntimeEvent 计划）的核心，不塞进 10.2。
- **各新包的 capability / 独立单测进包** → 10.3。骨架包 `capabilities` 为空，10.3 随真实 capability 一起补各包测试（用户「测试迁各包」的终态在那一步落实）。本检查点的验证集中在 bundle 的注册内容测试。

## Global Constraints（沿用 1B 系列，含本检查点的一处显式例外）

- **绝不直接 `flutter test`**：一律 `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart <path/option>`。内环 `flutter analyze --no-fatal-infos --no-fatal-warnings` → exit 0、**0 `error •`**、基线 **82 issues**。
- **root `flutter analyze` 排除 `packages/**`**（1B-9 Task 1 的教训）：新建 10 个包后**必须**额外跑包级 `dart analyze packages/teampilot-agents/teampilot-agent-<x>/lib`（root package_config 在 `dart pub get` 后含全部 path 依赖，从 `client/` 运行即可）。只报 root 82/0 不算证明新包编译。
- **依赖方向门禁**：`--package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**。gate 按 `teampilot-agent-*` 前缀自动扫描所有包（不 import app / 不互相 import / 不 import app agent_ports），10 个新包自动纳入，无需改 gate。
- **api 依赖白名单**：`flutter/widgets.dart`、`path`、`teampilot_common`、`ai_message_core`；api lib 不得出现 `package:teampilot/` 或 `package:teampilot_agent_*` 自引用。
- **锁文件**：`dart pub get` 会改 tracked `pubspec.lock`；提交前 `git checkout -- <所有 tracked lock 的显式路径>` 还原，绝不 commit `pubspec.lock` / `build/` / `.dart_tool/`。10 个新包**不在包内单独跑 pub get**（避免生成 untracked `pubspec.lock`）——只在 `client/` root 与 `bundle/` 跑，工作树保持干净。
- **生成器与 sha（本检查点的显式例外）**：`register_all.g.dart` 的旧 sha `e5777f2bf5034d08ca83b87aa785a58cae05670cafd07cb400b63735a634f985` 在 Task 1 会因补齐 11 个身份而**合法变化**。Task 1 必须记录新 sha；**Task 2/3/4 的"生成物不变"校验用这个新 sha**（不得再引用旧 sha）。§27 记录此为一次性、经用户在方向裁定中点头的例外。
- **每个 Task 一个 commit**，显式路径，`git add -A` / `git commit -a` 一律禁止。不 merge、不 PR、不碰 `client/lib/services/acp/`、不碰 `team_config.dart` 的 `CliTool` 枚举定义本身（除 Task 3 追加 `kDefaultCli` 常量）。
- l10n 用 slang，勿改 arb / 勿跑 build_runner 生成 l10n（本检查点不碰 l10n 生成链）。
- 新 integration test 用 `@Tags(['integration'])`（本检查点不新增 integration test）。

## Design Rulings（写入 §27）

1. **为什么是 10 个独立包而不是 1 个聚合包**：用户方向是「每个包各自提供 capability / 测试迁各包」（Spec 10 终态）。`builder.dart` 的 `barrelByPackage` 只认 `import 'package:teampilot_agent_<x>/...'`（前缀 `teampilot_agent_`、排除 api），且 definition 类的 `declaringPackage` 必须与某个 manifest import 的 barrel 匹配——所以每个身份必须落在自己的 `teampilot_agent_*` 包里。10.3/10.4 直接往各包填 capability/测试，不必再拆包。
2. **骨架包不是死代码**：10 个新包各带**真实** `displayName`/`iconKey`/`usageColor`（从 `cliBrandIconKey`/`usageCliLabel`/`usageCliColor` 的 switch 逐值搬）。Task 2 删掉这 3 个 fallback switch 后，registry 的 metadata 成为这 3 个函数的唯一数据源——11 个包有了真实消费者。这呼应 §18.7 的「不写无消费者占位」。
3. **type-level 过渡**：本检查点**不做** `CliTool → AgentId`（10.4）。`kDefaultCli` 仍是 `CliTool` 常量，但收敛到 1 处并用契约测试绑到 `registry.defaultId`；10.4 只需改这 1 处。删 switch 后函数签名保持 `CliTool` 入参不变（零下游改动）。
4. **删 fallback 后的安全兜底**：`AppAgentRegistry.instance` 在 bootstrap 之前可能未 configure（`metadata()` 返回 null，10.1 final review 已指出）。删 switch 后改用**不含 `CliTool.xxx` 字面量**的中性兜底：`cliBrandIconKey` → `metadata?.iconKey`（null 时 `CliBrandIcon` 走 `cliToolIconData` 的 Icons）；`usageCliLabel` → `?? cli.value`；`usageCliColor` → `?? Colors.grey`。生产 bootstrap 后 11 个 definition 必全部命中。
5. **测试 seam 化解哨兵冲突**：10.1 的 `cli_brand_icon_test.dart` 在 `setUpAll` 里注册 `'qoder-cn'` 哨兵（那时 registerAllAgents 只有 claude，无冲突）。Task 1 注册真 `qoder-cn` 包后会 `Duplicate AgentId`。解法：`AppAgentRegistry` 加 `configureForTestWithDefinitions(Iterable<AgentDefinition>)` seam（只注册给定 definitions、不调 `registerAllAgents`），哨兵测试改用它；该 seam 由 `app_agent_registry_test.dart` 的一个测试消费（不是死代码）。这也修掉 10.1 ledger 记的「per-file-isolate 维护风险」。
6. **`kDefaultCli` 只收敛"默认回退"语义**：`?? CliTool.claude` / `= CliTool.claude`（可选参数默认值）/ `orElse: () => CliTool.claude` / 三元中明确是回退默认的分支 → 替换为 `kDefaultCli`。**Map key 形态**（`app_provider_repository.dart:131 CliTool.claude: ClaudeProviderPersistence(...)`、`managed_provider_cli_binding.dart:26 CliTool.claude: _claudeTemplate`）与**真实语义**（`nativeCli: CliTool.claude`、`HookEventCapability.nativeEvent(event, CliTool.claude)`、`loadProvidersFor(CliTool.claude)`）是「显式选择 claude」，**不换**。implementer 逐个判断并在 report 列出换/不换清单。

## Metadata 值表（10 个新包逐一填，逐值来自现有 switch，保证删 fallback 后零行为变化）

`icon` 是 `@TeampilotAgent` / `AgentMetadata` 的字符串标识（builder 只校验非空），当前**无消费者**；填 `'packages/teampilot_agent_<x>/assets/<x>.svg'` 形式即可，**不建真实 asset 文件、pubspec 不声明 assets**（避免 flutter 校验不存在的 asset）。`transport: {'pty'}`、`hookSupport: {}`、`providerPersistenceStrategy: 'default'`、`usageCategory: 'cli'` 为骨架默认，10.3 精修。

| id (`@TeampilotAgent.id`) | 目录 `teampilot-agent-*` | 包名 `teampilot_agent_*` | barrel 文件 | definition 类 | displayName | iconKey | usageColor |
|---|---|---|---|---|---|---|---|
| `codex` | `teampilot-agent-codex` | `teampilot_agent_codex` | `teampilot_agent_codex.dart` | `CodexAgentDefinition` | `Codex` | `openai` | `0xFF10A37F` |
| `cursor` | `teampilot-agent-cursor` | `teampilot_agent_cursor` | `teampilot_agent_cursor.dart` | `CursorAgentDefinition` | `Cursor` | `cursor` | `0xFF2F80ED` |
| `gemini` | `teampilot-agent-gemini` | `teampilot_agent_gemini` | `teampilot_agent_gemini.dart` | `GeminiAgentDefinition` | `Gemini` | `gemini` | `0xFF4285F4` |
| `codebuddy` | `teampilot-agent-codebuddy` | `teampilot_agent_codebuddy` | `teampilot_agent_codebuddy.dart` | `CodebuddyAgentDefinition` | `CodeBuddy` | `codebuddy` | `0xFF1E6FFF` |
| `antigravity` | `teampilot-agent-antigravity` | `teampilot_agent_antigravity` | `teampilot_agent_antigravity.dart` | `AntigravityAgentDefinition` | `Antigravity` | `gemini` | `0xFF34A853` |
| `qoder` | `teampilot-agent-qoder` | `teampilot_agent_qoder` | `teampilot_agent_qoder.dart` | `QoderAgentDefinition` | `Qoder` | `qoder` | `0xFF6B4EFF` |
| `qoder-cn` | `teampilot-agent-qoder-cn` | `teampilot_agent_qoder_cn` | `teampilot_agent_qoder_cn.dart` | `QodercnAgentDefinition` | `Qoder CN` | `qoder` | `0xFF6B4EFF` |
| `opencode` | `teampilot-agent-opencode` | `teampilot_agent_opencode` | `teampilot_agent_opencode.dart` | `OpencodeAgentDefinition` | `OpenCode` | `opencode` | `0xFF8B5CF6` |
| `flashskyai` | `teampilot-agent-flashskyai` | `teampilot_agent_flashskyai` | `teampilot_agent_flashskyai.dart` | `FlashskyaiAgentDefinition` | `FlashSky` | `claude` | `0xFFF59E0B` |
| `grok` | `teampilot-agent-grok` | `teampilot_agent_grok` | `teampilot_agent_grok.dart` | `GrokAgentDefinition` | `Grok` | `grok` | `0xFF111111` |

（`claude` 已有包，不动。11 个 id 排序：`antigravity, claude, codebuddy, codex, cursor, flashskyai, gemini, grok, opencode, qoder, qoder-cn`。`qoder-cn` 的 id 含连字符，合法：`AgentId` 正则 `^[a-z0-9_-]+$`；包名用下划线 `teampilot_agent_qoder_cn`。）

---

## Task 1 — 11 个身份进 registry（地基）

### Files（新建/改动）

对上表 10 行，每行新建 3 个文件（共 30）：

`client/packages/teampilot-agents/teampilot-agent-<dir>/pubspec.yaml`：
```yaml
name: teampilot_agent_codex
description: Codex agent package for TeamPilot.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  flutter:
    sdk: flutter
  teampilot_agent_api:
    path: ../../teampilot-agent-api
  teampilot_common:
    path: ../../teampilot-common

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^5.0.0
```
（`name` / `description` / 目录按表替换；`path: ../../teampilot-agent-api` 与 claude 包一致，因新包同在 `packages/teampilot-agents/` 下。）

`.../lib/teampilot_agent_codex.dart`（barrel）：
```dart
export 'src/codex_agent_definition.dart';
```

`.../lib/src/codex_agent_definition.dart`（definition，模板；其余 9 个按表替换 id/类名/displayName/icon/iconKey/usageColor）：
```dart
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

@TeampilotAgent(
  id: 'codex',
  displayName: 'Codex',
  icon: 'packages/teampilot_agent_codex/assets/codex.svg',
)
final class CodexAgentDefinition implements AgentDefinition {
  CodexAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('codex');

  @override
  Iterable<AgentCapability> get capabilities => const [];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Codex',
    icon: 'packages/teampilot_agent_codex/assets/codex.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'openai',
    usageColor: 0xFF10A37F,
  );

  @override
  AgentUiFactory get ui => const _CodexUiFactory();
}

final class _CodexUiFactory implements AgentUiFactory {
  const _CodexUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async =>
      false;
}
```
（注意：`context` 字段当前未被 `capabilities` 使用，但构造器签名必须与 builder 生成的 `XAgentDefinition(context)` 一致；保留字段。`dart analyze` 若报 unused，用 `// 10.3 capabilities will consume context.ports` 注释，不要删字段。）

改 4 个既有文件：

- `client/packages/teampilot-agents/teampilot-agents-bundle/pubspec.yaml`：在 `dependencies:` 追加 10 行 `teampilot_agent_<x>: path: ../teampilot-agent-<dir>`（含已有的 claude 共 11 个 agent 依赖）。
- `client/packages/teampilot-agents/teampilot-agents-bundle/lib/agent_manifest.dart`：在 `library;` 后追加 10 行 barrel import（`import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';` 等）。builder 的 `barrelByPackage` 正则从这些 import 收集 barrel，缺一个则该包的 definition 报 "not exported by any barrel"。
- `client/lib/services/cli/registry/agent_ports/app_agent_registry.dart`：加 seam（保留现有 `configure` / `configureForTestWithNoopPorts` 不动）：
```dart
  /// Test seam: register an explicit set of definitions instead of the
  /// generated `registerAllAgents` set. Lets a test own the full registry
  /// content (e.g. a divergent sentinel) without colliding with the 11
  /// built-in ids. Consumed by `app_agent_registry_test.dart`.
  void configureForTestWithDefinitions(
    Iterable<AgentDefinition> definitions,
  ) {
    if (_configured) return;
    _configured = true;
    for (final d in definitions) {
      _registry.register(d);
    }
  }
```
- `client/test/widgets/cli/cli_brand_icon_test.dart`：`setUpAll` 改为只注册哨兵，避免与 11 个内置 id 冲突（Task 2 会重写整个文件，这里只做最小改动保绿）：
```dart
  setUpAll(() {
    AppAgentRegistry.instance.configureForTestWithDefinitions(
      const [_SentinelAgentDefinition()],
    );
  });
```
（删掉原来的 `configureForTestWithNoopPorts()` + `register(...)` 两行；`_SentinelAgentDefinition` 类保留不动。注释同步更新说明「registry 由 seam 独占，qoder-cn 已被哨兵占用」。3 个测试断言不变——Task 1 尚未删 fallback，claude/grok 走 switch 仍绿。）

新测试文件 `client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart`：
```dart
import 'package:test/test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

// Minimal context: registration itself must not touch any port (all 11
// definitions build cheaply). Reuse the noop shape from api's context test.
...
void main() {
  test('registerAllAgents registers all 11 built-in ids', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, _context());
    expect(
      registry.all.map((d) => d.id.value).toSet(),
      {
        'antigravity', 'claude', 'codebuddy', 'codex', 'cursor',
        'flashskyai', 'gemini', 'grok', 'opencode', 'qoder', 'qoder-cn',
      },
    );
    expect(registry.defaultId?.value, 'claude');
  });

  test('every built-in definition carries presentation metadata', () {
    final registry = AgentRegistry();
    registerAllAgents(registry, _context());
    for (final d in registry.all) {
      expect(d.metadata.displayName, isNotEmpty, reason: '${d.id.value}');
      expect(d.metadata.iconKey, isNotNull, reason: '${d.id.value} iconKey');
      expect(d.metadata.usageColor, isNotNull, reason: '${d.id.value} usageColor');
    }
  });
}
```
（`_context()`：在测试文件内声明一个最小 `AgentContext`，8 组端口全给 noop，形状照抄 `app_agent_registry.dart` 的 `_noopContext()` 私有类；**不要** import app 或 api 的 test 文件。若 `run_tests.dart --package` 对该 bundle 有效，用它跑；否则从 `client/` 用 `dart test` 不适用于 Flutter 依赖，优先 `--package`。以实测为准并在 report 记录命令。）

`client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart`：追加一个测试消费 seam（证明不是死代码、且注册内容可注入）：
```dart
  test('configureForTestWithDefinitions owns the full registry content', () {
    final app = AppAgentRegistry();
    app.configureForTestWithDefinitions(const [_TestDefinition()]);
    expect(app.registry.all.map((d) => d.id.value), ['test-only']);
    expect(app.metadata('test-only')?.displayName, 'Test Only');
  });
```
（`_TestDefinition` 照 `_SentinelAgentDefinition` 形状，id `'test-only'`，metadata 填全必填字段。）

### Steps

1. 按值表生成 10 个包（30 文件）。
2. 改 bundle `pubspec.yaml` + `agent_manifest.dart`。
3. 改 `app_agent_registry.dart`（seam）+ `cli_brand_icon_test.dart`（setUpAll）+ `app_agent_registry_test.dart`（seam 测试）。
4. 新增 `register_all_content_test.dart`。
5. `cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart pub get`（root 解析全部 path 依赖，含 10 个新包）。
6. `cd client/packages/teampilot-agents/teampilot-agents-bundle && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart pub get && dart run build_runner build --delete-conflicting-outputs` → 新 `register_all.g.dart`（应含 11 行 `registry.register(...)` + `defaultId = claude`）。**禁止手改生成物**；若 builder 未触发，清 `.dart_tool/build` 后重试并核对 `build.yaml` 的 `teampilot_agents_builder|agent_aggregator`。
7. `sha256sum client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart` → **记录新 sha**，写进 report（Task 2/3/4 用它校验）。
8. `dart format` 仅 touched 文件。
9. 还原所有 tracked lock（显式路径），确认 10 个新包内**没有**生成 `pubspec.lock` / `.dart_tool`，`git status` 除预期文件外干净。
10. 一个 commit，显式路径（含 30 个新文件 + 生成物 + 6 个改动/测试文件），message：`feat(agents): register all 11 built-in agent identities via generated bundle`。

### Verification（逐条记 report）

- `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings` → exit 0、82 issues、**0 `error •`**。
- **包级编译证明**（root analyze 排除 packages）：`cd client && dart analyze packages/teampilot-agents/teampilot-agent-codex/lib packages/teampilot-agents/teampilot-agent-cursor/lib ... `（10 个包全部列出）→ 0 errors。
- `RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle` → bundle 测试全绿（原 10 + 新增 `register_all_content_test`）。
- gate：`... --package packages/teampilot-agents/teampilot-agents-bundle test/agent_boundary_test.dart` → **8/8**。
- `... --package packages/teampilot-agent-api` → 45；`... --package packages/teampilot-agents/teampilot-agent-claude` → 6；`... --package packages/teampilot-common` → 29。
- app 侧定向：`... test/services/cli/registry/agent_ports test/widgets/cli/cli_brand_icon_test.dart test/pages/usage/usage_format_test.dart` → 绿（10.1 的 3 个测试在 seam 改造后仍绿）。
- `grep -rn "package:teampilot/" client/packages/teampilot-agents/teampilot-agent-*/lib` → 0；`grep -rn "package:teampilot_agent_" <新包互引>` → 0。
- `git diff --stat 3017e8018..HEAD`、`git status --short`（干净）。

---

## Task 2 — metadata 成为唯一事实源（删 3 个 fallback switch）

BASE = Task 1 的 commit。

### Files

- `client/lib/widgets/cli/cli_brand_icon.dart`：删 `cliBrandIconKey` 的 11-case fallback switch，改为：
```dart
String? cliBrandIconKey(CliTool cli) =>
    AppAgentRegistry.instance.metadata(cli.value)?.iconKey;
```
（**保留** 同文件的 `cliToolIconData` Icons switch 与 `CliBrandIcon` widget 不动——material `Icons` 属 defer 项。删掉 `cliBrandIconKey` 里对 `cli` 的穷尽 switch 后，可移除该文件不再需要的 import，但勿动其它符号。）
- `client/lib/pages/usage/usage_format.dart`：删 `usageCliLabel` / `usageCliColor` 的 11-case fallback switch：
```dart
String usageCliLabel(CliTool cli) =>
    AppAgentRegistry.instance.metadata(cli.value)?.displayName ?? cli.value;

Color usageCliColor(CliTool cli) {
  final v = AppAgentRegistry.instance.metadata(cli.value)?.usageColor;
  return v != null ? Color(v) : Colors.grey;
}
```
（`Colors.grey` 需 `package:flutter/material.dart`，该文件已 import。其余函数不动。）
- `client/test/widgets/cli/cli_brand_icon_test.dart`：**重写**。删除 `_SentinelAgentDefinition` / `_SentinelUiFactory` 类；`setUpAll(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());`（注册 11 个真 definition）。测试改为：
  - `test('all 11 CLIs resolve presentation through the registry', ...)`：`for (final cli in CliTool.values)` 断言 `metadata(cli.value)` 非 null，且 `cliBrandIconKey(cli) == m.iconKey`、`usageCliLabel(cli) == m.displayName`、`usageCliColor(cli) == Color(m.usageColor!)`。
  - `test('registry is the only data source (reverse verification)', ...)`：无需额外断言——implementer 在 report 里做**反向验证**：临时把 `cliBrandIconKey` / `usageCliLabel` / `usageCliColor` 三处 metadata 查询分别注释掉（改成恒返回固定值），各跑一次该测试 → 必须 FAIL，随后 `git checkout -- <file>` 恢复，记录 3 次 RED 输出。这证明 3 个函数确实只走 registry。
  - 保留一个 bootstrap-前安全兜底测试：用 `AppAgentRegistry()` 之外的手段难构造「未 configure 的 instance」；改为断言 `usageCliLabel` 对未注册 id 不抛异常即可（若无法构造则省略，report 说明）。

### Steps

1. 改 2 个生产文件、重写 1 个测试文件。
2. `dart format` touched 文件。
3. 反向验证（3 处各 RED 后恢复），记录输出。
4. 一个 commit，显式路径，message：`refactor(ui): make AgentMetadata the sole source for brand/usage presentation`。

### Verification

- `flutter analyze` → 82 / 0 errors。
- 定向：`... test/widgets/cli/cli_brand_icon_test.dart test/pages/usage` → 绿。
- gate 8/8；4 包计数不变（common 29 / api 45 / claude 6 / bundle 11 —— bundle 因 Task 1 新增测试文件 +1，以实测为准记录）。
- 生成物 sha **= Task 1 记录的新 sha**（不变）。
- `grep -n "switch (cli)" client/lib/widgets/cli/cli_brand_icon.dart client/lib/pages/usage/usage_format.dart` → 只剩 `cliToolIconData` 一处（若计数变化，report 说明）。
- `git diff --stat`、`status` 干净。

---

## Task 3 — 统一默认 + wrapper 泛化

BASE = Task 2 的 commit。

### Files

- `client/lib/models/team_config.dart`：在 `CliTool` 枚举定义之后追加（不改枚举本身、不改 `decode`/`tryParse`/`parse`）：
```dart
/// Single source of truth for the "default CLI" fallback. Tied to the
/// generated `AgentManifest(defaultId:)` via `kDefaultCliMatchesRegistry`
/// (see app_agent_registry_test.dart). Spec 10.4 replaces this one constant
/// with `AgentId` during the identity migration.
const CliTool kDefaultCli = CliTool.claude;
```
- 把全 `client/lib` 里**默认回退语义**的 `CliTool.claude` 替换为 `kDefaultCli`，并在每个改动文件补 `import '../models/team_config.dart'` 相对路径（若已 import 该文件则复用）。判定规则见 Design Ruling 6。已知候选（`grep -rn "CliTool.claude" client/lib` 后逐个判断，至少覆盖）：
  - `repositories/session_repository.dart:1484`、`services/chat/session/session_lifecycle_service.dart:620/623/788/791/1002/1317`、`services/chat/session/session_working_resolver.dart:125`、`services/chat/session/workspace_session_content_index.dart:280/285`、`services/chat/session/session_member_cli_resolver.dart:28/30`、`services/chat/runtime/tab_member_coordination_factory.dart:123/128`、`services/chat/team_generation/runtime_team_target_probe_runner.dart:55`（`orElse`）、`services/chat/team_generation/generated_team_commit_service.dart:418`、`services/chat/launch/staging/session_connect_orchestrator.dart:259`、`services/chat/launch/session/session_default_materializer.dart:146`、`services/chat/launch/config_profile_service.dart:689/700/851`（参数默认值）、`services/ai_generation/ai_feature_setting_resolver.dart:17`（参数默认值）等。
  - **不换**：`repositories/app_provider_repository.dart:131`、`services/provider_usage/managed_provider_cli_binding.dart:19/26`、`services/provider_usage/managed_provider_cli_row_janitor.dart:28/40`、`services/cli/registry/config_profile/claude_family_hook_writer.dart`、`hook_seat_context_completer.dart:194`（显式 claude 语义）、`services/cli/*/capabilities/hook_writer.dart` 里的 `nativeEvent(event, CliTool.claude)`、`app/bootstrap/cli_bootstrap_wiring.dart` 的 `resolveExecutable(CliTool.claude)` / `loadProvidersFor(CliTool.claude)` / `selectedProviderIdByCli[CliTool.claude]`、`team_generation/models/team_generation_job.dart:390`（`nativeCli`）、`chat/launch/session/member_acp_stamp.dart:27`（switch case）。
  - implementer **必须**在 report 给出「替换清单（文件:行）+ 跳过清单（文件:行 + 跳过理由）」，不得漏列。
- `client/lib/cubits/session_preferences_cubit.dart`：删除 4 个 `setXxxPersonalAcpDefault` wrapper（375–385）。`setAcpDefaultFor(CliTool cli, bool value)`（200 行，已 public）保留不动。
- `client/test/cubits/session_preferences_cubit_test.dart`：4 个测试的调用改为 `cubit.setAcpDefaultFor(CliTool.claude, false)` 等（`CliTool.codex` / `CliTool.cursor` / `CliTool.opencode` 对应）。测试名可保留原名或改为通用名，断言不变。
- `client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart`：追加契约测试：
```dart
  test('kDefaultCli matches the generated registry defaultId', () {
    final app = AppAgentRegistry();
    app.configureForTestWithNoopPorts();
    expect(app.registry.defaultId?.value, kDefaultCli.value);
  });
```
（import `package:teampilot/models/team_config.dart`。）

### Steps

1. 追加 `kDefaultCli`；逐文件替换默认回退并补 import；删 4 wrapper；改 3 个测试文件。
2. `dart format` touched 文件。
3. 一个 commit，显式路径，message：`refactor(cli): unify the default CLI and drop per-CLI ACP-default wrappers`。

### Verification

- `flutter analyze` → 82 / 0 errors（新增 import 不得引入 `depend_on_referenced_packages` 等新 info）。
- `... test/cubits/session_preferences_cubit_test.dart test/services/cli/registry/agent_ports` → 绿。
- 全量 `grep -rn "CliTool.claude" client/lib | wc -l` 前后计数：report 记录「替换前 N / 替换后 M / 跳过 K」，M 应显著下降且剩余均为显式 claude 语义 + `kDefaultCli` 定义处。
- gate 8/8；生成物 sha = Task 1 新 sha（不变）；`status` 干净。

---

## Task 4 — 验收 + spec §27

BASE = Task 3 的 commit。**只写 spec 记录，不加产品代码/测试。**

### §27.1 交付提交
`git log --oneline 3017e8018..HEAD` 核对：Task 1 / 2 / 3 各 1 commit + 本 §27 commit；计划提交（`docs: add Spec 10.2 plan ...`）与 merge `3017e8018` 单列、不算交付。若某 Task 因 fix round 出现 2 commit，如实记录（1B-9/10.1 先例）。

### §27.2 验证数据
4 包计数（common 29 / api 45 / claude 6 / bundle 11±，以实测为准）；boundary gate 8/8；**生成物新 sha**（Task 1 记录值，说明旧 sha 的一次性合法变更）；`flutter analyze` 82/0；包级 `dart analyze` 10 个新包 0 error；定向测试计数；全量 suite 结果；锁文件还原；工作树干净。

### §27.3 设计裁定（全部写入）
= 上面 Design Rulings 6 条 + 量化：`CliTool.claude` 从 208 处（lib）经 Task 3 收敛到 M 处；3 个 fallback switch（33 个 case）删除；4 wrapper 删除；11 个身份进 registry。诚实说明「本检查点未做 `CliTool → AgentId`（10.4），`CliTool` 枚举整体仍在，收敛的是散落字面量与表现 switch」。

### §27.4 `SDD-1B10-SCOPE-01` 后继 / 10.3 入口
10.1、10.2 DONE。10.3 = 宿主内部枚举 → capability：`HookEventCapability.matrix` 108 key → per-agent `HookSupportCapability`（`AgentMetadata.hookSupport` 已是预留字段、当前零消费）、`workspace_cli_cache.bindingFor` → `CacheLayoutCapability`、`cli_bootstrap_wiring` 17 段 → registry 遍历 `BootstrapEntry`、27 处 `CliTool.values` → `registry.all`、`AppAgentRegistry` 暴露 `defaultId`/`all`/`requireAgent`。10.4 = `CliTool → AgentId` 身份迁移（含 `decode` 去兜底 / aliases / journal legacy-name 兼容 / `runtime_event` 能力族）。10.5 = 删 `CliTool`、l10n key 表、`cliToolIconData` → `AgentUiFactory`、app↔package 双份收敛、arb 收尾。声明这是 **plan-phase scope ruling，非全量 suite 失败豁免**。

### §27.5 gate status + carry-forward
Global Constraints 表；结转 ledger 的 deferred minors（10.1 的 2 个 no-op 注释 / `_configured` 顺序、`cli_brand_icon_test` per-file-isolate 风险已由本检查点 seam 修掉需标注、10.1 §24–§26 的 doc nit）；记录「全量 suite 当前 non-green，恰为 2 个 main 侧确定性断言失败（±loading 抖动），无豁免，由 main 侧修」。

### Full suite（一次真实运行，后台）

`cd client && RUN_TESTS_ALLOW_PUB_SOURCE_MISMATCH=1 dart run tool/run_tests.dart > /tmp/spec10-2-full-suite.log 2>&1`，`run_in_background: true` + `TaskOutput block=true` 等真实完成。记录**实际** EXIT、末行 `+N ~M -K`、`[E]` / `Some tests failed` / `Address already in use` 计数。

基线：`/tmp/spec10-1-full-suite.log`（`15:12 +12670 ~2 -3`）及其入口 `/tmp/spec10-entry-suite.log`（`15:40 +12648 ~2 -4`）= 2 个 main 侧确定性断言失败（`work_home_step_test.dart: saving SSH profile alone does not call onBound`、`startup_gate_test.dart: save does not clear gate`）+ loading 抖动（`terminal_passthrough_shortcuts` / `extension_repository` / `file_tree_drop_region`，单跑消失）。**注意**：本检查点起始又 merge 了 12 个 main 提交（SSH workload catalog），失败集合/计数可能变化，判据是「失败集合 = 上述 2 个 main 断言（±loading 抖动），无第 4 类确定性失败」。

判据：恰好上述集合 → baseline-consistent，`DONE_WITH_CONCERNS`，不修。**任何第 4 类确定性断言失败** → `BLOCKED`，给出精确日志行；不改代码/测试去变绿、不发明豁免、不重跑。

### Global constraints（Task 4）
- 只 commit `docs/superpowers/specs/2026-11-09-cli-agent-packages-design.md` 一个文件、显式路径、一个 commit；§27 追加在 §26 之后，append-only（不改任何更早小节）。
- 无 placeholder（`TBD`/`TODO`/`待补`/`N/A` 用于必需量测）；commit hash 与 git 核对；`git diff --check` 干净。
- 锁文件 `git checkout --` 显式路径还原；`git status --short` 干净。

### Report contract
写 `.../2026-11-13-spec10-2-agent-identities/task-4-report.md`：逐字命令 + exit code + 关键行；全量 suite 日志尾部 + 失败集合比对；偏差。返回：status / commit hash / 一行验证摘要 / concerns。

---

## 交付后

最终整分支 review（base = `3017e8018` merge → HEAD），triage ledger 结转项，清 `.superpowers/sdd/` workspace，收尾 env 检测（分支保留、不 merge / 不 PR）。
