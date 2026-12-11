# 提供商页 CLI 缺失安装引导 实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 未安装 CLI 且该 CLI 没有已保存供应商时，提供商页右侧/对应页面显示空白安装引导，点击打开设置里的 CLI 分区；未安装时新增入口同样被门控。

**Architecture:** 新增 `ProviderCliAvailabilityResolver`（按 home plane 的 `StorageBackendMode` 判定 installed/missing/unknown）和一个 `ProviderCliInstallGate` 装饰器组件；在桌面右栏、Android 列表空态、Android 新增页三处挂载。另把交互式登录前的可执行文件预检改为按 home plane 判断。

**Tech Stack:** Flutter、flutter_bloc、go_router、slang（l10n）、mocktail、`dart run tool/run_tests.dart`。

**Spec:** `docs/superpowers/specs/2026-12-11-provider-cli-install-gate-design.md`

## Global Constraints

- 测试一律 `cd client && dart run tool/run_tests.dart <paths>`；禁止直接 `flutter test`。
- 内循环用 `cd client && flutter analyze`。
- l10n 生成用 `cd client && dart run tool/generate_l10n.dart`，不要用 build_runner。
- 新增文案放 `client/lib/i18n/appProvider_en.i18n.json` / `appProvider_zh.i18n.json`，保持 agent 中立，CLI 名用 `{cli: String}` 占位。
- 不要回滚工作区里与本任务无关的未提交改动；只 `git add` 本任务涉及的文件。
- 判定口径：`native` 看本地发现；`ssh`（含 Termux）用 `RemoteCliReadinessService.probe`；`wsl` 和未知/异常一律 `unknown`（不门控）。
- 只有 `missing` 渲染引导页。
- 无 `CliExecutableCapability` 的 CLI 永不门控。

---

### Task 1: CLI 可用性判定

**Files:**
- Create: `client/lib/services/provider/provider_cli_availability.dart`
- Test: `client/test/services/provider/provider_cli_availability_test.dart`

**Interfaces:**
- Produces:
  - `enum ProviderCliAvailabilityState { installed, missing, unknown }`
  - `ProviderCliAvailabilityState availabilityFromRemote(RemoteCliReadiness result)`
  - `class ProviderCliAvailabilityResolver`，构造参数 `mode`、`target`、`preferences`、`hasExecutableCapability`、`probeRemote`；方法 `Future<ProviderCliAvailabilityState> resolve(AgentId cli)`；工厂 `ProviderCliAvailabilityResolver.fromContext(BuildContext context)`。

- [ ] **Step 1: 写失败测试**

Create `client/test/services/provider/provider_cli_availability_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider/provider_cli_availability.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const cli = AgentId('claude');

  Future<SessionPreferencesCubit> makePrefs({
    Map<AgentId, String> located = const {},
    bool discoveryCompleted = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final cubit = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
      locatedExecutables: located,
    );
    await cubit.load();
    if (discoveryCompleted) cubit.markLocalDiscoveryCompleted();
    return cubit;
  }

  ProviderCliAvailabilityResolver resolver({
    required StorageBackendMode mode,
    required SessionPreferencesCubit prefs,
    bool hasCapability = true,
    Future<RemoteCliReadiness> Function(RuntimeTarget, AgentId)? probe,
  }) {
    return ProviderCliAvailabilityResolver(
      mode: mode,
      target: mode == StorageBackendMode.native
          ? RuntimeTarget.local()
          : RuntimeTarget.ssh('host-a', label: 'host'),
      preferences: prefs,
      hasExecutableCapability: (_) => hasCapability,
      probeRemote: probe,
    );
  }

  test('native: discovery incomplete is unknown', () async {
    final prefs = await makePrefs();
    expect(
      await resolver(mode: StorageBackendMode.native, prefs: prefs).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('native: known executable is installed', () async {
    final prefs = await makePrefs(
      located: {cli: '/usr/local/bin/claude'},
      discoveryCompleted: true,
    );
    expect(
      await resolver(mode: StorageBackendMode.native, prefs: prefs).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('native: no executable after discovery is missing', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(mode: StorageBackendMode.native, prefs: prefs).resolve(cli),
      ProviderCliAvailabilityState.missing,
    );
  });

  test('a CLI without CliExecutableCapability is never gated', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.native,
        prefs: prefs,
        hasCapability: false,
      ).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('wsl is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(mode: StorageBackendMode.wsl, prefs: prefs).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('ssh: ready is installed', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async =>
            RemoteCliReady(targetId: target.id, cli: id, path: '/usr/bin/claude'),
      ).resolve(cli),
      ProviderCliAvailabilityState.installed,
    );
  });

  test('ssh: missing is missing', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async =>
            RemoteCliMissing(targetId: target.id, cli: id),
      ).resolve(cli),
      ProviderCliAvailabilityState.missing,
    );
  });

  test('ssh: failed probe is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async => RemoteCliFailed(
          targetId: target.id,
          cli: id,
          message: 'boom',
        ),
      ).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });

  test('ssh: thrown probe is unknown', () async {
    final prefs = await makePrefs(discoveryCompleted: true);
    expect(
      await resolver(
        mode: StorageBackendMode.ssh,
        prefs: prefs,
        probe: (target, id) async => throw StateError('offline'),
      ).resolve(cli),
      ProviderCliAvailabilityState.unknown,
    );
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/provider_cli_availability_test.dart`

Expected: 编译失败（`ProviderCliAvailabilityResolver` 未定义）。

- [ ] **Step 3: 实现**

Create `client/lib/services/provider/provider_cli_availability.dart`:

```dart
import 'package:flutter/widgets.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../cubits/session_preferences_cubit.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import '../remote/remote_cli_readiness.dart';
import '../storage/home_storage.dart';
import '../storage/runtime_context.dart';

/// Whether the selected CLI can be used on the active home plane.
enum ProviderCliAvailabilityState { installed, missing, unknown }

ProviderCliAvailabilityState availabilityFromRemote(RemoteCliReadiness result) {
  return switch (result) {
    RemoteCliReady() => ProviderCliAvailabilityState.installed,
    RemoteCliMissing() => ProviderCliAvailabilityState.missing,
    _ => ProviderCliAvailabilityState.unknown,
  };
}

typedef RemoteCliProbe =
    Future<RemoteCliReadiness> Function(RuntimeTarget target, AgentId cli);

/// Resolves CLI availability on the machine that credential actions actually
/// run on: the home plane (local process, SSH, or Termux).
class ProviderCliAvailabilityResolver {
  ProviderCliAvailabilityResolver({
    required this.mode,
    required this.target,
    required this.preferences,
    required this.hasExecutableCapability,
    this.probeRemote,
  });

  factory ProviderCliAvailabilityResolver.fromContext(BuildContext context) {
    final homeContext = homeStorageOf(context).context;
    final registry = AgentCatalogScope.of(context);
    final readiness = context.read<RemoteCliReadinessService>();
    return ProviderCliAvailabilityResolver(
      mode: homeContext.mode,
      target: homeContext.target,
      preferences: context.read<SessionPreferencesCubit>(),
      hasExecutableCapability: (cli) =>
          registry.capability<CliExecutableCapability>(cli) != null,
      probeRemote: (target, cli) => readiness.probe(target: target, cli: cli),
    );
  }

  final StorageBackendMode mode;
  final RuntimeTarget target;
  final SessionPreferencesCubit preferences;
  final bool Function(AgentId cli) hasExecutableCapability;
  final RemoteCliProbe? probeRemote;

  Future<ProviderCliAvailabilityState> resolve(AgentId cli) async {
    if (!hasExecutableCapability(cli)) {
      return ProviderCliAvailabilityState.installed;
    }
    switch (mode) {
      case StorageBackendMode.native:
        if (!preferences.localDiscoveryCompleted) {
          return ProviderCliAvailabilityState.unknown;
        }
        return preferences.hasKnownCliExecutable(cli)
            ? ProviderCliAvailabilityState.installed
            : ProviderCliAvailabilityState.missing;
      case StorageBackendMode.wsl:
        return ProviderCliAvailabilityState.unknown;
      case StorageBackendMode.ssh:
        final probe = probeRemote;
        if (probe == null) return ProviderCliAvailabilityState.unknown;
        try {
          return availabilityFromRemote(await probe(target, cli));
        } on Object {
          return ProviderCliAvailabilityState.unknown;
        }
    }
  }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/provider_cli_availability_test.dart`

Expected: PASS（9 个用例）。

- [ ] **Step 5: 提交**

```bash
git add client/lib/services/provider/provider_cli_availability.dart client/test/services/provider/provider_cli_availability_test.dart
git commit -m "feat(providers): resolve CLI availability on the home plane"
```

---

### Task 2: 安装引导组件 + 文案

**Files:**
- Modify: `client/lib/i18n/appProvider_en.i18n.json`
- Modify: `client/lib/i18n/appProvider_zh.i18n.json`
- Create: `client/lib/widgets/app_provider/provider_cli_install_gate.dart`
- Test: `client/test/widgets/app_provider/provider_cli_install_gate_test.dart`

**Interfaces:**
- Consumes: `ProviderCliAvailabilityResolver`、`ProviderCliAvailabilityState`（Task 1）。
- Produces: `ProviderCliInstallGate({required AgentId cli, required Widget child, bool gateWhen = true, ProviderCliAvailabilityResolver? resolver, Future<void> Function(BuildContext)? openSettings, Key? key})`。

- [ ] **Step 1: 加文案并生成**

在 `client/lib/i18n/appProvider_en.i18n.json` 中加入（保持字母序，放在 `catalogLabel` 之后、`credentialLinkEmpty` 之前）：

```json
  "cliInstallAction": "Install {cli: String}",
  "cliMissingHint": "Install {cli: String} in settings, then come back to sign in or add an API key.",
  "cliMissingTitle": "{cli: String} not found",
```

在 `client/lib/i18n/appProvider_zh.i18n.json` 中加入对应中文：

```json
  "cliInstallAction": "安装 {cli: String}",
  "cliMissingHint": "请先在设置中安装 {cli: String}，再回来登录官方账号或添加 API Key。",
  "cliMissingTitle": "未检测到 {cli: String}",
```

Run: `cd client && dart run tool/generate_l10n.dart`

Expected: 生成成功，`l10n` 里出现 `appProvider.cliMissingTitle` / `cliMissingHint` / `cliInstallAction`。

- [ ] **Step 2: 写失败测试**

Create `client/test/widgets/app_provider/provider_cli_install_gate_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/provider/provider_cli_availability.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/widgets/app_provider/provider_cli_install_gate.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../support/post_frame_test_harness.dart';

void main() {
  setUpAll(AgentCatalog.instance.configureForTestWithNoopPorts);

  const cli = AgentId('claude');

  Future<void> pumpGate(
    WidgetTester tester, {
    required ProviderCliAvailabilityState state,
    bool gateWhen = true,
    Widget child = const Text('child'),
    Future<void> Function(BuildContext)? openSettings,
  }) async {
    final prefs = await buildTestPrefs();
    final resolver = ProviderCliAvailabilityResolver(
      mode: StorageBackendMode.native,
      target: RuntimeTarget.local(),
      preferences: prefs,
      hasExecutableCapability: (_) => true,
      probeRemote: (_, _) async => RemoteCliMissing(
        targetId: RuntimeTarget.localId,
        cli: cli,
      ),
    );
    // Drive the desired state through the resolver's inputs.
    if (state == ProviderCliAvailabilityState.installed) {
      await prefs.setCliExecutablePathFor(cli, '/usr/bin/claude');
      prefs.markLocalDiscoveryCompleted();
    } else if (state == ProviderCliAvailabilityState.missing) {
      prefs.markLocalDiscoveryCompleted();
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizationsCompatDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: appLocalizationsSupportedLocales,
        home: AgentCatalogScope(
          registry: AgentCatalog.instance,
          child: ProviderCliInstallGate(
            cli: cli,
            gateWhen: gateWhen,
            resolver: resolver,
            openSettings: openSettings,
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('missing renders the install gate instead of the child', (tester) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.missing);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
    expect(find.text('child'), findsNothing);
  });

  testWidgets('installed renders the child', (tester) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.installed);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('unknown renders the child', (tester) async {
    await pumpGate(tester, state: ProviderCliAvailabilityState.unknown);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('gateWhen false bypasses the gate', (tester) async {
    await pumpGate(
      tester,
      state: ProviderCliAvailabilityState.missing,
      gateWhen: false,
    );
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
    expect(find.text('child'), findsOneWidget);
  });

  testWidgets('install button opens settings', (tester) async {
    var opened = 0;
    await pumpGate(
      tester,
      state: ProviderCliAvailabilityState.missing,
      openSettings: (_) async => opened++,
    );
    await tester.tap(find.byKey(const Key('provider-cli-install-action')));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
```

`buildTestPrefs` 不存在时，用 Task 1 测试里的 `makePrefs` 逻辑内联到本测试文件（复制一份，带 `discoveryCompleted` 参数）。不要在测试间共享可变 cubit。

- [ ] **Step 3: 跑测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/widgets/app_provider/provider_cli_install_gate_test.dart`

Expected: 编译失败（`ProviderCliInstallGate` 未定义）。

- [ ] **Step 4: 实现组件**

Create `client/lib/widgets/app_provider/provider_cli_install_gate.dart`:

```dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../cubits/config_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../pages/config/config_workspace.dart';
import '../../services/app/platform_utils.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/provider/provider_cli_availability.dart';
import '../cli/agent_catalog_scope.dart';
import '../cli/cli_brand_icon.dart';

/// Replaces [child] with an install CTA when the selected CLI is missing on
/// the active home plane.
class ProviderCliInstallGate extends StatefulWidget {
  const ProviderCliInstallGate({
    required this.cli,
    required this.child,
    this.gateWhen = true,
    this.resolver,
    this.openSettings,
    super.key,
  });

  final AgentId cli;
  final Widget child;
  final bool gateWhen;
  final ProviderCliAvailabilityResolver? resolver;
  final Future<void> Function(BuildContext context)? openSettings;

  @override
  State<ProviderCliInstallGate> createState() => _ProviderCliInstallGateState();
}

class _ProviderCliInstallGateState extends State<ProviderCliInstallGate> {
  ProviderCliAvailabilityResolver? _resolver;
  ProviderCliAvailabilityState _state = ProviderCliAvailabilityState.unknown;
  var _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolver ??= widget.resolver ?? ProviderCliAvailabilityResolver.fromContext(context);
    _scheduleResolve();
  }

  @override
  void didUpdateWidget(covariant ProviderCliInstallGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cli != widget.cli ||
        oldWidget.gateWhen != widget.gateWhen ||
        oldWidget.resolver != widget.resolver) {
      _resolver =
          widget.resolver ?? ProviderCliAvailabilityResolver.fromContext(context);
      _scheduleResolve();
    }
  }

  void _scheduleResolve() {
    if (!widget.gateWhen) return;
    final generation = ++_generation;
    unawaited(_resolve(generation));
  }

  Future<void> _resolve(int generation) async {
    final resolver = _resolver;
    if (resolver == null) return;
    final next = await resolver.resolve(widget.cli);
    if (!mounted || generation != _generation) return;
    if (next != _state) setState(() => _state = next);
  }

  Future<void> _openSettings() async {
    final override = widget.openSettings;
    if (override != null) {
      await override(context);
    } else if (useAndroidHubNavigation(context)) {
      await context.push('/config/${ConfigSection.cli.routeSegment}');
    } else {
      await showWorkspaceSettingsDialog(
        context,
        initialSection: ConfigSection.cli,
      );
    }
    if (mounted) _scheduleResolve();
  }

  @override
  Widget build(BuildContext context) {
    final gated =
        widget.gateWhen && _state == ProviderCliAvailabilityState.missing;
    final content = gated ? _buildGate(context) : widget.child;
    if (widget.resolver != null) return content;
    return BlocListener<SessionPreferencesCubit, SessionPreferencesState>(
      listenWhen: (previous, current) => previous != current,
      listener: (_, _) => _scheduleResolve(),
      child: content,
    );
  }

  Widget _buildGate(BuildContext context) {
    final l10n = context.l10n;
    final registry = AgentCatalogScope.of(context);
    final name = cliDisplayName(widget.cli, l10n, registry: registry);
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Center(
      key: const Key('provider-cli-install-gate'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CliBrandIcon(cli: widget.cli, label: name, size: 48, borderRadius: 12),
            const SizedBox(height: 16),
            Text(
              l10n.appProvider.cliMissingTitle(cli: name),
              textAlign: TextAlign.center,
              style: styles.mdSemiboldTightSnug,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.appProvider.cliMissingHint(cli: name),
              textAlign: TextAlign.center,
              style: styles.smColored(cs.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('provider-cli-install-action'),
              onPressed: _openSettings,
              child: Text(l10n.appProvider.cliInstallAction(cli: name)),
            ),
          ],
        ),
      ),
    );
  }
}
```

- [ ] **Step 5: 跑测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/widgets/app_provider/provider_cli_install_gate_test.dart`

Expected: PASS（5 个用例）。

- [ ] **Step 6: 提交**

```bash
git add client/lib/i18n/appProvider_en.i18n.json client/lib/i18n/appProvider_zh.i18n.json client/lib/l10n client/lib/widgets/app_provider/provider_cli_install_gate.dart client/test/widgets/app_provider/provider_cli_install_gate_test.dart
git commit -m "feat(providers): add CLI install gate widget"
```

---

### Task 3: 桌面右栏接入

**Files:**
- Modify: `client/lib/pages/llm_config/llm_providers_tab_content.dart`
- Test: `client/test/pages/llm_config/llm_providers_right_panel_gate_test.dart`

**Interfaces:**
- Consumes: `ProviderCliInstallGate`（Task 2）。

- [ ] **Step 1: 写失败测试**

Create `client/test/pages/llm_config/llm_providers_right_panel_gate_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/llm_config_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/llm_config/llm_providers_tab_content.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/post_frame_test_harness.dart';

class _MockLlmConfigCubit extends Mock implements LlmConfigCubit {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late AppProviderCubit appCubit;
  late SessionPreferencesCubit prefs;

  setUp(() async {
    setUpTestAppStorage();
    AgentCatalog.instance.configureForTestWithNoopPorts;
    root = await Directory.systemTemp.createTemp('provider_gate_');
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    prefs = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
    );
    await prefs.load();
    prefs.markLocalDiscoveryCompleted();
    appCubit = AppProviderCubit(
      storage: testHomeStorage,
      cliToolRegistry: AgentCatalog.instance,
      repository: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: root.path,
        storage: testHomeStorage,
      ),
    );
  });

  tearDown(() async {
    await appCubit.close();
    await prefs.close();
    if (await root.exists()) await root.delete(recursive: true);
    tearDownTestAppStorage();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
          RepositoryProvider<ConnectionModeService>(
            create: (_) => ConnectionModeService(
              defaultTargetResolver: RuntimeTarget.local,
              hasSshProfiles: () => false,
            ),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<AppProviderCubit>.value(value: appCubit),
            BlocProvider<SessionPreferencesCubit>.value(value: prefs),
          ],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizationsCompatDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: appLocalizationsSupportedLocales,
            home: AgentCatalogScope(
              registry: AgentCatalog.instance,
              child: LlmProvidersTabContent(
                controller: _MockLlmConfigCubit(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('uninstalled CLI with no providers shows the gate', (tester) async {
    await appCubit.setSelectedCli(const AgentId('claude'));
    await pump(tester);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
  });

  testWidgets('installed CLI shows the normal empty state', (tester) async {
    await prefs.setCliExecutablePathFor(
      const AgentId('claude'),
      '/usr/local/bin/claude',
    );
    await appCubit.setSelectedCli(const AgentId('claude'));
    await pump(tester);
    expect(find.byKey(const Key('provider-cli-install-gate')), findsNothing);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/pages/llm_config/llm_providers_right_panel_gate_test.dart`

Expected: FAIL（找不到 `provider-cli-install-gate`）。

- [ ] **Step 3: 接入**

在 `client/lib/pages/llm_config/llm_providers_tab_content.dart`：

1. 加 import：

```dart
import '../../widgets/app_provider/provider_cli_install_gate.dart';
```

2. 把 `_LlmProvidersRightPanel.build` 改为先做门控，再走原逻辑。把原 `build` 的方法体整体移到 `Widget _buildPanel(BuildContext context)`，新 `build` 为：

```dart
@override
Widget build(BuildContext context) {
  return BlocSelector<
    AppProviderCubit,
    AppProviderState,
    ({AgentId cli, bool hasProviders})
  >(
    selector: (state) => (
      cli: state.selectedCli,
      hasProviders: state.providersFor(state.selectedCli).isNotEmpty,
    ),
    builder: (context, scope) => ProviderCliInstallGate(
      cli: scope.cli,
      gateWhen: showAddProvider || !scope.hasProviders,
      child: _buildPanel(context),
    ),
  );
}

Widget _buildPanel(BuildContext context) {
  // ...原 build 方法体原样搬到这里...
}
```

注意：`_buildPanel` 里原有的 `BlocSelector` / `BlocBuilder` 保持不动。

- [ ] **Step 4: 跑测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/pages/llm_config/llm_providers_right_panel_gate_test.dart`

Expected: PASS（2 个用例）。

- [ ] **Step 5: 提交**

```bash
git add client/lib/pages/llm_config/llm_providers_tab_content.dart client/test/pages/llm_config/llm_providers_right_panel_gate_test.dart
git commit -m "feat(providers): gate the desktop provider right pane on CLI install"
```

---

### Task 4: Android 列表空态与新增页

**Files:**
- Modify: `client/lib/widgets/app_provider/app_provider_list_panel.dart`
- Modify: `client/lib/pages/llm_config/llm_config_workspace.dart`
- Test: `client/test/pages/llm_config/provider_cli_gate_android_test.dart`

**Interfaces:**
- Consumes: `ProviderCliInstallGate`（Task 2）。

- [ ] **Step 1: 写失败测试**

Create `client/test/pages/llm_config/provider_cli_gate_android_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/llm_config/llm_config_workspace.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/app_provider/app_provider_list_panel.dart';
import 'package:teampilot/widgets/app_provider/app_provider_form_sheet.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/post_frame_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late AppProviderCubit appCubit;
  late SessionPreferencesCubit prefs;

  setUp(() async {
    setUpTestAppStorage();
    root = await Directory.systemTemp.createTemp('provider_gate_android_');
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    prefs = SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(store),
    );
    await prefs.load();
    prefs.markLocalDiscoveryCompleted();
    appCubit = AppProviderCubit(
      storage: testHomeStorage,
      cliToolRegistry: AgentCatalog.instance,
      repository: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: root.path,
        storage: testHomeStorage,
      ),
    );
    await appCubit.setSelectedCli(const AgentId('claude'));
  });

  tearDown(() async {
    await appCubit.close();
    await prefs.close();
    if (await root.exists()) await root.delete(recursive: true);
    tearDownTestAppStorage();
  });

  Widget wrap(Widget child) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
        RepositoryProvider<ConnectionModeService>(
          create: (_) => ConnectionModeService(
            defaultTargetResolver: RuntimeTarget.local,
            hasSshProfiles: () => false,
          ),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AppProviderCubit>.value(value: appCubit),
          BlocProvider<SessionPreferencesCubit>.value(value: prefs),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizationsCompatDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: appLocalizationsSupportedLocales,
          home: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: Scaffold(body: child),
          ),
        ),
      ),
    );
  }

  testWidgets('android list empty state shows the gate', (tester) async {
    await tester.pumpWidget(
      wrap(
        AppProviderListPanel(
          hubStyle: true,
          onSelect: (_) {},
          onAdd: () {},
          onImport: () async {},
          onEdit: (_) {},
          onDelete: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
  });

  testWidgets('android add page shows the gate instead of the form', (tester) async {
    await tester.pumpWidget(
      wrap(const LlmProviderAddPage(cli: AgentId('claude'))),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('provider-cli-install-gate')), findsOneWidget);
    expect(find.byType(AppProviderFormPage), findsNothing);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/pages/llm_config/provider_cli_gate_android_test.dart`

Expected: FAIL（找不到 gate）。

- [ ] **Step 3: 接入列表空态**

在 `client/lib/widgets/app_provider/app_provider_list_panel.dart`：

1. 加 import：

```dart
import 'provider_cli_install_gate.dart';
```

2. 把 body 的 `BlocSelector` 选择值改成记录，并包一层 gate：

```dart
BlocSelector<
  AppProviderCubit,
  AppProviderState,
  ({List<AppProviderConfig> providers, AgentId cli})
>(
  selector: (state) => (
    providers: state.providers,
    cli: state.selectedCli,
  ),
  builder: (context, scope) {
    final providers = _filterProviders(scope.providers);
    if (providers.isEmpty) {
      return ProviderCliInstallGate(
        cli: scope.cli,
        gateWhen: widget.hubStyle,
        child: Center(child: Text(l10n.selectProvider)),
      );
    }
    return ListView.separated(
      // ...原样...
    );
  },
),
```

- [ ] **Step 4: 接入 Android 新增页**

在 `client/lib/pages/llm_config/llm_config_workspace.dart`：

1. 加 import：

```dart
import '../../widgets/app_provider/provider_cli_install_gate.dart';
```

2. 把 `LlmProviderAddPage` 的 `child:` 改成：

```dart
child: Padding(
  padding: const EdgeInsets.all(12),
  child: ProviderCliInstallGate(
    cli: cli,
    child: AppProviderFormPage(
      cli: cli,
      registry: AgentCatalogScope.of(context),
      onCliChanged: (nextCli) => context.go(llmProviderAddRoute(nextCli)),
      onCancel: () => context.go(llmCliRoute(cli)),
      onSaved: (submit) async {
        final saved = await saveNewAppProvider(
          context,
          submit.draft,
          presetId: submit.presetId,
        );
        if (!context.mounted || saved == null) return;
        appCubit.selectProvider(saved.id);
        context.go(llmProviderConfigRoute(saved.cli, saved.id));
      },
    ),
  ),
),
```

- [ ] **Step 5: 跑测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/pages/llm_config/provider_cli_gate_android_test.dart`

Expected: PASS（2 个用例）。

- [ ] **Step 6: 提交**

```bash
git add client/lib/widgets/app_provider/app_provider_list_panel.dart client/lib/pages/llm_config/llm_config_workspace.dart client/test/pages/llm_config/provider_cli_gate_android_test.dart
git commit -m "feat(providers): gate Android provider list and add page on CLI install"
```

---

### Task 5: 交互式登录预检按 home plane 判断

**Files:**
- Create: `client/lib/services/provider/provider_login_executable.dart`
- Modify: `client/lib/widgets/app_provider/provider_credential_action_bar.dart`
- Test: `client/test/services/provider/provider_login_executable_test.dart`

**Interfaces:**
- Produces: `Future<String?> resolveProviderLoginExecutable({required StorageBackendMode mode, required String fallback, required String? Function() resolveLocal, required Future<RemoteCliReadiness> Function()? probeRemote})`。

- [ ] **Step 1: 写失败测试**

Create `client/test/services/provider/provider_login_executable_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider/provider_login_executable.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

void main() {
  const target = RuntimeTarget(
    id: 'ssh:host-a',
    label: 'host',
  );
  const cli = AgentId('claude');

  test('native uses the local resolver', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.native,
        fallback: 'claude',
        resolveLocal: () => '/usr/bin/claude',
        probeRemote: null,
      ),
      '/usr/bin/claude',
    );
  });

  test('native missing returns null', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.native,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: null,
      ),
      isNull,
    );
  });

  test('ssh missing returns null', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => '/local/claude',
        probeRemote: () async =>
            const RemoteCliMissing(targetId: 'ssh:host-a', cli: cli),
      ),
      isNull,
    );
  });

  test('ssh ready returns the remote path', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => const RemoteCliReady(
          targetId: 'ssh:host-a',
          cli: cli,
          path: '/home/me/.local/bin/claude',
        ),
      ),
      '/home/me/.local/bin/claude',
    );
  });

  test('ssh failed keeps the fallback', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => const RemoteCliFailed(
          targetId: 'ssh:host-a',
          cli: cli,
          message: 'offline',
        ),
      ),
      'claude',
    );
  });

  test('ssh probe error keeps the fallback', () async {
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.ssh,
        fallback: 'claude',
        resolveLocal: () => null,
        probeRemote: () async => throw StateError('offline'),
      ),
      'claude',
    );
  });

  test('wsl keeps the fallback without touching the local resolver', () async {
    var called = false;
    expect(
      await resolveProviderLoginExecutable(
        mode: StorageBackendMode.wsl,
        fallback: 'claude',
        resolveLocal: () {
          called = true;
          return null;
        },
        probeRemote: null,
      ),
      'claude',
    );
    expect(called, isFalse);
  });

  test('target is unused by the helper but kept for future probes', () {
    expect(target.kind, RuntimeKind.ssh);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/provider_login_executable_test.dart`

Expected: 编译失败（`resolveProviderLoginExecutable` 未定义）。

- [ ] **Step 3: 实现纯函数**

Create `client/lib/services/provider/provider_login_executable.dart`:

```dart
import '../remote/remote_cli_readiness.dart';
import '../storage/runtime_context.dart';

/// Resolves the executable an interactive provider login should run.
///
/// The login child runs on the home plane, so a local-only check is wrong for
/// SSH/Termux homes. Missing on the home plane returns null (caller toasts);
/// probe failures keep [fallback] so the login dialog can still try.
Future<String?> resolveProviderLoginExecutable({
  required StorageBackendMode mode,
  required String fallback,
  required String? Function() resolveLocal,
  required Future<RemoteCliReadiness> Function()? probeRemote,
}) async {
  switch (mode) {
    case StorageBackendMode.native:
      return resolveLocal();
    case StorageBackendMode.wsl:
      return fallback;
    case StorageBackendMode.ssh:
      final probe = probeRemote;
      if (probe == null) return fallback;
      try {
        final result = await probe();
        return switch (result) {
          RemoteCliMissing() => null,
          RemoteCliReady(:final path) => path,
          _ => fallback,
        };
      } on Object {
        return fallback;
      }
  }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/provider_login_executable_test.dart`

Expected: PASS（8 个用例）。

- [ ] **Step 5: 接入 action bar**

在 `client/lib/widgets/app_provider/provider_credential_action_bar.dart`：

1. 加 import：

```dart
import '../../services/provider/provider_login_executable.dart';
import '../../services/remote/remote_cli_readiness.dart';
import '../../services/storage/runtime_context.dart';
```

2. 把 `_runInteractiveLogin` 改为：

```dart
Future<bool?> _runInteractiveLogin(
  InteractiveCliLoginCapability capability,
  AppProviderConfig provider,
) async {
  final intent = _resolveLaunchIntent(provider.cli);
  final homeContext = homeStorageOf(context).context;
  final readiness = homeContext.mode == StorageBackendMode.ssh
      ? context.read<RemoteCliReadinessService>()
      : null;
  final executable = await resolveProviderLoginExecutable(
    mode: homeContext.mode,
    fallback: intent.executable,
    resolveLocal: () => CliSpawnPath().tryResolve(intent.executable),
    probeRemote: readiness == null
        ? null
        : () => readiness.probe(target: homeContext.target, cli: provider.cli),
  );
  if (!mounted) return false;
  if (executable == null) {
    AppLogger.instance.w(
      'Provider sign-in: cannot start '
      '"${intent.executable}" (${intent.origin.name}). ${intent.diagnostics}',
    );
    AppToast.show(
      context,
      message: context.l10n.provider.credentialsCliNotFound(
        cliName: cliDisplayName(
          provider.cli,
          context.l10n,
          registry: AgentCatalogScope.of(context),
        ),
      ),
      variant: TpToastVariant.error,
    );
    return false;
  }
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => capability.buildLoginDialog(
      context,
      provider: provider,
      executable: executable,
    ),
  );
}
```

- [ ] **Step 6: 跑相关测试**

Run: `cd client && dart run tool/run_tests.dart test/services/provider/provider_login_executable_test.dart test/widgets/app_provider/app_provider_form_test.dart`

Expected: PASS。

- [ ] **Step 7: 提交**

```bash
git add client/lib/services/provider/provider_login_executable.dart client/lib/widgets/app_provider/provider_credential_action_bar.dart client/test/services/provider/provider_login_executable_test.dart
git commit -m "fix(providers): resolve interactive login executable on the home plane"
```

---

### Task 6: 全量验证

- [ ] **Step 1: 静态检查**

Run: `cd client && flutter analyze`

Expected: No issues found.

- [ ] **Step 2: 跑受影响测试**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/provider/provider_cli_availability_test.dart \
  test/services/provider/provider_login_executable_test.dart \
  test/widgets/app_provider/provider_cli_install_gate_test.dart \
  test/pages/llm_config/llm_providers_right_panel_gate_test.dart \
  test/pages/llm_config/provider_cli_gate_android_test.dart
```

Expected: 全部 PASS。

- [ ] **Step 3: 手工检查**

- 桌面：选一个未安装 CLI、且无供应商 → 右栏空白 + 「安装 {CLI}」；点按钮 → 设置弹窗定位 CLI 分区；装好后返回 → 恢复正常。
- 桌面：未安装但有供应商 → 仍显示详情；点「添加」→ 引导页。
- Android/远程：用 SSH home 重复上述；远程没装 → 引导页，远程已装 → 正常。

- [ ] **Step 4: 提交剩余改动（如有）**

```bash
git add -A client/lib client/test client/lib/i18n client/lib/l10n
git commit -m "chore(providers): finish CLI install gate wiring"
```
