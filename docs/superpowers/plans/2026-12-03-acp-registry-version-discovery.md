# ACP Adapter 版本发现与白名单透传 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 agy 能读到被软链的 skill，并把 adapter 版本来源从硬编码常量换成 ACP registry（带离线兜底与"有新版本"提示）。

**Architecture:** Stage A 在 `PackageAcpSessionRuntime.start` 上增加 `additionalDirectories`，把共享 skills 根目录传进 `session/new`，同时把 pin 的 adapter 升到 1.5.2。Stage B 在 `teampilot-agent-api` 定义纯数据的 `AcpAdapterRelease` 端口，在 app 层用 `AcpRegistryReleaseSource`（http + 磁盘缓存 + 1h TTL + in-flight 去重）实现，再由各 installer 注入。

**Tech Stack:** Dart 3.8 / Flutter、`package:http`、`package:archive`、`flutter_test`、ACP JSON-RPC（`acpd`）。

**Spec:** `docs/superpowers/specs/2026-12-03-acp-registry-version-discovery-design.md`

## Global Constraints

- **禁止直接调用 `flutter test`**。统一 `cd client && dart run tool/run_tests.dart <paths>`；并发直跑会破坏共享构建缓存。
- 快速内循环用 `cd client && flutter analyze`。
- 日志用 `AppLogger`（`lib/utils/logging/logger_utils.dart`），禁止 `print`。
- 不新增用户可见文案；因此不需要跑 `dart run tool/generate_l10n.dart`。
- 新增文件必须保持单一职责，单文件不超过 `docs/CODE_QUALITY.md` 的上限。
- registry 地址固定为 `https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json`。
- 离线兜底版本固定为 `1.5.2`，sha256 见 Task 3 的表格。
- 测试文件放在既有目录，命名与被测文件对应。

## Spec 修正（实现前必读）

spec 写的是"四个 installer 在 `cli_bootstrap_wiring.dart` 构造时注入"。实际只有 **antigravity** 是在那里构造的；claude / codex 的 installer 在各自的
`createDefinition` 里 new（`packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_descriptor.dart:116`）。
因此 Task 9 走 host services 注入：`CliBootstrap` 增加一个字段，`ClaudeExecutionHostServices` /
`CodexExecutionHostServices` 各增加一个 getter。这条差异不影响 spec 的其余结论。

---

## Stage A

### Task 1: `additionalDirectories` 贯穿 ACP 运行时

**Files:**
- Modify: `client/lib/services/acp/acp_session_runtime.dart:49-58`
- Modify: `client/lib/services/acp/package_acp_session_runtime.dart:151-160`、`:233-258`
- Test: `client/test/services/acp/package_acp_session_runtime_test.dart`

**Interfaces:**
- Consumes: 无
- Produces: `AcpSessionRuntimeApi.start({..., List<String> additionalDirectories = const []})`；`PackageAcpSessionRuntime.start` 同名参数；值进入 `AcpProtocolConfig.additionalDirectories`

- [ ] **Step 1: 写失败测试**

在 `client/test/services/acp/package_acp_session_runtime_test.dart` 的 `main()` 里、第一个 `test(` 之前插入：

```dart
  test('session/new carries additionalDirectories', () async {
    final agent = MockAgent();
    _initialize(agent);
    Object? newSessionParams;
    agent.connection.onRequest('session/new', (params) async {
      newSessionParams = params;
      return {'sessionId': 'native-1'};
    });
    final harness = _Harness(directory.path, agent);
    await harness.sessionRuntime.start(
      tool: const AgentId('claude'),
      executable: 'fake',
      sessionToolDir: directory.path,
      workingDirectory: directory.path,
      additionalDirectories: const ['/shared/skills'],
    );

    final params = newSessionParams! as Map<String, Object?>;
    expect(params['additionalDirectories'], ['/shared/skills']);
    await agent.close();
  });
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/acp/package_acp_session_runtime_test.dart --plain-name "session/new carries additionalDirectories"
```

Expected: 编译失败，`No named parameter with the name 'additionalDirectories'`。

- [ ] **Step 3: 改接口**

`client/lib/services/acp/acp_session_runtime.dart:49-58` 的 `start` 增加参数：

```dart
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  });
```

- [ ] **Step 4: 改实现**

`client/lib/services/acp/package_acp_session_runtime.dart:151-160` 增加同名参数：

```dart
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
```

同一文件 `:233` 的 `AcpProtocolConfig(` 增加一行：

```dart
      final config = AcpProtocolConfig(
        sessionCwd: workingDirectory,
        additionalDirectories: additionalDirectories,
        mcpServers: capability.forwardSessionNewMcpServers
            ? mcpServers
            : const [],
```

- [ ] **Step 5: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/acp/package_acp_session_runtime_test.dart
```

Expected: 全部 PASS（原有用例也要过，因为新参数有默认值）。

- [ ] **Step 6: 提交**

```bash
git add client/lib/services/acp/acp_session_runtime.dart client/lib/services/acp/package_acp_session_runtime.dart client/test/services/acp/package_acp_session_runtime_test.dart
git commit -m "feat(acp): accept additionalDirectories on session start"
```

---

### Task 2: 启动时把共享 skills 根目录传给 adapter

**Files:**
- Modify: `client/lib/services/chat/launch/connect/acp_runtime_attach.dart:266-273`
- Test: `client/test/services/chat/launch/acp_runtime_attach_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `additionalDirectories` 参数；`RuntimeContext.skillsRoot`（`client/lib/services/storage/runtime_context.dart:80`）
- Produces: 每个 ACP 会话的 `session/new` 都带 `<teampilotRoot>/skills/installed`

- [ ] **Step 1: 写失败测试**

在 `client/test/services/chat/launch/acp_runtime_attach_test.dart` 的 `attachMemberAcpRuntime marks the seat running…` 用例（`:162-191`）之后插入：

```dart
  test('attachMemberAcpRuntime passes the shared skills root', () async {
    final harness = _Harness();
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(memberId: 'lead', lifecycle: MemberLifecycle.declared),
    );
    harness.tab.teamBus = bus;

    final attached = await harness.service.attachMemberAcpRuntime(
      _job(_mixedSession(protocol: AgentProtocol.acp), _mixedTeam(), _lead()),
      _mixedSession(protocol: AgentProtocol.acp),
      (team: _mixedTeam(), member: _lead(), cli: const AgentId('claude')),
    );

    expect(attached, isTrue);
    expect(harness.runtime.additionalDirectories, [
      harness.storage.context.skillsRoot,
    ]);
  });
```

同文件 `_RecordingAcpRuntime`（`:1419`）增加字段与参数：

```dart
  List<String> additionalDirectories = const [];

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
    onStart?.call();
    final hold = startHold;
    if (hold != null) await hold.future;
    started = true;
    this.executable = executable;
    this.sessionToolDir = sessionToolDir;
    this.baseEnv = baseEnv;
    this.mcpServers = mcpServers;
    this.permissionPolicy = permissionPolicy;
    this.additionalDirectories = additionalDirectories;
  }
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/chat/launch/acp_runtime_attach_test.dart --plain-name "attachMemberAcpRuntime passes the shared skills root"
```

Expected: FAIL，`Expected: [...] Actual: []`。

- [ ] **Step 3: 传值**

`client/lib/services/chat/launch/connect/acp_runtime_attach.dart:266` 的 `cubit.start(...)`：

```dart
    await cubit.start(
      executable: executable,
      sessionToolDir: sessionToolDir,
      workingDirectory: workingDirectory,
      baseEnv: baseEnv,
      mcpServers: acpMcpServersFromExtra(extraMcpServers),
      permissionPolicy: session.acpPermission,
      additionalDirectories: [_storage.context.skillsRoot],
    );
```

- [ ] **Step 4: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/chat/launch/acp_runtime_attach_test.dart test/services/acp/package_acp_session_runtime_test.dart
```

Expected: 全部 PASS。

- [ ] **Step 5: 提交**

```bash
git add client/lib/services/chat/launch/connect/acp_runtime_attach.dart client/test/services/chat/launch/acp_runtime_attach_test.dart
git commit -m "fix(acp): pass the shared skills root as an additional directory"
```

---

### Task 3: 把离线兜底常量升到 1.5.2

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart:7-45`
- Test: `client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart:46-79`

**Interfaces:**
- Consumes: 无
- Produces: `antigravityAcpVersion == '1.5.2'`；`antigravityAcpArchiveUrl(String assetKey) → String`（六条完整 URL）；`antigravityAcpSha256` 六条新哈希

- [ ] **Step 1: 改测试（先写期望）**

把 `antigravity_acp_adapter_test.dart:46-68` 的 URL 用例整段替换为：

```dart
  test('archive URL table covers all six targets', () {
    const base = 'https://dl.google.com/agy-extensions/releases';
    expect(
      antigravityAcpArchiveUrl('darwin-aarch64'),
      '$base/macos/agy-acp-server-1.5.2-darwin-arm64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('darwin-x86_64'),
      '$base/macos/agy-acp-server-1.5.2-darwin-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('linux-x86_64'),
      '$base/linux/agy-acp-server-1.5.2-linux-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('linux-aarch64'),
      '$base/linux/agy-acp-server-1.5.2-linux-arm64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('windows-x86_64'),
      '$base/windows/agy-acp-server-1.5.2-windows-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('windows-aarch64'),
      '$base/windows/agy-acp-server-1.5.2-windows-arm64.zip',
    );
  });
```

`:70-79` 的 sha256 用例保留不变（它会自动覆盖新表）。`:91` 的 `latestVersion()` 断言保留（值来自常量，会自动变）。

还要修 `local install downloads the pinned asset plus the sidecar` 用例（`:220-230`）里的 URL 断言——它现在用 `expectedKey` 拼文件名，在 arm64 上会拼出 `-linux-aarch64.zip`，而 1.5.2 实际是 `-linux-arm64.zip`。把：

```dart
    expect(
      url.pathSegments.last,
      'agy-acp-server-$antigravityAcpVersion-$expectedKey.zip',
    );
```

改成：

```dart
    expect(url.toString(), antigravityAcpArchiveUrl(expectedKey));
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart --plain-name "archive URL table covers all six targets"
```

Expected: FAIL，实际 URL 仍是 `1.4.3` / `-aarch64.zip`。

- [ ] **Step 3: 替换常量与 URL 构造**

`acp_adapter_installer.dart:7-45` 整段替换为：

```dart
/// Pinned Antigravity ACP adapter release (`agy_acp_server`).
///
/// Registry discovery supersedes this for online installs; the constant stays
/// as the offline baseline.
const antigravityAcpVersion = '1.5.2';

/// Asset key for the pinned release, e.g. `linux-x86_64`.
///
/// Anything that is not `arm64`/`aarch64` maps to the x86_64 asset: the adapter
/// is the same binary for both macOS/Linux/Windows x86_64 hosts and no other
/// arch exists in the catalog.
String antigravityAcpAssetKey({required String os, required String arch}) {
  final a = (arch == 'arm64' || arch == 'aarch64') ? 'aarch64' : 'x86_64';
  return '$os-$a';
}

/// Published SHA-256 per asset key (from the 1.5.2 release).
const antigravityAcpSha256 = <String, String>{
  'darwin-aarch64':
      '123a16d5c40a8ac99e20f01a62b68dd860fd96b1c528dfb8eaa37ca8733d4845',
  'darwin-x86_64':
      '92addb5580577b5356d35484d72d1a113d9c5312ad766bcb304983aa8e3fbb06',
  'linux-x86_64':
      '99dd8612450805011619d7b8447ce374c289e00549d8557f36790e1dd6256852',
  'linux-aarch64':
      'e729e05ef54ef0763e48900032466b47fa7c9939cde257f93ba49410ab577acb',
  'windows-x86_64':
      '5cbadd4f4df698572473d8890fc26ec2dc1724501f06e3a963941daec2bd21d6',
  'windows-aarch64':
      '8a4b2ea8df2ffefae33309348752e9119d21a6d36090c0eb48631c2e8f5781ab',
};

/// Complete download URLs for the pinned release.
///
/// Literal URLs, not `$os-$arch` composition: 1.5.x names the arm64 archives
/// `*-arm64.zip` while the registry target key stays `*-aarch64`.
const antigravityAcpArchiveUrls = <String, String>{
  'darwin-aarch64':
      'https://dl.google.com/agy-extensions/releases/macos/agy-acp-server-1.5.2-darwin-arm64.zip',
  'darwin-x86_64':
      'https://dl.google.com/agy-extensions/releases/macos/agy-acp-server-1.5.2-darwin-x86_64.zip',
  'linux-x86_64':
      'https://dl.google.com/agy-extensions/releases/linux/agy-acp-server-1.5.2-linux-x86_64.zip',
  'linux-aarch64':
      'https://dl.google.com/agy-extensions/releases/linux/agy-acp-server-1.5.2-linux-arm64.zip',
  'windows-x86_64':
      'https://dl.google.com/agy-extensions/releases/windows/agy-acp-server-1.5.2-windows-x86_64.zip',
  'windows-aarch64':
      'https://dl.google.com/agy-extensions/releases/windows/agy-acp-server-1.5.2-windows-arm64.zip',
};

/// Download URL for [assetKey].
String antigravityAcpArchiveUrl(String assetKey) =>
    antigravityAcpArchiveUrls[assetKey]!;
```

- [ ] **Step 4: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart
```

Expected: 全部 PASS。注意 `local install downloads the pinned asset plus the sidecar` 用例会按 `$antigravityAcpVersion` 和 `_hostOs-$arch` 重新计算期望值，仍然成立。

- [ ] **Step 5: 提交**

```bash
git add client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart
git commit -m "chore(antigravity): pin the ACP adapter to 1.5.2"
```

---

## Stage B

### Task 4: release 数据模型与 target 选择

**Files:**
- Create: `client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_release.dart`
- Modify: `client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart:196` 附近
- Test: `client/packages/teampilot-agent-api/test/installer/acp_adapter_release_test.dart`

**Interfaces:**
- Consumes: 无
- Produces:
  - `class AcpBinaryTarget { String archive; String cmd; List<String> args; String? sha256; }`
  - `class AcpNpmDistribution { String package; List<String> args; }`
  - `class AcpAdapterRelease { String id; String version; Map<String, AcpBinaryTarget> binaryTargets; AcpNpmDistribution? npm; }`
  - `abstract interface class AcpAdapterReleaseSource { Future<AcpAdapterRelease?> releaseFor(String registryId); }`
  - `String? acpBinaryTargetKey({required String os, required String arch})`
  - `AcpBinaryTarget? selectBinaryTarget(AcpAdapterRelease release, {required String os, required String arch})`

- [ ] **Step 1: 写失败测试**

创建 `client/packages/teampilot-agent-api/test/installer/acp_adapter_release_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

const _release = AcpAdapterRelease(
  id: 'antigravity-acp',
  version: '1.5.2',
  binaryTargets: {
    'linux-x86_64': AcpBinaryTarget(
      archive: 'https://example.test/linux-x86_64.zip',
      cmd: './agy_acp_server.par',
      args: ['--uid='],
      sha256: 'aa',
    ),
    'linux-aarch64': AcpBinaryTarget(
      archive: 'https://example.test/linux-arm64.zip',
      cmd: './agy_acp_server.par',
      sha256: 'bb',
    ),
  },
);

void main() {
  test('normalizes x64 and arm64 aliases to registry target keys', () {
    expect(acpBinaryTargetKey(os: 'linux', arch: 'x64'), 'linux-x86_64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'x86_64'), 'linux-x86_64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'arm64'), 'linux-aarch64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'aarch64'), 'linux-aarch64');
    expect(acpBinaryTargetKey(os: 'plan9', arch: 'x64'), isNull);
    expect(acpBinaryTargetKey(os: 'linux', arch: 'sparc'), isNull);
  });

  test('selects the target for the host', () {
    final target = selectBinaryTarget(_release, os: 'linux', arch: 'arm64');
    expect(target, isNotNull);
    expect(target!.archive, 'https://example.test/linux-arm64.zip');
    expect(target.sha256, 'bb');
  });

  test('returns null for an unpublished platform', () {
    expect(selectBinaryTarget(_release, os: 'windows', arch: 'x64'), isNull);
  });
}
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart packages/teampilot-agent-api/test/installer/acp_adapter_release_test.dart
```

Expected: 编译失败，`AcpAdapterRelease` 未定义。

- [ ] **Step 3: 写实现**

创建 `client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_release.dart`：

```dart
/// One platform's binary distribution of an ACP adapter, as published in the
/// Agent Client Protocol registry.
final class AcpBinaryTarget {
  const AcpBinaryTarget({
    required this.archive,
    required this.cmd,
    this.args = const [],
    this.sha256,
  });

  /// Complete download URL. Never rebuild it from a naming convention: the
  /// registry's archive names do not always match its target keys
  /// (`linux-aarch64` publishes `...-linux-arm64.zip`).
  final String archive;

  /// Executable inside the archive, e.g. `./agy_acp_server.par`.
  final String cmd;

  final List<String> args;

  /// Hex digest of [archive]; null when the registry omits it.
  final String? sha256;
}

/// npm distribution of an ACP adapter.
final class AcpNpmDistribution {
  const AcpNpmDistribution({required this.package, this.args = const []});

  final String package;
  final List<String> args;
}

/// A published adapter release, resolved from the registry.
final class AcpAdapterRelease {
  const AcpAdapterRelease({
    required this.id,
    required this.version,
    this.binaryTargets = const {},
    this.npm,
  });

  final String id;
  final String version;
  final Map<String, AcpBinaryTarget> binaryTargets;
  final AcpNpmDistribution? npm;
}

/// Outward seam for registry lookups.
///
/// Implementations may cache, throttle or fail. `null` means "no release
/// information"; callers fall back to their own pinned defaults.
abstract interface class AcpAdapterReleaseSource {
  Future<AcpAdapterRelease?> releaseFor(String registryId);
}

/// Registry target key for a host, or null when the pair is unsupported.
String? acpBinaryTargetKey({required String os, required String arch}) {
  if (os != 'linux' && os != 'darwin' && os != 'windows') return null;
  final normalizedArch = switch (arch) {
    'x64' || 'x86_64' => 'x86_64',
    'arm64' || 'aarch64' => 'aarch64',
    _ => null,
  };
  if (normalizedArch == null) return null;
  return '$os-$normalizedArch';
}

/// The binary target for a host, or null when the release does not publish it.
AcpBinaryTarget? selectBinaryTarget(
  AcpAdapterRelease release, {
  required String os,
  required String arch,
}) {
  final key = acpBinaryTargetKey(os: os, arch: arch);
  if (key == null) return null;
  return release.binaryTargets[key];
}
```

- [ ] **Step 4: 导出**

`client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart` 在
`export 'src/installer/acp_adapter_installer.dart';`（`:196`）之前插入：

```dart
export 'src/installer/acp_adapter_release.dart';
```

- [ ] **Step 5: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart packages/teampilot-agent-api/test/installer/acp_adapter_release_test.dart
```

Expected: 3 个用例 PASS。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_release.dart client/packages/teampilot-agent-api/lib/teampilot_agent_api.dart client/packages/teampilot-agent-api/test/installer/acp_adapter_release_test.dart
git commit -m "feat(agent-api): add ACP adapter release port and target selection"
```

---

### Task 5: 接口增加 `installedVersion()`

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_installer.dart:10-20`
- Modify: `client/packages/teampilot-agent-api/lib/src/installer/npm_installer_capability.dart:32-38`
- Modify: `client/packages/teampilot-agents/teampilot-agent-doubao/lib/src/capabilities/acp_adapter_installer.dart:31`
- Modify: `client/test/services/cli/cli_installer_service_task_plane_test.dart:42`
- Modify: `client/test/services/cli/acp_adapter_discovery_test.dart:70`
- Test: `client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart`

**Interfaces:**
- Consumes: 无
- Produces: `AcpAdapterInstaller.installedVersion() → Future<String?>`；`NpmInstallerCapability` 返回 `null`；`DoubaoAcpAdapterInstaller` 返回 `'1'`

- [ ] **Step 1: 写失败测试**

在 `antigravity_acp_adapter_test.dart` 的 `resolveInstalledPath is null without storage…` 用例之后插入：

```dart
  test('installedVersion reads the version directory name', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-installed-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final installer = AntigravityAcpAdapterInstaller(storage: storage);
    expect(await installer.installedVersion(), isNull);

    for (final version in ['1.4.3', '1.10.0', 'junk']) {
      await File(
        storage.fs.pathContext.join(
          root.path,
          'toolchain',
          'antigravity-acp',
          version,
          installer.executableName,
        ),
      ).create(recursive: true);
    }

    expect(await installer.installedVersion(), '1.10.0');
  });
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart --plain-name "installedVersion reads the version directory name"
```

Expected: 编译失败，`installedVersion` 未定义。

- [ ] **Step 3: 接口与实现**

`acp_adapter_installer.dart` 在 `latestVersion()` 之后加：

```dart
  /// Version of the installed adapter, or null when the installer cannot tell.
  /// Callers then probe the binary's `--version`.
  Future<String?> installedVersion();
```

`npm_installer_capability.dart` 在 `latestVersion()`（`:38`）之后加：

```dart
  /// npm adapters report no installed version; readiness probes the binary.
  @override
  Future<String?> installedVersion() async => null;
```

`doubao/.../acp_adapter_installer.dart:31` 之后加：

```dart
  @override
  Future<String?> installedVersion() async => '1';
```

两个测试 fake 各加一个方法：

```dart
  @override
  Future<String?> installedVersion() async => null;
```

- [ ] **Step 4: antigravity 实现**

`AntigravityAcpAdapterInstaller` 增加：

```dart
  @override
  Future<String?> installedVersion() async {
    final s = storage;
    if (s == null) return null;
    for (final version in await _installedVersions(s)) {
      final path = s.fs.pathContext.join(_installDirFor(s, version), _exeName());
      if ((await s.fs.stat(path)).isFile) return version;
    }
    return null;
  }

  Future<List<String>> _installedVersions(AgentHomeStorage s) async {
    final root = s.fs.pathContext.join(
      s.rootPath,
      'toolchain',
      'antigravity-acp',
    );
    if (!(await s.fs.stat(root)).exists) return const [];
    final entries = await s.fs.listDir(root);
    final versions = entries
        .where((e) => e.isDirectory && _versionParts(e.name) != null)
        .map((e) => e.name)
        .toList();
    versions.sort((a, b) => _compareVersions(b, a));
    return versions;
  }

  List<int>? _versionParts(String name) {
    final nums = <int>[];
    for (final part in name.split('.')) {
      final value = int.tryParse(part);
      if (value == null) return null;
      nums.add(value);
    }
    return nums.isEmpty ? null : nums;
  }

  int _compareVersions(String a, String b) {
    final left = _versionParts(a)!;
    final right = _versionParts(b)!;
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  String _installDirFor(AgentHomeStorage s, String version) =>
      s.fs.pathContext.join(
        s.rootPath,
        'toolchain',
        'antigravity-acp',
        version,
      );
```

同时把现有 `_installDir` 改为委托（Task 7 会删除它）：

```dart
  String _installDir(AgentHomeStorage s) => _installDirFor(s, antigravityAcpVersion);
```

- [ ] **Step 5: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart test/services/cli/acp_adapter_discovery_test.dart test/services/cli/cli_installer_service_task_plane_test.dart
```

Expected: 全部 PASS。

- [ ] **Step 6: 提交**

```bash
git add client/packages/teampilot-agent-api/lib/src/installer/acp_adapter_installer.dart client/packages/teampilot-agent-api/lib/src/installer/npm_installer_capability.dart client/packages/teampilot-agents/teampilot-agent-doubao/lib/src/capabilities/acp_adapter_installer.dart client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart client/test/services/cli/acp_adapter_discovery_test.dart client/test/services/cli/cli_installer_service_task_plane_test.dart
git commit -m "feat(agent-api): expose installedVersion on the adapter installer"
```

---

### Task 6: registry 缓存客户端

**Files:**
- Create: `client/lib/services/acp/acp_registry_release_source.dart`
- Modify: `client/lib/services/storage/app_paths.dart:191-192`、`:283-285`
- Modify: `client/lib/services/storage/runtime_context.dart:103-104`
- Test: `client/test/services/acp/acp_registry_release_source_test.dart`

**Interfaces:**
- Consumes: Task 4 的 `AcpAdapterRelease` / `AcpAdapterReleaseSource` / `AcpBinaryTarget` / `AcpNpmDistribution`
- Produces:
  - `const acpRegistryUrl`
  - `class AcpRegistryReleaseSource implements AcpAdapterReleaseSource`，构造参数 `{required HomeStorage storage, http.Client? httpClient, Duration ttl = const Duration(hours: 1), DateTime Function()? clock}`
  - `AppPaths.acpRegistryCacheDirForTeampilotRoot`、`AppPaths.acpRegistryCacheDir`、`RuntimeContext.acpRegistryCacheDir`

- [ ] **Step 1: 写失败测试**

创建 `client/test/services/acp/acp_registry_release_source_test.dart`：

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/acp/acp_registry_release_source.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

String _registryBody({String version = '1.5.2'}) => jsonEncode({
  'version': '1.0.0',
  'agents': [
    {
      'id': 'antigravity-acp',
      'version': version,
      'distribution': {
        'binary': {
          'linux-x86_64': {
            'archive': 'https://example.test/linux.zip',
            'cmd': './agy_acp_server.par',
            'args': ['--uid='],
            'sha256': 'aa',
          },
        },
      },
    },
    {
      'id': 'gemini',
      'version': '0.72.0',
      'distribution': {
        'npx': {
          'package': '@google/gemini-cli@0.72.0',
          'args': ['--acp'],
        },
      },
    },
    {
      'id': 'uvx-only',
      'version': '1.0.0',
      'distribution': {
        'uvx': {'package': 'fast-agent-acp==1.0.0'},
      },
    },
  ],
});

void main() {
  late Directory root;
  late HomeStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('acp-registry-');
    storage = HomeStorage.forTesting(
      filesystem: LocalFilesystem(),
      paths: AppPaths(root.path),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('parses binary and npm distributions, skips uvx', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async => http.Response(_registryBody(), 200)),
    );

    final agy = await source.releaseFor('antigravity-acp');
    expect(agy, isNotNull);
    expect(agy!.version, '1.5.2');
    expect(agy.binaryTargets['linux-x86_64']!.sha256, 'aa');

    final gemini = await source.releaseFor('gemini');
    expect(gemini!.npm!.package, '@google/gemini-cli@0.72.0');

    expect(await source.releaseFor('uvx-only'), isNull);
    expect(await source.releaseFor('missing'), isNull);
  });

  test('writes the cache and reuses it without a second request', () async {
    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        return http.Response(_registryBody(), 200);
      }),
    );
    await source.releaseFor('antigravity-acp');
    expect(calls, 1);

    final cache = File(
      '${root.path}/acp/registry-cache/registry.json',
    );
    expect(cache.existsSync(), isTrue);

    final second = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        return http.Response(_registryBody(), 200);
      }),
    );
    final cached = await second.releaseFor('antigravity-acp');
    expect(cached!.version, '1.5.2');
    expect(calls, 1, reason: 'fresh disk cache must not hit the network');
  });

  test('falls back to a stale cache when the network fails', () async {
    final now = DateTime.utc(2026, 12, 3, 12);
    await AcpRegistryReleaseSource(
      storage: storage,
      clock: () => now,
      httpClient: MockClient((_) async => http.Response(_registryBody(), 200)),
    ).releaseFor('antigravity-acp');

    final later = now.add(const Duration(hours: 5));
    final source = AcpRegistryReleaseSource(
      storage: storage,
      clock: () => later,
      httpClient: MockClient((_) async => http.Response('nope', 500)),
    );

    final release = await source.releaseFor('antigravity-acp');
    expect(release, isNotNull);
    expect(release!.version, '1.5.2');
  });

  test('returns null with no cache and a failing network', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async => http.Response('nope', 404)),
    );
    expect(await source.releaseFor('antigravity-acp'), isNull);
  });

  test('rejects a schema it does not understand', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({'version': '2.0.0', 'agents': []}),
          200,
        ),
      ),
    );
    expect(await source.releaseFor('antigravity-acp'), isNull);
  });

  test('dedupes concurrent lookups into one request', () async {
    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return http.Response(_registryBody(), 200);
      }),
    );
    await Future.wait([
      source.releaseFor('antigravity-acp'),
      source.releaseFor('gemini'),
      source.releaseFor('antigravity-acp'),
    ]);
    expect(calls, 1);
  });
}
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/acp/acp_registry_release_source_test.dart
```

Expected: 编译失败，文件不存在。

- [ ] **Step 3: 加缓存路径**

`client/lib/services/storage/app_paths.dart` 在 `mcpDiscoveryCacheDirForTeampilotRoot`（`:191-192`）之后加：

```dart
  /// Cached ACP agent registry (`registry.json` + fetch timestamp).
  static String acpRegistryCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'acp/registry-cache');
```

同文件 `:283-285` 的实例 getter 区加：

```dart
  String get acpRegistryCacheDir =>
      acpRegistryCacheDirForTeampilotRoot(basePath);
```

`client/lib/services/storage/runtime_context.dart:103-104` 之后加：

```dart
  String get acpRegistryCacheDir =>
      AppPaths.acpRegistryCacheDirForTeampilotRoot(appDataRoot);
```

- [ ] **Step 4: 写客户端**

创建 `client/lib/services/acp/acp_registry_release_source.dart`：

```dart
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../utils/logging/logger_utils.dart';
import '../storage/home_storage.dart';

/// Official Agent Client Protocol registry.
const acpRegistryUrl =
    'https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json';

/// Registry-backed [AcpAdapterReleaseSource] with a disk cache.
///
/// Never throws: a failed refresh falls back to the cached document, and a
/// missing cache yields `null` so callers use their pinned defaults.
final class AcpRegistryReleaseSource implements AcpAdapterReleaseSource {
  AcpRegistryReleaseSource({
    required HomeStorage storage,
    http.Client? httpClient,
    this.ttl = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : _storage = storage,
       _http = httpClient ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final HomeStorage _storage;
  final http.Client _http;
  final Duration ttl;
  final DateTime Function() _clock;

  Map<String, AcpAdapterRelease>? _agents;
  DateTime? _fetchedAt;
  Future<void>? _inFlight;

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async {
    final id = registryId.trim();
    if (id.isEmpty) return null;
    await _ensureLoaded();
    return _agents?[id];
  }

  Future<void> _ensureLoaded() async {
    if (_agents != null && !_isStale()) return;
    final pending = _inFlight;
    if (pending != null) return pending;
    final task = _load();
    _inFlight = task;
    try {
      await task;
    } finally {
      _inFlight = null;
    }
  }

  Future<void> _load() async {
    final disk = await _readCache();
    if (disk != null) {
      _agents = disk.agents;
      _fetchedAt = disk.fetchedAt;
      if (!_isStale()) return;
    }
    try {
      final response = await _http
          .get(Uri.parse(acpRegistryUrl))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        AppLogger.instance.w(
          '[acp-registry] registry fetch returned ${response.statusCode}',
        );
        return;
      }
      final agents = _parse(response.body);
      if (agents == null) {
        AppLogger.instance.w('[acp-registry] registry payload was not usable');
        return;
      }
      _agents = agents;
      _fetchedAt = _clock();
      await _writeCache(response.body);
    } on Object catch (error) {
      AppLogger.instance.w('[acp-registry] registry fetch failed: $error');
    }
  }

  bool _isStale() {
    final fetchedAt = _fetchedAt;
    if (fetchedAt == null) return true;
    return _clock().difference(fetchedAt) > ttl;
  }

  String get _cachePath => _storage.fs.pathContext.join(
    _storage.context.acpRegistryCacheDir,
    'registry.json',
  );

  Future<({Map<String, AcpAdapterRelease> agents, DateTime fetchedAt})?>
  _readCache() async {
    final raw = await _storage.fs.readString(_cachePath);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final fetchedAt = DateTime.tryParse('${decoded['fetchedAt']}');
      final payload = decoded['payload'];
      if (fetchedAt == null || payload is! Map) return null;
      final agents = _parse(jsonEncode(payload));
      if (agents == null) return null;
      return (agents: agents, fetchedAt: fetchedAt.toUtc());
    } on Object {
      return null;
    }
  }

  Future<void> _writeCache(String payload) async {
    try {
      await _storage.fs.ensureDir(_storage.context.acpRegistryCacheDir);
      await _storage.fs.atomicWrite(
        _cachePath,
        jsonEncode({
          'fetchedAt': _clock().toUtc().toIso8601String(),
          'payload': jsonDecode(payload),
        }),
      );
    } on Object catch (error) {
      AppLogger.instance.w('[acp-registry] cache write failed: $error');
    }
  }

  Map<String, AcpAdapterRelease>? _parse(String body) {
    try {
      final root = jsonDecode(body);
      if (root is! Map) return null;
      final schema = root['version'];
      if (schema is! String || !schema.startsWith('1.')) return null;
      final agents = root['agents'];
      if (agents is! List) return null;

      final parsed = <String, AcpAdapterRelease>{};
      for (final entry in agents) {
        if (entry is! Map) continue;
        final id = entry['id'];
        final version = entry['version'];
        final distribution = entry['distribution'];
        if (id is! String || version is! String || distribution is! Map) {
          continue;
        }
        final binary = _parseBinary(distribution['binary']);
        final npm = _parseNpm(distribution['npx']);
        if (binary.isEmpty && npm == null) continue;
        parsed[id] = AcpAdapterRelease(
          id: id,
          version: version,
          binaryTargets: binary,
          npm: npm,
        );
      }
      return parsed;
    } on Object {
      return null;
    }
  }

  Map<String, AcpBinaryTarget> _parseBinary(Object? raw) {
    if (raw is! Map) return const {};
    final targets = <String, AcpBinaryTarget>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! Map) continue;
      final archive = value['archive'];
      final cmd = value['cmd'];
      if (archive is! String || cmd is! String) continue;
      final sha = value['sha256'];
      targets[key] = AcpBinaryTarget(
        archive: archive,
        cmd: cmd,
        args: _stringList(value['args']),
        sha256: sha is String && sha.isNotEmpty ? sha : null,
      );
    }
    return targets;
  }

  AcpNpmDistribution? _parseNpm(Object? raw) {
    if (raw is! Map) return null;
    final package = raw['package'];
    if (package is! String || package.isEmpty) return null;
    return AcpNpmDistribution(
      package: package,
      args: _stringList(raw['args']),
    );
  }

  List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is String) value,
    ];
  }
}
```

- [ ] **Step 5: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/acp/acp_registry_release_source_test.dart
```

Expected: 6 个用例 PASS。

- [ ] **Step 6: 提交**

```bash
git add client/lib/services/acp/acp_registry_release_source.dart client/lib/services/storage/app_paths.dart client/lib/services/storage/runtime_context.dart client/test/services/acp/acp_registry_release_source_test.dart
git commit -m "feat(acp): cache the ACP registry for adapter version discovery"
```

---

### Task 7: antigravity installer 接入 registry

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart`
- Test: `client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart`

**Interfaces:**
- Consumes: Task 4 的 `AcpAdapterReleaseSource` / `AcpAdapterRelease` / `selectBinaryTarget`；Task 5 的 `_installedVersions` / `_installDirFor`；Task 3 的 URL 表与哈希表
- Produces: `AntigravityAcpAdapterInstaller({storage, binary, releases})`、`static const registryId = 'antigravity-acp'`；`install()` 优先使用 registry 的 URL + sha256

- [ ] **Step 1: 写失败测试**

在 `antigravity_acp_adapter_test.dart` 的 `main()` 之后（文件作用域，`main` 的收尾 `}` 之外）加一个 fake source 与 helper：

```dart
final class _FakeReleases implements AcpAdapterReleaseSource {
  _FakeReleases(this.release);

  final AcpAdapterRelease? release;
  final requested = <String>[];

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async {
    requested.add(registryId);
    return release;
  }
}

AcpAdapterRelease _release({
  String version = '9.9.9',
  String? sha256 = 'ff',
  String archive = 'https://example.test/registry.zip',
}) => AcpAdapterRelease(
  id: 'antigravity-acp',
  version: version,
  binaryTargets: {
    _hostKey: AcpBinaryTarget(
      archive: archive,
      cmd: './agy_acp_server.par',
      sha256: sha256,
    ),
  },
);
```

并在 `main()` 内追加：

```dart
  test('latestVersion prefers the registry release', () async {
    final source = _FakeReleases(_release());
    final installer = AntigravityAcpAdapterInstaller(releases: source);
    expect(await installer.latestVersion(), '9.9.9');
    expect(source.requested, ['antigravity-acp']);
  });

  test('latestVersion falls back to the pinned version', () async {
    final installer = AntigravityAcpAdapterInstaller(
      releases: _FakeReleases(null),
    );
    expect(await installer.latestVersion(), antigravityAcpVersion);
  });

  test('local install uses the registry archive and checksum', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-registry-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final downloads = <Uri>[];
    final shas = <String?>[];
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      releases: _FakeReleases(_release()),
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async {
          downloads.add(uri);
          shas.add(expectedSha256);
          final file = File('${root.path}/fake.zip');
          await file.writeAsBytes(const [0]);
          return file;
        },
        extract: ({required archive, required destDir}) async {
          await Directory(destDir).create(recursive: true);
          for (final name in _hostExecutables) {
            await File('$destDir/$name').writeAsBytes(const [1]);
          }
        },
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _FakeHost(),
        hostEnvironment: _FakeHost().hostEnvironment,
      ),
    );

    expect(result.success, isTrue);
    expect(downloads.single.toString(), 'https://example.test/registry.zip');
    expect(shas.single, 'ff');
    expect(
      result.executablePath,
      contains(
        storage.fs.pathContext.join('antigravity-acp', '9.9.9'),
      ),
    );
    expect(await installer.installedVersion(), '9.9.9');
  });

  test('install fails closed when the release has no checksum', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-nosha-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      releases: _FakeReleases(_release(sha256: null)),
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async =>
            File('${root.path}/never.zip'),
        extract: ({required archive, required destDir}) async {},
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _FakeHost(),
        hostEnvironment: _FakeHost().hostEnvironment,
      ),
    );

    expect(result.success, isFalse);
    expect(result.message, contains('checksum'));
  });
```

在文件底部加 `_hostKey`：

```dart
String get _hostKey => '$_hostOs-${Platform.version.contains('arm64') ? 'aarch64' : 'x86_64'}';
```

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart --plain-name "latestVersion prefers the registry release"
```

Expected: 编译失败，`releases` 参数不存在。

- [ ] **Step 3: 加构造参数与版本来源**

`acp_adapter_installer.dart:53` 的构造改为（保留已有的 `jobTarget` 声明，不要重复）：

```dart
  const AntigravityAcpAdapterInstaller({
    this.storage,
    this.binary,
    this.releases,
  });
```

`:58-59` 的字段区追加：

```dart
  final AgentHomeStorage? storage;
  final AgentBinaryArchiveInstaller? binary;
  final AcpAdapterReleaseSource? releases;
```

在 `static const jobTarget = 'adapter:antigravity-acp';`（`:56`）之后加：

```dart
  /// Registry id published by the Agent Client Protocol registry.
  static const registryId = 'antigravity-acp';
```

`latestVersion()`（`:204`）改为：

```dart
  @override
  Future<String?> latestVersion() async {
    final release = await releases?.releaseFor(registryId);
    return release?.version ?? antigravityAcpVersion;
  }
```

- [ ] **Step 4: 改本地安装**

`install()` 拆成两步，`_installLocal` 增加 `release` 参数：

```dart
  @override
  Future<CliInstallResult> install(CliInstallContext context) async {
    final release = await releases?.releaseFor(registryId);
    if (context.mode == CliInstallMode.ssh) {
      return _installSsh(context, release);
    }
    return _installLocal(context, release);
  }
```

`_installLocal` 里替换资源解析段（原 `:219-232`）：

```dart
  Future<CliInstallResult> _installLocal(
    CliInstallContext context,
    AcpAdapterRelease? release,
  ) async {
    final s = storage;
    final installer = binary;
    if (s == null || installer == null) {
      return const CliInstallResult(
        success: false,
        message: 'Antigravity adapter installer is not configured.',
      );
    }
    final os = context.host.isWindows
        ? 'windows'
        : (Platform.isMacOS ? 'darwin' : 'linux');
    final arch = Platform.version.contains('arm64') ? 'arm64' : 'x64';
    final assetKey = acpBinaryTargetKey(os: os, arch: arch)!;
    final target = release == null
        ? null
        : selectBinaryTarget(release, os: os, arch: arch);
    if (release != null && target == null) {
      return CliInstallResult(
        success: false,
        message: 'Release ${release.version} does not publish $assetKey.',
      );
    }
    final sha = target?.sha256 ?? antigravityAcpSha256[assetKey];
    if (sha == null || sha.isEmpty) {
      return const CliInstallResult(
        success: false,
        message: 'No checksum published for this platform; refusing to install.',
      );
    }
    final archiveUri = Uri.parse(
      target?.archive ?? antigravityAcpArchiveUrl(assetKey),
    );
    final version = release?.version ?? antigravityAcpVersion;
    final destDir = _installDirFor(s, version);

    context.host.report(CliInstallPhase.downloading);
    final path = await installer.install(
      archiveUri: archiveUri,
      sha256: sha,
      destDir: destDir,
      executableName: _exeName(),
      extraExecutables: [_sidecarName()],
      onProgress: (received, total) => context.host.report(
        CliInstallPhase.downloading,
        detail: total == null ? '$received bytes' : '$received/$total',
      ),
      isCancelled: () => context.host.isCancelled,
    );
    return CliInstallResult(
      success: true,
      message: 'Antigravity ACP adapter installed.',
      executablePath: path,
    );
  }
```

- [ ] **Step 5: 改 SSH 安装**

`_installSsh` 签名加 `AcpAdapterRelease? release`，并把资源解析段（原 `:104-119`）替换为：

```dart
    final os = switch (osResult.stdout.trim()) {
      'Linux' => 'linux',
      'Darwin' => 'darwin',
      _ => '',
    };
    final archRaw = archResult.stdout.trim();
    final arch = (archRaw == 'arm64' || archRaw == 'aarch64') ? 'arm64' : 'x64';
    if (os.isEmpty) {
      return CliInstallResult(
        success: false,
        message:
            'Remote Antigravity adapter only supports POSIX hosts; '
            'detected os=${osResult.stdout.trim()} arch=$archRaw.',
      );
    }
    final assetKey = acpBinaryTargetKey(os: os, arch: arch)!;
    final target = release == null
        ? null
        : selectBinaryTarget(release, os: os, arch: arch);
    if (release != null && target == null) {
      return CliInstallResult(
        success: false,
        message: 'Release ${release.version} does not publish $assetKey.',
      );
    }
    final sha = target?.sha256 ?? antigravityAcpSha256[assetKey];
    if (sha == null || sha.isEmpty) {
      return const CliInstallResult(
        success: false,
        message: 'No checksum published for this platform; refusing to install.',
      );
    }
    final url = target?.archive ?? antigravityAcpArchiveUrl(assetKey);
    final version = release?.version ?? antigravityAcpVersion;
```

脚本里的版本占位替换：把 `:123` 的

```dart
dest="\$HOME/.local/share/teampilot/toolchain/antigravity-acp/$antigravityAcpVersion"
```

改成

```dart
dest="\$HOME/.local/share/teampilot/toolchain/antigravity-acp/$version"
```

其余 `$url`、`$sha` 的插值保持不变。

- [ ] **Step 6: 让 `resolveInstalledPath` 走最高版本**

替换原 `:196-201`：

```dart
  @override
  Future<String?> resolveInstalledPath() async => (await _installed())?.path;

  Future<({String version, String path})?> _installed() async {
    final s = storage;
    if (s == null) return null;
    for (final version in await _installedVersions(s)) {
      final path = s.fs.pathContext.join(_installDirFor(s, version), _exeName());
      if ((await s.fs.stat(path)).isFile) return (version: version, path: path);
    }
    return null;
  }
```

`installedVersion()`（Task 5 已加）改为复用：

```dart
  @override
  Future<String?> installedVersion() async => (await _installed())?.version;
```

删除不再被引用的 `_installDir`（若 `_installLocal` 已改用 `_installDirFor`）。

- [ ] **Step 7: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart test/services/cli/antigravity/antigravity_acp_adapter_test.dart
```

Expected: 全部 PASS，包含新增 4 个用例与原有的 SSH / 本地安装用例。

- [ ] **Step 8: 提交**

```bash
git add client/packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart client/test/services/cli/antigravity/antigravity_acp_adapter_test.dart
git commit -m "feat(antigravity): resolve the ACP adapter release from the registry"
```

---

### Task 8: claude / codex 用 registry 报告最新版本

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/capabilities/acp_adapter_installer.dart:10-25`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/capabilities/acp_adapter_installer.dart:10-25`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/execution_host_services.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/execution_host_services.dart`
- Modify: `client/packages/teampilot-agents/teampilot-agent-claude/lib/src/claude_agent_descriptor.dart:116-126`
- Modify: `client/packages/teampilot-agents/teampilot-agent-codex/lib/src/codex_agent_descriptor.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/caps/cli_bootstrap.dart:15-23`
- Modify: `client/lib/services/host/agent_execution_host_services.dart:12`
- Test: `client/packages/teampilot-agents/teampilot-agent-claude/test/claude_acp_adapter_installer_test.dart`、`client/packages/teampilot-agents/teampilot-agent-codex/test/codex_acp_adapter_installer_test.dart`

**Interfaces:**
- Consumes: Task 4 的 `AcpAdapterReleaseSource`
- Produces: `ClaudeAcpAdapterInstaller({releases})` / `CodexAcpAdapterInstaller({releases})`，`static const registryId`；`CliBootstrap.acpAdapterReleases`；`ClaudeExecutionHostServices.acpAdapterReleases`、`CodexExecutionHostServices.acpAdapterReleases`

- [ ] **Step 1: 写失败测试**

`claude_acp_adapter_installer_test.dart` 追加（同时补 import）：

```dart
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
```

```dart
  test('latestVersion comes from the registry when available', () async {
    final installer = ClaudeAcpAdapterInstaller(
      releases: _StubReleases('0.114.0'),
    );
    expect(await installer.latestVersion(), '0.114.0');
  });

  test('latestVersion is null without a registry source', () async {
    expect(await const ClaudeAcpAdapterInstaller().latestVersion(), isNull);
  });
```

文件底部加：

```dart
final class _StubReleases implements AcpAdapterReleaseSource {
  _StubReleases(this.version);
  final String version;

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async =>
      AcpAdapterRelease(id: registryId, version: version);
}
```

`codex_acp_adapter_installer_test.dart` 用同样的两个用例，版本写 `2.13.0`，类名换 `CodexAcpAdapterInstaller`。

- [ ] **Step 2: 运行，确认失败**

```bash
cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-claude/test/claude_acp_adapter_installer_test.dart packages/teampilot-agents/teampilot-agent-codex/test/codex_acp_adapter_installer_test.dart
```

Expected: 编译失败，`releases` 参数不存在。

- [ ] **Step 3: 改两个 installer**

`ClaudeAcpAdapterInstaller`：

```dart
final class ClaudeAcpAdapterInstaller extends NpmInstallerCapability {
  const ClaudeAcpAdapterInstaller({this.releases});

  static const package = '@agentclientprotocol/claude-agent-acp';
  static const registryId = 'claude-acp';
  static const jobTarget = 'adapter:claude-agent-acp';

  final AcpAdapterReleaseSource? releases;

  @override
  String get npmPackage => package;

  @override
  String get executableName => 'claude-agent-acp';

  @override
  String get displayName => 'Claude ACP adapter';

  @override
  Future<String?> latestVersion() async =>
      (await releases?.releaseFor(registryId))?.version;
}
```

`CodexAcpAdapterInstaller` 同构，`package = '@agentclientprotocol/codex-acp'`、`registryId = 'codex-acp'`、`jobTarget = 'adapter:codex-acp'`、`executableName = 'codex-acp'`。

- [ ] **Step 4: 加 host services 字段**

`claude/lib/src/execution_host_services.dart`：

```dart
abstract interface class ClaudeExecutionHostServices
    implements AgentExecutionEnvironmentServices {
  ClaudeAcpAuthSource? get claudeAcpAuthSource;
  String Function(String cliExecutable)? get claudeLocateAdapter;
  AcpAdapterReleaseSource? get acpAdapterReleases;
}
```

`codex/lib/src/execution_host_services.dart` 同理加 `AcpAdapterReleaseSource? get acpAdapterReleases;`。

`packages/teampilot-agent-api/lib/src/caps/cli_bootstrap.dart`：

```dart
class CliBootstrap {
  const CliBootstrap(
    this._entries, {
    required this.storage,
    this.acpAdapterReleases,
  });

  final Map<String, CliBootstrapEntry> _entries;

  final AgentHomeStorage storage;

  /// Registry lookup shared by adapter installers; null in tests/fixtures.
  final AcpAdapterReleaseSource? acpAdapterReleases;
```

`client/lib/services/host/agent_execution_host_services.dart` 在 `codexPathSource` 附近加：

```dart
  @override
  AcpAdapterReleaseSource? get acpAdapterReleases =>
      _bootstrap?.acpAdapterReleases;
```

- [ ] **Step 5: 在 descriptor 里注入**

`claude_agent_descriptor.dart:116` 的 `ClaudeCliTool(...)` 增加：

```dart
    final tool = ClaudeCliTool(
      environment: environment,
      acp: ClaudeAcpCapability(
        authSource: host?.claudeAcpAuthSource,
        locateAdapter: host?.claudeLocateAdapter,
      ),
      acpSettings: DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: ClaudeAcpCapability.adapterName,
        adapterInstaller: ClaudeAcpAdapterInstaller(
          releases: host?.acpAdapterReleases,
        ),
      ),
      headless: ClaudeHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        environment: environment,
      ),
    );
```

`codex_agent_descriptor.dart:116` 的 `CodexCliTool(...)` 同样处理：

```dart
    final tool = CodexCliTool(
      environment: environment,
      acp: CodexAcpCapability(
        authSource: host?.codexAcpAuthSource,
        locateAdapter: host?.codexLocateAdapter,
        codexPathSource: host?.codexPathSource,
      ),
      acpSettings: DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: CodexAcpCapability.adapterName,
        adapterInstaller: CodexAcpAdapterInstaller(
          releases: host?.acpAdapterReleases,
        ),
      ),
      headless: CodexHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        environment: environment,
      ),
    );
```

两个 descriptor 都需要 `import 'package:teampilot_agent_api/teampilot_agent_api.dart';`（若尚未导入）。

- [ ] **Step 6: 运行，确认通过**

```bash
cd client && dart run tool/run_tests.dart packages/teampilot-agents/teampilot-agent-claude/test packages/teampilot-agents/teampilot-agent-codex/test test/services/host
```

Expected: 全部 PASS。

- [ ] **Step 7: 提交**

```bash
git add client/packages/teampilot-agents/teampilot-agent-claude client/packages/teampilot-agents/teampilot-agent-codex client/packages/teampilot-agent-api/lib/src/caps/cli_bootstrap.dart client/lib/services/host/agent_execution_host_services.dart
git commit -m "feat(claude,codex): report adapter versions from the ACP registry"
```

---

### Task 9: UI 优先使用 installer 报告的版本

**Files:**
- Modify: `client/lib/pages/config/cli_readiness_card.dart:154-185`、`:255`、`:426`、`:487`
- Test: `client/test/pages/config/cli_readiness_card_test.dart`（若不存在则新建）

**Interfaces:**
- Consumes: Task 5 的 `installedVersion()`；Task 7/8 的 `latestVersion()` 实现
- Produces: `_adapterLatest` 先问 installer 再回退 npm；`_probeAdapterVersion` 先问 `installedVersion()` 再回退 `--version`

- [ ] **Step 1: 先确认测试文件是否存在**

```bash
ls client/test/pages/config/ | head -20
```

若没有 `cli_readiness_card_test.dart`，本任务只做代码改动，验证靠 `flutter analyze` 与手动运行；不要为私有方法新建 widget 测试。

- [ ] **Step 2: 改 `_adapterLatest`**

```dart
  Future<String?> _adapterLatest(AcpAdapterInstaller adapter) async {
    final fromInstaller = await adapter.latestVersion();
    if (fromInstaller != null && fromInstaller.isNotEmpty) return fromInstaller;
    if (adapter is NpmInstallerCapability) {
      return _probe.latestNpm(adapter.npmPackage);
    }
    return null;
  }
```

- [ ] **Step 3: 加 `_probeAdapterVersion`**

在 `_probeInstalled` 之后加：

```dart
  Future<void> _probeAdapterVersion(String path) async {
    final adapter = _settings?.adapterInstaller;
    final reported = await adapter?.installedVersion();
    if (!mounted) return;
    if (reported != null && reported.isNotEmpty) {
      widget.cubit.mergeBinaryVersion(
        cli: widget.cli,
        kind: CliBinaryKind.adapter,
        installed: reported,
      );
      return;
    }
    await _probeInstalled(CliBinaryKind.adapter, path);
  }
```

- [ ] **Step 4: 替换三处调用**

`:255`（`_pickAdapterFile`）、`:426`（locate 成功）、`:487`（install 成功）：

```dart
    await _probeAdapterVersion(picked);
```

```dart
      await _probeAdapterVersion(path);
```

```dart
        await _probeAdapterVersion(path);
```

- [ ] **Step 5: 验证**

```bash
cd client && flutter analyze
```

Expected: 无新增 warning / error。

- [ ] **Step 6: 提交**

```bash
git add client/lib/pages/config/cli_readiness_card.dart
git commit -m "feat(config): prefer installer-reported adapter versions"
```

---

### Task 10: 应用装配

**Files:**
- Modify: `client/lib/app/bootstrap/cli_bootstrap_wiring.dart:30-38`（函数签名区）、`:131`（`CliBootstrap(...)`）、`:169-185`（antigravity 条目）

**Interfaces:**
- Consumes: Task 6 的 `AcpRegistryReleaseSource`；Task 7 的 `AntigravityAcpAdapterInstaller(releases:)`；Task 8 的 `CliBootstrap.acpAdapterReleases`
- Produces: 运行时每个进程一个 registry 缓存客户端，注入 antigravity installer 与 `CliBootstrap`

- [ ] **Step 1: 构造 source**

`wireCliBootstrap` 函数体开头（`final credentialHostRunner = ...` 之前）加：

```dart
  final acpAdapterReleases = AcpRegistryReleaseSource(storage: homeStorage);
```

并在文件 import 区加：

```dart
import '../../services/acp/acp_registry_release_source.dart';
```

- [ ] **Step 2: 注入 antigravity**

`:169` 的构造改为：

```dart
    'antigravity': AntigravityBootstrapEntry(
      storage: homeStorage,
      acpInstaller: AntigravityAcpAdapterInstaller(
        storage: homeStorage,
        releases: acpAdapterReleases,
        binary: BinaryArchiveInstaller(
          fs: homeStorage.fs,
          fetch: (uri, {expectedSha256, onProgress, isCancelled}) =>
              remoteDownloader.fetch(
                uri,
                destFileName: 'antigravity-acp.zip',
                expectedSha256: expectedSha256,
                onProgress: onProgress,
                isCancelled: isCancelled,
              ),
        ),
      ),
    ),
```

- [ ] **Step 3: 让 CliBootstrap 带上 source**

`cli_bootstrap_wiring.dart:131` 的 `final bootstrap = CliBootstrap({...})` 结尾（当前是 `}, storage: homeStorage);`）改为：

```dart
  }, storage: homeStorage, acpAdapterReleases: acpAdapterReleases);
```

- [ ] **Step 4: 验证编译**

```bash
cd client && flutter analyze
```

Expected: 无 error。

- [ ] **Step 5: 跑受影响测试**

```bash
cd client && dart run tool/run_tests.dart test/services/host test/services/cli
```

Expected: 全部 PASS。

- [ ] **Step 6: 提交**

```bash
git add client/lib/app/bootstrap/cli_bootstrap_wiring.dart client/lib/app/bootstrap/agent_runtime_composition.dart
git commit -m "feat(bootstrap): share one ACP registry client across adapters"
```

---

### Task 11: 文档与端到端验证

**Files:**
- Modify: `docs/cli-formats/antigravity.md:18`、`:166`、第 8 节
- Create: `client/test/integration/antigravity_acp_local_smoke_test.dart`

**Interfaces:**
- Consumes: 全部前置任务
- Produces: 文档反映 registry 版本发现；一条可跳过（缺 adapter / 未登录）的真实读取断言

- [ ] **Step 1: 写集成测试**

创建 `client/test/integration/antigravity_acp_local_smoke_test.dart`：

```dart
@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_registry_release_source.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

/// Smoke: the registry is reachable and publishes the adapter TeamPilot pins.
///
/// Skipped when the machine is offline; this is not a substitute for the
/// in-session `SKILL.md` read, which needs a logged-in adapter.
void main() {
  test('registry publishes the antigravity adapter', () async {
    final root = await Directory.systemTemp.createTemp('acp-registry-smoke-');
    addTearDown(() => root.delete(recursive: true));
    final storage = HomeStorage.forTesting(
      filesystem: LocalFilesystem(),
      paths: AppPaths(root.path),
    );
    final source = AcpRegistryReleaseSource(storage: storage);

    final release = await source.releaseFor('antigravity-acp');
    if (release == null) {
      markTestSkipped('ACP registry unreachable');
      return;
    }
    expect(release.version, matches(RegExp(r'^\d+\.\d+\.\d+')));
    expect(release.binaryTargets, isNotEmpty);
    for (final target in release.binaryTargets.values) {
      expect(target.archive, startsWith('https://'));
      expect(target.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    }
  });
}
```

- [ ] **Step 2: 跑集成测试**

```bash
cd client && dart run tool/run_tests.dart --tags integration test/integration/antigravity_acp_local_smoke_test.dart
```

Expected: PASS（离线时 SKIP）。

- [ ] **Step 3: 更新文档**

`docs/cli-formats/antigravity.md`：

- `:18` 的 adapter 安装行改为：

```markdown
| adapter 安装 | registry 发现最新版本（`cdn.agentclientprotocol.com`，1h 缓存）；离线兜底置顶 `1.5.2`，`<appData>/toolchain/antigravity-acp/<version>/`（sha256 校验 + 解压 + 原子移动） |
```

- `:166` 的版本行改为：

```markdown
| adapter 版本 | ACP release 滞后 `agy` | 在线读 registry；离线用 `1.5.2` 常量；只提示新版本，不自动升级 |
```

- 第 8 节的验证命令保留，并补一行说明该集成测试需要联网。

- [ ] **Step 4: 全量验证**

```bash
cd client && flutter analyze && dart run tool/run_tests.dart
```

Expected: analyze 无 error；全量测试 PASS（后台跑，用 `dart run tool/test_status.dart --tail` 跟踪）。

- [ ] **Step 5: 提交**

```bash
git add docs/cli-formats/antigravity.md client/test/integration/antigravity_acp_local_smoke_test.dart
git commit -m "docs(antigravity): document registry-based adapter versions"
```

---

## Self-Review Notes

- **Spec coverage:** Stage A（Task 1–3）、端口（Task 4）、installed version（Task 5）、缓存（Task 6）、antigravity 安装（Task 7）、claude/codex（Task 8）、UI（Task 9）、装配（Task 10）、文档与集成（Task 11）。
- **Spec 偏差:** claude/codex 的注入位置从 `cli_bootstrap_wiring.dart` 改为 host services，原因见开头"Spec 修正"。
- **已知取舍:** 旧版本目录不清理（spec 已记录）；npm adapter 安装不 pin（spec 已记录）。
