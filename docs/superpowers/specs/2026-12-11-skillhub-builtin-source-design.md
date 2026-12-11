# SkillHub 作为内置可选技能源（archive 安装与升级）

- 日期：2026-12-11
- 依据：`SKILLHUB` 托管实例 API 实测、`client/lib/services/skill/` 现状、`docs/ARCHITECTURE.md`、`docs/CODE_QUALITY.md`、`AGENTS.md`
- 状态：设计已确认，待实现计划（writing-plans）

## 1. 目标与非目标

### 目标

把讯飞托管的 SkillHub（`https://skill.xfyun.cn`）作为 TeamPilot **内置、默认开启、可关闭**的技能注册源：

- 搜索/浏览/详情匿名可用；公开技能匿名安装；配置 Token 后可访问受限资源与私有实例。
- 完整安装链路：解析安装计划 → 下载 zip → 校验 → 安全解压 → 注册到 TeamPilot 技能目录与 manifest。
- 完整升级链路：记录通用来源（git / package），`checkUpdates` / `updateSkill` 对 package 来源可用。
- 把"安装来源"抽象为 git / package 两类，SkillHub 是第一个 package 源；后续 OCI、其他 zip 市场只新增 spec + resolver。

### 非目标

- 不实现交互式 device-code 登录、SSO 浏览器确认（后续在账户层单独设计）。
- 不实现向 SkillHub 发布技能、管理 namespace、评分/收藏。
- 不实现 SkillHub 的 category / occupation / language 过滤（该实例 Web API 未暴露这些参数）。
- 不引入 SkillHub 服务端、Web UI 或 CLI（npm 包不进入运行时依赖）。
- 不改变 skills.sh / SkillsMP / git 源现有的搜索与安装语义。

## 2. 现状与事实证据

| 事实 | 证据 |
|------|------|
| 注册源是 `SkillRegistrySource` 抽象，`kind = api/gitRepo`，API 协议只有 skillsSh / skillsMp | `client/lib/services/skill/registry/skill_registry_source.dart:37`、`client/lib/models/skill_registry_source.dart:3-5` |
| API 源按 protocol 分支，支持自定义 baseUrl / apiToken / browseQuery | `client/lib/services/skill/registry/api_registry_source.dart:20-89` |
| 默认源在 `SkillRegistriesConfig.defaults()`，加载时与持久化配置合并 | `client/lib/models/skill_registry_source.dart:160-231` |
| 安装只认 GitHub：`isInstalledDirectly` 走 `installGitDir`，否则把整个 repo 加为 git 源 | `client/lib/cubits/skill_cubit.dart:959-1002` |
| 安装指令是 Dockerfile 风格 AST（FROM/SCRIPT/COPY/SKILLS/RUN…），由 engine 逐条执行 | `client/packages/teampilot-agent-api/lib/src/models/skill_pack_instruction.dart:18-224`、`client/lib/services/skill/skill_acquisition_engine.dart:310-325` |
| `Skill` 只有 git 来源字段，`checkUpdates` 跳过无 repo 字段的技能，`updateSkill` 对无 repo 字段直接抛错 | `client/packages/teampilot-agent-api/lib/src/models/skill.dart:27-56`、`client/lib/services/skill/skill_install_service.dart:416-455` |
| `SkillUpdateInfo` 仅用于"是否有更新"标记；UI 不展示 hash | `client/lib/cubits/skill_cubit.dart:61`、`client/lib/pages/skills/skill_installed_section.dart:207` |
| `archive`、`http`、`pub_semver` 已是直接依赖 | `client/pubspec.yaml:77-95` |
| 托管实例匿名 API：`GET /api/v1/skills?query=&page=&limit=` 返回 `items[].slug/displayName/summary/stats/latestVersion` 与 `nextCursor`；`GET /api/v1/skills/{slug}` 返回详情与 `moderation`；`GET /api/v1/skills/{slug}/install` 返回 `installKind: archive` 与签名 CDN zip | 2026-12-11 实测（匿名 200） |
| 匿名安装包结构：zip 根目录含 `SKILL.md` 与 `_meta.json`（ownerId/slug/version/publishedAt） | 2026-12-11 实测下载并解包 |
| CLI 路径 `/api/cli/v1/*` 匿名 401，不作为客户端依赖；Web 路径 `/api/v1/*` 匿名可用 | 2026-12-11 实测 |

## 3. 关键决策

| 编号 | 决策 | 被否决方案与理由 |
|------|------|------------------|
| D1 | 新增 `SkillRegistryProtocol.skillhub`，独立 `SkillHubRegistrySource`；不复用 `ApiRegistrySource` 的 switch | 塞进 `ApiRegistrySource`：该文件已承担两种协议，再加一种会让搜/装/鉴权三套差异耦合在一起 |
| D2 | 发现结果从 `MarketplaceSkill` 迁移为来源中立的 `RegistrySkillEntry` + `SkillInstallSpec` | 在 `MarketplaceSkill` 上加可选 package 字段：模型同时承担 git/package 语义，安装与升级持续堆特判 |
| D3 | 安装分派按 `SkillInstallSpec`（`GitDirSpec` / `PackageSpec`），由 `SkillCubit` 统一调度 | 在 UI 卡片或源内部直接执行安装：状态、busy、错误处理会分裂 |
| D4 | 在共享指令 AST 新增 `PackageInstruction`，由 `SkillAcquisitionEngine` 执行下载/校验/解压/注册 | 客户端私藏一套解包逻辑：绕过现有 pack 安装记录、注册与 overwrite 语义 |
| D5 | `Skill` 增加可选 `SkillOrigin`（git / package），旧数据按 repo 字段推断，不改写历史文件 | 新增独立来源索引文件：manifest 与索引可能不一致，卸载/迁移复杂 |
| D6 | package 升级用 `pub_semver` 比较 `SkillOrigin.version` 与最新 install plan 的 version；`SkillUpdateInfo.remoteHash` 对 package 存 version 字符串 | 只比 contentHash：SkillHub 的 install plan 不提供包级 hash，需下载后才能比较，代价高且无必要 |
| D7 | 默认源 `skillHub` 默认开启；用户可关闭或恢复默认 | 默认关闭：内容互补与"内置"价值都依赖开箱可用 |
| D8 | Token 用 `Authorization: Bearer <token>`，仅用于搜索/详情/安装计划；不做 device-code | 全匿名：无法覆盖私有实例与受限资源；device-code：涉及浏览器回调，超出本次范围 |

## 4. 架构与组件

### 4.1 模型

**`RegistrySkillEntry`**（`client/lib/models/registry_skill_entry.dart`）

```
key            // 全局去重键 <registryId>:<slug>（避免多个 SkillHub 实例冲突）
name
description
sourceLabel    // 卡片展示的来源，如 SkillHub
detailUrl?     // 外部详情页
metrics        // 复用 CatalogMetrics
install        // SkillInstallSpec
```

**`SkillInstallSpec`**（sealed）

- `GitDirSpec(owner, repo, branch, directory?)`：skills.sh / SkillsMP / git 源。
- `PackageSpec(registryId, slug, version?)`：SkillHub 等包源。

**`SkillOrigin`**（`teampilot-agent-api`，随 `Skill` JSON 持久化）

- `kind`: `git` | `package`
- git：沿用 `repoOwner/repoName/repoBranch`（不重复存储）。
- package：`registryId`、`slug`、`version`。
- `Skill.fromJson` 无 `origin` 时：有 repo 字段推断 `git`，否则 `local`（不落盘改写）。

**`SkillPackageInstallPlan`**

- `version`、`downloadUrl`、`sha256?`（当前实例不返回，保留字段）。

### 4.2 注册源

- `SkillRegistrySourceConfig.defaultBaseUrl(skillhub) = https://skill.xfyun.cn`。
- `SkillRegistriesConfig.defaults()` 增加：

  ```
  id: skillHub, kind: api, protocol: skillhub, label: SkillHub,
  baseUrl: default, enabled: true
  ```

- `SkillRegistrySourceConfig.toJson` / `fromJson` 支持 `protocol: skillhub`（当前只序列化 skillsSh / skillsMp）。
- `fromJson` 的合并逻辑把 `skillHub` 与 `skillsSh` / `skillsMp` 同等视为内置项（缺失时补默认值）。
- `SkillRegistryFactory.build`：`protocol == skillhub` → `SkillHubRegistrySource`，其余 api → `ApiRegistrySource`。

**`SkillHubRegistrySource`**（`client/lib/services/skill/registry/skillhub_registry_source.dart`）

- `search(SkillRegistryQuery)`：`GET {base}/api/v1/skills?query=&page=&limit=`；有 token 时加 `Authorization: Bearer`；映射 `items` → `RegistrySkillEntry(install: PackageSpec(id, slug))`；`hasNext = nextCursor != null`；`total = 0`（API 不返回总数）。
- `resolvePackage(slug)`：`GET {base}/api/v1/skills/{slug}/install`；非 200 → 类型化异常；映射 `archive.version` / `archive.downloadUrl`。
- `testConnection()`：`search(limit: 1)`。
- `capabilities`：全部 `false`（无筛选）。
- 鉴权与错误：401/403 → `MarketplaceAuthException`；超时 10s；JSON 解析失败 → `MarketplaceFetchException`。

### 4.3 安装链路

**`PackageInstruction`**（`teampilot-agent-api/lib/src/models/skill_pack_instruction.dart`）

字段：`url`、`sha256?`、`id`、`version?`、`registryId?`、`slug?`、`primaryDirectory?`、`optional`。

需要同步更新的 switch：

- `SkillAcquisitionEngine._dispatch`
- `client` 侧 `_discoverableInstallToJson`
- `teampilot-agent-api` 侧 `parseSkillPackInstall` / 序列化
- 其余对 sealed 指令做穷尽 switch 的位置（编译器会指出）

**`SkillAcquisitionEngine._onPackage`** 流程：

1. `http.Client` 下载 `url`（10s 连接超时、60s 总超时、跟随重定向、20 MB 上限）。
2. 若提供 `sha256` 则校验；不匹配 → 失败。
3. 解压到本地临时目录：拒绝绝对路径与 `..`、拒绝非普通文件/目录、条目数 ≤ 2000、解压总量 ≤ 100 MB。
4. 定位包含 `SKILL.md` 的根（包根或单层嵌套目录）；多个候选 → 取最浅层，歧义则失败。
5. 读取 `_meta.json`（若存在）校验 `slug` 与 `version` 与传入一致；`_meta.json` 不复制到技能目录。
6. 通过注入的 `Filesystem` 原子替换到 `skills/<id>`（沿用 overwrite 语义）；失败时保留原目录。下载在本地进程完成，落盘统一走 `HomeStorage.fs`，兼容远程存储。
7. `id = <registryId>:<slug>`（文件名安全化）；调用 `_registerDirectory(id, directory, origin)` 写入 manifest；origin 为 package 元组。
8. `finally` 清理临时目录。

**`SkillCubit.installUnifiedEntry`** 分派：

- `GitDirSpec` → 现有 `installGitDir`；SkillsMP 的 `directory == null` 继续走"添加 git 源"降级。
- `PackageSpec` → 通过 `SkillPackageResolverLookup(registryId)` 取 resolver → `resolvePackage(slug)` → 组装 `DiscoverableSkill(install: [PackageInstruction(...)])` → `engine.installDiscoverable(...)`。
- 失败：清理 busy，写入可本地化的错误 key；诊断信息记 `AppLogger`。

### 4.4 升级链路

- `SkillInstallService` 注入 `SkillPackageResolverLookup`（由 `SkillRegistryFactory` 基于配置构建，仅返回启用源）。
- `checkUpdates`：
  - git origin：现有 GitHub `SKILL.md` hash 逻辑不变。
  - package origin：resolver 存在 → `resolvePackage(slug)` → `pub_semver` 比较；`remote > current` 才产出 `SkillUpdateInfo(remoteHash: remoteVersion, currentVersion, remoteVersion)`；源被禁用/删除 → 跳过并 `AppLogger.d`。
- `updateSkill`：
  - git origin：现有逻辑不变。
  - package origin：`resolvePackage` → 同一 `PackageInstruction` 覆盖安装；沿用现有卸载备份机制；保留 `enabled`、`installedAt`，更新 `version`、`updatedAt`、`contentHash`。

### 4.5 UI 与 l10n

- 注册源页（`skill_registries_section.dart`）：
  - 内置源判断从硬编码 `skillsSh` / `skillsMp` 改为内置 id 集合（含 `skillHub`）。
  - 编辑对话框：SkillHub 显示 baseUrl + Token；添加 API 源的协议列表增加 SkillHub。
- 发现页卡片（`marketplace_skill_card.dart`）：
  - 来源文案用 `entry.sourceLabel`；详情按钮用 `detailUrl`（复用现有外部链接组件）。
  - `PackageSpec` 的按钮统一"安装"，不出现"添加仓库"。
- 已安装列表：`Skill.source` 对 package 显示 `<registryId>/<slug>`。
- l10n：`skills` 命名空间新增协议名、token 提示、安装/升级错误；`dart run tool/generate_l10n.dart` 生成，en/zh 对齐。

## 5. 错误处理

| 场景 | 处理 |
|------|------|
| 搜索网络/HTTP/解析失败 | 现有 `CatalogSourceFailure` 逐源展示，不影响其他源 |
| 401 / 403 | 显示"需要 Token"，引导到注册源页；私有实例同样 |
| resolve 404 / 畸形 JSON | `SkillPackageException.resolveFailed`，toast 友好文案 + 日志 |
| 下载失败 / 超时 / 超大 | `downloadFailed` / `tooLarge`；临时目录清理 |
| zip-slip / 非法条目 | `invalidArchive`；拒绝解压，不写目标目录 |
| 缺 `SKILL.md` / 多根歧义 | `missingSkillMd` / `invalidArchive` |
| hash 不匹配 | `hashMismatch`，保留原安装 |
| 升级时源不可用 | 跳过，不产生更新项 |
| 并发重复安装 | 现有 `busyIds` 忽略重复点击 |

用户可见文案走 l10n；英文诊断信息只进 `AppLogger`，不直接展示。

## 6. 安全约束

- zip-slip：规范化路径必须落在临时根内；拒绝符号链接（`archive` 包中的 link 条目）。
- 资源上限：zip 20 MB、解压 100 MB、条目 2000、单文件 20 MB。
- 仅 HTTPS 下载；禁止 `http://`、`file://`、其他 scheme（与现有 `SCRIPT` 安全检查一致）。
- 不执行包内脚本；安装只做文件落盘与注册。
- `_meta.json` 仅用于来源校验，不作为技能内容写入。
- Token 只存于本地注册源配置（`skills-registries.json`），不写日志。

## 7. 测试

- `SkillHubRegistrySource`：搜索映射、分页（page）、token 头、401/超时/畸形 JSON（MockClient）。
- `resolvePackage`：200 / 401 / 404 / 畸形响应。
- `PackageInstruction`：正常安装、单层嵌套、zip-slip、缺 `SKILL.md`、hash 不匹配、超限、overwrite 与失败回滚、origin 写入 manifest、`_meta.json` 校验。
- `SkillCubit`：git/package 分派、busy/error、安装后刷新已安装列表。
- 升级：package 版本比较（新旧/相等/降级）、源禁用跳过、升级保留 `enabled/installedAt`。
- 模型：`SkillOrigin` JSON 往返与旧数据兼容；`SkillRegistriesConfig` 默认项与合并；`RegistrySkillEntry` 去重。
- Widget：注册源页内置 SkillHub 行与 token 字段；包源卡片文案与安装按钮。
- 现有引用 `MarketplaceSkill` 的测试同步迁移。
- 验证：`flutter analyze`；`dart run tool/run_tests.dart` 指定 `test/services/skill/`、`test/cubits/`、`test/pages/skills/`；交付前跑一次全量。

## 8. 兼容与迁移

- 旧 manifest 无 `origin`：按 `repoOwner` 推断 git，否则 local；读取兼容，不回写。
- 旧配置无 `skillHub`：加载时补默认项并默认开启；用户此前手动删除的会在升级后重新出现一次，属预期。
- 现有 skills.sh / SkillsMP / git 源行为不变；`GitDirSpec` 等价映射旧逻辑。
- 现有测试夹具（manifest JSON、registry JSON）保持可读。

## 9. 验收标准

1. 默认安装后，发现页能匿名搜到 SkillHub 结果（如 `pdf`），卡片显示来源与详情链接。
2. 点击安装能完成下载、解压、注册；重启应用后技能仍在，来源显示 `<registryId>/<slug>`。
3. 发布新版本后，安装页能检测到更新，升级后版本号与文件更新。
4. 填入有效 Token 后能访问受限资源；Token 无效时给出明确提示。
5. 关闭 `skillHub` 开关后不再参与聚合搜索/浏览；恢复默认可重新启用。
6. `flutter analyze` 无新增问题，相关测试与全量测试通过。

## 10. 后续扩展

- device-code / SSO 登录与账户管理。
- SkillHub 分类、评分、收藏与发布。
- 其他 package 源（OCI、tar.gz、helm 风格）只需新增 `SkillInstallSpec` 变体与 resolver，不改安装/升级主链路。
