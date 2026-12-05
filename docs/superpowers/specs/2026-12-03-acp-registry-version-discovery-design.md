# ACP Adapter 版本发现与白名单透传

Date: 2026-12-03
Status: Approved for planning

## Problem

### 1. agy 读不到被链接的 skill

Antigravity 的 skill 通过 `MaterializeDirectory` 软链到
`<session>/runtime/antigravity/home/.gemini/config/skills/<name>`，目标是共享的
`<teampilotRoot>/skills/installed/<name>`。adapter 的 `safe_view_file` 用
`os.path.realpath(path)` + `Path.is_relative_to(root)` 判定可访问性，realpath 会
把软链解析到共享目录，于是落在白名单之外：

```
Access to path ".../home/.gemini/config/skills/using-superpowers/SKILL.md" is denied.
It is outside the allowed workspace directories: [...]
```

白名单由 adapter 自己构造（1.4.3 `server.py:4256`）：

```python
allowed_dirs = [abs_cwd, os.path.abspath(gemini_home)] + [
    os.path.abspath(p) for p in skills_dirs
]
```

`skills_dirs` 只含 session 内的 `config/skills`、`cwd/.gemini/skills` 等，不含共享存储，
所以软链目标永远不可达。这不是权限卡片问题——异常在 `safe_view_file` 里抛出，
发生在任何 permission 请求之前。

### 2. adapter 版本硬编码，且白名单参数被丢弃

`antigravityAcpVersion = '1.4.3'` 写在
`packages/teampilot-agents/teampilot-agent-antigravity/lib/src/capabilities/acp_adapter_installer.dart:7`，
`latestVersion()` 原样返回该常量（`:204`），没有版本发现，也没有更新提示。

1.4.3 的 `new_session` 虽然接受 `additional_directories`，但只出现在函数签名和
docstring 里（`server.py:3605`、`:3613`），**从未被使用**。1.4.4 / 1.4.5 / 1.5.0
实现了 `_normalize_additional_directories`，并把它拼进白名单：

```python
allowed_dirs = [abs_cwd, *resolved_additional_directories, os.path.abspath(gemini_home)] + [...skills_dirs]
```

### 3. 已安装版本判断无效

`CliVersionProbe.installed()` 跑 `agy_acp_server.par --version`，实际输出是

```
Built on Sat Oct 24 02:49:03 2026 (1792781343)
```

没有 semver，`cliVersionToken` 匹配不到，于是 UI 把整行当作版本号。结果是
"已装 vs 最新"永远无法比较。

### 4. 官方 registry 已经可用

`https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json`（实测 200，
75 KB，46 个 agent，schema `1.0.0`）已经发布 `antigravity-acp 1.5.2`，并带全部六个
平台的下载地址和 sha256。TeamPilot 现在是在手工维护一份 registry 已经发布的数据。

## Goals

1. 让 agy 能读到被软链的 skill，不需要复制文件、不需要改动共享存储布局。
2. adapter 版本从 ACP registry 发现，取代硬编码常量作为唯一来源。
3. 已安装版本可判断，从而支持"有新版本"提示。
4. 升级只提示，不自动替换正在使用的版本。

## Non-Goals

- 不自动删除旧版本目录。
- 不做版本回滚 UI。
- 不把 registry 用于 npm adapter 的安装（claude / codex 仍装 npm latest）。
- 不接入 `uvx` 分发（TeamPilot 没有 uvx agent）。
- 不把 registry 客户端放进 agent 包或 `teampilot-agent-api`。

## Decisions

| 决策 | 选择 | 理由 |
|---|---|---|
| 版本来源 | 官方 ACP registry | 与 Zed 相同；上游发布当天可见，不需要发 App 版本 |
| 升级策略 | 只提示，用户点安装 | 升级会改变权限边界（1.5.0 起 `run_command` 也纳入文件访问策略），不能静默发生 |
| 检查时机 | 打开配置页且缓存超过 1h；启动不预热 | 与 Zed 的 `REFRESH_THROTTLE_DURATION` 一致；启动期不发网络请求（离线首屏不被 30s 超时拖住） |
| registry 不可用 | 用过期缓存；无缓存用源码常量 | 常量是离线基线，不能删 |
| 已安装版本 | 安装目录名 | 目录本来就是版本号，零子进程、零额外文件 |
| npm adapter 安装 | 不 pin，仍装 npm latest | registry 版本与 npm latest 当前一致；pin 只增加 `ETARGET` 失败模式 |
| 旧版本目录 | 不自动删 | 没有 Zed 的 installation lease，删除可能命中正在运行的进程 |
| HTTP 与缓存位置 | app 层 service，agent 包只依赖端口 | 避免四份缓存和四份 in-flight 去重 |

## Stage A — additionalDirectories 透传

这一步单独就能修掉"无法访问"，不依赖 registry。

### 改动

```dart
// lib/services/acp/package_acp_session_runtime.dart
Future<void> start({
  ...
  List<String> additionalDirectories = const [],
}) async {
  ...
  final config = AcpProtocolConfig(
    sessionCwd: workingDirectory,
    additionalDirectories: additionalDirectories,
    ...
  );
}
```

```dart
// lib/services/chat/launch/connect/acp_runtime_attach.dart
await cubit.start(
  ...
  additionalDirectories: [_storage.context.skillsRoot],
);
```

`AcpProtocolConfig.additionalDirectories` 已存在
（`packages/teampilot-agent-acp/lib/src/acp_protocol_config.dart:25`），
`AcpProtocolDriver` 已把它转发进 `session/new` / `session/load` / `session/resume`，
不需要改。`additionalDirectories` 是 ACP 规范字段
（`packages/acpd/packages/acpd/lib/src/schema/requests.dart:202-229`），对
claude / codex adapter 也安全。

`skillsRoot` 由 `RuntimeContext.skillsRoot` 提供
（`lib/services/storage/runtime_context.dart:80`），值为
`AppPaths.skillsDirForTeampilotRoot(appDataRoot)`，正是软链目标
`<teampilotRoot>/skills/installed`。目录不存在时 adapter 会跳过，不报错。

### 副作用（明确决策）

1.5.0 起 adapter 把 additional dirs 同时当作 workspace roots
（`"workspaces": [cwd, *resolved_additional_directories]`），并且
`_build_file_access_policies` 用同一组 roots 判定 outside-workspace。因此加入
`skills/installed` 之后，agy 对该目录从"拒绝"变成**可读可写**，理论上能修改共享
skill。白名单是一张表，没有只读的中间选项。接受这个代价：agent 本来就能改工作区，
且用户可以让它编辑 skill。

### 验证

- `package_acp_session_runtime_test.dart` 断言 `session/new` 的
  `additionalDirectories` 含 skillsRoot。
- `antigravity_acp_local_smoke_test.dart` 增加一条：被软链的 skill 的 `SKILL.md`
  可被读取（真 adapter，缺安装或未登录时 skip）。

## Stage B — registry 版本发现

### 端口（`teampilot-agent-api`，纯数据，无 IO）

```dart
// packages/teampilot-agent-api/lib/src/installer/acp_adapter_release.dart
class AcpBinaryTarget {
  final String archive;      // 完整 URL，不再由代码拼接
  final String cmd;          // "./agy_acp_server.par"
  final List<String> args;   // ["--uid="]
  final String? sha256;
}

class AcpNpmDistribution {
  final String package;
  final List<String> args;
}

class AcpAdapterRelease {
  final String id;
  final String version;
  final Map<String, AcpBinaryTarget> binaryTargets;
  final AcpNpmDistribution? npm;
}

abstract interface class AcpAdapterReleaseSource {
  Future<AcpAdapterRelease?> releaseFor(String registryId);
}

/// 纯函数。os ∈ {linux, darwin, windows}，arch ∈ {x86_64, aarch64}。
AcpBinaryTarget? selectBinaryTarget(
  AcpAdapterRelease release, {
  required String os,
  required String arch,
});
```

`archive` 原样使用 registry 提供的 URL。这一点解决了一个已确认的坑：1.5.2 的
arm64 资产文件名是 `linux-arm64` / `windows-arm64`，而 target key 仍是
`linux-aarch64` / `windows-aarch64`。实测：

```
agy-acp-server-1.5.2-linux-aarch64.zip    -> 404
agy-acp-server-1.5.2-linux-arm64.zip      -> 200
agy-acp-server-1.5.2-windows-aarch64.zip  -> 404
agy-acp-server-1.5.2-windows-arm64.zip    -> 200
```

现有 `antigravityAcpAssetKey()` 用 `$os-$arch` 拼 URL，升到 1.5.2 后 arm64 必然 404。

### 解析规则

- 顶层 `version` 是 schema 版本，只接受 `1.x`；不匹配视为解析失败。
- `distribution` 三选一：`binary` / `npx` / `uvx`。
- `binary` 的每个 target 至少要 `archive` 和 `cmd`；`sha256` 可缺省，但**安装时缺失
  即失败**（fail closed），不回退到无校验下载。
- `uvx` 不建模，对应 registry id 返回 `null`。

### 缓存（app 层）

```dart
// lib/services/acp/acp_registry_release_source.dart
class AcpRegistryReleaseSource implements AcpAdapterReleaseSource {
  AcpRegistryReleaseSource({
    required HomeStorage storage,
    http.Client? httpClient,
    this.ttl = const Duration(hours: 1),
    DateTime Function()? clock,
  });
}
```

- 缓存文件：`<teampilotRoot>/acp/registry-cache/registry.json`
  （新增 `AppPaths.acpRegistryCacheDirForTeampilotRoot` + `RuntimeContext` getter，
  与 `mcpDiscoveryCacheDirForTeampilotRoot` 同款）。
- 内容：`{"fetchedAt": "<ISO8601>", "payload": <上游原样 JSON>}`。
- 读取顺序：进程内 memory → 磁盘（未过期直接返回）→ 网络。
- 过期数据：stale-while-revalidate。有缓存（哪怕过期）时立刻返回旧值，刷新在后台
  进行；只有**完全无缓存**时才让调用方等网络。版本徽标容忍一小时内的旧值。
- 写入：临时文件 + `rename`，避免半截 JSON。
- 失败：网络错误 / 非 200 / JSON 非法 / schema 不匹配 → `AppLogger.w` 记一条，
  返回过期缓存；连缓存都没有才返回 `null`。整个类不向上抛异常。
- 失败退避：失败后 5 分钟内不再发请求（`acpRegistryFailureBackoff`），lookup 直接
  用内存/磁盘缓存应答，避免离线时配置页每行 adapter 都吃一次 30s 超时；退避到期
  后下一次 lookup 才重试，成功即清除。
- 缓存读取：磁盘读取与解析整体包在 `try` 内（`readString` 在 SFTP 等实现上可能抛），
  失败等同缓存缺失。
- HTTP 生命周期：不持有长生命周期 client。生产每次刷新临时建 `http.Client` 并在
  `finally` 关闭（一小时一次，连接复用无意义）；测试可注入 client，注入的由调用方
  管理。因此 source 不需要 `dispose`。
- 并发：`Map<String, Future<AcpAdapterRelease?>>` in-flight 去重，结构参照
  `lib/services/provider/api_model_catalog_service.dart:69-106`。

### installer 改造

`AcpAdapterInstaller` 增加一个方法：

```dart
/// 已安装版本；null = 不知道，调用方回退到探测二进制。
Future<String?> installedVersion();
```

连带修改：`NpmInstallerCapability.installedVersion()` 返回 `null`（npm adapter 继续
由 UI 探测二进制），两个测试 fake 需要补实现
（`test/services/cli/cli_installer_service_task_plane_test.dart:42`、
`test/services/cli/acp_adapter_discovery_test.dart:70`）。

**antigravity**

```dart
const AntigravityAcpAdapterInstaller({
  this.storage,
  this.binary,
  this.releases,          // AcpAdapterReleaseSource?
});

static const registryId = 'antigravity-acp';
```

- `latestVersion()` → `(await releases?.releaseFor(registryId))?.version ?? antigravityAcpVersion`
- `installedVersion()` → 扫 `toolchain/antigravity-acp/`，取**含可执行文件的**最高版本
  子目录名（半成品高版本目录会被跳过，继续向下找）
- `resolveInstalledPath()` → 与 `installedVersion()` 同源：返回同一个最高版本目录里的
  可执行文件
- `install()` 本地：先取 release，成功则 `selectBinaryTarget`，用
  `target.archive` + `target.sha256`，装到 `toolchain/antigravity-acp/<release.version>/`；
  取不到则用常量兜底
- `install()` SSH：`uname` 探测后用同一 `selectBinaryTarget`（`Linux`→`linux`、
  `Darwin`→`darwin`；`arm64`/`aarch64`→`aarch64`），URL 和 sha 传进现有 shell
  脚本，脚本结构不变

版本比较：按 `.` 分段做数值比较，非版本目录忽略。

**claude / codex**

```dart
final class ClaudeAcpAdapterInstaller extends NpmInstallerCapability {
  const ClaudeAcpAdapterInstaller({this.releases});
  static const registryId = 'claude-acp';

  @override
  Future<String?> latestVersion() async =>
      (await releases?.releaseFor(registryId))?.version;
}
```

`install()` 不变，仍执行 `npm i -g @agentclientprotocol/claude-agent-acp`（不 pin）。
codex 同构，registryId 为 `codex-acp`。

**doubao**：无 registry 条目，`latestVersion()` / `installedVersion()` 继续返回 `'1'`。

### UI（`lib/pages/config/cli_readiness_card.dart`）

```dart
Future<String?> _adapterLatest(AcpAdapterInstaller adapter) async {
  final fromRegistry = await adapter.latestVersion();
  if (fromRegistry != null) return fromRegistry;
  if (adapter is NpmInstallerCapability) {
    return _probe.latestNpm(adapter.npmPackage);
  }
  return null;
}
```

先问 installer，再回退 npm 探测。已安装版本同理：先试
`adapter.installedVersion()`，拿到就不再跑 `--version`。

启动时的后台发现（`runLocalCliDiscovery`）也走同一条规则：adapter 条目先问
`AcpSettingsCapability.adapterInstaller.installedVersion()`，为空才回退
`CliVersionProbe.installed`（`--version`）。否则 antigravity 的 banner 会被当成
已安装版本，冷启动后一直误报"可升级"。

### 常量降级为离线基线

`antigravityAcpVersion` 升到 `'1.5.2'`，`antigravityAcpSha256` 换成下表，
`antigravityAcpArchiveUrl()` 换成一张完整 URL 表（arm64 文件名问题见上）。

| target key | archive |
|---|---|
| darwin-aarch64 | `.../macos/agy-acp-server-1.5.2-darwin-arm64.zip` |
| darwin-x86_64 | `.../macos/agy-acp-server-1.5.2-darwin-x86_64.zip` |
| linux-x86_64 | `.../linux/agy-acp-server-1.5.2-linux-x86_64.zip` |
| linux-aarch64 | `.../linux/agy-acp-server-1.5.2-linux-arm64.zip` |
| windows-x86_64 | `.../windows/agy-acp-server-1.5.2-windows-x86_64.zip` |
| windows-aarch64 | `.../windows/agy-acp-server-1.5.2-windows-arm64.zip` |

| target key | sha256 |
|---|---|
| darwin-aarch64 | `123a16d5c40a8ac99e20f01a62b68dd860fd96b1c528dfb8eaa37ca8733d4845` |
| darwin-x86_64 | `92addb5580577b5356d35484d72d1a113d9c5312ad766bcb304983aa8e3fbb06` |
| linux-x86_64 | `99dd8612450805011619d7b8447ce374c289e00549d8557f36790e1dd6256852` |
| linux-aarch64 | `e729e05ef54ef0763e48900032466b47fa7c9939cde257f93ba49410ab577acb` |
| windows-x86_64 | `5cbadd4f4df698572473d8890fc26ec2dc1724501f06e3a963941daec2bd21d6` |
| windows-aarch64 | `8a4b2ea8df2ffefae33309348752e9119d21a6d36090c0eb48631c2e8f5781ab` |

`--uid=` 也是 registry 里声明的启动参数（linux 两个 target），当前启动路径已经传，
这里只作为核对项。

## Testing

全部通过 `cd client && dart run tool/run_tests.dart <paths>`，不直接调用
`flutter test`。

| 层 | 文件 | 覆盖 |
|---|---|---|
| agent-api | `test/installer/acp_adapter_release_test.dart` | `acpBinaryTargetKey` 六种 (os,arch) + 别名归一；`selectBinaryTarget` 命中 / 缺失 target → null；arm64 target key 与文件名不一致；uvx 解析为 null |
| app | `test/services/acp/acp_registry_release_source_test.dart` | 200 解析；缓存命中不发请求；过期刷新；404 / 坏 JSON / schema 不匹配 → 旧缓存；无缓存 → null；并发只发一次；失败退避窗口内不重试；退避到期重试；坏缓存文件被忽略；过期缓存立即返回且后台刷新 |
| agent 包 | `test/services/cli/antigravity/antigravity_acp_adapter_test.dart` | `latestVersion` 走 source / 回退常量；install 用 registry 的 URL+sha；sha 缺失 fail closed；`installedVersion` 多版本取最大；`resolveInstalledPath` 取最高版本 |
| agent 包 | claude / codex adapter 测试 | `latestVersion` 走 source；无 source → null |
| app | `test/services/acp/package_acp_session_runtime_test.dart` | `session/new` 带 `additionalDirectories` |
| integration | `test/integration/antigravity_acp_local_smoke_test.dart`（新增，`@Tags(['integration'])`） | 真实访问 ACP registry，断言 `antigravity-acp` 存在、版本为 semver、每个 target 的 archive 是 https 且 sha256 为 64 位 hex；离线时 skip |

> 注：真 adapter 下"读取被软链的 `SKILL.md`"需要已安装且已登录的 adapter，
> 不适合放进 CI；本分支只自动化到"`session/new` 带 `additionalDirectories`"与
> registry 可达性两层，真机读取仍按第 8 节手动验证。


## Risks and Known Limitations

| 风险 | 处理 |
|---|---|
| registry 是第三方 CDN，sha256 与资产来自同一份文档 | HTTPS + schema 校验 + 异常日志。与 Zed 同等暴露面，不额外加签名 |
| 上游发布坏版本，用户点了安装 | 保留旧版本目录，可手工回退；不做 UI 回滚 |
| 离线时缓存指向已删除的资产 | 安装失败并返回结构化错误，不回退到无校验下载 |
| 每版本约 1 GB 磁盘占用 | 不自动删；记为已知限制。将来要做清理必须先实现 installation lease |
| `additionalDirectories` 让 agy 可写共享 skill | 明确接受的代价，见 Stage A 副作用 |
| 1.5.x 的 arm64 资产改名 | 已通过"原样使用 registry URL"规避；离线常量表同步修正 |

## Rollout

1. **Stage A**：白名单透传 + 常量升 1.5.2（含完整 URL 表）。独立修复"无法访问"。
2. **Stage B**：端口 + app 层 source + 四个 installer 接线 + `installedVersion`。

两个阶段各自独立提交、独立验证。
