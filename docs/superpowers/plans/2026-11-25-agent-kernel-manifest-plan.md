# Agent Kernel / Manifest / Registry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 建立纯 Dart 的 agent kernel，包含不可变 manifest、descriptor/definition、capability cardinality 与 registry 构造期校验，为后续 runtime/protocol/transport 计划提供唯一类型来源。

**Architecture:** 新建 `teampilot-agent-kernel` 包，不接入 app 运行时；它只依赖 `teampilot-common` 和纯 Dart 工具包。现有 `teampilot-agent-api` 暂时不动，后续计划再把 agent 包和 app 迁移到 kernel，避免在契约尚未稳定时复制旧行为。

**Tech Stack:** Dart 3.8.1、`package:test`、`equatable`、`collection`、`meta`。

## Global Constraints

- 执行根：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`。
- 不保留源代码兼容 API；本计划不创建旧类型 alias、adapter 或 fallback。
- `teampilot-agent-kernel` 必须保持纯 Dart：禁止 Flutter、dartssh2、PTY、app、bundle 或其它 agent 包依赖。
- 不引入运行时插件加载、反射或动态 classpath 扫描。
- 禁止直接运行 `flutter test`；包测试统一使用 `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel`。
- 测试通过标准读取 runner 的 `All tests passed!` 摘要，不只信任退出码。
- 每个 Task 独立提交；提交前运行 `dart format`、`dart analyze` 和对应定向测试。
- 不使用 `print`；测试失败信息通过 `expect`/异常表达。
- 路径必须使用 `HomeStorage`/`RuntimeContextRegistry` 注入；本计划只涉及纯包，不读取 `Directory.current` 作为数据根。
- 最终全量验证：`cd client && dart run tool/run_tests.dart`，只运行一次并读取摘要。

---

## File Structure

```text
client/packages/teampilot-agent-kernel/
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_kernel.dart
    src/
      agent_capability.dart
      agent_protocol.dart
      agent_metadata.dart
      capability_spec.dart
      agent_manifest.dart
      executable_policy.dart
      environment_revision.dart
      agent_host_services.dart
      agent_build_context.dart
      agent_definition.dart
      agent_descriptor.dart
      agent_error.dart
      agent_registry.dart
  test/
    kernel_package_test.dart
    agent_domain_test.dart
    agent_manifest_test.dart
    agent_descriptor_test.dart
    agent_registry_test.dart
    kernel_purity_test.dart

.github/workflows/client-verify.yml
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
```

职责：

- `agent_protocol.dart`：协议、传输和合法组合值。
- `capability_spec.dart`：capability key、cardinality、stage、product role。
- `agent_manifest.dart`：不可变 agent 静态清单。
- `agent_descriptor.dart`：pre-boot policy 与 runtime definition factory。
- `agent_registry.dart`：一次性构造、能力校验和不可变查询。

---

### Task 1: 创建纯 Dart kernel 包与 CI 入口

**Files:**
- Create: `client/packages/teampilot-agent-kernel/pubspec.yaml`
- Create: `client/packages/teampilot-agent-kernel/analysis_options.yaml`
- Create: `client/packages/teampilot-agent-kernel/lib/teampilot_agent_kernel.dart`
- Create: `client/packages/teampilot-agent-kernel/test/kernel_package_test.dart`
- Modify: `.github/workflows/client-verify.yml:138-143`

**Interfaces:**
- Consumes: `package:teampilot_common/teampilot_common.dart` 的 `AgentId`。
- Produces: package `teampilot_agent_kernel`，barrel 暂时只导出 `AgentId`。

- [ ] **Step 1: 创建 pubspec**

```yaml
name: teampilot_agent_kernel
description: Pure-Dart kernel contracts for TeamPilot agent packages.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  collection: ^1.19.0
  equatable: ^2.0.5
  teampilot_common:
    path: ../teampilot-common

dev_dependencies:
  lints: ^5.0.0
  test: ^1.25.0
```

- [ ] **Step 2: 创建 analysis options**

```yaml
include: package:lints/recommended.yaml

analyzer:
  errors:
    invalid_annotation_target: ignore
```

- [ ] **Step 3: 创建 barrel**

```dart
export 'package:teampilot_common/teampilot_common.dart' show AgentId;
```

- [ ] **Step 4: 写包 smoke test**

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('kernel exports the canonical AgentId', () {
    const id = AgentId('fake');
    expect(id.value, 'fake');
    expect(id.isValid, isTrue);
  });
}
```

- [ ] **Step 5: 解析依赖并运行测试**

Run:

```bash
cd client/packages/teampilot-agent-kernel && dart pub get
cd /home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a/client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/kernel_package_test.dart
```

Expected: `All tests passed!`，1 个测试通过。

- [ ] **Step 6: 把 kernel 加入 CI**

在 `.github/workflows/client-verify.yml` 的 `Agent package tests` 步骤中，`teampilot-common` 后新增：

```yaml
          dart run tool/run_tests.dart --package packages/teampilot-agent-kernel
```

在该步骤前新增：

```yaml
      - name: Agent kernel analyze
        working-directory: client/packages/teampilot-agent-kernel
        run: |
          dart pub get
          dart analyze
```

- [ ] **Step 7: 格式化、分析、提交**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/kernel_package_test.dart
git add client/packages/teampilot-agent-kernel .github/workflows/client-verify.yml
git commit -m "feat(agent-kernel): scaffold pure Dart contract package"
```

Expected: analyze 0 error；测试摘要 `All tests passed!`。

---

### Task 2: 协议、传输、capability marker 与展示 metadata

**Files:**
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_protocol.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_capability.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_metadata.dart`
- Create: `client/packages/teampilot-agent-kernel/test/agent_domain_test.dart`
- Modify: `client/packages/teampilot-agent-kernel/lib/teampilot_agent_kernel.dart`

**Interfaces:**
- Consumes: `AgentId`。
- Produces:
  - `enum AgentProtocol { acp, tui, headless }`
  - `enum ExecutionTransport { localPipe, localPty, sshExec, sshPty, wsl, container }`
  - `final class ProtocolTransportPair`
  - `abstract interface class AgentCapability`
  - `abstract interface class ProtocolCapability`
  - `abstract interface class TransportCapability`
  - `final class AgentMetadata`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('protocol transport pair is a value', () {
    const a = ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.sshExec,
    );
    const b = ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.sshExec,
    );

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(
        const ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPipe,
        ),
      ),
    );
  });

  test('metadata contains presentation data only', () {
    const metadata = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );

    expect(metadata.displayName, 'Fake');
    expect(metadata.icon, 'fake.svg');
    expect(metadata.usageCategory, 'cli');
    expect(metadata.iconKey, 'fake');
    expect(metadata.usageColor, 0xFF112233);
  });

  test('metadata equality includes every presentation field', () {
    final a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );
    final b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      usageColor: 0xFF112233,
    );

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(
        AgentMetadata(
          displayName: 'Other',
          icon: 'fake.svg',
          usageCategory: 'cli',
          iconKey: 'fake',
          usageColor: 0xFF112233,
        ),
      ),
    );
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_domain_test.dart
```

Expected: FAIL，`ProtocolTransportPair`、`AgentMetadata` 未定义。

- [ ] **Step 3: 实现协议与 capability marker**

`lib/src/agent_protocol.dart`：

```dart
/// Interaction protocol spoken by an agent process.
enum AgentProtocol { acp, tui, headless }

/// Byte channel used to reach the agent process.
enum ExecutionTransport {
  localPipe,
  localPty,
  sshExec,
  sshPty,
  wsl,
  container,
}

/// One legal protocol/transport combination.
final class ProtocolTransportPair {
  const ProtocolTransportPair({
    required this.protocol,
    required this.transport,
  });

  final AgentProtocol protocol;
  final ExecutionTransport transport;

  @override
  bool operator ==(Object other) =>
      other is ProtocolTransportPair &&
      other.protocol == protocol &&
      other.transport == transport;

  @override
  int get hashCode => Object.hash(protocol, transport);
}
```

`lib/src/agent_capability.dart`：

```dart
import 'agent_protocol.dart';

/// Marker for capabilities exposed by an agent definition.
abstract interface class AgentCapability {}

/// Declares one interaction protocol implemented by the agent.
abstract interface class ProtocolCapability implements AgentCapability {
  AgentProtocol get protocol;
}

/// Declares the legal protocol/transport combinations for the agent.
abstract interface class TransportCapability implements AgentCapability {
  Set<ProtocolTransportPair> get supportedLaunches;
}
```

- [ ] **Step 4: 实现展示 metadata**

`lib/src/agent_metadata.dart`：

```dart
import 'package:equatable/equatable.dart';

/// Presentation-only agent metadata.
///
/// Transport, hooks, persistence and trust are capability facts and must not
/// be duplicated here.
final class AgentMetadata extends Equatable {
  const AgentMetadata({
    required this.displayName,
    required this.icon,
    required this.usageCategory,
    this.iconKey,
    this.usageColor,
  });

  final String displayName;
  final String icon;
  final String usageCategory;
  final String? iconKey;

  /// ARGB color (`0xAARRGGBB`) as an int so the kernel stays free of Flutter.
  final int? usageColor;

  @override
  List<Object?> get props => [
    displayName,
    icon,
    usageCategory,
    iconKey,
    usageColor,
  ];
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'package:teampilot_common/teampilot_common.dart' show AgentId;

export 'src/agent_capability.dart';
export 'src/agent_metadata.dart';
export 'src/agent_protocol.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_domain_test.dart
```

Expected: `All tests passed!`，3 个测试通过。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-kernel
git commit -m "feat(agent-kernel): add protocol transport and metadata values"
```

---

### Task 3: CapabilitySpec 与不可变 AgentManifest

**Files:**
- Create: `client/packages/teampilot-agent-kernel/lib/src/capability_spec.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_manifest.dart`
- Create: `client/packages/teampilot-agent-kernel/test/agent_manifest_test.dart`
- Modify: `client/packages/teampilot-agent-kernel/lib/teampilot_agent_kernel.dart`

**Interfaces:**
- Consumes: `AgentMetadata`、`AgentProtocol`、`ExecutionTransport`、`ProtocolTransportPair`。
- Produces:
  - `enum CapabilityCardinality { optional, exactlyOne, orderedMany }`
  - `enum CapabilityStage { preflight, plan, materialize, start, observe, stop }`
  - `enum ProductRole { simple, teamMember, headless, automation }`
  - `final class CapabilityKey<T extends AgentCapability>`
  - `final class CapabilitySpec`
  - `final class AgentManifest`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('manifest snapshots mutable input collections', () {
    final versions = <String>{'1.0.0'};
    final protocols = <AgentProtocol>{AgentProtocol.acp};
    final transports = <ExecutionTransport>{ExecutionTransport.localPipe};
    final launches = <ProtocolTransportPair>{
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    };
    final ports = <Type>{_FakePort};
    final capabilities = <CapabilitySpec>[
      const CapabilitySpec(
        key: CapabilityKey<_FakeCapability>(),
        cardinality: CapabilityCardinality.exactlyOne,
        stage: CapabilityStage.start,
        roles: {ProductRole.simple},
      ),
    ];

    final manifest = AgentManifest(
      engineId: 'fake-engine',
      flavorId: 'fake',
      supportedAgentVersions: versions,
      supportedProtocols: protocols,
      supportedTransports: transports,
      compatibleLaunches: launches,
      requiredPorts: ports,
      capabilities: capabilities,
      metadata: _metadata,
    );

    versions.add('2.0.0');
    protocols.add(AgentProtocol.tui);
    transports.add(ExecutionTransport.localPty);
    launches.clear();
    ports.clear();
    capabilities.clear();

    expect(manifest.supportedAgentVersions, {'1.0.0'});
    expect(manifest.supportedProtocols, {AgentProtocol.acp});
    expect(manifest.supportedTransports, {ExecutionTransport.localPipe});
    expect(manifest.compatibleLaunches, hasLength(1));
    expect(manifest.requiredPorts, {_FakePort});
    expect(manifest.capabilities, hasLength(1));
  });

  test('manifest rejects a launch pair outside supported sets', () {
    expect(
      () => AgentManifest(
        engineId: 'fake-engine',
        flavorId: 'fake',
        supportedAgentVersions: const {'1.0.0'},
        supportedProtocols: const {AgentProtocol.acp},
        supportedTransports: const {ExecutionTransport.localPipe},
        compatibleLaunches: {
          ProtocolTransportPair(
            protocol: AgentProtocol.tui,
            transport: ExecutionTransport.localPipe,
          ),
        },
        requiredPorts: const {},
        capabilities: const [],
        metadata: _metadata,
      ),
      throwsArgumentError,
    );
  });

  test('manifest rejects duplicate capability keys', () {
    const spec = CapabilitySpec(
      key: CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.optional,
      stage: CapabilityStage.observe,
      roles: {ProductRole.simple},
    );

    expect(
      () => AgentManifest(
        engineId: 'fake-engine',
        flavorId: 'fake',
        supportedAgentVersions: const {'1.0.0'},
        supportedProtocols: const {},
        supportedTransports: const {},
        compatibleLaunches: {},
        requiredPorts: const {},
        capabilities: const [spec, spec],
        metadata: _metadata,
      ),
      throwsArgumentError,
    );
  });

  test('manifest equality compares all declared facts', () {
    final a = _manifest();
    final b = _manifest();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(
        _manifest(flavorId: 'other'),
      ),
    );
  });
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final class _FakePort {}

const _metadata = AgentMetadata(
  displayName: 'Fake',
  icon: 'fake.svg',
  usageCategory: 'cli',
);

AgentManifest _manifest({String flavorId = 'fake'}) => AgentManifest(
  engineId: 'fake-engine',
  flavorId: flavorId,
  supportedAgentVersions: const {'1.0.0'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {ExecutionTransport.localPipe},
  compatibleLaunches: {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: const {_FakePort},
  capabilities: const [
    CapabilitySpec(
      key: CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {ProductRole.simple},
    ),
  ],
  metadata: _metadata,
);
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_manifest_test.dart
```

Expected: FAIL，`CapabilitySpec`、`AgentManifest` 未定义。

- [ ] **Step 3: 实现 CapabilitySpec**

`lib/src/capability_spec.dart`：

```dart
import 'package:collection/collection.dart';

import 'agent_capability.dart';

enum CapabilityCardinality { optional, exactlyOne, orderedMany }

enum CapabilityStage { preflight, plan, materialize, start, observe, stop }

enum ProductRole { simple, teamMember, headless, automation }

/// Type-safe key used to match a capability implementation.
final class CapabilityKey<T extends AgentCapability> {
  const CapabilityKey();

  bool matches(AgentCapability capability) => capability is T;
}

/// Declares one capability slot in an agent manifest.
final class CapabilitySpec {
  const CapabilitySpec({
    required this.key,
    required this.cardinality,
    required this.stage,
    required this.roles,
  });

  final CapabilityKey<AgentCapability> key;
  final CapabilityCardinality cardinality;
  final CapabilityStage stage;
  final Set<ProductRole> roles;

  @override
  bool operator ==(Object other) =>
      other is CapabilitySpec &&
      other.key == key &&
      other.cardinality == cardinality &&
      other.stage == stage &&
      const DeepCollectionEquality().equals(other.roles, roles);

  @override
  int get hashCode => Object.hash(
    key,
    cardinality,
    stage,
    const DeepCollectionEquality().hash(roles),
  );
}
```

- [ ] **Step 4: 实现 AgentManifest**

`lib/src/agent_manifest.dart`：

```dart
import 'package:collection/collection.dart';

import 'agent_metadata.dart';
import 'agent_protocol.dart';
import 'capability_spec.dart';

const _equality = DeepCollectionEquality();

/// Immutable static declaration for one agent implementation/flavor.
final class AgentManifest {
  AgentManifest({
    required this.engineId,
    required this.flavorId,
    required this.supportedAgentVersions,
    required this.supportedProtocols,
    required this.supportedTransports,
    required this.compatibleLaunches,
    required this.requiredPorts,
    required this.capabilities,
    required this.metadata,
  }) : supportedAgentVersions = Set.unmodifiable(supportedAgentVersions),
       supportedProtocols = Set.unmodifiable(supportedProtocols),
       supportedTransports = Set.unmodifiable(supportedTransports),
       compatibleLaunches = Set.unmodifiable(compatibleLaunches),
       requiredPorts = Set.unmodifiable(requiredPorts),
       capabilities = List.unmodifiable(capabilities) {
    if (engineId.trim().isEmpty) {
      throw ArgumentError.value(engineId, 'engineId', 'must not be empty');
    }
    if (flavorId.trim().isEmpty) {
      throw ArgumentError.value(flavorId, 'flavorId', 'must not be empty');
    }
    if (supportedAgentVersions.isEmpty) {
      throw ArgumentError.value(
        supportedAgentVersions,
        'supportedAgentVersions',
        'must not be empty',
      );
    }
    for (final launch in compatibleLaunches) {
      if (!supportedProtocols.contains(launch.protocol) ||
          !supportedTransports.contains(launch.transport)) {
        throw ArgumentError.value(
          launch,
          'compatibleLaunches',
          'protocol/transport pair must be present in supported sets',
        );
      }
    }
    final keys = this.capabilities.map((spec) => spec.key).toSet();
    if (keys.length != this.capabilities.length) {
      throw ArgumentError.value(
        this.capabilities,
        'capabilities',
        'contains duplicate capability keys',
      );
    }
  }

  final String engineId;
  final String flavorId;
  final Set<String> supportedAgentVersions;
  final Set<AgentProtocol> supportedProtocols;
  final Set<ExecutionTransport> supportedTransports;
  final Set<ProtocolTransportPair> compatibleLaunches;
  final Set<Type> requiredPorts;
  final List<CapabilitySpec> capabilities;
  final AgentMetadata metadata;

  @override
  bool operator ==(Object other) =>
      other is AgentManifest &&
      engineId == other.engineId &&
      flavorId == other.flavorId &&
      _equality.equals(supportedAgentVersions, other.supportedAgentVersions) &&
      _equality.equals(supportedProtocols, other.supportedProtocols) &&
      _equality.equals(supportedTransports, other.supportedTransports) &&
      _equality.equals(compatibleLaunches, other.compatibleLaunches) &&
      _equality.equals(requiredPorts, other.requiredPorts) &&
      _equality.equals(capabilities, other.capabilities) &&
      metadata == other.metadata;

  @override
  int get hashCode => Object.hash(
    engineId,
    flavorId,
    _equality.hash(supportedAgentVersions),
    _equality.hash(supportedProtocols),
    _equality.hash(supportedTransports),
    _equality.hash(compatibleLaunches),
    _equality.hash(requiredPorts),
    _equality.hash(capabilities),
    metadata,
  );
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/agent_manifest.dart';
export 'src/capability_spec.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_manifest_test.dart
```

Expected: analyze 0 error；`All tests passed!`，4 个测试通过。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-kernel
git commit -m "feat(agent-kernel): add immutable manifest and capability specs"
```

---

### Task 4: Descriptor、Definition 与 BuildContext

**Files:**
- Create: `client/packages/teampilot-agent-kernel/lib/src/executable_policy.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/environment_revision.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_host_services.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_build_context.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_definition.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_descriptor.dart`
- Create: `client/packages/teampilot-agent-kernel/test/agent_descriptor_test.dart`
- Modify: `client/packages/teampilot-agent-kernel/lib/teampilot_agent_kernel.dart`

**Interfaces:**
- Consumes: `AgentId`、`AgentManifest`、`AgentCapability`。
- Produces:
  - `final class ExecutablePolicy`
  - `final class EnvironmentRevision`
  - `abstract interface class AgentHostServices`
  - `final class AgentBuildContext`
  - `abstract interface class AgentDefinition`
  - `abstract interface class AgentDescriptor`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('descriptor exposes portable executable policy', () {
    const descriptor = _FakeDescriptor();

    expect(descriptor.id, const AgentId('fake'));
    expect(descriptor.manifest.metadata.displayName, 'Fake');
    expect(
      descriptor.createExecutablePolicy().defaultExecutableName,
      'fake-bin',
    );
  });

  test('descriptor creates a definition from the supplied context', () {
    const descriptor = _FakeDescriptor();
    final context = AgentBuildContext(
      services: _FakeHostServices(),
      environment: const EnvironmentRevision(planeId: 'home', revision: 1),
    );

    final definition = descriptor.createDefinition(context);

    expect(definition.id, descriptor.id);
    expect(definition.manifest, descriptor.manifest);
    expect(definition.capabilities, hasLength(3));
  });
}

final class _FakeHostServices implements AgentHostServices {}

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(context);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.context);

  final AgentBuildContext context;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest;

  @override
  List<AgentCapability> get capabilities => const [
    _FakeProtocolCapability(),
    _FakeTransportCapability(),
    _FakeCapability(),
  ];
}

final class _FakeProtocolCapability implements ProtocolCapability {
  const _FakeProtocolCapability();

  @override
  AgentProtocol get protocol => AgentProtocol.acp;
}

final class _FakeTransportCapability implements TransportCapability {
  const _FakeTransportCapability();

  @override
  Set<ProtocolTransportPair> get supportedLaunches => {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  };
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final _manifest = AgentManifest(
  engineId: 'fake-engine',
  flavorId: 'fake',
  supportedAgentVersions: {'1.0.0'},
  supportedProtocols: {AgentProtocol.acp},
  supportedTransports: {ExecutionTransport.localPipe},
  compatibleLaunches: {
    const ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: {_FakeHostServices},
  capabilities: [
    CapabilitySpec(
      key: const CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {ProductRole.simple},
    ),
  ],
  metadata: const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    usageCategory: 'cli',
  ),
);
```

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_descriptor_test.dart
```

Expected: FAIL，`ExecutablePolicy`、`AgentBuildContext`、`AgentDefinition` 等未定义。

- [ ] **Step 3: 实现基础值对象**

`lib/src/executable_policy.dart`：

```dart
/// Portable pre-boot executable facts.
final class ExecutablePolicy {
  const ExecutablePolicy({
    required this.defaultExecutableName,
    required this.preferencesPathKey,
    required this.labelKey,
  });

  final String defaultExecutableName;
  final String preferencesPathKey;
  final String labelKey;
}
```

`lib/src/environment_revision.dart`：

```dart
/// Identifies one immutable home-plane revision.
final class EnvironmentRevision {
  const EnvironmentRevision({required this.planeId, required this.revision});

  final String planeId;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is EnvironmentRevision &&
      other.planeId == planeId &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(planeId, revision);
}
```

`lib/src/agent_host_services.dart`：

```dart
/// Marker for the runtime-owned host service graph.
///
/// Narrow service interfaces are added by teampilot-agent-contracts.
abstract interface class AgentHostServices {}
```

`lib/src/agent_build_context.dart`：

```dart
import 'agent_host_services.dart';
import 'environment_revision.dart';

/// Immutable inputs supplied when a descriptor builds its definition.
final class AgentBuildContext {
  const AgentBuildContext({
    required this.services,
    required this.environment,
  });

  final AgentHostServices services;
  final EnvironmentRevision environment;
}
```

- [ ] **Step 4: 实现 Definition 与 Descriptor**

`lib/src/agent_definition.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_manifest.dart';

/// Complete ordered runtime view of one agent.
abstract interface class AgentDefinition {
  AgentId get id;
  AgentManifest get manifest;
  List<AgentCapability> get capabilities;
}
```

`lib/src/agent_descriptor.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_build_context.dart';
import 'agent_definition.dart';
import 'agent_manifest.dart';
import 'executable_policy.dart';

/// Immutable package entry used by pre-boot discovery and runtime assembly.
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentManifest get manifest;

  ExecutablePolicy createExecutablePolicy();

  AgentDefinition createDefinition(AgentBuildContext context);
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/agent_build_context.dart';
export 'src/agent_definition.dart';
export 'src/agent_descriptor.dart';
export 'src/agent_host_services.dart';
export 'src/environment_revision.dart';
export 'src/executable_policy.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_descriptor_test.dart
```

Expected: analyze 0 error；`All tests passed!`，2 个测试通过。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-kernel
git commit -m "feat(agent-kernel): add descriptor definition and build context"
```

---

### Task 5: 不可变 Registry 与构造期校验

**Files:**
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_error.dart`
- Create: `client/packages/teampilot-agent-kernel/lib/src/agent_registry.dart`
- Create: `client/packages/teampilot-agent-kernel/test/agent_registry_test.dart`
- Modify: `client/packages/teampilot-agent-kernel/lib/teampilot_agent_kernel.dart`

**Interfaces:**
- Consumes: `AgentDescriptor`、`AgentDefinition`、`AgentBuildContext`、`AgentManifest`、`CapabilitySpec`、`ProtocolCapability`、`TransportCapability`。
- Produces:
  - `final class AgentConfigurationException`
  - `final class UnknownAgentException`
  - `final class AgentRegistry`
  - `AgentRegistry.fromDescriptors(Iterable<AgentDescriptor>, {required AgentBuildContext context, AgentId? defaultId})`
  - `AgentRegistry.fromDefinitions(Iterable<AgentDefinition>, {AgentId? defaultId})`
  - `tryGet` / `require` / `capability` / `capabilitiesOf` / `withCapability` / `all` / `launchable` / `defaultId`

- [ ] **Step 1: 写失败测试**

```dart
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('fromDescriptors builds and snapshots definitions', () {
    final descriptor = _descriptor('fake');
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context,
      defaultId: const AgentId('fake'),
    );

    expect(registry.tryGet(const AgentId('fake'))?.manifest, descriptor.manifest);
    expect(registry.defaultId, const AgentId('fake'));
    expect(registry.launchable.map((d) => d.id.value), ['fake']);
  });

  test('duplicate ids throw with both implementation types', () {
    expect(
      () => AgentRegistry.fromDefinitions([
        _definition('fake', _OtherDefinition.new),
        _definition('fake', _OtherDefinition.new),
      ]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('Duplicate AgentId fake'),
        ),
      ),
    );
  });

  test('default id must be registered', () {
    expect(
      () => AgentRegistry.fromDefinitions(
        [_definition('fake', _FakeDefinition.new)],
        defaultId: const AgentId('ghost'),
      ),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('default AgentId ghost is not registered'),
        ),
      ),
    );
  });

  test('descriptor and definition manifests must match', () {
    final descriptor = _MismatchedDescriptor();

    expect(
      () => AgentRegistry.fromDescriptors(
        [descriptor],
        context: _context,
      ),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('manifest mismatch'),
        ),
      ),
    );
  });

  test('missing exactlyOne capability fails construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [_FakeProtocolCapability(), _FakeTransportCapability()],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('_FakeCapability'),
        ),
      ),
    );
  });

  test('duplicate exactlyOne capability fails construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('_FakeCapability'),
        ),
      ),
    );
  });

  test('orderedMany capabilities preserve definition order', () {
    final first = const _FakeCapability('first');
    final second = const _FakeCapability('second');
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(cardinality: CapabilityCardinality.orderedMany),
      capabilities: [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        first,
        second,
      ],
    );
    final registry = AgentRegistry.fromDefinitions([definition]);

    expect(
      registry.capabilitiesOf<_FakeCapability>(const AgentId('fake')),
      [first, second],
    );
  });

  test('protocol capability set must match manifest', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [_FakeTransportCapability(), _FakeCapability()],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('protocol'),
        ),
      ),
    );
  });

  test('duplicate protocol capabilities fail construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [
        _FakeProtocolCapability(),
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('duplicate protocol'),
        ),
      ),
    );
  });

  test('transport capability set must match manifest', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: [
        _FakeProtocolCapability(),
        _FakeTransportCapability(
          launches: {
            ProtocolTransportPair(
              protocol: AgentProtocol.acp,
              transport: ExecutionTransport.sshExec,
            ),
          },
        ),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('transport'),
        ),
      ),
    );
  });

  test('capabilities are enumerated once and reused', () {
    var enumerations = 0;
    final definition = _CountingDefinition(
      const AgentId('fake'),
      onEnumerate: () => enumerations++,
    );
    final registry = AgentRegistry.fromDefinitions([definition]);

    final a = registry.capability<_FakeCapability>(const AgentId('fake'));
    final b = registry.capability<_FakeCapability>(const AgentId('fake'));

    expect(identical(a, b), isTrue);
    expect(enumerations, 1);
  });

  test('unknown id throws without fallback', () {
    final registry = AgentRegistry.fromDefinitions([
      _definition('fake', _FakeDefinition.new),
    ]);

    expect(
      () => registry.require(const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
  });
}

final _context = AgentBuildContext(
  services: _FakeHostServices(),
  environment: EnvironmentRevision(planeId: 'home', revision: 1),
);

AgentDescriptor _descriptor(String id) =>
    _FakeDescriptor(AgentId(id), _manifest());

typedef _DefinitionFactory = AgentDefinition Function(AgentId, AgentManifest);

AgentDefinition _definition(String id, _DefinitionFactory factory) =>
    factory(AgentId(id), _manifest());

final class _FakeHostServices implements AgentHostServices {}

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor(this.id, this.manifest);

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, manifest);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(
    this.id,
    this.manifest, {
    List<AgentCapability>? capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;
  final List<AgentCapability>? _capabilities;

  @override
  List<AgentCapability> get capabilities =>
      _capabilities ??
      const [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
      ];
}

final class _MismatchedDescriptor implements AgentDescriptor {
  const _MismatchedDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest();

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, _manifest(flavorId: 'different'));
}

final class _OtherDefinition extends _FakeDefinition {
  const _OtherDefinition(super.id, super.manifest);
}

final class _CountingDefinition implements AgentDefinition {
  _CountingDefinition(this.id, {required this.onEnumerate});

  @override
  final AgentId id;
  final void Function() onEnumerate;

  @override
  AgentManifest get manifest => _manifest();

  @override
  List<AgentCapability> get capabilities {
    onEnumerate();
    return const [
      _FakeProtocolCapability(),
      _FakeTransportCapability(),
      _FakeCapability(),
    ];
  }
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability([this.name = 'fake']);

  final String name;
}

final class _FakeProtocolCapability implements ProtocolCapability {
  const _FakeProtocolCapability();

  @override
  AgentProtocol get protocol => AgentProtocol.acp;
}

final class _FakeTransportCapability implements TransportCapability {
  const _FakeTransportCapability({this.launches});

  final Set<ProtocolTransportPair>? launches;

  @override
  Set<ProtocolTransportPair> get supportedLaunches =>
      launches ??
      {
        ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPipe,
        ),
      };
}

AgentManifest _manifest({
  String flavorId = 'fake',
  CapabilityCardinality cardinality = CapabilityCardinality.exactlyOne,
}) => AgentManifest(
  engineId: 'fake-engine',
  flavorId: flavorId,
  supportedAgentVersions: const {'1.0.0'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {ExecutionTransport.localPipe},
  compatibleLaunches: {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: const {_FakeHostServices},
  capabilities: [
    CapabilitySpec(
      key: const CapabilityKey<_FakeCapability>(),
      cardinality: cardinality,
      stage: CapabilityStage.start,
      roles: const {ProductRole.simple},
    ),
  ],
  metadata: const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    usageCategory: 'cli',
  ),
);
```

> 说明：manifest 不一致测试通过一个故意返回不同 manifest 的 descriptor 触发，不暴露测试专用 registry API。

- [ ] **Step 2: 运行测试确认失败**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_registry_test.dart
```

Expected: FAIL，`AgentRegistry`、`AgentConfigurationException` 未定义。

- [ ] **Step 3: 实现错误类型**

`lib/src/agent_error.dart`：

```dart
import 'package:teampilot_common/teampilot_common.dart';

final class AgentConfigurationException implements Exception {
  const AgentConfigurationException(this.message);

  final String message;

  @override
  String toString() => 'AgentConfigurationException: $message';
}

final class UnknownAgentException implements Exception {
  const UnknownAgentException(this.id, this.registered);

  final AgentId id;
  final Iterable<AgentId> registered;

  @override
  String toString() =>
      'Unknown agent ${id.value}; registered: '
      '${registered.map((id) => id.value).join(', ')}';
}
```

- [ ] **Step 4: 实现 Registry**

`lib/src/agent_registry.dart`：

```dart
import 'package:collection/collection.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_build_context.dart';
import 'agent_capability.dart';
import 'agent_definition.dart';
import 'agent_descriptor.dart';
import 'agent_error.dart';
import 'capability_spec.dart';

const _setEquality = SetEquality<Object?>();

/// Immutable snapshot of agent definitions and capabilities.
final class AgentRegistry {
  AgentRegistry._({
    required Map<AgentId, AgentDefinition> definitions,
    required Map<AgentId, List<AgentCapability>> capabilities,
    required this.defaultId,
  }) : _definitions = definitions,
       _capabilities = capabilities;

  factory AgentRegistry.fromDescriptors(
    Iterable<AgentDescriptor> descriptors, {
    required AgentBuildContext context,
    AgentId? defaultId,
  }) {
    final descriptorList = List<AgentDescriptor>.unmodifiable(descriptors);
    final definitions = [
      for (final descriptor in descriptorList)
        descriptor.createDefinition(context),
    ];
    for (var i = 0; i < descriptorList.length; i++) {
      _validateDescriptorPair(descriptorList[i], definitions[i]);
    }
    return AgentRegistry._build(
      definitions,
      defaultId: defaultId,
    );
  }

  factory AgentRegistry.fromDefinitions(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) => AgentRegistry._build(
    definitions,
    defaultId: defaultId,
  );

  factory AgentRegistry._build(
    Iterable<AgentDefinition> definitions, {
    AgentId? defaultId,
  }) {
    final definitionsById = <AgentId, AgentDefinition>{};
    final capabilitiesById = <AgentId, List<AgentCapability>>{};

    for (final definition in definitions) {
      final existing = definitionsById[definition.id];
      if (existing != null) {
        throw AgentConfigurationException(
          'Duplicate AgentId ${definition.id.value}: '
          '${existing.runtimeType} and ${definition.runtimeType}',
        );
      }
      final capabilities = List<AgentCapability>.unmodifiable(
        definition.capabilities,
      );
      _validateCapabilities(definition, capabilities);
      definitionsById[definition.id] = definition;
      capabilitiesById[definition.id] = capabilities;
    }

    if (defaultId != null && !definitionsById.containsKey(defaultId)) {
      throw AgentConfigurationException(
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
  final AgentId? defaultId;

  AgentDefinition? tryGet(AgentId id) => _definitions[id];

  AgentDefinition require(AgentId id) {
    final definition = tryGet(id);
    if (definition == null) {
      throw UnknownAgentException(id, _definitions.keys);
    }
    return definition;
  }

  T? capability<T extends AgentCapability>(AgentId id) {
    for (final capability in _capabilities[id] ?? const <AgentCapability>[]) {
      if (capability is T) return capability;
    }
    return null;
  }

  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      (_capabilities[id] ?? const <AgentCapability>[]).whereType<T>();

  Iterable<AgentDefinition> withCapability<T extends AgentCapability>() =>
      _capabilities.entries
          .where((entry) => entry.value.any((capability) => capability is T))
          .map((entry) => _definitions[entry.key]!);

  Iterable<AgentDefinition> get all => _definitions.values;

  Iterable<AgentDefinition> get launchable =>
      all.where((definition) => definition.manifest.compatibleLaunches.isNotEmpty);

  static void _validateDescriptorPair(
    AgentDescriptor descriptor,
    AgentDefinition definition,
  ) {
    if (descriptor.id != definition.id) {
      throw AgentConfigurationException(
        'descriptor/definition id mismatch: '
        '${descriptor.id.value} != ${definition.id.value}',
      );
    }
    if (descriptor.manifest != definition.manifest) {
      throw AgentConfigurationException(
        'descriptor/definition manifest mismatch for ${descriptor.id.value}',
      );
    }
  }

  static void _validateCapabilities(
    AgentDefinition definition,
    List<AgentCapability> capabilities,
  ) {
    final id = definition.id.value;
    for (final spec in definition.manifest.capabilities) {
      final matches = capabilities
          .where(spec.key.matches)
          .toList(growable: false);
      switch (spec.cardinality) {
        case CapabilityCardinality.optional:
          if (matches.length > 1) {
            throw AgentConfigurationException(
              '$id: optional capability ${spec.key.runtimeType} has '
              '${matches.length} implementations; expected at most one',
            );
          }
        case CapabilityCardinality.exactlyOne:
          if (matches.length != 1) {
            throw AgentConfigurationException(
              '$id: capability ${spec.key.runtimeType} has '
              '${matches.length} implementations; expected exactly one',
            );
          }
        case CapabilityCardinality.orderedMany:
          break;
      }
    }

    final protocols = capabilities
        .whereType<ProtocolCapability>()
        .map((capability) => capability.protocol)
        .toList();
    final transports = capabilities.whereType<TransportCapability>().toList();
    final launches = definition.manifest.compatibleLaunches;

    if (launches.isEmpty) {
      if (protocols.isNotEmpty || transports.isNotEmpty) {
        throw AgentConfigurationException(
          '$id: non-launchable manifest must not declare protocol/transport '
          'capabilities',
        );
      }
      return;
    }

    if (protocols.length != protocols.toSet().length) {
      throw AgentConfigurationException(
        '$id: duplicate protocol capabilities $protocols',
      );
    }
    if (!_setEquality.equals(
      protocols.toSet(),
      definition.manifest.supportedProtocols,
    )) {
      throw AgentConfigurationException(
        '$id: protocol capabilities $protocols do not match manifest '
        '${definition.manifest.supportedProtocols}',
      );
    }
    if (transports.length != 1) {
      throw AgentConfigurationException(
        '$id: transport capability count is ${transports.length}; '
        'expected exactly one',
      );
    }
    if (!_setEquality.equals(
      transports.single.supportedLaunches,
      launches,
    )) {
      throw AgentConfigurationException(
        '$id: transport launches ${transports.single.supportedLaunches} '
        'do not match manifest $launches',
      );
    }
  }
}
```

- [ ] **Step 5: 更新 barrel**

```dart
export 'src/agent_error.dart';
export 'src/agent_registry.dart';
```

- [ ] **Step 6: 运行测试并通过**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/agent_registry_test.dart
```

Expected: analyze 0 error；`All tests passed!`，12 个测试通过。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agent-kernel
git commit -m "feat(agent-kernel): validate immutable registry at construction"
```

---

### Task 6: 包纯度与依赖闭包门禁

**Files:**
- Create: `client/packages/teampilot-agent-kernel/test/kernel_purity_test.dart`
- Modify: `.github/workflows/client-verify.yml:126-143`

**Interfaces:**
- Consumes: kernel package 文件树。
- Produces: 自动禁止 Flutter、dartssh2、PTY、app、bundle、其它 agent 包进入 kernel 的架构测试。

- [ ] **Step 1: 写失败测试**

```dart
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('kernel library is pure Dart', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_[^/]+/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart kernel boundary',
      );
    }
  });

  test('kernel pubspec has no Flutter or host transport dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('dartssh2')));
    expect(pubspec, isNot(contains('flutter_pty')));
    expect(pubspec, isNot(contains('teampilot_agents_bundle')));
  });
}
```

- [ ] **Step 2: 运行测试**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel test/kernel_purity_test.dart
```

Expected: PASS；如果失败，删除越界依赖，不通过 allowlist 绕过。

- [ ] **Step 3: 把 kernel analyze 移到 app analyze 之后**

调整 `.github/workflows/client-verify.yml`，保持顺序：

```yaml
      - name: Analyze (errors only)
        run: flutter analyze --no-fatal-infos --no-fatal-warnings

      - name: Agent kernel analyze
        working-directory: client/packages/teampilot-agent-kernel
        run: |
          dart pub get
          dart analyze

      - name: Generate agent registry
```

- [ ] **Step 4: 运行包全量测试**

```bash
cd client/packages/teampilot-agent-kernel && dart format lib test
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel
```

Expected: `All tests passed!`；当前累计 1 + 3 + 4 + 2 + 12 + 2 = 24 个测试。

- [ ] **Step 5: 提交**

```bash
git add client/packages/teampilot-agent-kernel .github/workflows/client-verify.yml
git commit -m "test(agent-kernel): enforce pure Dart dependency boundary"
```

---

### Task 7: 计划索引与最终验证

**Files:**
- Modify: `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md`
- Modify: `docs/superpowers/plans/2026-11-25-agent-kernel-manifest-plan.md`（执行记录由实施者追加）

**Interfaces:**
- Consumes: Plan 1 全部产物。
- Produces: 可交接的 Plan 1 完成记录与 Plan 2 入口。

- [ ] **Step 1: 运行 kernel 包 analyze 与全量测试**

```bash
cd client/packages/teampilot-agent-kernel && dart pub get
cd client/packages/teampilot-agent-kernel && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel
```

Expected: analyze 0 error；测试摘要 `All tests passed!`，24 个测试。

- [ ] **Step 2: 运行 app analyze**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: 0 error。kernel 尚未接入 app，因此该步骤证明没有意外破坏现有依赖。

- [ ] **Step 3: 后台运行一次全量 suite**

```bash
cd client && dart run tool/run_tests.dart
```

Expected: 最终日志包含 `All tests passed!`。实施者必须等待真实退出并读取摘要，不得提前宣称通过。

- [ ] **Step 4: 检查生成物与工作树**

```bash
git status --short
git diff --check
```

Expected: 无意外生成物；只有本计划执行记录和 program index 的状态更新。

- [ ] **Step 5: 更新 program index**

将 Plan 1 状态从“当前可执行入口”改为：

```markdown
## 当前状态

- Plan 1 已完成：`2026-11-25-agent-kernel-manifest-plan.md`。
- 下一入口：Plan 2 Runtime Core / Seat State Machines，待 Plan 1 验收后写入详细计划。
```

- [ ] **Step 6: 在执行记录中写入真实结果**

在 `2026-11-25-agent-kernel-manifest-plan.md` 末尾追加 `## Execution Record`，逐项写入实际日期、Task 1–6 的真实提交 SHA、kernel analyze 退出码、kernel/app/全量测试的摘要与实际测试数，以及任何环境抖动和单独复跑结果。执行记录不得包含占位符或未填写项。

- [ ] **Step 7: 提交验证记录**

```bash
git add docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md docs/superpowers/plans/2026-11-25-agent-kernel-manifest-plan.md
git commit -m "docs: record agent kernel plan verification"
```

Expected: 工作树干净，Plan 2 可基于真实 commit 和契约开始。

---

## Execution Record

- 执行日期：2026-11-25（Asia/Shanghai）；验证于 12:19 开始、12:31 结束。
- 工作树：`/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`，分支 `worktree-cli-agent-packages-1a`。
- 验证时 HEAD（Task 7 提交前）：`a13f8bd142cddf12dbf44c587384fc1df7357cd2`。

### Task 1–6 真实提交

| Task | 提交 SHA（完整） | 提交主题 |
|---|---|---|
| 1 | `b636959df445253d714c1594dc8058fca8798479` | `feat(agent-kernel): scaffold pure Dart contract package` |
| 2 | `0b67879350b1016acf4b67159ac8f798c66cf06d` | `feat(agent-kernel): add protocol transport and metadata values` |
| 3 | `95a78953099c1c568c59023e9eed47476a4070ae` | `feat(agent-kernel): add immutable manifest and capability specs` |
| 4 | `3a5dc80bc1480f4ea654c120b758920c86f22ef7` | `feat(agent-kernel): add descriptor definition and build context` |
| 5 | `2fbd4e05156061a26c1aa1b17f86fc1806495604` | `docs: fix invalid const set examples in kernel plan`（文档修正，位于 Task 4/5 之间） |
| 5 | `24362e6e535955cbb864237501039ab0f58ba741` | `feat(agent-kernel): validate immutable registry at construction` |
| 6 | `a13f8bd142cddf12dbf44c587384fc1df7357cd2` | `test(agent-kernel): enforce pure Dart dependency boundary` |

各 Task 提交时的定向/包级测试结果（取自对应 task report 的真实摘要）：Task 1 `+1`；Task 2 定向 `+3`、包级 `+4`；Task 3 定向 `+4`、包级 `+9`；Task 4 定向 `+2`、包级 `+10`；Task 5 定向 `+12`、包级 `+22`；Task 6 新增 purity 定向 `+2`、包级 `+24`。所有摘要均为 `All tests passed!`。

### Step 1 — kernel analyze 与包测试

- `cd client/packages/teampilot-agent-kernel && dart pub get`：退出码 **0**；输出 `Got dependencies!`，另有 `equatable 2.1.0 (3.0.0 available)`、`lints 5.1.1 (6.1.0 available)` 的版本提示（由 pubspec 约束决定的信息性提示，无失败）。
- `cd client/packages/teampilot-agent-kernel && dart analyze`：退出码 **0**；输出 `Analyzing teampilot-agent-kernel...` / `No issues found!`（0 error、0 info）。
- `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-kernel`：退出码 **0**；摘要 `00:00 +24: All tests passed!`，实际 **24** 个测试全部通过，0 失败、0 skip。

### Step 2 — app analyze

- `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`：退出码 **0**；摘要 `528 issues found. (ran in 9.3s)`，其中 `error •` 行数为 **0**（全部为既有 info/warning 噪声，未作无关修复）。该步骤不是测试运行，无测试计数；它证明 kernel（尚未接入 app）没有意外破坏现有依赖。

### Step 3 — 全量 suite（仅运行一次）

- `cd client && dart run tool/run_tests.dart`：后台启动并等待真实退出；退出码 **0**。
- 最终摘要：`10:59 +12974 ~2: All tests passed!`，即 **12974** 个测试通过、**2** 个 skip、0 失败；日志中无 `[E]`、无 `Some tests failed`。
- 运行记录：`client/.dart_tool/test_runs/20261125T122007265-183174-a83f.json` 报告 `scope: full`、`status: passed`、`exitCode: 0`、`headSha: a13f8bd142cddf12dbf44c587384fc1df7357cd2`、`treeDirty: false`，起止时间 `2026-11-25T12:20:07.265690` → `2026-11-25T12:31:13.071609`；日志为同 ID 的 `.log` 文件。
- 本次是计划要求的唯一一次全量运行；没有单独复跑全量 suite，也未用 `--reuse` 跳过。

### Step 4 — 生成物与工作树

- `git status --short`：仅有 `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md` 与 `docs/superpowers/plans/2026-11-25-agent-kernel-manifest-plan.md` 两处文档修改；测试运行产物位于 gitignore 的 `client/.dart_tool/test_runs/`，无意外生成物。
- `git diff --check`：退出码 **0**，无空白错误。

### 计划片段修正与复核（控制器额外要求）

- 按 Task 5 report 记录的最小修正，更新本计划 Task 5 测试片段：`_FakeDefinition` / `_OtherDefinition` 改为构造函数 tear-off（`.new`）；`_FakeDefinition` 的 `capabilities` 字段改为私有后备字段 `_capabilities` 并通过初始化列表赋值（消除重复的字段/getter 声明）；`transport capability set must match manifest` 用例的 `capabilities` 列表去掉 `const`（`ProtocolTransportPair` 覆写 `==`，不能隐式 const）；并为五个实现接口 getter 的 fixture 字段补上 `@override`。同步修正 Task 5 生产代码片段 `List<AgentDescriptor>.unmodifiable(descriptors)`（显式元素类型，避免推断成 `List<dynamic>`）。测试意图与断言保持原样。
- 复核方式：从本计划抽取修正后的 Task 5 测试片段，临时写入 `client/packages/teampilot-agent-kernel/test/_plan_fixture_check.dart` 并执行 `dart analyze test/_plan_fixture_check.dart`：退出码 **0**、`No issues found!`；随后删除该临时文件，`git status --short` 恢复为仅两处文档修改。

### 环境抖动与单独复跑结果

- Task 1 report 已记录：kernel `pub get` 的 outdated 版本提示为预期信息；app 基线 info/warning 噪声按约束保留，未清理。
- Task 3/4 report 已记录：brief 中的两处非法 const set 片段故提交 `2fbd4e05156061a26c1aa1b17f86fc1806495604` 修正计划；Task 5 首次 RED 暴露的三处 fixture 编译缺陷在测试文件中修正后才得到有效 RED，本次同步修正计划片段（见上节）。
- Task 6 report 已记录：purity 测试通过临时探针文件分别触发两类 RED，探针删除后 GREEN；无遗留产物。
- 本次 kernel 包测试与全量 suite 的控制台输出重复打印了若干测试名行，且全量日志含测试中主动输出的 `WARN` 日志；两者均不影响最终 `All tests passed!` 摘要与退出码 0。未出现超时、flaky 失败或需要重试的运行。

### 交付状态

- 执行记录中无占位符或未填写项；Plan 1 验收完成，Plan 2 Runtime Core / Seat State Machines 以本计划的精确 kernel 契约和 HEAD `a13f8bd142cddf12dbf44c587384fc1df7357cd2` 为入口。
