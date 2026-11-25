# Agent Runtime Phase 1A：不可变 Registry 与 Descriptor 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** 在不迁移 144 个 app 消费者的前提下，把 api 的 `AgentRegistry` 改为一次构造、不可变快照，并让 bundle 生成 definition 列表而不是向可变 registry 写入。

**Architecture:** 新增 `AgentDescriptor` 作为后续包级闭环的清单契约；`AgentRegistry.fromDefinitions` 一次性校验并快照能力；生成器输出 `createAgentDefinitions` 与 `builtInDefaultAgentId`；`AppAgentRegistry` 只保留为过渡 composition owner，但内部不再重新注册 capability。`CliToolRegistry` 暂不动，Phase 1B/1C 再删除。

**Tech Stack:** Dart 3.8.1 / Flutter / `build_runner ^2.17.1` / `build ^5.0.0` / `source_gen ^4.3.1` / `analyzer ^14.7.0` / `package:test` / `flutter_test` / `equatable ^2.0.5`

## Global Constraints

- 设计事实源：`docs/superpowers/specs/2026-11-25-single-agent-runtime-design.md`。
- **绝不直接运行 `flutter test`**：一律 `cd client && dart run tool/run_tests.dart <paths/options>`；包测试使用 `--package <path>`。
- 测试 runner 失败时退出码可能为 0：必须读取摘要行确认 `All tests passed!`。
- 每个 Task 结束独立 commit；只 `git add` 本 Task 文件，不 `git add -A`。
- 修改包后必须在包目录单独运行 `dart analyze`；根 `flutter analyze` 不覆盖 `client/packages/**`。
- 不提交任何 `pubspec.lock`、`.dart_tool/`、`build/` 产物。
- 不改变用户数据、CLI 原生配置、l10n 或产品行为。
- 本计划不删除 `CliToolRegistry`、`CliBootstrap`、`AgentIdentityRef` 或全局 host hook；它们属于 Phase 1B/1C。
- 本计划保留 `AgentDefinition.ui` 与 `AgentMetadata` 的过渡字段；删除它们属于 Phase 2。
- 文件软限：`services/` ~600 行；新增 api 文件保持单一职责。
- 日志用现有 `AgentLogger`；不新增 `print`。

---

## File Structure

```text
client/packages/teampilot-agent-api/
  lib/src/agent_metadata.dart                         # value equality
  lib/src/agent_descriptor.dart                       # new package manifest contract
  lib/src/agent_capability_lookup.dart                # new narrow lookup contract
  lib/src/agent_registry.dart                         # immutable snapshot
  lib/teampilot_agent_api.dart                        # exports
  test/agent_metadata_test.dart                       # new
  test/agent_descriptor_test.dart                     # new
  test/agent_registry_test.dart                       # rewritten

client/packages/teampilot-agents/teampilot-agents-builder/
  lib/builder.dart                                    # emit definition list factory

client/packages/teampilot-agents/teampilot-agents-bundle/
  lib/register_all.g.dart                             # regenerated
  test/register_all_content_test.dart                 # updated static contract
  test/agent_manifest_consistency_test.dart           # updated regex contract

client/lib/services/cli/registry/agent_ports/
  app_agent_registry.dart                             # build immutable registry once

client/test/services/cli/
  agent_registration_test.dart                        # use generated list factory
```

---

### Task 1: AgentMetadata 值语义

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/agent_metadata.dart`
- Modify: `client/packages/teampilot-agent-api/test/agent_metadata_test.dart`

**Interfaces:**
- Consumes: 现有 `AgentMetadata` 构造参数。
- Produces: `AgentMetadata` 实现 `Equatable`，`==` / `hashCode` 按全部字段比较；descriptor/definition 一致性校验可使用值相等。

- [x] **Step 1: 写失败测试**

把 `client/packages/teampilot-agent-api/test/agent_metadata_test.dart` 替换为（保留已有 presentation 测试，并新增值相等测试）：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('metadata carries presentation keys', () {
    const meta = AgentMetadata(
      displayName: 'X',
      icon: 'x.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
      iconKey: 'x',
      usageColor: 0xFF112233,
    );
    expect(meta.iconKey, 'x');
    expect(meta.usageColor, 0xFF112233);
  });

  test('equal metadata values compare and hash equally', () {
    final a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {'preToolUse': {'PreToolUse'}},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty', 'acp'},
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );
    final b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {'preToolUse': {'PreToolUse'}},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty', 'acp'},
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );

    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
  });

  test('different display names are not equal', () {
    const a = AgentMetadata(
      displayName: 'Fake A',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );
    const b = AgentMetadata(
      displayName: 'Fake B',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );

    expect(a, isNot(equals(b)));
  });

  test('different transport sets are not equal', () {
    const a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'pty'},
    );
    const b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      hookSupport: {},
      providerPersistenceStrategy: 'default',
      usageCategory: 'cli',
      transport: {'acp'},
    );

    expect(a, isNot(equals(b)));
  });
}
```

- [x] **Step 2: 运行测试确认失败**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_metadata_test.dart
```

Expected: FAIL，`expect(a, equals(b))` 不成立，因为当前类没有值相等。

- [x] **Step 3: 实现值相等**

把 `client/packages/teampilot-agent-api/lib/src/agent_metadata.dart` 替换为：

```dart
import 'package:equatable/equatable.dart';

/// Agent-owned metadata. Replaces the app-side `Map<CliTool, ...>` tables
/// and the exhaustive l10n switch in the final state.
final class AgentMetadata extends Equatable {
  const AgentMetadata({
    required this.displayName,
    required this.icon,
    required this.hookSupport,
    required this.providerPersistenceStrategy,
    required this.usageCategory,
    required this.transport,
    this.iconKey,
    this.usageColor,
  });

  final String displayName;
  final String icon;
  final Map<String, Set<String>> hookSupport;
  final String providerPersistenceStrategy;
  final String usageCategory;
  final Set<String> transport;
  final String? iconKey;

  /// ARGB color (`0xAARRGGBB`) as an int so the api does not depend on
  /// material's `Color`.
  final int? usageColor;

  @override
  List<Object?> get props => [
    displayName,
    icon,
    hookSupport,
    providerPersistenceStrategy,
    usageCategory,
    transport,
    iconKey,
    usageColor,
  ];
}
```

- [x] **Step 4: 运行测试与包 analyze**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_metadata_test.dart
```

Expected: `All tests passed!`。

Run:

```bash
cd client/packages/teampilot-agent-api && dart analyze
```

Expected: 无 error；允许既有 warning/info 基线。

- [x] **Step 5: 提交**

```bash
git add client/packages/teampilot-agent-api/lib/src/agent_metadata.dart client/packages/teampilot-agent-api/test/agent_metadata_test.dart
git commit -m "refactor(agent-api): make agent metadata value-equal"
```

---

### Task 2: AgentDescriptor 契约

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/agent_descriptor.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Create: `client/packages/teampilot-agent-api/test/agent_descriptor_test.dart`

**Interfaces:**
- Consumes: `AgentId`、`AgentMetadata`、`AgentDefinition`、`AgentContext`、`CliExecutableCapability`。
- Produces:
  - `abstract interface class AgentDescriptor`
  - `AgentId get id`
  - `AgentMetadata get metadata`
  - `CliExecutableCapability createExecutableCapability()`
  - `AgentDefinition createDefinition(AgentContext context)`

- [x] **Step 1: 写失败测试**

创建 `client/packages/teampilot-agent-api/test/agent_descriptor_test.dart`：

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('descriptor exposes identity, metadata and portable executable', () {
    const descriptor = _FakeDescriptor();

    expect(descriptor.id, const AgentId('fake'));
    expect(descriptor.metadata.displayName, 'Fake');
    expect(
      descriptor.createExecutableCapability().defaultExecutableName,
      'fake-bin',
    );
  });

  test('descriptor creates a definition from the supplied context', () {
    const descriptor = _FakeDescriptor();
    final definition = descriptor.createDefinition(_context());

    expect(definition.id, descriptor.id);
    expect(definition.metadata, descriptor.metadata);
    expect(definition.capabilities, hasLength(1));
  });
}

AgentContext _context() => AgentContext(ports: _allPorts);

final _allPorts = AgentPorts(
  storage: _Stub(),
  fileSystem: _Stub(),
  processRunner: _Stub(),
  modelCatalog: _Stub(),
  acpRuntime: _Stub(),
  hookRuntime: _Stub(),
  localization: _Stub(),
  logger: _Stub(),
);

const _metadata = AgentMetadata(
  displayName: 'Fake',
  icon: 'fake.svg',
  hookSupport: {},
  providerPersistenceStrategy: 'default',
  usageCategory: 'cli',
  transport: {'pty'},
);

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentMetadata get metadata => _metadata;

  @override
  CliExecutableCapability createExecutableCapability() =>
      const _FakeExecutableCapability();

  @override
  AgentDefinition createDefinition(AgentContext context) =>
      _FakeDefinition(context);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentMetadata get metadata => _metadata;

  @override
  Iterable<AgentCapability> get capabilities => const [_FakeCapability()];

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final class _FakeUiFactory implements AgentUiFactory {
  const _FakeUiFactory();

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

final class _FakeExecutableCapability implements CliExecutableCapability {
  const _FakeExecutableCapability();

  @override
  String get defaultExecutableName => 'fake-bin';

  @override
  CliExecutablePathRowSpec get executablePathRowSpec => const CliExecutablePathRowSpec(
    titleKey: null,
    subtitleKey: null,
    fieldKey: 'fake',
    browseKey: 'fakeBrowse',
    resetKey: 'fakeReset',
    debouncerTag: 'fake',
    installKey: 'fakeInstall',
  );

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'unused');

  @override
  String get labelKey => 'fake';

  @override
  Future<String?> locateRemote(SshCommandRunner run) async => null;

  @override
  String get preferencesPathKey => 'fake';

  @override
  bool get supportsInstaller => false;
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
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  String label(String key) => key;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  p.Context get pathContext => p.posix;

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
  ) async =>
      null;

  @override
  Map<String, Object?>? readJson(String path) => null;

  @override
  String renderGlueScript(String hookId, String event, String command) => '';

  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) =>
      (exitCode: 0, stdout: '', stderr: '');

  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];

  @override
  String? locateAdapter(AgentId id) => null;

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _StubStat implements AgentFileStat {
  @override
  bool get exists => false;

  @override
  bool get isDirectory => false;

  @override
  bool get isFile => false;

  @override
  DateTime? get mtime => null;

  @override
  int? get size => null;
}
```

- [x] **Step 2: 运行测试确认失败**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_descriptor_test.dart
```

Expected: FAIL，`AgentDescriptor` 未定义。

- [x] **Step 3: 新增契约并导出**

创建 `client/packages/teampilot-agent-api/lib/src/agent_descriptor.dart`：

```dart
import 'agent_context.dart';
import 'agent_definition.dart';
import 'agent_metadata.dart';
import 'capabilities/cli_executable_capability.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Immutable package manifest item for one agent.
///
/// Pre-boot discovery can read identity, metadata and executable policy without
/// constructing home-plane runtime services. The full definition is created
/// exactly once by the runtime assembler.
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentMetadata get metadata;

  CliExecutableCapability createExecutableCapability();

  AgentDefinition createDefinition(AgentContext context);
}
```

在 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 的 `export 'src/agent_definition.dart';` 后加入：

```dart
export 'src/agent_descriptor.dart';
```

- [x] **Step 4: 运行测试与包 analyze**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_descriptor_test.dart
```

Expected: `All tests passed!`。

Run:

```bash
cd client/packages/teampilot-agent-api && dart analyze
```

Expected: 无 error；允许既有 warning/info 基线。

- [x] **Step 5: 提交**

```bash
git add client/packages/teampilot-agent-api/lib/src/agent_descriptor.dart client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart client/packages/teampilot-agent-api/test/agent_descriptor_test.dart
git commit -m "feat(agent-api): add immutable agent descriptor contract"
```

---

### Task 3: 不可变 AgentRegistry

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/agent_capability_lookup.dart`
- Rewrite: `client/packages/teampilot-agent-api/lib/src/agent_registry.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart`
- Rewrite: `client/packages/teampilot-agent-api/test/agent_registry_test.dart`

**Interfaces:**
- Consumes: `AgentDefinition`、`AgentCapability`、`AgentId`、`AgentIdentityRef`（仅 `ResourceProviderLookup` 过渡签名）。
- Produces:
  - `abstract interface class AgentCapabilityLookup`
  - `AgentDefinition? tryGet(AgentId id)`
  - `T? capability<T extends AgentCapability>(AgentId id)`
  - `Iterable<T> capabilitiesOf<T>(AgentId id)`
  - `Iterable<AgentDefinition> withCapability<T extends AgentCapability>()`
  - `factory AgentRegistry.fromDefinitions(Iterable<AgentDefinition> definitions, {AgentId? defaultId})`
  - `Iterable<AgentDefinition> get all`
  - `Iterable<AgentDefinition> get launchable`
  - `AgentId? get defaultId`
  - `AgentDefinition require(AgentId id)`

- [x] **Step 1: 写失败测试**

把 `client/packages/teampilot-agent-api/test/agent_registry_test.dart` 替换为：

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('fromDefinitions exposes identity, all and launchable', () {
    final def = _FakeDefinition(const AgentId('fake'));
    final registry = AgentRegistry.fromDefinitions([def]);

    expect(registry.tryGet(const AgentId('fake')), same(def));
    expect(registry.all.map((d) => d.id.value), ['fake']);
    expect(registry.launchable.map((d) => d.id.value), ['fake']);
    expect(registry.defaultId, isNull);
  });

  test('duplicate id throws StateError mentioning both types', () {
    expect(
      () => AgentRegistry.fromDefinitions(const [
        _FakeDefinition(AgentId('fake')),
        _OtherDefinition(AgentId('fake')),
      ]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Duplicate AgentId fake'),
        ),
      ),
    );
  });

  test('capability resolves by type and missing id returns null', () {
    final cap = const _FakeCapability();
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(const AgentId('fake'), caps: [cap]),
    ]);

    expect(
      registry.capability<_FakeCapability>(const AgentId('fake')),
      same(cap),
    );
    expect(
      registry.capability<_FakeCapability>(const AgentId('missing')),
      isNull,
    );
  });

  test('capabilitiesOf preserves definition order', () {
    final first = const _FakeCapability('first');
    final second = const _FakeCapability('second');
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(
        const AgentId('fake'),
        caps: [first, const _OtherCapability(), second],
      ),
    ]);

    expect(
      registry.capabilitiesOf<_FakeCapability>(const AgentId('fake')),
      [first, second],
    );
  });

  test('withCapability returns definitions in registration order', () {
    final registry = AgentRegistry.fromDefinitions(const [
      _FakeDefinition(AgentId('first'), caps: [_FakeCapability()]),
      _FakeDefinition(AgentId('second')),
      _OtherDefinition(AgentId('third')),
    ]);

    expect(
      registry.withCapability<_FakeCapability>().map((d) => d.id.value),
      ['first'],
    );
    expect(
      registry.withCapability<_OtherCapability>().map((d) => d.id.value),
      ['third'],
    );
  });

  test('defaultId is constructor-only and must be registered', () {
    final registry = AgentRegistry.fromDefinitions(
      const [_FakeDefinition(AgentId('fake'))],
      defaultId: const AgentId('fake'),
    );
    expect(registry.defaultId, const AgentId('fake'));

    expect(
      () => AgentRegistry.fromDefinitions(
        const [_FakeDefinition(AgentId('fake'))],
        defaultId: const AgentId('ghost'),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('default AgentId ghost is not registered'),
        ),
      ),
    );
  });

  test('require throws UnknownAgentException without a fallback', () {
    final registry = AgentRegistry.fromDefinitions(const [
      _FakeDefinition(AgentId('fake')),
    ]);

    expect(
      () => registry.require(const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
    expect(
      requireAgent(registry, const AgentId('fake')).id.value,
      'fake',
    );
  });

  test('construction materializes capabilities once', () {
    var enumerations = 0;
    final def = _CountingDefinition(
      const AgentId('fake'),
      onEnumerate: () => enumerations++,
    );
    final registry = AgentRegistry.fromDefinitions([def]);

    final a = registry.capability<_FakeCapability>(const AgentId('fake'));
    final b = registry.capability<_FakeCapability>(const AgentId('fake'));
    expect(identical(a, b), isTrue);
    expect(enumerations, 1);
  });

  test('providersOf accepts the transitional identity reference', () {
    final cap = const _FakeCapability();
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(const AgentId('fake'), caps: [cap]),
    ]);

    expect(
      registry.providersOf<_FakeCapability>(const AgentId('fake')),
      [cap],
    );
  });
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability([this.name = 'fake']);

  final String name;
}

final class _OtherCapability implements AgentCapability {
  const _OtherCapability();
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this._id, {this.caps = const []});

  final AgentId _id;
  final List<AgentCapability> caps;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities => caps;

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _OtherDefinition implements AgentDefinition {
  const _OtherDefinition(this._id);

  final AgentId _id;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities => const [_OtherCapability()];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Other',
    icon: 'other.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'acp'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _CountingDefinition implements AgentDefinition {
  _CountingDefinition(this._id, {required this.onEnumerate});

  final AgentId _id;
  final void Function() onEnumerate;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities {
    onEnumerate();
    return const [_FakeCapability()];
  }

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Counting',
    icon: 'counting.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _FakeUiFactory implements AgentUiFactory {
  const _FakeUiFactory();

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

- [x] **Step 2: 运行测试确认失败**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_registry_test.dart
```

Expected: FAIL，`AgentRegistry.fromDefinitions`、`capabilitiesOf`、`withCapability` 不存在。

- [x] **Step 3: 新增窄 lookup 接口**

创建 `client/packages/teampilot-agent-api/lib/src/agent_capability_lookup.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_definition.dart';

/// Read-only agent definition and capability lookup.
abstract interface class AgentCapabilityLookup {
  AgentDefinition? tryGet(AgentId id);

  T? capability<T extends AgentCapability>(AgentId id);

  Iterable<T> capabilitiesOf<T>(AgentId id);

  Iterable<AgentDefinition> withCapability<T extends AgentCapability>();
}
```

- [x] **Step 4: 用不可变实现替换 registry**

把 `client/packages/teampilot-agent-api/lib/src/agent_registry.dart` 替换为：

```dart
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_capability_lookup.dart';
import 'agent_definition.dart';
import 'resource/resource_provider_lookup.dart';

/// Immutable snapshot of registered agent definitions and capabilities.
final class AgentRegistry
    implements AgentCapabilityLookup, ResourceProviderLookup {
  AgentRegistry._({
    required Map<AgentId, AgentDefinition> definitions,
    required Map<AgentId, List<AgentCapability>> capabilities,
    required this.defaultId,
  }) : _definitions = definitions,
       _capabilities = capabilities;

  factory AgentRegistry.fromDefinitions(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) {
    final definitionsById = <AgentId, AgentDefinition>{};
    final capabilitiesById = <AgentId, List<AgentCapability>>{};

    for (final definition in definitions) {
      final existing = definitionsById[definition.id];
      if (existing != null) {
        throw StateError(
          'Duplicate AgentId ${definition.id.value}: '
          '${existing.runtimeType} and ${definition.runtimeType}',
        );
      }
      definitionsById[definition.id] = definition;
      capabilitiesById[definition.id] = definition.capabilities.toList(
        growable: false,
      );
    }

    if (defaultId != null && !definitionsById.containsKey(defaultId)) {
      throw StateError(
        'default AgentId ${defaultId.value} is not registered',
      );
    }

    return AgentRegistry._(
      definitions: Map.unmodifiable(definitionsById),
      capabilities: Map.unmodifiable(capabilitiesById),
      defaultId: defaultId,
    );
  }

  final Map<AgentId, AgentDefinition> _definitions;
  final Map<AgentId, List<AgentCapability>> _capabilities;

  @override
  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  @override
  T? capability<T extends AgentCapability>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return null;
    for (final cap in caps) {
      if (cap is T) return cap;
    }
    return null;
  }

  @override
  Iterable<T> capabilitiesOf<T>(AgentId id) {
    final caps = _capabilities[id];
    if (caps == null) return const [];
    return caps.whereType<T>();
  }

  @override
  Iterable<AgentDefinition> withCapability<T extends AgentCapability>() =>
      _capabilities.entries
          .where((entry) => entry.value.any((cap) => cap is T))
          .map((entry) => _definitions[entry.key]!);

  Iterable<AgentDefinition> get all => _definitions.values;

  /// Transitional derivation until Phase 2 makes transport capability required.
  Iterable<AgentDefinition> get launchable =>
      all.where((d) => d.metadata.transport.isNotEmpty);

  @override
  Iterable<T> providersOf<T>(AgentIdentityRef id) =>
      capabilitiesOf<T>(id.agentId);

  AgentDefinition require(AgentId id) {
    final definition = tryGet(id);
    if (definition == null) {
      throw UnknownAgentException(id, all.map((d) => d.id).toList());
    }
    return definition;
  }

  final AgentId? defaultId;
}

final class UnknownAgentException implements Exception {
  const UnknownAgentException(this.id, this.registered);

  final AgentId id;
  final Iterable<AgentId> registered;

  @override
  String toString() =>
      'Unknown agent ${id.value}; registered: '
      '${registered.map((e) => e.value).join(', ')}';
}

/// Resolves an agent id without ever falling back to a hard-coded default.
AgentDefinition requireAgent(AgentRegistry registry, AgentId id) =>
    registry.require(id);
```

- [x] **Step 5: 导出新接口**

在 `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 的 `export 'src/agent_capability.dart';` 后加入：

```dart
export 'src/agent_capability_lookup.dart';
```

- [x] **Step 6: 运行测试与包 analyze**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api test/agent_registry_test.dart
```

Expected: `All tests passed!`。

Run:

```bash
cd client/packages/teampilot-agent-api && dart analyze
```

Expected: 无 error；允许既有 warning/info 基线。

- [x] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-api/lib/src/agent_capability_lookup.dart client/packages/teampilot-agent-api/lib/src/agent_registry.dart client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart client/packages/teampilot-agent-api/test/agent_registry_test.dart
git commit -m "refactor(agent-api): make agent registry immutable"
```

---

### Task 4: 生成器输出 Definition 列表

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agents-builder/lib/builder.dart`
- Regenerate: `client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart`

**Interfaces:**
- Consumes: 不可变 `AgentRegistry`、现有 `AgentContext`、11 个 `*AgentDefinition`。
- Produces:
  - `const AgentId builtInDefaultAgentId`
  - `List<AgentDefinition> createAgentDefinitions(AgentContext context)`
  - 既有 `const List<AgentId> builtInAgentIds`
  - 不再生成 `registerAllAgents`

- [x] **Step 1: 更新 bundle 静态契约测试**

把 `client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart` 替换为：

```dart
import 'dart:io';

import 'package:test/test.dart';

const _builtInIds = [
  'antigravity',
  'claude',
  'codebuddy',
  'codex',
  'cursor',
  'flashskyai',
  'gemini',
  'grok',
  'opencode',
  'qoder',
  'qoder-cn',
];

const _expectedClasses = {
  'antigravity': 'AntigravityAgentDefinition',
  'claude': 'ClaudeAgentDefinition',
  'codebuddy': 'CodebuddyAgentDefinition',
  'codex': 'CodexAgentDefinition',
  'cursor': 'CursorAgentDefinition',
  'flashskyai': 'FlashskyaiAgentDefinition',
  'gemini': 'GeminiAgentDefinition',
  'grok': 'GrokAgentDefinition',
  'opencode': 'OpencodeAgentDefinition',
  'qoder': 'QoderAgentDefinition',
  'qoder-cn': 'QodercnAgentDefinition',
};

void main() {
  final generated = File('lib/register_all.g.dart').readAsStringSync();
  final definitionLines = generated
      .split('\n')
      .where((line) => line.contains('(context),'))
      .toList();

  test('createAgentDefinitions emits all 11 built-in definitions', () {
    expect(
      generated,
      contains('List<api.AgentDefinition> createAgentDefinitions('),
    );
    expect(definitionLines, hasLength(11));
    expect(
      generated,
      contains("const common.AgentId builtInDefaultAgentId = common.AgentId('claude');"),
    );
    expect(generated, isNot(contains('registry.register(')));

    for (final id in _builtInIds) {
      final package = 'teampilot_agent_${id.replaceAll('-', '_')}';
      expect(
        generated,
        contains("import 'package:$package/"),
        reason: '$id barrel import missing from generated file',
      );
      final className = _expectedClasses[id]!;
      expect(
        definitionLines.any((line) => line.contains('$className(context)')),
        isTrue,
        reason: '$id ($className) is missing',
      );
    }
  });

  test('builtInAgentIds lists every definition identity in id order', () {
    final idLines = generated
        .split('\n')
        .where((line) => line.trimLeft().startsWith("common.AgentId('"))
        .toList();
    final ids = [
      for (final line in idLines)
        RegExp(r"common\.AgentId\('([^']+)'\)").firstMatch(line)!.group(1)!,
    ];

    expect(ids, _builtInIds);
    expect(definitionLines.length, ids.length);
  });
}
```

把 `client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart` 的第一个 test 替换为：

```dart
  test('generated factory creates every imported agent barrel', () {
    final generated = File(
      '$bundleDir/lib/register_all.g.dart',
    ).readAsStringSync();
    expect(generated, contains('List<api.AgentDefinition> createAgentDefinitions('));
    expect(generated, contains('const common.AgentId builtInDefaultAgentId ='));
    expect(generated, isNot(contains('if (id ==')));
    expect(generated, isNot(contains('registry.register(')));

    final creations = RegExp(
      r'a\d+\.(\w+)\(context\),',
    ).allMatches(generated).map((m) => m.group(1)!).toList();
    expect(
      creations,
      isNotEmpty,
      reason: 'generated file must create at least one agent',
    );
    expect(
      creations.toSet().length,
      creations.length,
      reason: 'each created class must be unique',
    );

    final agentImports = RegExp(
      r"import 'package:(teampilot_agent_[a-z0-9_]+)/[^']+'\s+as a\d+;",
    ).allMatches(generated).where((m) => m.group(1) != _apiPackage).toList();
    expect(
      agentImports.length,
      creations.length,
      reason: 'one definition per imported agent barrel',
    );
  });
```

- [x] **Step 2: 运行测试确认失败**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/register_all_content_test.dart test/agent_manifest_consistency_test.dart
```

Expected: FAIL，生成物仍包含 `registerAllAgents` / `registry.register`。

- [x] **Step 3: 修改 builder 输出**

在 `client/packages/teampilot-agents/teampilot-agents-builder/lib/builder.dart` 中，把生成函数主体的这段：

```dart
    buffer
      ..writeln(
        '\nvoid registerAllAgents(api.AgentRegistry registry, '
        'api.AgentContext context) {',
      )
      ..writeln("  registry.defaultId = const common.AgentId('$defaultId');");
    for (final f in found) {
      buffer.writeln(
        '  registry.register(${aliasByUri[f.importUri]}.${f.className}(context));',
      );
    }
    buffer
      ..writeln('}')
      ..writeln()
      ..writeln('/// Every agent identity registered by [registerAllAgents],')
```

替换为：

```dart
    buffer
      ..writeln(
        "const common.AgentId builtInDefaultAgentId = "
        "common.AgentId('$defaultId');",
      )
      ..writeln()
      ..writeln(
        'List<api.AgentDefinition> createAgentDefinitions('
        'api.AgentContext context) => [',
      );
    for (final f in found) {
      buffer.writeln(
        '  ${aliasByUri[f.importUri]}.${f.className}(context),',
      );
    }
    buffer
      ..writeln('];')
      ..writeln()
      ..writeln('/// Every agent identity emitted by [createAgentDefinitions],')
```

- [x] **Step 4: 重新生成并格式化检查**

Run:

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && dart run build_runner build
```

Expected: `Built with build_runner/aot`，生成 `lib/register_all.g.dart`，其中包含 `createAgentDefinitions`，不包含 `registry.register`。

Run:

```bash
cd client/packages/teampilot-agents/teampilot-agents-builder && dart analyze
```

Expected: 无 error；允许既有 warning/info 基线。

Run:

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && dart analyze
```

Expected: 无 error；允许 manifest 的既有 unused-import warning。

- [x] **Step 5: 运行 bundle 测试**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agents/teampilot-agents-bundle test/register_all_content_test.dart test/agent_manifest_consistency_test.dart
```

Expected: `All tests passed!`。

- [x] **Step 6: 提交**

```bash
git add client/packages/teampilot-agents/teampilot-agents-builder/lib/builder.dart client/packages/teampilot-agents/teampilot-agents-bundle/lib/register_all.g.dart client/packages/teampilot-agents/teampilot-agents-bundle/test/register_all_content_test.dart client/packages/teampilot-agents/teampilot-agents-bundle/test/agent_manifest_consistency_test.dart
git commit -m "refactor(agents-bundle): generate immutable definition lists"
```

---

### Task 5: AppAgentRegistry 一次性构造

**Files:**
- Modify: `client/lib/services/cli/registry/agent_ports/app_agent_registry.dart`
- Modify: `client/test/services/cli/agent_registration_test.dart`
- Modify: `client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart`（仅 test 名称）

**Interfaces:**
- Consumes: `AgentRegistry.fromDefinitions`、`createAgentDefinitions`、`builtInDefaultAgentId`。
- Produces: `AppAgentRegistry.registry` 在 configure 前返回空快照，configure 后返回不可变 registry；不提供重新注册入口。

- [x] **Step 1: 更新 app 注册测试为失败状态**

在 `client/test/services/cli/agent_registration_test.dart` 中：

1. 保留现有 import。
2. 在 `void main()` 后加入 helper：

```dart
AgentRegistry _registry({AgentPorts? ports}) => AgentRegistry.fromDefinitions(
  createAgentDefinitions(AgentContext(ports: ports ?? _allPorts)),
  defaultId: builtInDefaultAgentId,
);
```

3. 把每个：

```dart
final registry = AgentRegistry();
registerAllAgents(registry, AgentContext(ports: _allPorts));
```

替换为：

```dart
final registry = _registry();
```

4. 把 `registry materialization keeps the roster mtime cache alive` 中的：

```dart
final registry = AgentRegistry();
registerAllAgents(
  registry,
  AgentContext(
    ports: AgentPorts(
      storage: _Stub(),
      fileSystem: fs,
      processRunner: _Stub(),
      modelCatalog: _Stub(),
      acpRuntime: _Stub(),
      hookRuntime: _Stub(),
      localization: _Stub(),
      logger: _Stub(),
    ),
  ),
);
```

替换为：

```dart
final registry = _registry(
  ports: AgentPorts(
    storage: _Stub(),
    fileSystem: fs,
    processRunner: _Stub(),
    modelCatalog: _Stub(),
    acpRuntime: _Stub(),
    hookRuntime: _Stub(),
    localization: _Stub(),
    logger: _Stub(),
  ),
);
```

把 `client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart` 中 test 名：

```dart
'generated registerAllAgents builds every built-in definition with metadata',
```

改为：

```dart
'generated definitions build every built-in agent with metadata',
```

- [x] **Step 2: 运行测试确认失败**

Run:

```bash
cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart test/services/cli/registry/agent_ports/app_agent_registry_test.dart
```

Expected: FAIL，`registerAllAgents` 已不存在或 `AgentRegistry()` / `register` 已不存在。

- [x] **Step 3: 修改 AppAgentRegistry**

在 `client/lib/services/cli/registry/agent_ports/app_agent_registry.dart` 中：

把：

```dart
  final AgentRegistry _registry = AgentRegistry();
  bool _configured = false;

  AgentRegistry get registry => _registry;
```

替换为：

```dart
  AgentRegistry? _configuredRegistry;
  final AgentRegistry _emptyRegistry = AgentRegistry.fromDefinitions(const []);
  bool _configured = false;

  AgentRegistry get registry => _configuredRegistry ?? _emptyRegistry;
```

把 `_publishApiHooks()` 内：

```dart
    WorkspaceCliCache.bindingLookup = (tool) =>
        _registry
            .capability<CacheLayoutCapability>(AgentId(tool.value))
            ?.bindings ??
        const [];
```

替换为：

```dart
    WorkspaceCliCache.bindingLookup = (tool) =>
        registry
            .capability<CacheLayoutCapability>(AgentId(tool.value))
            ?.bindings ??
        const [];
```

把 `sessionMemberHome` hook 内：

```dart
      final cap =
          _registry.capability<CliSessionCapability>(tool) ??
          CliToolRegistry.builtIn().capability<CliSessionCapability>(tool) ??
          const DefaultCliConfigLayout();
```

替换为：

```dart
      final cap =
          registry.capability<CliSessionCapability>(tool) ??
          CliToolRegistry.builtIn().capability<CliSessionCapability>(tool) ??
          const DefaultCliConfigLayout();
```

把 `configure` 中：

```dart
    registerAllAgents(
      _registry,
      AgentContext(ports: AppAgentPorts.build(storage: storage)),
    );
```

替换为：

```dart
    _configuredRegistry = AgentRegistry.fromDefinitions(
      createAgentDefinitions(
        AgentContext(ports: AppAgentPorts.build(storage: storage)),
      ),
      defaultId: builtInDefaultAgentId,
    );
```

把 `configureForTestWithNoopPorts` 中：

```dart
    registerAllAgents(_registry, _noopContext());
```

替换为：

```dart
    _configuredRegistry = AgentRegistry.fromDefinitions(
      createAgentDefinitions(_noopContext()),
      defaultId: builtInDefaultAgentId,
    );
```

把 `configureForTestWithDefinitions` 中：

```dart
    for (final d in definitions) {
      _registry.register(d);
    }
```

替换为：

```dart
    _configuredRegistry = AgentRegistry.fromDefinitions(definitions);
```

- [x] **Step 4: 运行定向测试**

Run:

```bash
cd client && dart run tool/run_tests.dart test/services/cli/agent_registration_test.dart test/services/cli/registry/agent_ports/app_agent_registry_test.dart
```

Expected: `All tests passed!`。

- [x] **Step 5: 跑 app analyze 与包 analyze**

Run:

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: 0 error。

Run:

```bash
cd client/packages/teampilot-agent-api && dart analyze
```

Expected: 无 error；允许既有 warning/info 基线。

Run:

```bash
cd client/packages/teampilot-agents/teampilot-agents-bundle && dart analyze
```

Expected: 无 error（允许既有 info/warning）。

- [x] **Step 6: 全量 api 单测**

Run:

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-api
```

Expected: `All tests passed!`。

- [x] **Step 7: 提交**

```bash
git add client/lib/services/cli/registry/agent_ports/app_agent_registry.dart client/test/services/cli/agent_registration_test.dart client/test/services/cli/registry/agent_ports/app_agent_registry_test.dart
git commit -m "refactor(app): build the agent registry as an immutable snapshot"
```

---

## Phase 1A 验收

- [x] `AgentRegistry` 没有公开 `register`、`decorate`、`configure` 或可变 `defaultId` setter。
- [x] bundle 生成 `createAgentDefinitions`，不再生成 `registerAllAgents`。
- [x] `AppAgentRegistry` 内部不再向 registry 注册 capability。
- [x] api 包全部测试通过，bundle 静态契约测试通过。
- [x] app 定向注册测试通过，`flutter analyze` 0 error。
- [x] `git status --short` 干净，无 lock/build 产物。

## 后续计划边界

- **Phase 1B**：`AgentIdentityRef → AgentId` 全量迁移，删除 `CliToolRegistry` / `CliToolRegistryScope` / `CliBootstrap` / `CliToolDefinition` / `CliCapability`。
- **Phase 1C**：`AgentHostServices` 与全局 hook 删除，包内 definition 通过显式端口构造能力。
- **Phase 2**：descriptor 落地到 11 个 agent 包，合并 `*_cli_tool.dart`，删除 bootstrap entry 与 `built_in_cli_tools.dart` / `built_in_capabilities.dart`。

## Phase 1A 完成记录

- 日期：2026-11-25
- 代码最终 HEAD：`fc083b025`
- 实施范围：`a59b445f8..fc083b025`（之后仅追加完成记录文档）
- 5 个 Task 均通过独立 spec/quality review；最终全分支 review 的阻塞问题已修复并通过 scoped re-review。

### 交付

- `AgentMetadata` 支持完整字段值相等。
- 新增 `AgentDescriptor` 与 `AgentCapabilityLookup`。
- `AgentRegistry` 改为一次构造、不可变快照；删除公开 `register` / `decorate` / `configure` / 可变 `defaultId`。
- bundle 生成 `createAgentDefinitions` / `builtInDefaultAgentId`，不再向 registry 写入。
- `AppAgentRegistry` 只在配置成功后原子发布快照；失败后允许重试。

### 最终验证

- api 包：60 passed。
- bundle 包：13 passed。
- app 定向注册测试：11 passed。
- builder `dart analyze`：0 issues。
- api / bundle `dart analyze`：0 error，仅既有 warning/info。
- app `flutter analyze --no-fatal-infos --no-fatal-warnings`：0 error，528 个既有 warning/info，无增长。
- `build_runner build`：0 outputs，生成物稳定。
- 全量 suite（`--concurrency=2`）：**12974 passed / 2 skipped / 0 failed**。
- 首次默认并发全量出现 3 个 tester localhost `HttpException` 加载瞬态；3 个文件单独重跑全部通过，低并发全量复绿。
- `git diff --check` 通过，工作树干净。

### 延后项（非阻塞）

- `AgentMetadata` 的 map/set 深不可变在 Phase 2 metadata 简化时处理；当前内置定义均使用 const metadata。
- 后续测试硬化：无约束 `providersOf<T>`、输入列表变更隔离、descriptor context forwarding、更完整的 metadata 负向测试。
